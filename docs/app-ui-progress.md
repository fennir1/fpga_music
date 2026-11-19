# App 界面改版进度

更新日期：2026-11-19（北京时间）。

独立分支：`ui/app-redesign-20261119`。
基准：`feat/poly-autoplay` 的 `d4659eaa2ea367e297329757d3ff9c77a0ec9dc8`。
本分支不包含 Claude Code 尚未推送的本地改动，不修改 FPGA RTL、下载协议、录音转换或 AppViewModel。

## 已实现并通过编译和单元测试

- 保留六个主入口：连接、遥控、曲谱、键位、录音、演奏。
- 手机琴键改为准备页：选择一／两个八度和起始音域。
- 独立横屏全屏键盘：包括黑键、音名、多指及滑动换音、离开琴键释音。
- 每个触点动态分配远程槽位，最多八个槽；满槽不抢占。槽位数量不代表实际音源复音数。
- 起音力度固定为 96，没有力度调节或假压感。
- 全屏菜单包含全部止音和退出；全部止音保留远程模式，退出恢复普通模式。
- 遥控页内分演奏控制、音色效果、曲目场景，页签固定，内容独立滚动。
- 音色使用真实名称；保留吉他的原有人工接入确认。
- 场景库和场景编辑移至单独打开的面板；测试模式放入高级控制。
- 使用深石墨和琥珀色主题，缩小重复标题和连接状态区。
- 亮度、湿干比例、弯音、旁路明确禁用，没有发送未经约定的命令，也没有编造设备读数。
- 显示的是手机本次连接已确认设置，不声称能够读取板上旋钮和按键的最新状态。

## 验证状态

- `git diff --check` 通过。
- 共 46 项 JVM 单元测试通过，0 失败、0 错误、0 跳过。其中新增 7 项黑白键几何命中与跨八度／重复音高／槽位独立释放测试。
- Android SDK 34、Build Tools 34.0.0、Gradle 8.7 已在执行环境准备。
- 构建命令 `gradle --no-daemon --console=plain --max-workers=2 testDebugUnitTest assembleDebug` 通过。
- 已生成 debug APK，并验证其签名；这不等于真实手机、蓝牙或 FPGA 上板验收。
- 首次全套测试发现旧 ProtocolTest 把曲目 4 当作非法值，与原有 Protocol.kt 已支持 0–5 不一致；只更新了过时测试，未修改协议实现。
- 执行环境的代理配置只保存在临时工具目录，未写入仓库。
- APK 默认沿用 com.wuxianqin.app；调试签名可能不同于手机既有安装包。安装遇到签名不匹配时，应先处理原 App 数据和安装策略，不要默认卸载。

## 与 Claude Code 的合并边界

新增界面主要在 `app/src/main/java/com/wuxianqin/app/ui/` 与 `features/RemotePianoPage.kt`、`features/PianoLayout.kt`。

已有文件只需重点核对以下接入点：

1. `MainActivity.kt`：主题、紧凑标题、遥控页调用，保留其余五页原有入口。
2. `FeaturePages.kt`：仅手机琴键分支接入 RemotePianoPage；游戏和鼓垫保留。
3. `FeatureController.kt`：新增 pressFree / releaseAllNotes，沿用原队列、心跳与握手。
4. `AndroidManifest.xml`：由 Activity 处理方向／尺寸变化，防止横屏导致蓝牙控制器被页面销毁。

合并时请将 Claude 的下载／播放修复作为协议与 ViewModel 的事实来源，再对接本分支界面。
不要覆盖 Claude 最新文件，也不要整体替换决赛工程。

## 待实机验证

- 进入／退出横屏、返回键、锁屏、切后台和断连后的音符释放。
- 两个八度的实际键宽、多指和弦、黑白键边界及滑动换音。
- 真实波特率下的延迟、心跳与队列压力，以及设备实际可听复音数。
- 遥控三页、所有原有命令、场景应用和吉他确认流程。
- 与 Claude 完成的下载槽／录音回放修复联合验证。
- 新增参数另需协商固件命令、状态回读，以及手机／实体滑杆的控制权。

## 本轮不做

- 不改 FPGA 固件或添加参数命令。
- 不实现下载曲 HDMI 五线谱；下载曲沿用普通演奏的音频可视化页面。
- 不给远程键盘增加力度滑杆。
- 不合并原有六个主页面。


## 构建输出

`蓝牙模块与安卓app/app-source/android/app/build/outputs/apk/debug/app-debug.apk`。
构建所需 JDK 为 17 或兼容版本、Gradle 8.7、Android SDK 34、Build Tools 34.0.0。
Android 工程没有原生 Gradle wrapper，本次使用独立安装的 Gradle，未引入远程 CI 或修改依赖版本。
