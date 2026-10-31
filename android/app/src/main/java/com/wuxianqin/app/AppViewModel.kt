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
    val logs: List<String> = emptyList()
)

@SuppressLint("MissingPermission")
class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val mutable = MutableStateFlow(AppState())
    val state = mutable.asStateFlow()
    private val adapter get() = getApplication<Application>().getSystemService(BluetoothManager::class.java)?.adapter
    private var transport: BluetoothTransport? = null
    private var session: ProtocolSession? = null
    private var connecting: Job? = null
    private var generation = 0

    init {
        viewModelScope.launch {
            while (isActive) { delay(1000); mutable.update { it.copy(clock = SystemClock.elapsedRealtime()) } }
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
                val protocol = ProtocolSession(wire, viewModelScope,
                    onMessage = { message ->
                        if (token == generation) when (message) {
                            is Message.State -> mutable.update {
                                it.copy(board = message, stateAt = SystemClock.elapsedRealtime())
                            }
                            is Message.Version -> mutable.update { it.copy(version = message.value) }
                            else -> Unit
                        }
                    },
                    onClosed = { reason ->
                        if (token == generation) {
                            // A reply may complete just before EOF. Fence its late continuation too.
                            generation++
                            mutable.update { it.copy(link = Link.DISCONNECTED, busy = false,
                                board = null, confirmed = emptyMap(), version = null, notice = reason) }
                        }
                    },
                    onLog = { line -> if (token == generation) mutable.update { it.copy(logs = (it.logs + line).takeLast(80)) } }
                )
                session = protocol
                protocol.start()
                protocol.execute(Command.of("PING"))
                protocol.execute(Command.of("VER"))
                if (token == generation) mutable.update { it.copy(link = Link.READY, notice = "连接成功，可以开始控制") }
            } catch (e: Exception) {
                if (token == generation) disconnect("连接失败：${e.message ?: "请检查权限和设备"}")
            } finally { deadline?.cancel() }
        }
    }

    fun send(name: String, value: Int? = null) {
        if (state.value.link != Link.READY || state.value.busy) return
        val command = try { if (value == null) Command.of(name) else Command.of(name, value) }
        catch (e: IllegalArgumentException) { notice(e.message ?: "参数错误"); return }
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
        generation++ // Fence callbacks and in-flight commands from the previous connection.
        session?.close()
        session = null
        runCatching { transport?.close() }
        transport = null
        connecting?.cancel()
        connecting = null
        mutable.update { it.copy(link = Link.DISCONNECTED, busy = false, version = null,
            board = null, stateAt = 0, confirmed = emptyMap(), notice = reason) }
    }

    override fun onCleared() {
        disconnect()
        super.onCleared()
    }
}
