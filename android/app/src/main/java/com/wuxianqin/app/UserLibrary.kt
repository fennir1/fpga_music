package com.wuxianqin.app

import java.util.Base64

object SongTextCodec {
    const val MAX_BYTES=65536
    fun read(input:java.io.InputStream):Song {
        val output=java.io.ByteArrayOutputStream()
        val buffer=ByteArray(1024)
        while(true) {
            val count=input.read(buffer)
            if(count<0) break
            require(output.size()+count<=MAX_BYTES) { "文件不能超过 64 KiB" }
            output.write(buffer,0,count)
        }
        return parse(String(output.toByteArray(),Charsets.UTF_8))
    }
    fun parse(text: String, name: String = "导入曲谱"): Song {
        require(text.toByteArray(Charsets.UTF_8).size<=MAX_BYTES) { "文件不能超过 64 KiB" }
        val lines=text.removePrefix("\uFEFF").replace("\r", "").lines().filter { it.isNotBlank() }
        require(lines.size in 3..257) { "需要 SB、1–255 条 E 和 SE" }
        require(lines.all { line -> line.length<=63 && line.all { it.code in 32..126 } }) { "曲谱必须为 ASCII，每行含换行不超过 64 字节" }
        fun values(line:String,word:String,count:Int):List<Int> {
            val p=line.split(',')
            require(p.size==count+1 && p[0]==word) { "预期 $word 命令及 $count 个参数" }
            return p.drop(1).map { value ->
                require(value.isNotEmpty() && value.all { it in '0'..'9' }) { "参数必须是非负十进制整数" }
                value.toIntOrNull() ?: error("参数超出整数范围")
            }
        }
        val header=values(lines.first(),"SB",2)
        Command.of("SB",*header.toIntArray())
        require(lines.last()=="SE") { "文件必须以 SE 结束，不允许其他控制命令" }
        val events=lines.drop(1).dropLast(1).mapIndexed { index,line ->
            try {
                val p=values(line,"E",4);Command.of("E",*p.toIntArray())
                NoteEvent(p[0],p[1],p[2],p[3])
            } catch(e:Exception) { throw IllegalArgumentException("第 ${index+2} 行：${e.message}",e) }
        }
        require(header[0]==events.size) { "SB 声明 ${header[0]} 条，但文件有 ${events.size} 条" }
        return Song(name,(60000/header[1]).coerceIn(30,240),events,header[1]).validate()
    }
}

data class SavedTake(val id:String,val name:String,val label:String,val createdAt:Long,val notes:List<RecordedNote>)

/** Versioned private archive. Base64 text fields preserve Chinese names and source labels. */
object TakeArchive {
    const val MAX_TAKES=50
    private fun b64(s:String)=Base64.getEncoder().encodeToString(s.toByteArray(Charsets.UTF_8))
    private fun unb64(s:String)=String(Base64.getDecoder().decode(s),Charsets.UTF_8)
    fun encode(takes:List<SavedTake>):String {
        validate(takes)
        return buildString {
            append("WQTAKES1\n")
            takes.forEach { take ->
                append("TAKE,${b64(take.id)},${b64(take.name)},${b64(take.label)},${take.createdAt},${take.notes.size}\n")
                take.notes.forEach { append("NOTE,${it.pitch},${it.velocity},${it.startMs},${it.durationMs}\n") }
                append("END\n")
            }
        }
    }
    fun decode(text:String):List<SavedTake> {
        require(text.length<=2_000_000) { "录音库过大" }
        val lines=text.lines().filter { it.isNotEmpty() }
        require(lines.firstOrNull()=="WQTAKES1") { "录音库格式不支持" }
        var at=1
        val takes=mutableListOf<SavedTake>()
        while(at<lines.size) {
            val p=lines[at++].split(',');require(p.size==6 && p[0]=="TAKE")
            val count=p[5].toInt();require(count in 1..255)
            val notes=(0 until count).map {
                require(at<lines.size)
                val n=lines[at++].split(',');require(n.size==5 && n[0]=="NOTE")
                RecordedNote(n[1].toInt(),n[2].toInt(),n[3].toLong(),n[4].toLong())
            }
            require(at<lines.size && lines[at++]=="END")
            takes+=SavedTake(unb64(p[1]),unb64(p[2]),unb64(p[3]),p[4].toLong(),notes)
            require(takes.size<=MAX_TAKES)
        }
        validate(takes);return takes
    }
    private fun validate(takes:List<SavedTake>) {
        require(takes.size<=MAX_TAKES && takes.map { it.id }.distinct().size==takes.size)
        takes.forEach { t ->
            require(t.id.length in 1..80 && t.name.trim().length in 1..60 && t.label.length<=200 && t.createdAt>=0)
            require(t.notes.size in 1..255)
            t.notes.forEach { require(it.pitch in 0..127 && it.velocity in 0..127 && it.startMs in 0..86400000L && it.durationMs in 1..86400000L) }
        }
    }
    fun rename(takes:List<SavedTake>,id:String,name:String):List<SavedTake> {
        require(name.trim().length in 1..60) { "名称需为 1–60 个字符" }
        require(takes.any { it.id==id }) { "录音不存在" }
        return takes.map { if(it.id==id) it.copy(name=name.trim()) else it }
    }
}
