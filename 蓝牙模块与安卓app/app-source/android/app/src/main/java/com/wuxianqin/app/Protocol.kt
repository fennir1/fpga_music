package com.wuxianqin.app

/** Pure Kotlin protocol v3 codec. No Android or Bluetooth dependencies. */
data class Command private constructor(val name: String, val args: List<Int>) {
    fun encode(): String = (listOf(name) + args.map(Int::toString)).joinToString(",") + "\n"
    fun accepts(message: Message): Boolean = when (name) {
        "XM", "XG", "XS", "XN", "XD", "XP", "XA" -> message is Message.Extension &&
            (message.reply is com.wuxianqin.app.features.FeatureProtocol.Reply.Ok || message.reply is com.wuxianqin.app.features.FeatureProtocol.Reply.Error)
        "XQ" -> message is Message.Extension && (message.reply is com.wuxianqin.app.features.FeatureProtocol.Reply.Game || message.reply is com.wuxianqin.app.features.FeatureProtocol.Reply.Error)
        "PING" -> message == Message.Pong
        "VER" -> message is Message.Version
        "KEY?" -> message is Message.Keys
        "GET" -> message is Message.Value && message.id == args[0]
        "SB" -> message == Message.Ready
        "SE" -> message is Message.Done
        else -> message == Message.Ok
    }
    companion object {
        fun of(name: String, vararg args: Int): Command {
            if (name in setOf("XM","XG","XS","XN","XD","XP","XA","XQ")) {
                val valid = when(name) {
                    "XM" -> args.size==1 && args[0] in 0..2
                    "XG" -> args.size==2 && args[0] in 0..3 && args[1] in 0..1
                    "XN" -> args.size==3 && args[0] in 0..7 && args[1] in 0..127 && args[2] in 0..127
                    "XD" -> args.size==2 && args[0] in 0..2 && args[1] in 1..127
                    else -> args.isEmpty()
                }
                require(valid) { "扩展命令参数错误" }
                return Command(name,args.toList())
            }
            if (name in setOf("KEY", "KEY?", "SB", "E", "SE", "SA")) {
                val valid = when (name) {
                    "KEY" -> args.size == 2 && args[0] in 0..11 && args[1] in 0..127
                    "SB" -> args.size == 2 && args[0] in 1..255 && args[1] in 1..32767
                    "E" -> args.size == 4 && args[0] in 1..32767 && args[1] in 1..255 && args[2] in 0..127 && args[3] in 1..31
                    else -> args.isEmpty()
                }
                require(valid) { "命令参数越界或数量错误：$name" }
                return Command(name, args.toList()).also { require(it.encode().length <= 64) }
            }
            val range = when (name) {
                "T" -> setOf(0, 1, 2, 3, 4, 5, 7)
                "V" -> (0..127).toSet()
                "O" -> (-2..2).toSet()
                "F" -> (0..3).toSet()
                "B", "M", "L" -> setOf(0, 1)
                "S" -> setOf(0, 1, 2, 3, 4, 5, 8)
                "BR", "WD", "PB" -> (0..127).toSet()
                "FXB" -> setOf(0, 1)
                "GET" -> (0..10).toSet()
                "PING", "VER", "X" -> null
                else -> throw IllegalArgumentException("不支持的命令：$name")
            }
            require(if (range == null) args.isEmpty() else args.size == 1 && args[0] in range) {
                "命令参数越界或数量错误：$name"
            }
            return Command(name, args.toList()).also { require(it.encode().length <= 64) }
        }
    }
}

sealed interface Message {
    data class Extension(val raw: String, val reply: com.wuxianqin.app.features.FeatureProtocol.Reply) : Message
    data object Ok : Message
    data object Pong : Message
    data object Ready : Message
    data class Version(val value: String) : Message
    data class Error(val code: Int) : Message
    data class State(val running: Boolean, val song: Int, val tick: Int) : Message
    data class NoteOn(val pitch: Int, val velocity: Int, val ms: Int) : Message
    data class NoteOff(val pitch: Int, val ms: Int) : Message
    data class Keys(val pitches: List<Int>) : Message
    data class Done(val count: Int) : Message
    /** GET,id 的回读：value 是有效控制设定值，src 0=实体 1=手机 2=系统。 */
    data class Value(val id: Int, val value: Int, val src: Int) : Message
}

object Protocol {
    fun parse(raw: String): Message? {
        val line = raw.replace("\r", "").removeSuffix("\n")
        if (line.isEmpty() || line.length > 63 || line.any { it.code !in 32..126 }) return null
        com.wuxianqin.app.features.FeatureProtocol.parse(line)?.let { return Message.Extension(line,it) }
        val p = line.split(',')
        fun num(i: Int, range: IntRange): Int? = p.getOrNull(i)
            ?.takeIf { it.isNotEmpty() && it.all { c -> c in '0'..'9' } }
            ?.toIntOrNull()?.takeIf { it in range }
        return when (p[0]) {
            "OK" -> Message.Ok.takeIf { p.size == 1 }
            "PONG" -> Message.Pong.takeIf { p.size == 1 }
            "RDY" -> Message.Ready.takeIf { p.size == 1 }
            "VER" -> if (p.size == 2 && p[1].isNotBlank()) Message.Version(p[1]) else null
            "ERR" -> if (p.size == 2) Message.Error(num(1, 1..6) ?: return null) else null
            "DONE" -> if (p.size == 2) Message.Done(num(1, 1..255) ?: return null) else null
            "VAL" -> if (p.size == 4) Message.Value(
                num(1, 0..15) ?: return null,
                num(2, 0..127) ?: return null,
                num(3, 0..2) ?: return null
            ) else null
            "STATE" -> if (p.size == 4) Message.State(
                (num(1, 0..1) ?: return null) == 1,
                num(2, 0..15) ?: return null, num(3, 0..65535) ?: return null
            ) else null
            "K" -> if (p.size == 4) Message.NoteOn(
                num(1, 0..127) ?: return null, num(2, 0..31) ?: return null,
                num(3, 0..16777215) ?: return null
            ) else null
            "KO" -> if (p.size == 3) Message.NoteOff(
                num(1, 0..127) ?: return null, num(2, 0..16777215) ?: return null
            ) else null
            "KEYS" -> if (p.size == 13) Message.Keys((1..12).map { num(it, 0..127) ?: return null }) else null
            else -> null // Future pushes and debug text must never consume a command reply.
        }
    }
    fun errorText(code: Int): String = when (code) {
        1 -> "数值越界"
        2 -> "命令或参数格式错误"
        3 -> "当前状态不允许（下载槽可能为空）"
        4 -> "数量不匹配或消息过长"
        5 -> "事件容量不足"
        6 -> "没有进行中的下载"
        else -> "未知错误"
    }
}

/** Bounded ASCII framing: CR is ignored anywhere; oversized lines discarded until LF. */
class LineFramer {
    private val buffer = StringBuilder()
    private var dropping = false
    fun accept(byte: Int): String? {
        if (byte == 13) return null
        if (byte == 10) {
            val result = if (!dropping && buffer.isNotEmpty()) buffer.toString() else null
            buffer.setLength(0)
            dropping = false
            return result
        }
        if (!dropping) {
            if (byte !in 32..126 || buffer.length >= 63) {
                dropping = true
                buffer.setLength(0)
            } else buffer.append(byte.toChar())
        }
        return null
    }
}
