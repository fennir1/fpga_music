`timescale 1ns/1ps
// BT02: raw electrical loopback, not a UART decoder or application protocol.
module hc05_loop_top #(
    parameter integer CLK_HZ=50000000,
    parameter integer DEBUG_BAUD=115200,
    parameter integer REPORT_CYCLES=50000000
)(input wire sys_clk, hc05_rx,
  output wire hc05_tx, uart_tx_out, rgb_out);
    reg [10:0] por=0;
    wire rst_n=por[10];
    always @(posedge sys_clk) if(!rst_n) por<=por+1'b1;

    // No sampling, framing, FIFO, or baud setting on the Bluetooth UART path.
    // This output MUST be connected to HC-05 RXD, never another TX output.
    assign hc05_tx=hc05_rx;

    hc05_report #(.CLK_HZ(CLK_HZ),.BAUD(DEBUG_BAUD),.PERIOD(REPORT_CYCLES)) report(
        .clk(sys_clk),.rst_n(rst_n),.tx(uart_tx_out));
    reg [31:0] heartbeat;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) heartbeat<=0;
        else if(heartbeat==CLK_HZ-1) heartbeat<=0;
        else heartbeat<=heartbeat+1'b1;
    // Green heartbeat means FPGA clock/program running, NOT Bluetooth connected.
    wire [23:0] color=heartbeat<CLK_HZ/2 ? 24'h080000 : 24'h000000;
    status_rgb rgb(.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
endmodule
