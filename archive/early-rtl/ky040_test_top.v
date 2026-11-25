`timescale 1ns/1ps
module ky040_test_top #(
    parameter integer CLK_HZ=50000000, BAUD=115200,
    parameter integer ENCODER_FILTER_CYCLES=2500, SWITCH_DEBOUNCE_CYCLES=250000,
    parameter integer TRANSITIONS_PER_STEP=4, REVERSE=0,
    parameter integer REPORT_CYCLES=5000000, FEEDBACK_CYCLES=15000000
)(
    input wire sys_clk,
    input wire enc_a, enc_b, enc_sw_n,
    output wire uart_tx_out, rgb_out
);
    reg [10:0] por=0;
    wire rst_n=por[10];
    always @(posedge sys_clk) if (!rst_n) por<=por+1'b1;
    wire up, down, sw_held, sw_press, sw_release;
    wire [1:0] ab;
    wire signed [15:0] position;
    wire [15:0] up_count, down_count, invalid_count, sp, sr;
    encoder_switch #(.DEBOUNCE_CYCLES(SWITCH_DEBOUNCE_CYCLES)) shaft_switch(
        .clk(sys_clk),.rst_n(rst_n),.pin_n(enc_sw_n),
        .held(sw_held),.press(sw_press),.release_pulse(sw_release),.press_count(sp),.release_count(sr));
    quadrature_input #(.FILTER_CYCLES(ENCODER_FILTER_CYCLES),.TRANSITIONS_PER_STEP(TRANSITIONS_PER_STEP),.REVERSE(REVERSE)) encoder(
        .clk(sys_clk),.rst_n(rst_n),.a(enc_a),.b(enc_b),.ab(ab),
        .step_up(up),.step_down(down),.position(position),
        .up_count(up_count),.down_count(down_count),.invalid_count(invalid_count));
    input_report #(.CLK_HZ(CLK_HZ),.BAUD(BAUD),.REPORT_CYCLES(REPORT_CYCLES)) report(
        .clk(sys_clk),.rst_n(rst_n),.position(position),.up_count(up_count),.down_count(down_count),
        .invalid_count(invalid_count),.ab(ab),.sw_held(sw_held),
        .sw_press_count(sp),.sw_release_count(sr),.tx(uart_tx_out));
    reg [31:0] feedback_timer, heartbeat;
    reg [23:0] feedback_color;
    wire [23:0] color=sw_held ? 24'h000808 : feedback_timer!=0 ? feedback_color :
        heartbeat<CLK_HZ/2 ? 24'h020202 : 24'h000000;
    always @(posedge sys_clk or negedge rst_n) begin
        if (!rst_n) begin feedback_timer<=0; feedback_color<=0; heartbeat<=0; end
        else begin
            if (heartbeat==CLK_HZ-1) heartbeat<=0; else heartbeat<=heartbeat+1'b1;
            if (feedback_timer!=0) feedback_timer<=feedback_timer-1'b1;
            if (up) begin feedback_timer<=FEEDBACK_CYCLES; feedback_color<=24'h080000; end
            if (down) begin feedback_timer<=FEEDBACK_CYCLES; feedback_color<=24'h000008; end
            if (sw_press) begin feedback_timer<=FEEDBACK_CYCLES; feedback_color<=24'h000808; end
        end
    end
    status_rgb rgb(.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
endmodule
