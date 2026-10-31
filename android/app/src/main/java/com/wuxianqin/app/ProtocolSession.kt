package com.wuxianqin.app

import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

interface LineTransport {
    suspend fun readLine(): String?
    suspend fun writeLine(line: String)
    fun close()
}

class BoardException(val code: Int) : IOException("ERR,$code：${Protocol.errorText(code)}")

/** Exactly one outstanding command. A timeout invalidates the untagged OK stream. */
class ProtocolSession(
    private val transport: LineTransport,
    private val scope: CoroutineScope,
    private val onMessage: (Message) -> Unit,
    private val onClosed: (String) -> Unit,
    private val onLog: (String) -> Unit = {},
    private val timeoutMs: Long = 1000
) {
    private val commands = Mutex()
    private val lock = Any()
    private var closed = false
    private var pending: Pair<Command, CompletableDeferred<Message>>? = null
    private var reader: Job? = null

    fun start() {
        check(reader == null)
        reader = scope.launch {
            try {
                while (isActive) {
                    val line = transport.readLine() ?: throw IOException("设备已断开")
                    onLog("← $line")
                    val message = Protocol.parse(line) ?: continue
                    onMessage(message)
                    synchronized(lock) {
                        pending?.let { (command, reply) ->
                            if (message is Message.Error) reply.completeExceptionally(BoardException(message.code))
                            else if (command.accepts(message)) reply.complete(message)
                            Unit
                        }
                    }
                }
            } catch (e: Exception) {
                close(e.message ?: "连接中断")
            }
        }
    }

    suspend fun execute(command: Command): Message = commands.withLock {
        val reply = CompletableDeferred<Message>()
        synchronized(lock) {
            check(!closed) { "连接已断开，请重新连接" }
            pending = command to reply
        }
        // Independent watchdog closes native socket I/O even while write() is blocked.
        val deadline = scope.launch {
            delay(timeoutMs)
            close("命令超时，结果未知；请重连后重试")
        }
        try {
            withTimeout(timeoutMs) {
                onLog("→ ${command.encode().trimEnd()}")
                transport.writeLine(command.encode())
                reply.await()
            }
        } catch (e: BoardException) {
            throw e // Board rejected the command but the connection remains synchronized.
        } catch (e: Exception) {
            close(if (e is TimeoutCancellationException) "命令超时，结果未知；请重连后重试" else "通信中断，请重连")
            throw e
        } finally {
            deadline.cancel()
            synchronized(lock) { if (pending?.second === reply) pending = null }
        }
    }

    fun close(reason: String = "已断开") {
        synchronized(lock) {
            if (closed) return
            closed = true
            pending?.second?.completeExceptionally(IOException(reason))
            pending = null
        }
        // Closing the socket unblocks a pending native read/write on Dispatchers.IO.
        runCatching { transport.close() }
        reader?.cancel()
        onClosed(reason)
    }
}
