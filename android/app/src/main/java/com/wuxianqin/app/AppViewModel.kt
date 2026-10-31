package com.wuxianqin.app

import android.annotation.SuppressLint
import android.app.Application
import android.bluetooth.BluetoothManager
import android.os.SystemClock
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

data class PairedDevice(val name: String, val address: String)
enum class Link { DISCONNECTED, CONNECTING, CHECKING, READY }
data class AppState(
    val link: Link = Link.DISCONNECTED,
    val devices: List<PairedDevice> = emptyList(),
    val device: PairedDevice? = null,
    val notice: String = "请先在系统蓝牙设置中配对 HC-05",
    val version: String? = null,
    val board: Message.State? = null,
    val stateAt: Long = 0,
    val clock: Long = 0,
    val busy: Boolean = false,
    val confirmed: Map<String, Int> = emptyMap(),
    val demo: Boolean = false,
    val guitarReady: Boolean = false,
    val downloadedSong: Song? = null,
    val repeating: Boolean = false,
    val keys: List<Int>? = null,
    val progress: Int = 0,
    val total: Int = 0,
    val recording: Boolean = false,
    val recordCount: Int = 0,
    val recorded: List<RecordedNote> = emptyList(),
    val recordLabel: String = "",
    val logs: List<String> = emptyList()
)

@SuppressLint("MissingPermission")
class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val mutable = MutableStateFlow(AppState())
    val state = mutable.asStateFlow()
    private val adapter get() = getApplication<Application>().getSystemService(BluetoothManager::class.java)?.adapter
    private var transport: LineTransport? = null
    private var session: ProtocolSession? = null
    private var connecting: Job? = null
    private var generation = 0
    private val repeat = RepeatPlayback()
    private var repeatPending = false
    private var recorder: NoteRecorder? = null
    private var lastNoteAt = 0L
    private val preferences = application.getSharedPreferences("takes", 0)
    private fun saveTake() {
        val json = org.json.JSONArray()
        state.value.recorded.forEach { json.put(org.json.JSONArray(listOf(it.pitch,it.velocity,it.startMs,it.durationMs))) }
        preferences.edit().putString("notes",json.toString()).putString("label",state.value.recordLabel).apply()
    }
    private fun loadTake() {
        runCatching {
            val json = org.json.JSONArray(preferences.getString("notes","[]"))
            val notes = (0 until json.length()).map { i -> val a=json.getJSONArray(i); RecordedNote(a.getInt(0),a.getInt(1),a.getLong(2),a.getLong(3)) }
            mutable.update { it.copy(recorded=notes,recordCount=notes.size,recordLabel=preferences.getString("label","") ?: "") }
        }
    }

    init {
        loadTake()
        viewModelScope.launch {
            while (isActive) {
                delay(250)
                mutable.update { it.copy(clock=SystemClock.elapsedRealtime()) }
                if(state.value.repeating && state.value.stateAt>0 && state.value.clock-state.value.stateAt>2000) {
                    stopRepeat(); notice("播放状态超过 2 秒未更新，已取消重复播放")
                }
                restartIfNeeded()
            }
        }
    }

    fun notice(message: String) { mutable.update { it.copy(notice = message) } }
    fun refreshDevices() {
        try {
            val bt = adapter
            when {
                bt == null -> notice("此设备不支持蓝牙")
                !bt.isEnabled -> {
                    mutable.update { it.copy(devices = emptyList()) }
                    notice("蓝牙尚未开启，请到系统设置开启")
                }
                else -> {
                    val devices = bt.bondedDevices.map { PairedDevice(it.name ?: "未命名设备", it.address) }
                        .sortedWith(compareBy({ !it.name.contains("HC-05", ignoreCase = true) }, { it.name }))
                    mutable.update { it.copy(devices = devices) }
                    if (devices.isEmpty()) notice("没有已配对设备，请先到系统设置配对 HC-05")
                }
            }
        } catch (_: SecurityException) {
            mutable.update { it.copy(devices = emptyList()) }
            disconnect("需要附近设备权限，请授权后刷新")
        }
    }

    fun connect(device: PairedDevice) {
        disconnect()
        val token = generation
        mutable.update { it.copy(link = Link.CONNECTING, device = device, notice = "正在连接 ${device.name}…") }
        connecting = viewModelScope.launch {
            var deadline: Job? = null
            try {
                val bt = adapter ?: error("此设备不支持蓝牙")
                check(bt.isEnabled) { "请先开启系统蓝牙" }
                val wire = BluetoothTransport(bt.getRemoteDevice(device.address))
                transport = wire
                deadline = viewModelScope.launch {
                    delay(15000)
                    if (token == generation) disconnect("连接超时，请检查设备后重试")
                }
                wire.connect()
                deadline.cancel()
                if (token != generation) { wire.close(); return@launch }
                mutable.update { it.copy(link = Link.CHECKING, notice = "蓝牙已连接，正在确认琴的响应…") }
                val protocol = attach(wire, token)
                protocol.execute(Command.of("PING"))
                protocol.execute(Command.of("VER"))
                if (token == generation) mutable.update { it.copy(link = Link.READY, notice = "连接成功，可以开始控制") }
            } catch (e: Exception) {
                if (token == generation) disconnect("连接失败：${e.message ?: "请检查权限和设备"}")
            } finally { deadline?.cancel() }
        }
    }

    private fun attach(wire: LineTransport, token: Int): ProtocolSession {
        val protocol = ProtocolSession(wire, viewModelScope,
            onMessage = { message ->
                if (token == generation) {
                    when (message) {
                        is Message.State -> {
                            mutable.update { it.copy(board=message,stateAt=SystemClock.elapsedRealtime()) }
                            if (repeat.observe(message)) repeatPending=true
                            if (state.value.repeating && !repeat.enabled) {
                                mutable.update { it.copy(repeating=false) }
                                notice("检测到停止或换曲，重复播放已取消")
                            }
                            restartIfNeeded()
                            if (state.value.recording && message.running) mutable.update { it.copy(recordLabel=(if(it.demo) "模拟录音 · " else "")+"包含自动播放或混合演奏") }
                        }
                        is Message.Version -> mutable.update { it.copy(version=message.value) }
                        is Message.Keys -> mutable.update { it.copy(keys=message.pitches) }
                        is Message.NoteOn, is Message.NoteOff -> if (state.value.recording) {
                            runCatching { recorder?.accept(message) }.onFailure { stopRecording(); notice(it.message ?: "录音时间异常") }
                            lastNoteAt=SystemClock.elapsedRealtime()
                            mutable.update { it.copy(recordCount=recorder?.count ?: it.recordCount) }
                            if ((recorder?.count ?: 0) >= 255) { stopRecording(); notice("已达到录制上限；导出前仍需检查事件数") }
                        }
                        else -> Unit
                    }
                }
            },
            onClosed = { reason -> if(token==generation) {
                if (state.value.recording) stopRecording()
                stopRepeat()
                generation++
                mutable.update { it.copy(link=Link.DISCONNECTED,busy=false,board=null,keys=null,
                    confirmed=emptyMap(),version=null,guitarReady=false,downloadedSong=null,notice=reason) }
            } },
            onLog = { line -> if(token==generation) mutable.update { it.copy(logs=(it.logs+line).takeLast(80)) } }
        )
        session=protocol; protocol.start(); return protocol
    }

    fun connectDemo() {
        disconnect()
        val token=generation
        val wire=SimulatedTransport(viewModelScope)
        transport=wire
        mutable.update { it.copy(demo=true,device=null,link=Link.CHECKING,notice="模拟模式：不连接真实设备、不发声") }
        val protocol=attach(wire,token)
        viewModelScope.launch {
            runCatching { protocol.execute(Command.of("PING")); protocol.execute(Command.of("VER")); protocol.execute(Command.of("KEY?")) }
                .onSuccess { if(token==generation) mutable.update { it.copy(link=Link.READY,notice="模拟设备已就绪；结果不代表实机验收") } }
                .onFailure { if(token==generation) disconnect("模拟设备错误：${it.message}") }
        }
    }

    fun setGuitarReady(value: Boolean) {
        mutable.update { it.copy(guitarReady=value) }
    }
    fun stopRepeat() {
        repeat.disable(); repeatPending=false
        mutable.update { it.copy(repeating=false) }
    }
    fun startRepeat() {
        val song=state.value.downloadedSong
        if(song==null) { notice("请先在本次连接中下载一首曲谱"); return }
        if(state.value.recording) { notice("请先停止录音；此功能不支持叠录"); return }
        operation { protocol ->
            stopRepeat()
            protocol.execute(Command.of("X"))
            repeat.enable(song)
            mutable.update { it.copy(repeating=true) }
            try { protocol.execute(Command.of("S",8)); repeat.restarted(); notice("重复播放已启动；手机需保持前台，曲间会有间隔") }
            catch(e:Exception) { stopRepeat(); throw e }
        }
    }
    private fun restartIfNeeded() {
        if(!repeatPending || !repeat.enabled || state.value.busy || state.value.link!=Link.READY) return
        repeatPending=false
        operation { protocol ->
            try { protocol.execute(Command.of("S",8)); repeat.restarted() }
            catch(e:Exception) { stopRepeat(); throw e }
        }
    }

    fun demoTap(pitch: Int) { (transport as? SimulatedTransport)?.tap(pitch) }

    private fun operation(action: suspend (ProtocolSession) -> Unit) {
        if(state.value.link!=Link.READY || state.value.busy) return
        val protocol=session ?: return
        val token=generation
        mutable.update { it.copy(busy=true) }
        viewModelScope.launch {
            try { action(protocol) }
            catch(e:Exception) { if(token==generation) notice(e.message ?: "操作失败") }
            finally { if(token==generation) mutable.update { it.copy(busy=false) } }
        }
    }

    fun download(song: Song) {
        if(state.value.recording) { notice("请先停止录音"); return }
        runCatching { song.validate() }.onFailure { notice(it.message ?: "曲谱无效"); return }
        operation { protocol ->
            stopRepeat()
            mutable.update { it.copy(downloadedSong=null) }
            // Stop playback before replacing the single download buffer.
            protocol.execute(Command.of("X"))
            mutable.update { it.copy(progress=0,total=song.events.size,notice="正在下载 ${song.name}…") }
            val count=protocol.download(song) { n -> mutable.update { it.copy(progress=n) } }
            mutable.update { it.copy(downloadedSong=song) }
            notice("下载完成：$count 个事件。点击播放下载槽试听")
        }
    }

    fun readKeys() = operation { it.execute(Command.of("KEY?")); notice("键位表已读取") }
    fun applyKeys(values: List<Int>) {
        if(values.size!=12 || values.any { it !in 0..127 }) { notice("12 个键的音高都应在 0–127"); return }
        operation { protocol ->
            // Custom key mapping and LED guide disagree in current RTL. Explicitly disable guide first.
            protocol.execute(Command.of("L",0))
            mutable.update { it.copy(confirmed=it.confirmed+("L" to 0)) }
            try {
                values.forEachIndexed { i,p -> protocol.execute(Command.of("KEY",i,p)) }
                protocol.execute(Command.of("KEY?"))
                check(state.value.keys==values) { "键位回读与设置不一致" }
                notice("12 键已设置并回读；LED 指引已关闭")
            } catch(e:Exception) {
                mutable.update { it.copy(keys=null) }
                throw IllegalStateException("键位可能部分生效，请重新读取或整组重试：${e.message}",e)
            }
        }
    }

    fun scene(volume: Int, effect: Int) = operation { protocol ->
        listOf(Command.of("T",0),Command.of("V",volume),Command.of("F",effect)).forEach { command ->
            protocol.execute(command)
            mutable.update { it.copy(confirmed=it.confirmed+(command.name to command.args[0])) }
        }
        notice("音色 1 场景已应用（不改键位）")
    }

    fun startRecording() {
        if(state.value.link!=Link.READY || state.value.busy) { notice("请先连接设备或模拟设备"); return }
        stopRepeat()
        recorder=NoteRecorder(); lastNoteAt=SystemClock.elapsedRealtime()
        mutable.update { it.copy(recording=true,recordCount=0,recorded=emptyList(),recordLabel=
            if(it.demo) "模拟录音" else if(it.board?.running==true) "包含自动播放或混合演奏" else "演奏记录（来源无法严格区分）",notice="录制中…") }
        saveTake()
    }
    fun stopRecording() {
        val current=recorder ?: return
        current.stop(SystemClock.elapsedRealtime()-lastNoteAt)
        mutable.update { it.copy(recording=false,recorded=current.notes.sortedBy { n->n.startMs },recordCount=current.notes.size,
            notice="已保存 ${current.notes.size} 个音符" + if(current.repairs>0) "；${current.repairs} 处缺失释音已估算补齐" else "") }
        recorder=null; saveTake()
    }
    fun recordedSong(bpm: Int): Song = NoteRecorder.toSong(state.value.recorded,bpm)

    fun send(name: String, value: Int? = null) {
        if (state.value.link != Link.READY || state.value.busy) return
        val command = try { if (value == null) Command.of(name) else Command.of(name, value) }
        catch (e: IllegalArgumentException) { notice(e.message ?: "参数错误"); return }
        if(name=="T" && value==7 && !state.value.guitarReady) { notice("请先确认固件已接通吉他音色"); return }
        if(name=="X" || name=="S") stopRepeat()
        val current = session ?: return
        val token = generation
        mutable.update { it.copy(busy = true, notice = "正在发送…") }
        viewModelScope.launch {
            try {
                val result = current.execute(command)
                if (token == generation) mutable.update {
                    it.copy(confirmed = if (value != null && name !in setOf("S")) it.confirmed + (name to value) else it.confirmed,
                        notice = when (result) {
                            Message.Pong -> "琴已响应 PING"
                            is Message.Version -> "固件版本：${result.value}"
                            else -> "设备已接受 ${command.encode().trim()}"
                        })
                }
            } catch (e: Exception) {
                if (token == generation && state.value.link == Link.READY) notice(e.message ?: "发送失败")
            } finally {
                if (token == generation) mutable.update { it.copy(busy = false) }
            }
        }
    }

    fun disconnect(reason: String = "已断开；设备当前播放不会自动停止") {
        if(state.value.recording) stopRecording()
        stopRepeat()
        generation++ // Fence callbacks and in-flight commands from the previous connection.
        session?.close()
        session = null
        runCatching { transport?.close() }
        transport = null
        connecting?.cancel()
        connecting = null
        mutable.update { it.copy(link = Link.DISCONNECTED, busy = false, version = null, demo=false, keys=null, guitarReady=false, downloadedSong=null,
            board = null, stateAt = 0, confirmed = emptyMap(), notice = reason) }
    }

    override fun onCleared() {
        disconnect()
        super.onCleared()
    }
}
