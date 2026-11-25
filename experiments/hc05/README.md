# HC-05 串口实验

用 GOWIN EDA 打开 [hc05_v04r2_B.gprj](hc05_v04r2_B.gprj)，顶层为 `bt04r2_top`。本实验在蓝牙串口接收按行发送的 ASCII 命令，并将回复同时发到蓝牙和板上的调试串口。

| 项目 | 设置 |
| --- | --- |
| 系统时钟 | 50 MHz |
| HC-05 接口 | 9600 baud |
| 调试串口输出 | 115200 baud |
| 命令 | 以换行符结束。`PING` 返回 `PONG`，`VER` 返回 `VER,BT04R2`。 |

源码在 [src/](src/)，引脚和时钟约束在 [constraints/](constraints/)。决赛整机请打开 [fpga/fpga_project_1.gprj](../../fpga/fpga_project_1.gprj)。
