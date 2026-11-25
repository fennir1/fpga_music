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
    private var pendingQuery: Pair<Command, CompletableDeferred<Message>>? = null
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
                        val q = pendingQuery
                        if (q != null && (message is Message.Error || q.first.accepts(message))) {
                            q.second.complete(message)
                        } else pending?.let { (command, reply) ->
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

    suspend fun execute(command: Command): Message = commands.withLock { request(command) }

    /** GET 查询：超时只让本次查询失败，不关闭连接；迟到的 VAL 会被忽略。 */
    suspend fun query(command: Command, limitMs: Long = 400): Message? = commands.withLock {
        val reply = CompletableDeferred<Message>()
        synchronized(lock) {
            if (closed) return@withLock null
            pendingQuery = command to reply
        }
        try {
            withTimeout(limitMs) {
                onLog("→ ${command.encode().trimEnd()}")
                transport.writeLine(command.encode())
                reply.await()
            }
        } catch (e: Exception) {
            null
        } finally {
            synchronized(lock) { if (pendingQuery?.second === reply) pendingQuery = null }
        }
    }

    suspend fun download(song: Song, progress: (Int) -> Unit = {}): Int = commands.withLock {
        song.validate()
        try {
            request(Command.of("SB", song.events.size, song.fpt))
            val result = request(Command.of("SE"), (song.events.size * 60L + timeoutMs)) {
                song.events.forEachIndexed { index, event ->
                    synchronized(lock) { check(!closed) { "下载连接已关闭" } }
                    val command = Command.of("E", event.start, event.duration, event.pitch, event.velocity)
                    onLog("→ ${command.encode().trimEnd()}")
                    transport.writeLine(command.encode())
                    progress(index + 1)
                    delay((command.encode().length * 10000L / 9600L) + 5) // E has no ACK. 9600 baud pacing. Pace the board; the pending SE collector catches ERR.
                    synchronized(lock) { pending?.second }?.let { if (it.isCompleted) it.await() }
                }
            } as Message.Done
            check(result.count == song.events.size) { "下载确认条数不匹配" }
            result.count
        } catch (e: Exception) {
            // No transaction IDs: after a streaming error, later replies cannot be attributed safely.
            close("下载未完成，请重连后整首重传：${e.message}")
            throw e
        }
    }

    private suspend fun request(command: Command, limitMs: Long = timeoutMs, before: suspend () -> Unit = {}): Message {
        val reply = CompletableDeferred<Message>()
        synchronized(lock) {
            check(!closed) { "连接已断开，请重新连接" }
            pending = command to reply
        }
        // Independent watchdog closes native socket I/O even while write() is blocked.
        val deadline = scope.launch {
            delay(limitMs)
            close("命令超时，结果未知；请重连后重试")
        }
        return try {
            withTimeout(limitMs) {
                before()
                onLog("→ ${command.encode().trimEnd()}")
                transport.writeLine(command.encode())
                val result = reply.await()
                synchronized(lock) { check(!closed) { "设备已断开，结果未知" } }
                result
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
            pendingQuery?.second?.completeExceptionally(IOException(reason))
            pendingQuery = null
        }
        // Closing the socket unblocks a pending native read/write on Dispatchers.IO.
        runCatching { transport.close() }
        reader?.cancel()
        onClosed(reason)
    }
}

