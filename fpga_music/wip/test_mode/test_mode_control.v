`timescale 1ns/1ps
// ============================================================================
// test_mode_control.v -- 现场验证用的测试模式开关。
//
// 进入/退出：同时按住「音色键 T18」和「颤音键 U21」HOLD_CYCLES 个时钟。
// 锁存后必须松开两键才能再次触发，避免长按连续翻转。
// 测试模式下：
//   timbre_sel_out  强制为 TEST_TIMBRE（默认 3'd6，32 路等幅测试音色）；
//   fx_bypass=1     顶层应把效果器湿度置 0，否则混响/合唱会把谱峰抹开；
//   vibrato_disable=1  顶层应关掉颤音，否则音高被调制、谱峰变宽。
//
// 顶层接线（6 根线）：
//   u_timbre_button  .held(timbre_held)
//   u_test_mode      .clk(sys_clk), .rst_n(audio_rst_n),
//                    .timbre_held(timbre_held), .vibrato_held(vibrato_held),
//                    .timbre_sel_in(timbre_sel), .test_mode(test_mode),
//                    .timbre_sel_out(timbre_sel_engine),
//                    .fx_bypass(fx_bypass), .vibrato_disable(vibrato_disable)
//   poly_voice_square  .timbre_sel(timbre_sel_engine)
//   audio_effects_v2   .fx_wet_position(fx_bypass ? 7'd0 : 7'd64)
//   audio_vibrato      .vibrato_enable(vibrato_held && !vibrato_disable)
//
// 副作用：组合键按下时音色键仍会产生一次 press_event，底层 timbre_sel 前进
// 一格；测试模式输出被强制覆盖，退出后恢复到前进后的音色，可接受。
// ============================================================================
module test_mode_control #(
    parameter integer HOLD_CYCLES = 75000000, // 1.5 s @ 50 MHz
    parameter [2:0]   TEST_TIMBRE = 3'd6
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       timbre_held,
    input  wire       vibrato_held,
    input  wire [2:0] timbre_sel_in,
    output reg        test_mode,
    output wire [2:0] timbre_sel_out,
    output wire       fx_bypass,
    output wire       vibrato_disable
);
    localparam integer COUNT_W = $clog2(HOLD_CYCLES + 1);

    reg [COUNT_W-1:0] hold_count;
    reg               latched;

    wire combo_held = timbre_held & vibrato_held;
    wire hold_done  = (hold_count == HOLD_CYCLES - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            test_mode  <= 1'b0;
            hold_count <= {COUNT_W{1'b0}};
            latched    <= 1'b0;
        end else if (!combo_held) begin
            // 任一键松开即复位计数，下一次按住重新计满。
            hold_count <= {COUNT_W{1'b0}};
            latched    <= 1'b0;
        end else if (!hold_done) begin
            hold_count <= hold_count + 1'b1;
        end else if (!latched) begin
            test_mode <= ~test_mode;
            latched   <= 1'b1;
        end
    end

    assign timbre_sel_out  = test_mode ? TEST_TIMBRE : timbre_sel_in;
    assign fx_bypass       = test_mode;
    assign vibrato_disable = test_mode;

`ifndef SYNTHESIS
    initial begin
        if (HOLD_CYCLES < 1)
            $fatal(1, "HOLD_CYCLES must be at least 1");
    end
`endif
endmodule
