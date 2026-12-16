package com.focubili.app

import androidx.media3.common.C
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import com.focubili.app.BilibiliCookiePolicy.Snapshot
import com.focubili.app.BilibiliCookiePolicy.State
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** 验证播放器恢复策略会覆盖全部音视频候选组合且兼容无独立音轨的视频。 */
class PlaybackRecoveryPolicyTest {
    /** Media3 每条线路使用三次重试预算，只有失效地址绕过换线进入刷新。 */
    @Test
    fun mediaRetryBudgetAndRefreshBoundaryAreSeparate() {
        val policy = DefaultLoadErrorHandlingPolicy(PlaybackRecoveryPolicy.MEDIA_MINIMUM_RETRY_COUNT)
        assertEquals(3, policy.getMinimumLoadableRetryCount(C.DATA_TYPE_MEDIA))
        for (status in listOf(403, 404, 410)) {
            assertTrue(PlaybackRecoveryPolicy.shouldRefreshPlayurlImmediately(status))
        }
        for (status in listOf(null, 401, 429, 500, 502, 503)) {
            assertFalse(PlaybackRecoveryPolicy.shouldRefreshPlayurlImmediately(status))
        }
    }

    /** 失效批次持续拒绝复用，接纳新响应后恢复，下一批地址仍可独立标记失效。 */
    @Test
    fun freshNetworkBatchRestoresReuseAfterMediaUrlsExpire() {
        val urls = PlaybackMediaUrlBatch()
        assertFalse(urls.rejected)
        for (status in listOf(403, 404, 410)) {
            assertTrue(urls.rejectIfExpired(status))
            assertFalse(urls.rejectIfExpired(503))
            assertTrue(urls.rejected)
            urls.reset()
            assertFalse(urls.rejected)
        }
    }

    /** 课堂授权拒绝触发撤销，限流、服务端故障或缺少业务码保持临时失败语义。 */
    @Test
    fun courseAuthorizationDenialsAreSeparateFromTransientFailures() {
        for (status in listOf(401, 403)) {
            assertTrue(CoursePlaybackSourcePolicy.isAuthorizationHttpStatus(status))
        }
        for (status in listOf(null, 404, 410, 429, 500, 503)) {
            assertFalse(CoursePlaybackSourcePolicy.isAuthorizationHttpStatus(status))
        }
        for (code in listOf(-101, -401, 401, -403, 403, -404, 404, 10006)) {
            assertTrue(CoursePlaybackSourcePolicy.isPlayurlRejection(code))
        }
        for (code in listOf(null, 0, 429, -429, -509, 500, -503, -799)) {
            assertFalse(CoursePlaybackSourcePolicy.isPlayurlRejection(code))
        }
    }

    /** 已装载课程需要撤销冲突、切换、部分 Cookie 或过期代次，同代次未知保留。 */
    @Test
    fun loadedCourseSessionRejectsInvalidCookiesAndStaleGenerations() {
        val generation = 3L
        val valid = Snapshot(State.SESSION, generation = generation)
        assertFalse(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(null, false, null))
        assertFalse(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(generation, true, valid))
        assertTrue(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(generation, false, null))
        assertTrue(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(generation - 1, true, valid))
        for (state in listOf(State.CONFLICT, State.CHANGING, State.ANONYMOUS)) {
            assertTrue(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(
                generation, true, Snapshot(state, generation = generation),
            ))
        }
        assertTrue(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(
            generation, true, Snapshot(State.SESSION, partial = true, generation = generation),
        ))
        assertFalse(CoursePlaybackSourcePolicy.isLoadedSessionInvalid(
            generation, true, Snapshot(State.UNKNOWN, generation = generation),
        ))
    }

    /** CDN 403 先拒绝该批地址并刷新一次，预算用尽后撤销；API 403 保持直接拒绝。 */
    @Test
    fun courseCdnForbiddenRefreshesBeforeRevocation() {
        val batch = PlaybackMediaUrlBatch()
        assertFalse(CoursePlaybackSourcePolicy.isMediaAuthorizationRejection(403, canRefreshForbidden = true))
        assertTrue(batch.rejectIfExpired(403))
        assertTrue(batch.rejected)
        assertTrue(CoursePlaybackSourcePolicy.isMediaAuthorizationRejection(403, canRefreshForbidden = false))
        assertTrue(CoursePlaybackSourcePolicy.isMediaAuthorizationRejection(401, canRefreshForbidden = true))
        assertFalse(CoursePlaybackSourcePolicy.isMediaAuthorizationRejection(503, canRefreshForbidden = false))
        assertTrue(CoursePlaybackSourcePolicy.isAuthorizationHttpStatus(403))
    }

    /** JVM 检查 Media3 的就绪回调会给下一次课堂 CDN 403 恢复刷新机会。 */
    @Test
    fun courseForbiddenRefreshBudgetResetsWhenMediaBecomesReady() {
        val controller = File("src/main/kotlin/com/focubili/app/NativePlaybackController.kt").readText()
        val ready = controller.substringAfter("override fun onPlaybackStateChanged(")
            .substringAfter("Player.STATE_READY -> {")
            .substringBefore("}")
        assertTrue(ready.contains("courseMediaForbiddenRefreshUsed = false"))
    }

    /** 购买清单的 HTTP 200 业务码只在明确拒绝时要求撤销。 */
    @Test
    fun purchaseBusinessCodesRequireExplicitDenialToRevoke() {
        for (code in listOf(null, 0, -503, -500, -799, 429, -429, -509, 500, 503, 599, -1)) {
            assertFalse("$code", CoursePlaybackSourcePolicy.isPurchaseRejection(code))
        }
        for (code in listOf(-101, -401, 401, -403, 403, -404, 404)) {
            assertTrue("$code", CoursePlaybackSourcePolicy.isPurchaseRejection(code))
        }
    }

    /** 仅在未购、过期、下架或会话失效得到确认时撤销，分页异常保留旧媒体。 */
    @Test
    fun purchaseVerificationSeparatesDenialFromIncompletePages() {
        val seasonId = 2L
        val owned = CoursePurchaseItem(seasonId, expired = false, unavailable = false)
        val other = owned.copy(id = 1L)
        CoursePlaybackSourcePolicy.verifyPurchase(seasonId, { true }) { CoursePurchasePage(1, listOf(owned)) }

        val deniedPages = listOf(
            CoursePurchasePage(1, listOf(other)),
            CoursePurchasePage(1, listOf(owned.copy(expired = true))),
            CoursePurchasePage(1, listOf(owned.copy(unavailable = true))),
        )
        for (page in deniedPages) {
            val error = assertThrows(PlaybackSourceException::class.java) {
                CoursePlaybackSourcePolicy.verifyPurchase(seasonId, { true }) { page }
            }
            assertTrue(error.revokeCourseMedia)
        }
        val sessionError = assertThrows(PlaybackSourceException::class.java) {
            CoursePlaybackSourcePolicy.verifyPurchase(seasonId, { false }) { CoursePurchasePage(0, emptyList()) }
        }
        assertTrue(sessionError.revokeCourseMedia)

        val incompletePages = listOf(
            CoursePurchasePage(-1, emptyList()),
            CoursePurchasePage(2, listOf(other)),
            CoursePurchasePage(2, listOf(other, other)),
        )
        for (page in incompletePages) {
            val error = assertThrows(PlaybackSourceException::class.java) {
                CoursePlaybackSourcePolicy.verifyPurchase(seasonId, { true }) { page }
            }
            assertFalse(error.revokeCourseMedia)
        }
    }

    /** 两条视频和两条音频必须生成四个不重复组合，而不是旧实现的两个同序号组合。 */
    @Test
    fun twoVideoAndAudioCandidatesUseCrossProduct() {
        val selections = (0 until PlaybackRecoveryPolicy.candidateCount(2, 2)).map { attempt ->
            PlaybackRecoveryPolicy.candidateAt(attempt, videoCount = 2, audioCount = 2)
        }

        assertEquals(
            listOf(
                PlaybackCandidateSelection(videoIndex = 0, audioIndex = 0),
                PlaybackCandidateSelection(videoIndex = 1, audioIndex = 1),
                PlaybackCandidateSelection(videoIndex = 1, audioIndex = 0),
                PlaybackCandidateSelection(videoIndex = 0, audioIndex = 1),
            ),
            selections,
        )
    }

    /** 没有独立音频的渐进式视频仍会依次尝试全部视频地址。 */
    @Test
    fun videoOnlyCandidatesDoNotInventAudioTrack() {
        val selections = (0 until PlaybackRecoveryPolicy.candidateCount(3, 0)).map { attempt ->
            PlaybackRecoveryPolicy.candidateAt(attempt, videoCount = 3, audioCount = 0)
        }

        assertEquals(
            listOf(
                PlaybackCandidateSelection(videoIndex = 0, audioIndex = null),
                PlaybackCandidateSelection(videoIndex = 1, audioIndex = null),
                PlaybackCandidateSelection(videoIndex = 2, audioIndex = null),
            ),
            selections,
        )
    }
}
