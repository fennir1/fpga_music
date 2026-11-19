# 横屏键盘窗口修复 · 2026-11-19

分支：`fix/piano-fullscreen-20261119`，基于 `fix/download-slot` 的 `631e6a6`。

## 用户问题

用户截图中，手机已经横屏，但键盘仍局限于屏幕中央的窄长区域，底层准备页和六个导航页仍露在两侧；黑键延伸到了可见区域底部，音名也被裁掉。旧实现通过 Compose Dialog 展示键盘，并在该独立窗口创建后请求横屏。截图与独立窗口未随 Activity 正确更新测量尺寸的情况吻合。

## 修复

- 移除钢琴独立 Dialog，新增 `PianoPerformanceHost` 放在 Activity 的 Compose 根层。
- 弹奏 Surface 覆盖整个 App 窗口，随 Activity 旋转后的宽高重新布局，不受主页面滚动、20dp 页面边距或底部导航占位限制。
- 背后的准备页保持组合状态，但演奏期间清除其可访问语义；全屏 Surface 消费背景点击，避免触发下面的导航。
- 使用 Activity 本身的窗口隐藏系统栏，保留屏幕挖孔安全区；退出时恢复系统栏、布局适配和进入前的方向设置。
- 菜单增加“大键 · 一个八度 / 宽音域 · 两个八度”即时切换。改变范围前释放全部音符，绘制与触摸继续共用 `PianoLayout`。
- 黑键高度继续是画布的 62%，在根层正确测量的横屏画布中完整显示；本轮没有改变黑白键音高映射。
- 保留固定起音力度 96、八个远程槽、多指独立释音、滑奏、菜单暂停、全部止音和断线/模式退出清理。

## 文件与边界

- `MainActivity.kt`：仅给应用包裹根层钢琴宿主。
- `features/RemotePianoPage.kt`：宿主、全屏覆盖和范围切换。
- `app/build.gradle.kts`：增加真机回归测试依赖和 runner。
- `androidTest/.../PianoFullscreenTest.kt`：竖屏进入、横屏覆盖整窗、键盘宽度、菜单切换一八度、退出恢复。
- 不修改 ViewModel、蓝牙协议、RTL、工程约束或 PnR 设置，无需重新综合/布线。

## 验证

- 78 项 JVM 单元测试通过，0 失败 / 错误 / 跳过。
- `assembleDebug` 与 `assembleDebugAndroidTest` 通过，安装 APK 和回归测试 APK 均可生成。
- 安装 APK 的 v2 签名校验通过，`git diff --check` 通过。
- 当前环境没有连接的 Android 设备，也没有 Android 模拟器；**真机回归测试尚未执行，未宣称在用户机型上验证完成**。

APK：`wuxianqin-piano-fullscreen-20261119-debug.apk`，9,358,793 字节。

SHA-256：`526817a8a224fb3e24a86a71e43f6c5270dde1d63440a80d1ddeb7dbbd83ac46`。

连接 Android 设备后，在 Android 项目目录运行 `gradle connectedDebugAndroidTest`；也可在模拟设备模式手动验证竖屏进入→铺满横屏→菜单切一八度→返回两八度→退出，确认无残留音、无底层导航露出，最后连接琴检查多指与滑奏。
