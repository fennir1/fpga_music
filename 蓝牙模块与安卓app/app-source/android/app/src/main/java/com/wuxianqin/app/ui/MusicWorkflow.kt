package com.wuxianqin.app.ui

import com.wuxianqin.app.Message
import com.wuxianqin.app.Song
import com.wuxianqin.app.TransferPhase
import com.wuxianqin.app.TransferStatus

internal enum class SlotPhase { UNKNOWN, SENDING, FAILED, RECEIVED, PLAYING, STALE, OTHER_PLAYING }

internal data class SlotStatus(val phase: SlotPhase, val title: String, val detail: String, val progress: Float? = null)

/** Transfer acknowledgement and a fresh playback report are independent pieces of evidence. */
internal object MusicWorkflow {
    fun slot(transfer: TransferStatus, connected: Boolean, board: Message.State?, ageMs: Long,
             downloadedName: String?, operationBusy: Boolean = true): SlotStatus {
        if (transfer.phase == TransferPhase.FAILED)
            return SlotStatus(SlotPhase.FAILED, "下载未完成", transfer.message.ifBlank { "请重新连接后整首重传。" })
        if (transfer.phase == TransferPhase.SENDING) {
            if (!connected) return SlotStatus(SlotPhase.FAILED, "传输已中断", "设备接收结果未知，请连接后整首重传。")
            if (!operationBusy) return SlotStatus(SlotPhase.FAILED, "下载未确认", "操作已结束，但没有收到接收完成确认。请查看设备提示后整首重传。")
            val progress = transfer.total.takeIf { it > 0 }?.let { transfer.sent.coerceIn(0, it).toFloat() / it }
            val waiting = transfer.total > 0 && transfer.sent >= transfer.total
            return SlotStatus(SlotPhase.SENDING, if (waiting) "等待设备确认" else "正在下载到琴",
                "已发送 ${transfer.sent.coerceAtLeast(0)} / ${transfer.total.coerceAtLeast(0)} 个事件", progress)
        }
        if (!connected) return SlotStatus(SlotPhase.UNKNOWN, "琴上状态未确认", "连接后可下载或尝试播放琴上已有的曲目。")
        val fresh = board != null && ageMs in 0..2000
        if (fresh && board?.running == true) {
            return if (board.song == 8) SlotStatus(SlotPhase.PLAYING, "设备回报：下载曲播放中", "播放位置 tick ${board.tick}")
            else SlotStatus(SlotPhase.OTHER_PLAYING, "设备回报：内置曲播放中", "点击下方按钮可切换到下载曲。")
        }
        if (!fresh && board?.running == true && board.song == 8)
            return SlotStatus(SlotPhase.STALE, "播放状态待更新", "上次回报为下载曲播放中；当前状态尚未确认。")
        if (transfer.phase == TransferPhase.RECEIVED || downloadedName != null)
            return SlotStatus(SlotPhase.RECEIVED, "设备已确认接收", "点「播放琴上下载曲」开始播放，也可重新播放。")
        return SlotStatus(SlotPhase.UNKNOWN, "本次连接尚未下载", "手机无法读取琴上旧曲的名称；可以先下载一首曲谱。")
    }

    /** Uses the actual imported frames-per-tick value, including its leading rest. */
    fun durationMs(song: Song): Long = song.events.maxOfOrNull { it.start.toLong() + it.duration }
        ?.let { it * song.fpt * 1000 / 48000 } ?: 0

    fun durationLabel(ms: Long): String {
        val seconds = (ms.coerceAtLeast(0) + 999) / 1000
        return if (seconds < 60) "约 $seconds 秒" else "约 ${seconds / 60} 分 ${seconds % 60} 秒"
    }
}
