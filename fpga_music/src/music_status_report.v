`timescale 1ns/1ps

// 115200 baud, 8N1, one text snapshot approximately every 0.1 s.
// Example: MUSIC R=1 E=0 C=0 T=001 IRQ=0
// R=ready, E=error, C=error code (hex), T=12-bit touch mask (hex).
module music_status_report #(
    parameter integer CLK_HZ=50000000,
    parameter integer EXTENDED_DIAG=0
)(
    input wire clk, rst_n, ready, error, irq_n,
    input wire [3:0] error_code,
    input wire [11:0] touch,
    input wire [15:0] error_count, recovery_count,
    input wire [3:0] last_error_code,
    input wire [7:0] last_error_register,
    output wire tx
);
    localparam integer LEN=(EXTENDED_DIAG!=0)?61:31;
    localparam [31:0] REPORT_CYCLES=CLK_HZ/10;
    localparam [31:0] MESSAGE_LENGTH=LEN;
    localparam [5:0] LAST_INDEX=LEN-1;
    function [7:0] hex_digit;
        input [3:0] n;
        reg [7:0] digit;
        begin
            digit={4'b0,n};
            hex_digit=(digit<8'd10) ? (8'h30+digit) : (8'h41+digit-8'd10);
        end
    endfunction
    wire [29*8-1:0] base_message = {
        "MUSIC R=", (ready ? 8'h31:8'h30),
        " E=", (error ? 8'h31:8'h30), " C=", hex_digit(error_code),
        " T=", hex_digit(touch[11:8]), hex_digit(touch[7:4]), hex_digit(touch[3:0]),
        " IRQ=", (irq_n ? 8'h31:8'h30)
    };
    wire [LEN*8-1:0] live_message;
    generate if(EXTENDED_DIAG!=0) begin:g_extended
        assign live_message={base_message,
            " N=",hex_digit(error_count[15:12]),hex_digit(error_count[11:8]),
                hex_digit(error_count[7:4]),hex_digit(error_count[3:0]),
            " REC=",hex_digit(recovery_count[15:12]),hex_digit(recovery_count[11:8]),
                hex_digit(recovery_count[7:4]),hex_digit(recovery_count[3:0]),
            " LAST=",hex_digit(last_error_code),
            " REG=",hex_digit(last_error_register[7:4]),hex_digit(last_error_register[3:0]),
            8'h0D,8'h0A};
    end else begin:g_original
        assign live_message={base_message,8'h0D,8'h0A};
    end endgenerate
    reg [LEN*8-1:0] snapshot;
    reg [31:0] timer;
    reg [5:0] index;
    reg [1:0] state;
    reg start;
    reg [7:0] data;
    wire busy, done;
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(115200)) u_uart (
        .clk(clk),.rst_n(rst_n),.start(start),.data(data),
        .tx(tx),.busy(busy),.done(done)
    );
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            snapshot<=0; timer<=0; index<=0; state<=0; start<=0; data<=0;
        end else begin
            start<=0;
            case (state)
                0: if (timer==REPORT_CYCLES-32'd1) begin
                    timer<=0; index<=0; snapshot<=live_message; state<=1;
                end else timer<=timer+1'b1;
                1: if (!busy) begin
                    data<=snapshot[(MESSAGE_LENGTH-{26'd0,index})*32'd8-32'd1 -: 8];
                    start<=1; state<=2;
                end
                2: if (done) begin
                    if (index==LAST_INDEX) state<=0;
                    else begin index<=index+1'b1; state<=1; end
                end
                default: state<=0;
            endcase
        end
    end
endmodule
