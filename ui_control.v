`timescale 1ns/1ps
// ui_control.v：根据旋钮操作，保存当前音色和总音量。
// 使用 Verilog-2001；阅读时先看端口，再看下面唯一的 always 块。
//
// 【第一版操作约定】
// 按下一次：方波、三角波之间切换。
// 正向转一步：总音量加1；反向转一步：总音量减1。
// 音量范围0～127，到边界后保持，绝不回绕。
// 默认方波、音量96；可通过参数修改复位后的初始设置。
//
// 【上游接口】
// step_up   接 quadrature_input.step_up。
// step_down 接 quadrature_input.step_down。
// sw_press  接 encoder_switch.press，不能接持续按住状态 held 或原始引脚。
// 三个输入都必须是同一 clk 域内的单周期事件，底层已经完成读取和消抖。
// 连续两拍为1代表两次操作；本模块不再做边沿检测或长按连发处理。
//
// 【输出与后续对接】
// timbre_sel：0方波，1三角波，供新版 poly_voice_square 使用。
// master_volume：只输出音量设置；后续还需音频增益模块实际缩放混音样本。
// 总音量与各声部 velocity 力度是独立控制，不应直接互相替换。
// 若本模块与音频模块时钟不同，需在外围做跨时钟传递；
// 单比特音色需同步，多比特音量需可靠地整组传递，不能随意逐位同步。
// 本模块不读取物理引脚、不指定 .cst 引脚，不包含音频、ADC 或传感器驱动。
//
// 【同时操作与复位】
// 按压与旋转互不排斥，同一拍可同时切音色、调音量。
// step_up 和 step_down 同时为1时，音量保持；按压仍可正常切换音色。
// rst_n 为低有效异步复位，优先级最高；复位时丢弃操作，恢复默认设置。
module ui_control #(
    parameter       DEFAULT_TIMBRE = 1'b0,
    parameter [6:0] DEFAULT_VOLUME = 7'd96
) (
    input  wire       clk,           // 与编码器事件相同的工作时钟
    input  wire       rst_n,         // 低有效异步复位
    input  wire       step_up,       // 正向旋转一步的单周期事件
    input  wire       step_down,     // 反向旋转一步的单周期事件
    input  wire       sw_press,      // 按下一次的单周期事件
    output reg        timbre_sel,    // 保存当前音色：0方波，1三角波
    output reg  [6:0] master_volume  // 保存当前总音量：0～127
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // 1. 复位：回到初始设置。
            timbre_sel    <= DEFAULT_TIMBRE;
            master_volume <= DEFAULT_VOLUME;
        end else begin
            // 2. 按下一次就翻转音色；没有按压时，寄存器自动保持。
            if (sw_press)
                timbre_sel <= ~timbre_sel;

            // 3. 单独处理旋转，因此按压与旋转可以在同一拍都生效。
            case ({step_up, step_down})
                2'b10: begin
                    // 先检查上限，再加1，避免127加1后回绕成0。
                    if (master_volume < 7'd127)
                        master_volume <= master_volume + 7'd1;
                end
                2'b01: begin
                    // 先检查下限，再减1，避免0减1后回绕成127。
                    if (master_volume > 7'd0)
                        master_volume <= master_volume - 7'd1;
                end
                default: begin
                    // 00：没有旋转；11：方向冲突。两种情况均保持音量。
                    master_volume <= master_volume;
                end
            endcase
        end
    end
endmodule

