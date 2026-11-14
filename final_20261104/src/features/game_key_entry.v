`timescale 1ns/1ps
// 功能：跟弹模式的板上入口；单键长按产生一个单周期翻转脉冲。
//
// 为什么用 F19（黑色2键）：它本来只负责切 HDMI 的演出/跟弹两页，不参与演奏，
// 长按不会改变音色、八度、力度或效果器，误触的代价只是翻一次页。
// 测试模式用的是 T18+U21 双键长按，两者互不干扰。
//
// 用法：按住满 HOLD_CYCLES 后翻转一次；继续按住不会重复翻转，必须松开再按。
// entry_enable 为 0 时（测试模式中）不累计，也不锁存，松手后从头计。
module game_key_entry #(
    parameter integer HOLD_CYCLES = 75000000   // 1.5 s @ 50 MHz
)(
    input  wire clk,
    input  wire rst_n,
    input  wire key_held,
    input  wire entry_enable,
    output reg  toggle_pulse
);
    reg [31:0] hold_count;
    reg        latched;

    wire expired = !latched && (hold_count == HOLD_CYCLES - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hold_count   <= 32'd0;
            latched      <= 1'b0;
            toggle_pulse <= 1'b0;
        end else begin
            toggle_pulse <= 1'b0;
            if (!key_held) begin
                hold_count <= 32'd0;
                latched    <= 1'b0;
            end else if (!entry_enable) begin
                hold_count <= 32'd0;
            end else if (!latched) begin
                if (expired) begin
                    toggle_pulse <= 1'b1;
                    latched      <= 1'b1;
                end else begin
                    hold_count <= hold_count + 32'd1;
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (HOLD_CYCLES < 2)
            $fatal(1, "HOLD_CYCLES must be at least 2");
    end
`endif
endmodule
