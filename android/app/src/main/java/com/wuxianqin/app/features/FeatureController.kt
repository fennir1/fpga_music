package com.wuxianqin.app.features

import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** All writes, including key releases and watchdog, use ONE bounded queue.
 * Create on successful connection; dispose before disconnect / Activity background.
 * Does not generate phone audio. UI velocity is fixed, not fake pressure sensing.
 */
class FeatureController(private val transport: FeatureTransport, private val scope: CoroutineScope) {
    data class State(val connected: Boolean = true, val mode: Int = 0,
        val busy: Boolean = false, val game: FeatureProtocol.Reply.Game? = null,
        val notice: String = "扩展模块待操作")
    private val mutable = MutableStateFlow(State())
    val state = mutable.asStateFlow()
    private data class Work(val line: String, val after: (() -> Unit)? = null, val epoch: Int = 0, val completed: CompletableDeferred<Unit>? = null)
    private var epoch = 0
    private val queue = Channel<Work>(64)
    private val held = mutableMapOf<Int, Int>() // slot -> pitch, accessed on UI thread
    private var polling = false
    private var disposed = false
    private val worker = scope.launch {
        for (work in queue) {
            if (disposed) break
            if(work.epoch!=epoch) { work.completed?.completeExceptionally(CancellationException("操作已取消")); continue }
            try {
                val raw = withTimeout(1000) { transport.exchange(work.line) }
                when (val result = FeatureProtocol.parse(raw)) {
                    FeatureProtocol.Reply.Ok -> {
                        check(!work.line.startsWith("XQ")) { "状态回复类型错误" }
                        if(work.epoch==epoch) work.after?.invoke()
                    }
                    is FeatureProtocol.Reply.Game -> {
                        check(work.line == FeatureProtocol.snapshot()) { "命令回复类型错误" }
                        mutable.update { it.copy(game=result) }
                        if (!result.running) polling=false
                    }
                    is FeatureProtocol.Reply.Error -> {
                        mutable.update { it.copy(busy=false, notice=if(result.code==1) "参数错误" else "模式冲突或游戏曲谱未就绪") }
                        polling=false
                    }
                    null -> error("扩展协议回复无效")
                }
                work.completed?.complete(Unit)
            } catch (e: CancellationException) {
                work.completed?.completeExceptionally(e)
                fail("会话已取消，已关闭连接清理远程按键")
                throw e
            } catch (e: Exception) { work.completed?.completeExceptionally(e); fail(e.message ?: "扩展通信失败") }
        }
    }
    private val ticker = scope.launch {
        while (isActive) {
            delay(250)
            if (!disposed && mutable.value.connected) {
                if (mutable.value.mode==1) submit(FeatureProtocol.heartbeat())
                if (polling) submit(FeatureProtocol.snapshot())
            }
        }
    }
    private fun submit(line: String, after: (() -> Unit)? = null) {
        if (disposed || !mutable.value.connected) return
        if (queue.trySend(Work(line,after,epoch)).isFailure) fail("操作过密，连接已关闭；请重连")
    }
    private fun fail(message: String) {
        disposed=true; polling=false; held.clear(); queue.close(); transport.close()
        mutable.update { it.copy(connected=false,busy=false,notice=message) }
    }
    fun changeMode(mode: Int) {
        if(mutable.value.busy || !mutable.value.connected) return
        mutable.update { it.copy(busy=true) }
        epoch++; held.clear(); polling=false
        submit(FeatureProtocol.panic()) {
            submit(FeatureProtocol.mode(mode)) {
                mutable.update { it.copy(mode=mode,busy=false,game=null,notice="模式已确认") }
            }
        }
    }
    fun startGame(song: Int, rhythm: Boolean) {
        if(mutable.value.busy || !mutable.value.connected) return
        epoch++; mutable.update { it.copy(busy=true) }; held.clear(); polling=false
        submit(FeatureProtocol.panic()) {
            mutable.update { it.copy(mode=0) }
            submit(FeatureProtocol.game(song,rhythm)) {
                polling=true
                mutable.update { it.copy(busy=false,notice="游戏已启动；以实体琴键作答") }
                submit(FeatureProtocol.snapshot())
            }
        }
    }
    fun stopGame() { polling=false; submit(FeatureProtocol.stopGame()) { submit(FeatureProtocol.snapshot()) } }
    fun press(slot: Int, pitch: Int, velocity: Int = 96) {
        if(!mutable.value.connected || mutable.value.mode!=1 || mutable.value.busy ||
            slot !in 0..7 || pitch !in 0..127 || velocity !in 1..127 || held.containsKey(slot)) return
        held[slot]=pitch; submit(FeatureProtocol.note(slot,pitch,velocity))
    }
    /** Allocate a handle per touch, independent of pitch and displayed octave. Never steal held notes. */
    fun pressFree(pitch: Int): Int? {
        if(!mutable.value.connected || mutable.value.mode!=1 || mutable.value.busy || pitch !in 0..127) return null
        val slot=(0..7).firstOrNull { it !in held } ?: return null
        press(slot,pitch) // First version keeps the established fixed velocity of 96.
        return slot.takeIf { held[it]==pitch }
    }
    fun release(slot: Int) {
        val pitch=held.remove(slot) ?: return
        submit(FeatureProtocol.note(slot,pitch,0))
    }
    /** Release every remote handle while staying in keyboard mode (XA would exit the mode). */
    fun releaseAllNotes() { held.keys.toList().forEach(::release) }
    fun drum(id: Int, velocity: Int = 96) {
        if(mutable.value.mode==2 && !mutable.value.busy) submit(FeatureProtocol.drum(id,velocity))
    }
    /** Call for onStop/background as well as navigation away. No background notes. */
    fun leavePerformance() {
        epoch++; held.clear();polling=false
        submit(FeatureProtocol.panic()) {
            mutable.update { it.copy(mode=0,busy=false,notice="已退出扩展演奏") }
        }
    }
    suspend fun leaveAndWait() {
        if(disposed) return
        epoch++;held.clear();polling=false
        mutable.update { it.copy(mode=0,busy=true) }
        val done=CompletableDeferred<Unit>()
        check(queue.trySend(Work(FeatureProtocol.panic(), epoch=epoch, completed=done)).isSuccess) { "演奏队列已满" }
        withTimeout(1500) { done.await() }
        mutable.update { it.copy(mode=0,busy=false,game=null) }
    }
    fun dispose() {
        // Socket close + board watchdog is the fallback if XA cannot be delivered.
        if(!disposed) fail("扩展连接已关闭")
        ticker.cancel();worker.cancel()
    }
}

