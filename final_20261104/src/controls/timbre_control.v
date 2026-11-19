`timescale 1ns/1ps
// timbre_control.v：接收音色按钮事件，循环选择六种音色。
// Verilog-2001。只保存选择结果，不负责生成音频，也不改变总音量。
//
// 【固定编号约定】后面的音源和预设文件必须使用相同编号：
//   0：原来的方波；1：原来的三角波；2：木琴；
//   3：钢琴；4：管风琴；5：灵活音色；
//   7：吉他拨弦物理建模（不是加法合成，见 src/physical/）。
// 一次按压前进一格：0 -> 1 -> 2 -> 3 -> 4 -> 5 -> 0（ENABLE_GUITAR=1 时是 -> 7 -> 0）。
// 复位默认选择0，可用DEFAULT_TIMBRE改成0到5中的任意一种。
//
// 【ENABLE_GUITAR】编号 7 只有顶层把 guitar_engine 接进混音 mux 之后才有声音，
// 所以在顶层面线之前必须保持 0，否则选中 7 会静音。接线见 docs/guitar_pm_handoff.md。
//
// 【与其他文件的分工】
// 原始音色按钮 -> button_event.press_event -> 本模块timbre_press。
// 本模块timbre_sel -> 后续instrument_voice等音源的音色选择端。
// 音量按钮另用一份button_event，交给volume_control；两路互不控制。
// 本模块不依赖volume_control，也不需要实例化音源。
//
// 【按钮与时序】
// clk、rst_n与前级button_event保持一致。
// timbre_press必须是本时钟域的单周期事件，不能接原始按钮或held。
// 上升沿采到事件后更新编号；没有事件时保持编号。
// 长按只触发一次由button_event保证；若输入连续多周期为1，
// 本模块就会连续切换。按住状态和按下事件是两个不同信号。
// rst_n为低有效异步复位。
//
// 【灵活音色】
// 编号5表示选择灵活音色模式，不代表在这里采集滑动器。
// 滑动器的数字位置及音色参数处理由后续模块接入，
// 应影响分音配比等音色参数，不用它代替master_volume。
// 本版先完成选择功能，未假定滑动器、ADC型号或参数接口。
//
// 【顶层接入须知】
// timbre_sel是持续有效的3位编号，没有额外valid信号。
// 当前旧音源和poly_voice_square的音色口仍为1位，不能直接接入
// 3位编号或只取最低位，否则不同音色会错误地映射成方波/三角波。
// 须等后续音源、混音模块及top统一支持3位编号后再启用六音色。
// 若音源属于另一个时钟域，应在顶层可靠传递完整的3位编号；
// 不能直接跨域连线，也不要仅逐位加两级同步器。
// 本模块不做声音交叉渐变；切换音色时的声音衔接留给音源处理。
// 原ui_control先保留；top改接后避免旧、新模块同时驱动timbre_sel。
//
// 顶层连接示例（由实际top实例化，不会自动连接硬件引脚）：
// wire timbre_press;
// wire [2:0] timbre_sel;
// button_event u_timbre_button (
//     .clk(clk), .rst_n(rst_n), .button_in(timbre_button_pin),
//     .held(), .press_event(timbre_press), .release_event()
// );
// timbre_control u_timbre_control (
//     .clk(clk), .rst_n(rst_n), .timbre_press(timbre_press),
//     .timbre_sel(timbre_sel)
// );
module timbre_control #(
    parameter [2:0] DEFAULT_TIMBRE = 3'd0,
    parameter integer ENABLE_GUITAR = 0
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       timbre_press,
    input wire ext_set,
    input wire [2:0] ext_value,
    output reg  [2:0] timbre_sel,
    output reg  [1:0] src        // 0=实体 1=蓝牙 2=系统默认
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            timbre_sel <= DEFAULT_TIMBRE;
            src        <= 2'd2;
        end else if (ext_set === 1'b1) begin
            timbre_sel <= ext_value;
            src        <= 2'd1;
        end else if (timbre_press) begin
            src <= 2'd0;
            // 5 之后进 7（拨弦）还是回 0，看顶层有没有接拨弦引擎；
            // 6 是测试音色，不在循环里；意外停在 6/7 时下次按压回 0。
            if (timbre_sel == 3'd5)
                timbre_sel <= ENABLE_GUITAR ? 3'd7 : 3'd0;
            else if (timbre_sel >= 3'd6)
                timbre_sel <= 3'd0;
            else
                timbre_sel <= timbre_sel + 3'd1;
        end
        // 没有按压事件时，寄存器自然保持当前音色编号。
    end

`ifndef SYNTHESIS
    initial begin
        if (DEFAULT_TIMBRE > 3'd5)
            $fatal(1, "DEFAULT_TIMBRE must be in the range 0..5");
    end
`endif
endmodule

