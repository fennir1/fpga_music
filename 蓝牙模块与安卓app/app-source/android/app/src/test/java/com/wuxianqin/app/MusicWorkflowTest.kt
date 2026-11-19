package com.wuxianqin.app

import com.wuxianqin.app.ui.*
import org.junit.Assert.*
import org.junit.Test

class MusicWorkflowTest {
    private val playing = Message.State(true, 8, 96)
    private val received = TransferStatus(TransferPhase.RECEIVED, 4, 4, "练习曲")

    @Test fun stalePlaybackNeverLooksLikeCurrentPlayback() {
        val status = MusicWorkflow.slot(received, true, playing, 2001, "练习曲")
        assertEquals(SlotPhase.STALE, status.phase)
    }

    @Test fun disconnectedCacheCannotConfirmDeviceState() {
        assertEquals(SlotPhase.UNKNOWN, MusicWorkflow.slot(received, false, playing, 0, "练习曲").phase)
    }

    @Test fun transferFailureTakesPriorityOverEarlierPlayback() {
        val failed = TransferStatus(TransferPhase.FAILED, 2, 4, "新曲", "连接中断")
        val status = MusicWorkflow.slot(failed, true, playing, 0, null)
        assertEquals(SlotPhase.FAILED, status.phase)
        assertEquals("连接中断", status.detail)
    }

    @Test fun allBytesSentStillNeedsDeviceAcknowledgement() {
        val sending = TransferStatus(TransferPhase.SENDING, 4, 4)
        val status = MusicWorkflow.slot(sending, true, playing, 0, null)
        assertEquals(SlotPhase.SENDING, status.phase)
        assertEquals("等待设备确认", status.title)
        assertEquals(1f, status.progress!!, 0f)
    }

    @Test fun zeroOrCorruptTotalsDoNotBreakProgress() {
        assertNull(MusicWorkflow.slot(TransferStatus(TransferPhase.SENDING), true, null, 0, null).progress)
        assertEquals(0f, MusicWorkflow.slot(TransferStatus(TransferPhase.SENDING, -1, 4), true, null, 0, null).progress!!, 0f)
        assertEquals(1f, MusicWorkflow.slot(TransferStatus(TransferPhase.SENDING, 10, 4), true, null, 0, null).progress!!, 0f)
    }

    @Test fun disconnectDuringSendingShowsUnconfirmedResult() {
        val sending = TransferStatus(TransferPhase.SENDING, 2, 4)
        assertEquals(SlotPhase.FAILED, MusicWorkflow.slot(sending, false, playing, 0, null).phase)
    }

    @Test fun failedStopBeforeTransferCannotLeaveAnEndlessSendingIndicator() {
        val sending = TransferStatus(TransferPhase.SENDING, 0, 4)
        assertEquals(SlotPhase.FAILED, MusicWorkflow.slot(sending, true, playing, 0, null, operationBusy = false).phase)
    }

    @Test fun receivedDoesNotClaimThatAudioHasPlayed() {
        assertEquals(SlotPhase.RECEIVED, MusicWorkflow.slot(received, true, Message.State(false, 8, 0), 0, "练习曲").phase)
    }

    @Test fun freshPlaybackCanBeShownWithoutKnowingOldSongName() {
        assertEquals(SlotPhase.PLAYING, MusicWorkflow.slot(TransferStatus(), true, playing, 100, null).phase)
    }

    @Test fun builtInPlaybackIsDistinctFromDownloadPlayback() {
        assertEquals(SlotPhase.OTHER_PLAYING, MusicWorkflow.slot(received, true, Message.State(true, 2, 96), 0, "练习曲").phase)
    }

    @Test fun missingOrFutureDatedReportCannotConfirmPlayback() {
        assertEquals(SlotPhase.RECEIVED, MusicWorkflow.slot(received, true, null, 0, "练习曲").phase)
        assertEquals(SlotPhase.STALE, MusicWorkflow.slot(received, true, playing, -1, "练习曲").phase)
    }

    @Test fun durationUsesImportedTimingAndLastReleaseRatherThanNoteCount() {
        val song = Song("导入", 100, listOf(NoteEvent(48, 24, 60), NoteEvent(144, 48, 62)), 1000)
        assertEquals(4000L, MusicWorkflow.durationMs(song))
        assertEquals("约 4 秒", MusicWorkflow.durationLabel(MusicWorkflow.durationMs(song)))
        assertEquals("约 1 分 1 秒", MusicWorkflow.durationLabel(60001))
    }
}
