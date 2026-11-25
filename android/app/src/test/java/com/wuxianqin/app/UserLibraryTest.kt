package com.wuxianqin.app

import org.junit.Assert.*
import org.junit.Test

class UserLibraryTest {
    @Test fun scoreRoundTripsPreserveExactFptAndRests() {
        val text="SB,2,777\nE,48,48,60,20\nE,192,48,62,24\nSE\n"
        val score=SongTextCodec.parse("\uFEFF"+text.replace("\n","\r\n"))
        assertEquals(777,score.fpt)
        assertEquals(text,score.text())
        assertEquals(192,score.events[1].start)
        assertEquals(61,score.transpose(1).events[0].pitch)
        assertEquals(777,score.transpose(1).fpt)
    }
    @Test fun importRejectsMalformedCountsCommandsAndOversizedFiles() {
        val bad=listOf("SB,2,500\nE,48,48,60,20\nSE\n", "SB,1,500\nE,48,48,60,20\nX\n",
            "SB,1,500\nE,0,48,60,20\nSE\n", "SB,1,500\nE,48,48,60,20\nSE\nS,8\n",
            "SB,1,0\nE,48,48,60,20\nSE\n", "SB,1,500\nE,48,48,60,20\nSE\n"+"x".repeat(65536))
        bad.forEach { text->assertThrows(IllegalArgumentException::class.java) {SongTextCodec.parse(text)} }
        assertThrows(IllegalArgumentException::class.java) { SongTextCodec.read(ByteArray(65537){65}.inputStream()) }
    }
    @Test fun importedExtremeTempoIsRetainedInsteadOfClamped() {
        val text="SB,1,32767\nE,48,48,60,20\nSE\n"
        assertEquals(text,SongTextCodec.read(text.byteInputStream()).text())
    }
    @Test fun archiveRoundTripsNamesLabelsAndIndependentTakes() {
        val notes=listOf(RecordedNote(60,20,0,500))
        val a=SavedTake("a","我的录音,一\n行","模拟 · 混合演奏",1,notes)
        val b=a.copy(id="b",name="第二份",createdAt=2,notes=listOf(RecordedNote(62,24,100,250)))
        val list=listOf(a,b)
        assertEquals(list,TakeArchive.decode(TakeArchive.encode(list)))
        val renamed=TakeArchive.rename(list,"a"," 新名称 ")
        assertEquals("新名称",renamed[0].name)
        assertEquals(b,renamed[1])
        assertEquals("模拟 · 混合演奏",renamed[0].label)
        assertEquals(listOf(b),TakeArchive.decode(TakeArchive.encode(list.filterNot {it.id=="a"})))
    }
    @Test fun archiveRejectsTruncationDuplicatesAndInvalidMetadata() {
        val a=SavedTake("a","one","sim",1,listOf(RecordedNote(60,20,0,500)))
        val encoded=TakeArchive.encode(listOf(a))
        assertThrows(IllegalArgumentException::class.java) {TakeArchive.decode(encoded.substringBeforeLast("END"))}
        assertThrows(IllegalArgumentException::class.java) {TakeArchive.encode(listOf(a,a))}
        assertThrows(IllegalArgumentException::class.java) {TakeArchive.rename(listOf(a),"a"," ")}
        assertThrows(IllegalArgumentException::class.java) {TakeArchive.encode((0..50).map {a.copy(id=it.toString())})}
        assertEquals(emptyList<SavedTake>(),TakeArchive.decode(TakeArchive.encode(emptyList())))
    }
    @Test fun editorRejectsInvalidReplacementBeforeSaving() {
        val original=MusicLibrary.songs[0]
        val bad=original.copy(events=listOf(NoteEvent(48,48,60),NoteEvent(60,48,72)))
        assertThrows(IllegalArgumentException::class.java) {bad.validate()}
        original.validate()
        assertTrue(original.text().contains("E,48,"))
    }
}
