package com.wuxianqin.app

data class SavedScene(val id: String, val name: String, val timbre: Int, val volume: Int,
    val octave: Int, val effect: Int, val vibrato: Int, val keys: List<Int>) {
    fun validate() {
        require(id.matches(Regex("[A-Za-z0-9-]{1,64}"))) { "场景编号无效" }
        require(name.trim().length in 1..40 && name.none { it == '\n' || it == '\r' || it == '\t' }) { "名称需为 1–40 个字符，不能换行" }
        require(timbre in 0..5 || timbre == 7) { "音色应为 0–5 或 7" }
        require(volume in 0..127 && octave in -2..2 && effect in 0..3 && vibrato in 0..1) { "场景参数超出范围" }
        require(keys.size == 12 && keys.all { it in 0..127 }) { "请输入 12 个 0–127 的键位音高" }
    }
    fun steps(): List<Pair<String, Command>> {
        validate()
        return listOf("停止播放" to Command.of("X"), "关闭 LED 指引" to Command.of("L",0),
            "退出测试模式" to Command.of("M",0), "音色" to Command.of("T",timbre),
            "音量" to Command.of("V",volume), "八度" to Command.of("O",octave),
            "效果器" to Command.of("F",effect), "颤音" to Command.of("B",vibrato)) +
            keys.mapIndexed { i, pitch -> "键位 ${i+1}" to Command.of("KEY",i,pitch) } +
            listOf("回读核对键位" to Command.of("KEY?"))
    }
}

object SceneArchive {
    const val MAX_SCENES = 30
    fun encode(scenes: List<SavedScene>): String {
        require(scenes.size <= MAX_SCENES && scenes.map { it.id }.distinct().size == scenes.size) { "场景数量超限或编号重复" }
        scenes.forEach { it.validate() }
        return (listOf("SCENES,1") + scenes.map {
            listOf(it.id,it.name,it.timbre,it.volume,it.octave,it.effect,it.vibrato,it.keys.joinToString(",")).joinToString("\t")
        }).joinToString("\n")
    }
    fun decode(text: String): List<SavedScene> {
        val lines=text.split('\n')
        require(lines.firstOrNull()=="SCENES,1") { "场景存储版本无效" }
        val scenes=lines.drop(1).map { line ->
            val p=line.split('\t'); require(p.size==8) { "场景数据损坏" }
            SavedScene(p[0],p[1],p[2].toInt(),p[3].toInt(),p[4].toInt(),p[5].toInt(),p[6].toInt(),p[7].split(',').map(String::toInt))
        }
        encode(scenes)
        return scenes
    }
}

/** Each step waits for acknowledgement; a failure never runs later steps. */
suspend fun applySceneSteps(scene: SavedScene, execute: suspend (Command) -> Message,
    progress: (Int, Int, String) -> Unit) {
    val steps=scene.steps()
    steps.forEachIndexed { index, (label, command) ->
        progress(index,steps.size,label)
        try {
            val reply=execute(command)
            if(command.name=="KEY?") check((reply as? Message.Keys)?.pitches==scene.keys) { "键位回读不一致" }
        } catch(e: Exception) {
            throw IllegalStateException("场景未完成：已确认 $index/${steps.size}，停在「$label」；部分设置可能已生效。${e.message}",e)
        }
        progress(index+1,steps.size,label)
    }
}
