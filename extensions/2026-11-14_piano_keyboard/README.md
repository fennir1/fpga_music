# 手机琴键：滚动钢琴键盘（音域扩展）

现有「手机琴键」只有 8 个固定白键、一个八度，换八度还要按按钮重新启用。
本包把它换成黑白键齐全的钢琴键盘，音域覆盖 MIDI 0..127。

**FPGA 侧不需要任何改动，不需要重新综合，不需要重新烧录。**

## 为什么板上不用改

蓝牙协议是 `XN,slot,pitch,velocity`：

| 字段 | 位宽 | 范围 |
|---|---|---|
| slot | 3 | 0..7 |
| pitch | 7 | 0..127 |
| velocity | 7 | 0 = 松音 |

`remote_note_bank.v` 的注释写明：`Commands address a slot, not pitch%12.`
**slot 是发声句柄，不是音高。** 下游 `performance_router.v` 把 8 槽补零到 12 槽后原样透传，
不做八度变换。

旧 App 把 slot 和音高绑死（slot 0 永远是 C），这是 App 自己的写法，不是硬件限制。
新代码让 slot 跟着手指走：按下时自动找一个空闲槽，松开时释放该槽。

## 文件

| 文件 | 相对 0.6.0 集成版 |
|---|---|
| `android/PianoKeyboard.kt` | **新增** |
| `android/FeaturePages.kt` | 整体替换；只改了 `page == 1` 那一页，其余原样 |
| `android/FeatureController.kt` | 整体替换；只加了 `pressFree()` 一个方法，其余原样 |

基线是 `wuxianqin-app-0.6.0-source-apk`（versionName 0.6.0，versionCode 6）。
这三个文件都是完整文件，直接覆盖到
`android/app/src/main/java/com/wuxianqin/app/features/` 即可，不需要手工合并。

## 行为

- **黑白键齐全**，每个键标注音名（C4、D4…）。
- **8 个音同时响**（FPGA 硬上限），八根手指各占一个槽。
- **音区用滑杆调**，从 C0 到 C7 连续可选；换音区**不用重新启用模式**，
  因为板上只认绝对音高，没有"基准音"这个概念。
- **八度数按屏宽自动选**：竖屏 1 个八度（每键约 50dp），宽屏 2 个，更宽 3 个。
- **力度固定 96**，和原来一致。手机电容屏不报有意义的压力值，不做假的压感。
- 手指抬起、切页、切模式、断开连接时都会走 `finally` 释放槽，不会留下挂着的音。

## 编译

本机（实验室那台）**编不了**：只有 JRE 1.8，没有 JDK 17、没有 Android SDK、没有 Gradle。

工程要求：

```
AGP 8.5.2 / Kotlin 1.9.24 / compileSdk 34 / minSdk 26 / JDK 17
```

需要用 Android Studio（或装了 JDK 17 + SDK 34 + Gradle 8.7+ 的机器）打开
`wuxianqin-app-0.6.0-source-apk/android`，覆盖上面三个文件后 `assembleDebug`。

**本包未经编译，也未经上板验证。** 写代码时这台机器没有工具链，
只能做静态审查；第一次编译如果报错，最可能出问题的地方是
`PianoKeyboard.kt` 里的 `Dp` 运算和 `BoxWithConstraints` 的作用域。

## 已知限制

1. **8 个音是硬上限。** 要更多得改 `remote_note_bank.v` 的槽位宽（3 位→4 位 = 16 槽）、
   `performance_router.v` 的补位、以及 `feature_hub.v` 的 `remote_slot` 位宽，然后重编 FPGA。
   两根拇指按不到 8 个音，判断够用。
2. **不支持滑音（glissando）。** 手指在键上横滑不会连续触发新键，
   因为用的是每键独立的 `detectTapGestures`。要做滑音得改成整块 Canvas + 指针追踪。
3. **每个音一次蓝牙往返。** 115200 波特下一条 `XN` 加回复约 1.4 ms，
   8 指同时按下会有约 11 ms 的散布。和弦能听出轻微毛边，单音无感。
4. **队列满会断连。** `FeatureController` 的队列上限 64，满了直接 `fail("操作过密")`。
   正常演奏到不了，但极快的连续按放有可能触发。
5. **远程模式下实体琴键不响应。** `performance_router` 的 `remote_select=1` 时只放行远程槽，
   这是原有设计，本次未改。

## 接入后需要改的地方

无。`MainActivity.kt:158` 调 `FeaturePages(features)` 的地方不用动，
函数签名没变。
