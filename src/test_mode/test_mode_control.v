`timescale 1ns/1ps
// ============================================================================
// test_mode_control.v -- 测试模式入口（组合键）。
//
// 组合键：同时按住 T18（音色键）和 U21（颤音键）HOLD_CYCLES 个时钟。
//   HOLD_CYCLES 默认 75_000_000，即 50 MHz 下 1.5 s。
//
//   - 只按一个键不触发；
//   - 两键都按住才开始计数，任一键松开立即清零；
//   - 计满后翻转一次并置 latched，继续按住不会重复翻转；
//   - 松开任意一个键后，再次同时按满，才能再次翻转。
//
// key_entry_enable 用于禁止在游戏模式下用组合键进入测试模式。
//
// Integrated variant: accepted Bluetooth M commands enter through bt_set/value.
// This register is the SINGLE authoritative state for both entry methods.
// M,0 therefore also exits a mode entered by the physical combination.
//
// 本模块只负责“进/出”，进入测试模式后要强制哪些信号见 test_mode_policy.v。
// ============================================================================
module test_mode_control #(
    parameter integer HOLD_CYCLES = 75000000
)(
    input  wire clk,
    input  wire rst_n,
    input  wire timbre_held,
    input  wire vibrato_held,
    input  wire key_entry_enable,
    input  wire bt_set,
    input  wire bt_value,
    output reg  test_mode
);
    localparam integer COUNT_W = (HOLD_CYCLES>1) ? $clog2(HOLD_CYCLES + 1) : 1;

    reg [COUNT_W-1:0] hold_count;
    reg               latched;

    wire combo_held = timbre_held & vibrato_held & key_entry_enable;
    wire hold_done  = (hold_count == HOLD_CYCLES - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            test_mode  <= 1'b0;
            hold_count <= {COUNT_W{1'b0}};
            latched    <= 1'b0;
        end else if (bt_set) begin
            // 蓝牙命令优先；锁住本次按住，避免组合键在同一轮里再翻转一次。
            test_mode  <= bt_value;
            hold_count <= {COUNT_W{1'b0}};
            latched    <= 1'b1;
        end else if (!combo_held) begin
            // 任一键松开或当前禁止按键进入：计数清零，下次要重新按满。
            hold_count <= {COUNT_W{1'b0}};
            latched    <= 1'b0;
        end else if (!hold_done) begin
            hold_count <= hold_count + 1'b1;
        end else if (!latched) begin
            test_mode <= ~test_mode;
            latched   <= 1'b1;
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (HOLD_CYCLES < 1)
            $fatal(1, "HOLD_CYCLES must be at least 1");
    end
`endif
endmodule
