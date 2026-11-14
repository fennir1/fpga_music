无弦之琴 Android App 源码包
============================

版本：0.6.0
包名：com.wuxianqin.app
源码：android/
APK：wuxianqin-0.6.0-debug.apk
协议：bt_protocol.md
App 任务书：app_brief.md

构建环境：
- JDK 17
- Gradle 8.7
- Android SDK 34

构建命令：
cd android
gradle :app:assembleDebug :app:testDebugUnitTest --no-daemon

说明：
- 仓库没有 Gradle wrapper，需要本机已安装 Gradle 8.7。
- APK 为 debug 签名；若手机提示签名冲突，先卸载旧版再安装。
- 卸载会清除 App 私有存储中的录音、曲谱草稿和场景。
