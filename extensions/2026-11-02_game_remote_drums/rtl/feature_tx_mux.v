// 功能：新旧蓝牙消息按整行仲裁，防止字符交织。
`timescale 1ns/1ps
// Whole-message lock between OLD bt_uplink_fmt and NEW feature_report.
// Existing bt_tx_arb's spare s1 does NOT guarantee reverse-direction atomicity:
// do NOT connect feature_report straight to s1. Feed this mux into s0 instead.
// Each source must hold busy continuously from its first byte through last ack.
module feature_tx_mux (
    input wire clk,rst_n,
    input wire old_valid,old_busy,
    input wire [7:0] old_data,
    output wire old_ready,
    input wire feature_valid,feature_busy,
    input wire [7:0] feature_data,
    output wire feature_ready,
    output wire out_valid,out_busy,
    output wire [7:0] out_data,
    input wire out_ready
);
    reg [1:0] owner;
    wire [1:0] chosen=(owner!=0) ? owner : old_valid ? 2'd1 : feature_valid ? 2'd2 : 2'd0;
    assign out_valid=(chosen==1) ? old_valid : (chosen==2) ? feature_valid : 1'b0;
    assign out_data=(chosen==1) ? old_data : feature_data;
    assign out_busy=(chosen!=0);
    assign old_ready=chosen==1 && out_ready;
    assign feature_ready=chosen==2 && out_ready;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) owner<=0;
        else if(owner==0) owner<=chosen;
        else if(owner==1 && !old_busy && !old_valid) owner<=0;
        else if(owner==2 && !feature_busy && !feature_valid) owner<=0;
    end
endmodule

