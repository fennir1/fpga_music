package com.wuxianqin.app.features

/** Extension only. The old Protocol.kt remains untouched. ASCII lines, no audio. */
object FeatureProtocol {
    fun mode(value: Int) = checked("XM", listOf(value), value in 0..2)
    fun game(song: Int, rhythm: Boolean) = checked("XG", listOf(song, if (rhythm) 1 else 0), song in 0..3)
    fun stopGame() = "XS\n"
    fun snapshot() = "XQ\n"
    fun heartbeat() = "XP\n"
    fun panic() = "XA\n"
    fun note(slot: Int, pitch: Int, velocity: Int) = checked("XN", listOf(slot, pitch, velocity),
        slot in 0..7 && pitch in 0..127 && velocity in 0..127)
    fun drum(id: Int, velocity: Int) = checked("XD", listOf(id, velocity), id in 0..2 && velocity in 1..127)
    private fun checked(name: String, args: List<Int>, valid: Boolean): String {
        require(valid) { "扩展命令参数越界" }
        return (listOf(name) + args.map(Int::toString)).joinToString(",") + "\n"
    }
    sealed interface Reply {
        data object Ok : Reply
        data class Error(val code: Int) : Reply
        data class Game(val running: Boolean, val finished: Boolean, val index: Int,
            val target: Int, val preview: Int?, val ticksToTarget: Int,
            val hits: Int, val wrong: Int, val missed: Int, val fault: Int, val count: Int) : Reply
    }
    fun parse(raw: String): Reply? {
        val line = raw.replace("\r", "").removeSuffix("\n")
        if (line.length > 63 || line.any { it.code !in 32..126 }) return null
        if (line == "XOK") return Reply.Ok
        val p = line.split(',')
        fun n(i: Int, range: IntRange): Int? = p.getOrNull(i)
            ?.takeIf { it.isNotEmpty() && it.all { c -> c in '0'..'9' } }
            ?.toIntOrNull()?.takeIf { it in range }
        if (p[0] == "XERR" && p.size == 2) return Reply.Error(n(1, 1..2) ?: return null)
        if (p[0] != "XGS" || p.size != 12) return null
        return Reply.Game((n(1,0..1) ?: return null)==1, (n(2,0..1) ?: return null)==1,
            n(3,0..254) ?: return null, n(4,0..127) ?: return null,
            (n(5,0..128) ?: return null).takeIf { it!=128 }, n(6,0..65535) ?: return null,
            n(7,0..255) ?: return null, n(8,0..65535) ?: return null,
            n(9,0..255) ?: return null, n(10,0..3) ?: return null, n(11,0..255) ?: return null)
    }
}

/** Must share the OLD session's exclusive send queue and incoming-line dispatcher.
 * exchange returns only this command's XOK/XERR or XQ's XGS, forwarding STATE/K/KO.
 * Implement close() by closing the real socket; a cancelled blocking write must end.
 * Do not use the old Command.of(): it currently rejects these extension commands.
 */
interface FeatureTransport {
    suspend fun exchange(asciiLine: String): String
    fun close()
}
