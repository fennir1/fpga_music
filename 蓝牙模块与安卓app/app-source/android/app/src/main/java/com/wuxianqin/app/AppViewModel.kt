package com.wuxianqin.app

import com.wuxianqin.app.features.FeatureController
import com.wuxianqin.app.features.FeatureTransport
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
/** GET,id 的结果：value 是有效设定值，src 0=实体 1=手机 2=系统。 */
data class DeviceParam(val value: Int, val src: Int)
enum class Link { DISCONNECTED, CONNECTING, CHECKING, READY }
enum class TransferPhase { IDLE, SENDING, RECEIVED, FAILED }
/** 曲谱/录音传琴的四个阶段。RECEIVED 只代表设备确认收完，不代表已经在发声。 */
data class TransferStatus(
    val phase: TransferPhase = TransferPhase.IDLE,
    val sent: Int = 0,
    val total: Int = 0,
    val songName: String = "",
    val message: String = ""
)
data class AppState(
    val features: FeatureController? = null,
    val transfer: TransferStatus = TransferStatus(),
    val scenes: List<SavedScene> = emptyList(),
    val sceneStatus: String = "",
    val sceneApplying: Boolean = false,
    val diagnosis: ConnectionDiagnosis = ConnectionDiagnosis(),
    val diagnosticDemo: Boolean = false,
    val diagnosticVersion: String? = null,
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
    val deviceParams: Map<Int, DeviceParam> = emptyMap(),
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
    val takes: List<SavedTake> = emptyList(),
    val selectedTake: String? = null,
    val draft: Song = MusicLibrary.songs[0],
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
    private var featureController: FeatureController? = null
    private var extensionsAvailable=false
    private var connecting: Job? = null
    private var generation = 0
    private val repeat = RepeatPlayback()
    private var repeatPending = false
    private var recorder: NoteRecorder? = null
    private var lastNoteAt = 0L
    private val preferences = application.getSharedPreferences("takes", 0)
    private var archiveHealthy=true
    private var scenesHealthy=true
    private var paramPolling=false
    private var paramReadbackSupported=true
    private var paramTimeouts=0
    private var pollIndex=0
    private var pollJob: Job?=null
    private fun loadScenes() {
        runCatching {
            val saved=preferences.getString("scenes",null)
            mutable.update { it.copy(scenes=if(saved==null) emptyList() else SceneArchive.decode(saved)) }
        }.onFailure { scenesHealthy=false;notice("场景库读取失败，原数据已保留：${it.message}") }
    }
    fun saveScene(scene: SavedScene) {
        runCatching {
            check(scenesHealthy) { "场景库异常，暂不覆盖原数据" }
            scene.validate()
            val scenes=state.value.scenes.filterNot { it.id==scene.id }+scene.copy(name=scene.name.trim())
            val text=SceneArchive.encode(scenes)
            check(preferences.edit().putString("scenes",text).commit()) { "保存失败，请检查手机存储" }
            mutable.update { it.copy(scenes=scenes) }
            notice("场景已保存到手机")
        }.onFailure { notice(it.message ?: "场景保存失败") }
    }
    fun deleteScene(id: String) {
        runCatching {
            check(scenesHealthy) { "场景库异常，暂不覆盖原数据" }
            val scenes=state.value.scenes.filterNot { it.id==id }
            check(preferences.edit().putString("scenes",SceneArchive.encode(scenes)).commit()) { "删除失败" }
            mutable.update { it.copy(scenes=scenes) }
            notice("场景已删除")
        }.onFailure { notice(it.message ?: "删除失败") }
    }
    fun applyScene(scene: SavedScene) {
        runCatching { scene.validate() }.onFailure { notice(it.message ?: "场景无效");return }
        if(state.value.recording) { notice("请先停止录音");return }
        if(scene.timbre==7 && !state.value.guitarReady) { notice("请先确认本次固件已接通吉他发声通路");return }
        operation { protocol ->
            stopRepeat()
            mutable.update { it.copy(sceneApplying=true,sceneStatus="准备应用 ${scene.name}",keys=null) }
            try {
                applySceneSteps(scene, { command ->
                    val reply=protocol.execute(command)
                    if(command.args.size==1 && command.name!="KEY") mutable.update {
                        it.copy(confirmed=it.confirmed+(command.name to command.args[0]))
                    }
                    reply
                }) { done,total,label -> mutable.update {
                    it.copy(sceneStatus="${scene.name}：已确认 $done/$total · $label")
                } }
                mutable.update { it.copy(sceneApplying=false,sceneStatus="${scene.name} 已应用，12 键回读一致；LED 指引与测试模式已关闭") }
                notice("场景应用完成")
            } catch(e: Exception) {
                mutable.update { it.copy(sceneApplying=false,sceneStatus=e.message ?: "场景应用中断",keys=null) }
                throw e
            }
        }
    }
    private fun log(line: String) {
        val stamp=java.time.LocalDateTime.now().format(java.time.format.DateTimeFormatter.ofPattern("HH:mm:ss.SSS"))
        mutable.update { it.copy(logs=(it.logs+"$stamp $line").takeLast(500)) }
    }
    fun clearLogs() { mutable.update { it.copy(logs=emptyList()) };notice("通信记录已清空") }
    fun diagnosticReport(): String = state.value.let {
        DiagnosticReport.render(java.time.ZonedDateTime.now().toString(),it.diagnosticDemo,it.diagnosis,it.diagnosticVersion,it.logs)
    }
    private suspend fun handshake(protocol: ProtocolSession) {
        mutable.update { it.copy(diagnosis=it.diagnosis.copy(ping=CheckResult.RUNNING,detail="等待 FPGA 回复 PONG")) }
        protocol.execute(Command.of("PING"))
        mutable.update { it.copy(diagnosis=it.diagnosis.copy(ping=CheckResult.PASSED,version=CheckResult.RUNNING,detail="已收到 PONG，正在读取固件版本")) }
        protocol.execute(Command.of("VER"))
        extensionsAvailable = state.value.version?.startsWith("M1") == true
        if(extensionsAvailable) attachFeatures(protocol)
        mutable.update { it.copy(diagnosis=it.diagnosis.copy(version=CheckResult.PASSED,
            detail=if(it.demo) "模拟握手通过；真实接线、固件和发声仍待验证" else "协议握手通过；声音、灯光等功能仍需逐项验证")) }
    }
    private fun persistTakes(takes:List<SavedTake>, selected:String?) {
        check(archiveHealthy) { "录音库无法读取，请先保留原数据" }
        preferences.edit().putString("archive",TakeArchive.encode(takes)).putString("selected",selected).apply()
        mutable.update { it.copy(takes=takes,selectedTake=selected) }
    }
    private fun loadTake() {
        runCatching {
            val archive=preferences.getString("archive",null)
            val takes=if(archive!=null) TakeArchive.decode(archive) else {
                val json=org.json.JSONArray(preferences.getString("notes","[]"))
                val notes=(0 until json.length()).map { i -> val a=json.getJSONArray(i); RecordedNote(a.getInt(0),a.getInt(1),a.getLong(2),a.getLong(3)) }
                if(notes.isEmpty()) emptyList() else listOf(SavedTake(java.util.UUID.randomUUID().toString(),"旧版录音",
                    preferences.getString("label","") ?: "",System.currentTimeMillis(),notes))
            }
            val selected=preferences.getString("selected",null)?.let { id->takes.find { it.id==id } } ?: takes.firstOrNull()
            persistTakes(takes,selected?.id)
            selected?.let { take -> mutable.update { it.copy(recorded=take.notes,recordCount=take.notes.size,recordLabel=take.label) } }
        }.onFailure { archiveHealthy=false;notice("录音库读取失败，原数据已保留：${it.message}") }
        runCatching {
            val text=preferences.getString("draft",null) ?: return@runCatching
            val draft=SongTextCodec.parse(text,preferences.getString("draftName","我的曲谱") ?: "我的曲谱")
            mutable.update { it.copy(draft=draft) }
        }.onFailure { notice("草稿读取失败，原文件未改动：${it.message}") }
    }
    fun setDraft(song:Song) {
        runCatching {
            song.validate();require(song.name.trim().length in 1..60) { "曲谱名称需为 1–60 个字符" }
            val valid=song.copy(name=song.name.trim())
            preferences.edit().putString("draft",valid.text()).putString("draftName",valid.name).apply()
            mutable.update { it.copy(draft=valid) }
            notice("曲谱草稿已保存到手机")
        }.onFailure { notice(it.message ?: "草稿无效") }
    }
    fun importSong(text:String) {
        runCatching { SongTextCodec.parse(text) }.onSuccess(::setDraft).onFailure { notice("导入失败：${it.message}") }
    }
    fun selectTake(id:String) {
        if(state.value.recording) { notice("请先停止录音");return }
        val take=state.value.takes.find { it.id==id } ?: return
        persistTakes(state.value.takes,id)
        mutable.update { it.copy(recorded=take.notes,recordCount=take.notes.size,recordLabel=take.label) }
        notice("已选择：${take.name}")
    }
    fun renameTake(id:String,name:String) {
        runCatching { persistTakes(TakeArchive.rename(state.value.takes,id,name),state.value.selectedTake) }
            .onSuccess { notice("录音已重命名") }.onFailure { notice(it.message ?: "重命名失败") }
    }
    fun deleteTake(id:String) {
        if(state.value.recording) { notice("请先停止录音");return }
        val takes=state.value.takes.filterNot { it.id==id }
        val selected=if(state.value.selectedTake==id) takes.firstOrNull()?.id else state.value.selectedTake
        persistTakes(takes,selected)
        val take=takes.find { it.id==selected }
        mutable.update { it.copy(recorded=take?.notes ?: emptyList(),recordCount=take?.notes?.size ?: 0,recordLabel=take?.label ?: "") }
        notice("录音已删除")
    }

    init {
        loadTake()
        loadScenes()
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
        mutable.update { it.copy(diagnosis=ConnectionDiagnosis(bluetooth=CheckResult.RUNNING),diagnosticDemo=false,diagnosticVersion=null) }
        log("连接开始（真实设备）")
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
                mutable.update { it.copy(diagnosis=it.diagnosis.copy(bluetooth=CheckResult.PASSED)) }
                log("蓝牙连接已建立")
                val protocol = attach(wire, token)
                handshake(protocol)
                if (token == generation) mutable.update { it.copy(link = Link.READY, notice = "连接成功，可以开始控制") }
                if (token == generation) {
                    paramReadbackSupported = true
                    paramPolling = true
                    startParamPolling()
                    refreshParams()
                }
            } catch (e: Exception) {
                if (token == generation) disconnect("连接失败：${e.message ?: "请检查权限和设备"}")
            } finally { deadline?.cancel() }
        }
    }

    private fun attachFeatures(protocol: ProtocolSession) {
        val controller=FeatureController(object: FeatureTransport {
            override suspend fun exchange(asciiLine: String): String {
                val parts=asciiLine.trim().split(',')
                if(parts[0]=="XM" || parts[0]=="XG") {
                    stopRepeat()
                    protocol.execute(Command.of("X"))
                    protocol.execute(Command.of("M",0))
                    mutable.update { it.copy(confirmed=it.confirmed+("M" to 0)) }
                }
                val reply=protocol.execute(Command.of(parts[0], *parts.drop(1).map(String::toInt).toIntArray()))
                return (reply as Message.Extension).raw
            }
            override fun close() { protocol.close("演奏会话已关闭，请重新连接") }
        },viewModelScope)
        featureController=controller
        mutable.update { it.copy(features=controller) }
    }
    fun leavePerformance() { featureController?.leavePerformance() }
    private fun detachFeatures() {
        val old=featureController;featureController=null
        mutable.update { it.copy(features=null) }
        old?.dispose()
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
                        is Message.Version -> mutable.update { it.copy(version=message.value,diagnosticVersion=message.value) }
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
                detachFeatures()
                log("连接关闭：$reason")
                mutable.update { it.copy(diagnosis=it.diagnosis.failed(reason)) }
                if (state.value.recording) stopRecording()
                stopRepeat()
                pollJob?.cancel(); pollJob=null; paramPolling=false; paramReadbackSupported=true
                generation++
                mutable.update { it.copy(link=Link.DISCONNECTED,busy=false,board=null,keys=null,
                    confirmed=emptyMap(),deviceParams=emptyMap(),version=null,guitarReady=false,downloadedSong=null,
                    transfer=TransferStatus(),notice=reason) }
            } },
            onLog = { line -> if(token==generation) log(line) }
        )
        session=protocol; protocol.start(); return protocol
    }

    fun connectDemo() {
        disconnect()
        val token=generation
        val wire=SimulatedTransport(viewModelScope)
        transport=wire
        mutable.update { it.copy(demo=true,device=null,link=Link.CHECKING,notice="模拟模式：不连接真实设备、不发声") }
        mutable.update { it.copy(diagnosis=ConnectionDiagnosis(bluetooth=CheckResult.PASSED),diagnosticDemo=true,diagnosticVersion=null) }
        log("连接开始（模拟设备，不验证真实蓝牙）")
        val protocol=attach(wire,token)
        viewModelScope.launch {
            runCatching { handshake(protocol); protocol.execute(Command.of("KEY?")) }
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
            try { featureController?.leaveAndWait(); action(protocol) }
            catch(e:Exception) { if(token==generation) notice(e.message ?: "操作失败") }
            finally { if(token==generation) mutable.update { it.copy(busy=false) } }
        }
    }

    fun download(song: Song) {
        if(state.value.recording) { notice("请先停止录音"); return }
        runCatching { song.validate() }.onFailure {
            mutable.update { s -> s.copy(transfer=TransferStatus(
                TransferPhase.FAILED,0,song.events.size,song.name,it.message ?: "曲谱无效")) }
            notice(it.message ?: "曲谱无效")
            return
        }
        operation { protocol ->
            stopRepeat()
            mutable.update { it.copy(downloadedSong=null,
                transfer=TransferStatus(TransferPhase.SENDING,0,song.events.size,song.name,"正在发送")) }
            // Stop playback before replacing the single download buffer.
            protocol.execute(Command.of("X"))
            mutable.update { it.copy(progress=0,total=song.events.size,notice="正在发送 ${song.name}…") }
            try {
                val count=protocol.download(song) { n ->
                    mutable.update { it.copy(progress=n, transfer=it.transfer.copy(sent=n)) }
                }
                mutable.update { it.copy(downloadedSong=song,
                    transfer=TransferStatus(TransferPhase.RECEIVED,count,count,song.name,"设备接收完成")) }
                notice("设备接收完成：$count 个事件。点「播放下载槽」才会在琴上发声")
            } catch(e: Exception) {
                mutable.update { it.copy(downloadedSong=null,
                    transfer=TransferStatus(TransferPhase.FAILED,it.transfer.sent,it.transfer.total,
                        song.name,e.message ?: "发送失败")) }
                throw e
            }
        }
    }

    fun readKeys() = operation { it.execute(Command.of("KEY?")); notice("键位表已读取") }

    /** 遥控页可见时打开；下载、录音、远程弹奏期间轮询会自动跳过。 */
    fun setParamPolling(enabled: Boolean) {
        paramPolling = enabled
        if (!enabled) { pollJob?.cancel(); pollJob = null } else startParamPolling()
    }
    private fun startParamPolling() {
        if (pollJob?.isActive == true) return
        pollJob = viewModelScope.launch {
            while (isActive) {
                delay(1500)
                val s = state.value
                if (!paramPolling || s.link != Link.READY || s.busy || s.recording) continue
                val fc = s.features
                if (fc != null && fc.state.value.mode != 0) continue
                if (!paramReadbackSupported) continue
                val id = pollIndex % 11
                pollIndex++
                queryParam(id)
            }
        }
    }
    private suspend fun queryParam(id: Int) {
        val protocol = session ?: return
        if (!paramReadbackSupported) return
        when (val reply = runCatching { protocol.query(Command.of("GET", id)) }.getOrNull()) {
            is Message.Value -> {
                paramTimeouts = 0
                mutable.update { it.copy(
                    deviceParams = it.deviceParams + (id to DeviceParam(reply.value, reply.src))) }
            }
            is Message.Error -> if (reply.code == 2) {
                paramReadbackSupported = false
                notice("当前固件不支持参数回读，已停用自动刷新")
            }
            null -> {
                paramTimeouts++
                if (paramTimeouts >= 3) {
                    paramReadbackSupported = false
                    notice("参数回读无响应，已停用自动刷新；原有控制仍可用")
                }
            }
            else -> Unit
        }
    }
    fun refreshParams() {
        if (!paramReadbackSupported) return
        viewModelScope.launch {
            for (id in 0..10) {
                if (state.value.link != Link.READY) break
                queryParam(id)
            }
        }
    }
    private fun paramIdFor(name: String): Int? = when (name) {
        "T" -> 0; "V" -> 1; "O" -> 2; "F" -> 3; "B" -> 4; "L" -> 5; "M" -> 6
        "BR" -> 7; "WD" -> 8; "PB" -> 9; "FXB" -> 10
        else -> null
    }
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
        if(!archiveHealthy) { notice("录音库异常，暂不覆盖原数据");return }
        if(state.value.takes.size>=TakeArchive.MAX_TAKES) { notice("录音库已满 50 份，请先导出或删除旧录音");return }
        stopRepeat()
        recorder=NoteRecorder(); lastNoteAt=SystemClock.elapsedRealtime()
        mutable.update { it.copy(recording=true,recordCount=0,recorded=emptyList(),selectedTake=null,recordLabel=
            if(it.demo) "模拟录音" else if(it.board?.running==true) "包含自动播放或混合演奏" else "演奏记录（来源无法严格区分）",notice="录制中…") }
    }
    fun stopRecording() {
        val current=recorder ?: return
        current.stop(SystemClock.elapsedRealtime()-lastNoteAt)
        mutable.update { it.copy(recording=false,recorded=current.notes.sortedBy { n->n.startMs },recordCount=current.notes.size,
            notice="已保存 ${current.notes.size} 个音符" + if(current.repairs>0) "；${current.repairs} 处缺失释音已估算补齐" else "") }
        recorder=null
        if(current.notes.isNotEmpty()) {
            val take=SavedTake(java.util.UUID.randomUUID().toString(),"录音 ${state.value.takes.size+1}",state.value.recordLabel,
                System.currentTimeMillis(),state.value.recorded)
            persistTakes(listOf(take)+state.value.takes,take.id)
        }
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
                featureController?.leaveAndWait()
                val result = current.execute(command)
                if (token == generation) mutable.update {
                    it.copy(confirmed = if (value != null && name !in setOf("S")) it.confirmed + (name to value) else it.confirmed,
                        notice = when (result) {
                            Message.Pong -> "琴已响应 PING"
                            is Message.Version -> "固件版本：${result.value}"
                            else -> if (command.name=="S")
                                "播放指令已发送；以琴上实际发声和 STATE 回报为准"
                            else "设备已接受 ${command.encode().trim()}"
                        })
                }
                if (token == generation) paramIdFor(command.name)?.let { queryParam(it) }
            } catch (e: Exception) {
                if (token == generation && state.value.link == Link.READY) notice(e.message ?: "发送失败")
            } finally {
                if (token == generation) mutable.update { it.copy(busy = false) }
            }
        }
    }

    fun disconnect(reason: String = "已断开；设备当前播放不会自动停止") {
        if(state.value.link!=Link.DISCONNECTED) {
            log(reason)
            mutable.update { it.copy(diagnosis=it.diagnosis.failed(reason)) }
        }
        if(state.value.recording) stopRecording()
        stopRepeat()
        pollJob?.cancel(); pollJob=null; paramPolling=false; paramReadbackSupported=true
        generation++ // Fence callbacks and in-flight commands from the previous connection.
        detachFeatures()
        session?.close()
        session = null
        runCatching { transport?.close() }
        transport = null
        connecting?.cancel()
        connecting = null
        mutable.update { it.copy(link = Link.DISCONNECTED, busy = false, version = null, demo=false, keys=null, guitarReady=false, downloadedSong=null,
            board = null, stateAt = 0, confirmed = emptyMap(), deviceParams = emptyMap(), transfer = TransferStatus(), notice = reason) }
    }

    override fun onCleared() {
        disconnect()
        super.onCleared()
    }
}

