`timescale 1ns/1ps
// ui_control.v：独立按钮控制音色，旋转编码器控制总音量。
// Verilog-2001；两组设置由两个独立always块保存，可以同时操作。
//
// 【操作与物理设备分工】
// 音色按钮按下一次：方波、三角波之间切换。
// 编码器正向转一步：总音量加1；反向转一步：总音量减1。
// 编码器自带按压开关不承担音色切换；未分配功能时可在顶层不使用。
// 音量范围0～127，到达边界后保持，默认方波、音量96。
//
// 【上游接口：都是已处理好的事件，不是原始引脚】
// timbre_press <- 独立音色按钮经过同步、消抖、按下事件检测后的press。
// 可另实例化一份现有encoder_switch处理这个独立按钮，不能复用旋钮SW信号。
// volume_up   <- quadrature_input.step_up。
// volume_down <- quadrature_input.step_down。
// 三个输入均为同一clk域的一拍脉冲；持续按住状态held不能直接接入。
// 输入连续两拍为1表示两次操作，本模块不额外做消抖或边沿检测。
//
// 【下游接口】
// timbre_sel：0方波，1三角波，仅送音源选择，不参与总音量计算。
// master_volume：仅送audio_gain控制混音后的总音量，不用于选择音色。
// 两个输出在没有相应操作时保持；不改变音高，也不替代各声部力度velocity。
// 当前仍为两种音色。扩展时须同步加宽本模块、poly_voice_square、single_voice
// 及顶层的选择信号，不能只改UI，否则可能被截断成1位。
// 若控制与音频使用不同时钟，须在外围做可靠的跨时钟传递。
// 当前单比特音色可同步，多比特音量须成组传递，不能随意逐位同步。
// 本模块不指定物理引脚，不包含原始按钮读取、编码器解码或音频运算。
//
// 【复位与同时操作】
// rst_n低有效异步复位，复位优先于所有操作。
// 同拍切音色和旋转可以同时生效；两个方向同拍出现只保持音量。
//
// 【从旧版迁移】
// 顶层的.step_up(...)改为.volume_up(...)；.step_down(...)改为.volume_down(...)。
// 原.sw_press(...)改为.timbre_press(...)，并改接独立音色按钮的消抖按下事件。
// 仅改端口名不能改变物理接线，还须检查顶层按钮来源与.cst引脚分配。
module ui_control #(
    parameter       DEFAULT_TIMBRE = 1'b0,
    parameter [6:0] DEFAULT_VOLUME = 7'd96
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       volume_up,
    input  wire       volume_down,
    input  wire       timbre_press,
    output reg        timbre_sel,
    output reg  [6:0] master_volume
);
    // 音色状态只由音色按钮更新，与编码器旋转方向无关。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            timbre_sel <= DEFAULT_TIMBRE;
        else if (timbre_press)
            timbre_sel <= ~timbre_sel;
    end

    // 总音量状态只由编码器旋转事件更新，与音色按钮无关。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            master_volume <= DEFAULT_VOLUME;
        end else begin
            case ({volume_up, volume_down})
                2'b10: begin
                    if (master_volume < 7'd127)
                        master_volume <= master_volume + 7'd1;
                end
                2'b01: begin
                    if (master_volume > 7'd0)
                        master_volume <= master_volume - 7'd1;
                end
                // 00没有旋转、11方向冲突：均保持音量。
                default: master_volume <= master_volume;
            endcase
        end
    end
endmodule