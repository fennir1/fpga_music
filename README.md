# 无弦之琴：FPGA电子乐合成器

**中文** · [<kbd>English</kbd>](./README.en.md)

本作品由同济大学「咋又不响了」队制作，参加 2026 年全国大学生嵌入式芯片与系统设计竞赛 FPGA 创新设计赛道，选做高云半导体选题二「基于 FPGA 的实时多音色合成电子乐器引擎」，获**全国三等奖**。

手指触碰前排的 12 个自制琴键，FPGA 便实时合成琴声。轻按和重按决定起音力度，拨动滑杆可以改变音高，从钢琴切换到吉他时，还能在 HDMI 屏上看到两种音色的频谱差异。练习时可跟随键位灯弹奏，也可以通过蓝牙用安卓 App 传送曲谱或远程演奏。

**决赛版本** · [FPGA 工程](fpga/fpga_project_1.gprj) · [安卓 App](android/)

![无弦之琴整机，前排是触摸琴键，中部是按钮、LCD 和滑杆，后方是 HDMI 显示屏](docs/images/instrument.jpg)

前排的铜色电极用来选音，每个音位下方的压力传感器记录起音力度。中间的小屏显示八度、音色、音量和效果器设置，后方的大屏可以切换波形、频谱、李萨如图形和曲谱。

## 核心规格与实测性能

| 项目 | 规格 |
| --- | --- |
| 振荡器 | DDS（直接数字合成） |
| 复音 | 32 声部（RTL 仿真），13 音同时发声（上板实测） |
| 分音 | 每声部最多 32 个 |
| 音色 | 7 种 |
| 效果器 | 延迟、混响、合唱 |
| 演奏控制 | 12 键力度感应、滑音、颤音 |
| 音频输出 | 48 kHz / 16 bit / 立体声 |
| 触键延迟 | 平均 4.5 ms，实测最大 6.6 ms（效果器旁路） |

音色预设与整机测试方法见[技术文档 §3.3，第 19–21 页](docs/technical-report.pdf#page=19)。

## 从触键到发声

整机采用 Tang Mega 138K NEO Dock 开发板，以高云 GW5AST FPGA 为核心。声音合成、混音和效果处理均由片内 Verilog 逻辑完成。

1. **采集触键与力度。** 电容触摸控制器识别按下的音位。FPGA 随即优先采样对应琴键下方的压力传感器，在约 2 ms 的窗口内取压力峰值，作为这个音的起音力度。
2. **分配声部并生成音色。** 合成引擎分为 8 个并行组，每组轮流计算 4 个声部。方波和三角波直接生成，木琴、钢琴、管风琴和自定义音色通过叠加分音合成，吉他音色则用 Karplus–Strong 模型模拟拨弦。
3. **处理效果并输出。** 各声部混音后可加入颤音，以及延迟、混响或合唱效果。演奏者可以用滑杆调节原声与效果声的比例，最终由 PT8211 DAC 输出 48 kHz、16 bit 立体声。

## 工程与目录

下载或克隆一次本仓库的 `main` 分支即可打开两个决赛工程。下表的提交链接保留了各自的现场版本。

| 工程 | 在本仓库中打开 | 决赛原始提交 |
| --- | --- | --- |
| FPGA 合成器 | 用 GOWIN EDA 打开 [fpga/fpga_project_1.gprj](fpga/fpga_project_1.gprj) | [`dfc4d8b5`](https://github.com/fennir1/fpga_music/commit/dfc4d8b5de5f9c28542045bd92ea88512202e656) |
| 安卓蓝牙 App | 用 Android Studio 打开 [android/](android/) | [`8fe8ef2a`](https://github.com/fennir1/fpga_music/commit/8fe8ef2a391b166eaa90d5f1479998b485fb378d) |

- [experiments/hc05/](experiments/hc05/) 是早期 HC-05 独立串口实验，可用于验证收发与引脚配置。
- [archive/early-rtl/](archive/early-rtl/) 保存原先散放在根目录的早期音频、输入控制和外设 RTL。[fpga_music/](fpga_music/) 保留开发阶段的集成工程、仿真和曲谱工具所用目录。

[完整技术文档（PDF）](docs/technical-report.pdf) · [硬件原理图](docs/原理图.pdf) · [底板图](docs/底板图.pdf) · [蓝牙基础协议](docs/bluetooth/bt_protocol.md) · 决赛蓝牙实现（[FPGA 命令处理](fpga/src/bt/bt_cmd_apply.v) / [安卓解析](android/app/src/main/java/com/wuxianqin/app/Protocol.kt)）
