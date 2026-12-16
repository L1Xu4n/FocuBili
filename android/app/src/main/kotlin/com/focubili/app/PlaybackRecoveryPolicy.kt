package com.focubili.app

/** 保存一次 DASH 播放尝试实际使用的视频和音频候选序号。 */
internal data class PlaybackCandidateSelection(
    val videoIndex: Int,
    val audioIndex: Int?,
)

/**
 * 集中计算音视频主备地址的交叉组合，避免播放器只尝试同序号线路。
 *
 * 该策略不依赖 Android UI，可由 JVM 单元测试直接验证，并可供未来桌面播放器复用同一规则。
 */
internal object PlaybackRecoveryPolicy {
    const val MEDIA_MINIMUM_RETRY_COUNT = 3

    /** 已拒绝、失效或移除的签名地址直接刷新播放数据，其他网络错误可先尝试备用线路。 */
    fun shouldRefreshPlayurlImmediately(httpStatusCode: Int?): Boolean =
        httpStatusCode == 403 || httpStatusCode == 404 || httpStatusCode == 410

    /** 返回所有视频与音频候选的组合数量；没有独立音轨时只轮换视频候选。 */
    fun candidateCount(videoCount: Int, audioCount: Int): Int {
        val safeVideoCount = videoCount.coerceAtLeast(1)
        val safeAudioCount = audioCount.coerceAtLeast(1)
        return safeVideoCount * safeAudioCount
    }

    /**
     * 将扁平尝试序号转换为视频、音频候选。
     *
     * 先尝试完整备线，再尝试剩余交叉组合；2×2 的顺序为 1+1、2+2、2+1、1+2。
     */
    fun candidateAt(
        attemptIndex: Int,
        videoCount: Int,
        audioCount: Int,
    ): PlaybackCandidateSelection {
        val safeVideoCount = videoCount.coerceAtLeast(1)
        val safeAudioCount = audioCount.coerceAtLeast(1)
        val maximumAttempt = safeVideoCount * safeAudioCount - 1
        val safeAttempt = attemptIndex.coerceIn(0, maximumAttempt)
        val pairedCount = minOf(safeVideoCount, safeAudioCount)
        if (safeAttempt < pairedCount) {
            return PlaybackCandidateSelection(safeAttempt, if (audioCount > 0) safeAttempt else null)
        }
        var remaining = safeAttempt - pairedCount
        for (audio in 0 until safeAudioCount) {
            for (video in 0 until safeVideoCount) {
                if (video == audio) continue
                if (remaining-- == 0) {
                    return PlaybackCandidateSelection(video, if (audioCount > 0) audio else null)
                }
            }
        }
        return PlaybackCandidateSelection(0, if (audioCount > 0) 0 else null)
    }
}


/** Keeps the last usable video position only until its replacement audio becomes ready. */
internal class AudioOnlyStartupRecovery {
    data class Source(
        val bvid: String,
        val cid: Long,
        val local: Boolean,
        val sessionGeneration: Long,
    )

    data class RestoreVideo(
        val positionMs: Long,
        val shouldPlay: Boolean,
        val resumeWhenForeground: Boolean,
    )

    private var pending: Pair<Source, Long>? = null
    val isPending: Boolean get() = pending != null

    fun begin(source: Source, positionMs: Long) {
        pending = source to positionMs
    }

    fun clear(): Boolean {
        val wasPending = pending != null
        pending = null
        return wasPending
    }

    /** Consume before reopening, so another failure cannot restart the same fallback. */
    fun takeOnFailure(source: Source, playRequested: Boolean, hostPaused: Boolean): RestoreVideo? {
        val previous = pending
        clear()
        if (previous == null || previous.first != source) return null
        return RestoreVideo(
            positionMs = previous.second,
            shouldPlay = playRequested && !hostPaused,
            resumeWhenForeground = playRequested && hostPaused,
        )
    }
}
