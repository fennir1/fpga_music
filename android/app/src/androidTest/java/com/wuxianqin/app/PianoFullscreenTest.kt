package com.wuxianqin.app

import android.content.pm.ActivityInfo
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Reproduces portrait entry -> landscape play on a real Activity, not just key hit geometry. */
@RunWith(AndroidJUnit4::class)
class PianoFullscreenTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test fun portraitEntryFillsLandscapeAndMenuChangesKeyWidth() {
        compose.runOnUiThread { compose.activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT }
        compose.waitForIdle()
        compose.onNodeWithText("连接模拟设备").performScrollTo().performClick()
        compose.onNodeWithText("演奏").performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText("手机琴键").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("手机琴键").performScrollTo().performClick()
        compose.waitUntil(10_000) { compose.onAllNodesWithText("进入演奏").filter(isEnabled()).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("进入演奏").performScrollTo().performClick()
        compose.waitUntil(10_000) {
            val node = compose.onAllNodesWithTag("piano-fullscreen").fetchSemanticsNodes().firstOrNull()
            node != null && node.boundsInRoot.width > node.boundsInRoot.height
        }
        val root = compose.onRoot().fetchSemanticsNode().boundsInRoot
        val full = compose.onNodeWithTag("piano-fullscreen").fetchSemanticsNode().boundsInRoot
        val keyboard = compose.onNodeWithTag("piano-keys", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertEquals(root.width, full.width, 2f)
        assertEquals(root.height, full.height, 2f)
        assertTrue("Keys must span the display except for cutout safe areas", keyboard.width >= root.width * .85f)
        assertTrue("Keyboard must use the actual landscape height", keyboard.height < full.height)
        compose.onNodeWithContentDescription("钢琴键盘，C3 — C5，25 个黑白键", useUnmergedTree = true).assertExists()

        compose.onNodeWithText("菜单").performClick()
        compose.onNodeWithText("大键 · 一个八度").performClick()
        compose.onNodeWithText("收起菜单").performClick()
        compose.onNodeWithContentDescription("钢琴键盘，C3 — C4，13 个黑白键", useUnmergedTree = true).assertExists()
        val wider = compose.onNodeWithTag("piano-keys", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertEquals(keyboard.width, wider.width, 2f)
        assertTrue("One octave must provide wider white keys", wider.width / 8 > keyboard.width / 15)

        compose.onNodeWithText("菜单").performClick()
        compose.onNodeWithText("退出演奏").performClick()
        compose.onNodeWithTag("piano-fullscreen").assertDoesNotExist()
        compose.waitUntil(10_000) { compose.onAllNodesWithText("进入演奏").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("进入演奏").assertExists()
    }
}
