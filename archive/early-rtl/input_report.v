`timescale 1ns/1ps
module input_report #(parameter integer CLK_HZ=50000000, BAUD=115200, REPORT_CYCLES=5000000)(
    input wire clk, rst_n,
    input wire [15:0] position, up_count, down_count, invalid_count,
    input wire [15:0] sw_press_count, sw_release_count,
    input wire [1:0] ab,
    input wire sw_held,
    output wire tx
);
    localparam integer LEN=67;
    localparam [LEN*8-1:0] TEMPLATE="ENC02 P=0000 U=0000 D=0000 E=0000 AB=11 SW=0 SP=0000 SR=0000 B138\015\012";
    reg [LEN*8-1:0] message;
    reg [31:0] timer;
    reg [6:0] index;
    reg [1:0] state;
    reg start;
    reg [7:0] data;
    wire busy, done;
    function [7:0] hex_digit(input [3:0] n);
        begin hex_digit=n<10 ? "0"+n : "A"+n-10; end
    endfunction
    function [31:0] hex_word(input [15:0] n);
        begin hex_word={hex_digit(n[15:12]),hex_digit(n[11:8]),hex_digit(n[7:4]),hex_digit(n[3:0])}; end
    endfunction
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) uart(
        .clk(clk),.rst_n(rst_n),.start(start),.data(data),.tx(tx),.busy(busy),.done(done));
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin timer<=0; index<=0; state<=0; start<=0; data<=0; message<=TEMPLATE; end
        else begin
            start<=0;
            case (state)
                0: if (timer==REPORT_CYCLES-1) begin
                    timer<=0; index<=0; state<=1; message<=TEMPLATE;
                    message[(LEN-8)*8-1 -:32]<=hex_word(position);
                    message[(LEN-15)*8-1 -:32]<=hex_word(up_count);
                    message[(LEN-22)*8-1 -:32]<=hex_word(down_count);
                    message[(LEN-29)*8-1 -:32]<=hex_word(invalid_count);
                    message[(LEN-37)*8-1 -:8]<=ab[1] ? "1":"0";
                    message[(LEN-38)*8-1 -:8]<=ab[0] ? "1":"0";
                    message[(LEN-43)*8-1 -:8]<=sw_held ? "1":"0";
                    message[(LEN-48)*8-1 -:32]<=hex_word(sw_press_count);
                    message[(LEN-56)*8-1 -:32]<=hex_word(sw_release_count);
                end else timer<=timer+1'b1;
                1: if (!busy) begin data<=message[(LEN-index)*8-1 -:8]; start<=1; state<=2; end
                2: if (done) begin
                    if (index==LEN-1) state<=0;
                    else begin index<=index+1'b1; state<=1; end
                end
                default: state<=0;
            endcase
        end
    end
endmodule
