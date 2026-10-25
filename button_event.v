`timescale 1ns/1ps
// button_event.v：把一个物理按钮转换为可靠的单周期按下、松开事件。
// Verilog-2001；复用现有input_filter的两级同步与稳定采样消抖。
// 工程须同时加入一份input_filter.v，根目录版与encoder目录版二选一。
//
// 【模块分工】
// 本模块不区分音量键、音色键，不保存音量或音色编号。
// 顶层实例化两份：音量按钮的press_event接volume_control；
// 音色按钮的press_event接timbre_control。各自有独立的消抖状态。
//
// 【端口与参数】
// button_in：原始物理按钮电平，可以异步于clk。
// PRESSED_LEVEL：按下时的电平，默认0；高有效按钮改为1。
// DEBOUNCE_CYCLES：至少1，稳定采样计数；默认250000，在50MHz下约5ms。
// 实际响应还包含同步、候选电平确认和事件寄存延迟，须结合上板实测。
// held：消抖后是否按住；按住期间一直为1。
// press_event：确认一次按下后为1，持续一个clk周期；长按不重复触发。
// release_event：确认一次松开后为1，持续一个clk周期。
// rst_n：低有效异步复位；复位期间held和两个事件均为0。
//
// 【启动行为】
// 若上电或解除复位时已经按住，完成同步、消抖后产生一次press_event。
// 一次有效松开后再次按下，才产生下一次press_event；无长按连发或双击识别。
// 电平变化若未满足稳定采样要求，不改变held，也不产生相应事件。
//
// 【时钟与接入】
// 事件输出属于clk域；直接交给同一clk下的控制模块，不要当作新时钟使用。
// 若控制域与音频域不同，应在后级可靠传递设置，不直接跨域传这个短脉冲。
// 顶层负责引脚、电平与上拉/下拉配置，以及复位的可靠释放。
//
// 例：两个低有效按钮，各实例化一次本模块。
// button_event u_volume_button (
//     .clk(clk), .rst_n(rst_n), .button_in(volume_button_pin),
//     .held(), .press_event(volume_press), .release_event()
// );
// button_event u_timbre_button (
//     .clk(clk), .rst_n(rst_n), .button_in(timbre_button_pin),
//     .held(), .press_event(timbre_press), .release_event()
// );
module button_event #(
    parameter integer DEBOUNCE_CYCLES = 250000,
    parameter         PRESSED_LEVEL = 1'b0
) (
    input  wire clk,
    input  wire rst_n,
    input  wire button_in,
    output wire held,
    output reg  press_event,
    output reg  release_event
);
    // 先统一为低有效：松开为1，与input_filter的复位初值一致。
    // 这样高有效按钮也不会把同步器的初始1误认为一次按下。
    wire normalized_pin_n;
    wire stable_level, filter_ready;
    reg previous_held;

    assign normalized_pin_n = PRESSED_LEVEL ? ~button_in : button_in;

    input_filter #(
        .WIDTH(1),
        .STABLE_CYCLES(DEBOUNCE_CYCLES)
    ) u_filter (
        .clk(clk),
        .rst_n(rst_n),
        .pin(normalized_pin_n),
        .stable(stable_level),
        .ready(filter_ready)
    );

    assign held = filter_ready && !stable_level;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            previous_held <= 1'b0;
            press_event   <= 1'b0;
            release_event <= 1'b0;
        end else begin
            previous_held <= held;
            press_event   <= held && !previous_held;
            release_event <= !held && previous_held;
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (DEBOUNCE_CYCLES < 1)
            $fatal(1, "DEBOUNCE_CYCLES must be at least 1");
        if (PRESSED_LEVEL !== 1'b0 && PRESSED_LEVEL !== 1'b1)
            $fatal(1, "PRESSED_LEVEL must be 0 or 1");
    end
`endif
endmodule
