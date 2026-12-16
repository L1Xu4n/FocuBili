package com.focubili.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AudioOnlyStartupRecoveryTest {
    private val video = AudioOnlyStartupRecovery.Source("BV1GJ411x7h7", 101, false, 1)
    private val recovery = AudioOnlyStartupRecovery()

    @Test
    fun failureAfterAcknowledgementRestoresOneTimeAtOriginalPosition() {
        recovery.begin(video, 42_000)

        assertEquals(
            AudioOnlyStartupRecovery.RestoreVideo(42_000, true, false),
            recovery.takeOnFailure(video, playRequested = true, hostPaused = false),
        )
        assertNull(recovery.takeOnFailure(video, playRequested = true, hostPaused = false))
    }

    @Test
    fun userPauseAndBackgroundPolicyAreEvaluatedAtFailureTime() {
        recovery.begin(video, 42_000)
        assertEquals(
            AudioOnlyStartupRecovery.RestoreVideo(42_000, false, false),
            recovery.takeOnFailure(video, playRequested = false, hostPaused = false),
        )

        recovery.begin(video, 42_000)
        assertEquals(
            AudioOnlyStartupRecovery.RestoreVideo(42_000, false, true),
            recovery.takeOnFailure(video, playRequested = true, hostPaused = true),
        )
    }

    @Test
    fun neverRestoresAnOldPartLocalCopyOrLoginSession() {
        for (changed in listOf(
            video.copy(bvid = "BV1Ux411c7mD"),
            video.copy(cid = 102),
            video.copy(local = true),
            video.copy(sessionGeneration = 2),
        )) {
            recovery.begin(video, 42_000)
            assertNull(recovery.takeOnFailure(changed, playRequested = true, hostPaused = false))
            assertNull(recovery.takeOnFailure(video, playRequested = true, hostPaused = false))
        }
    }

    @Test
    fun successManualToggleOrNewSameIdOpenCancelsTheRollback() {
        recovery.begin(video, 0)
        assertEquals(true, recovery.clear())
        assertEquals(false, recovery.clear())
        assertNull(recovery.takeOnFailure(video, playRequested = true, hostPaused = false))
    }
}
