// 功能：扩展回复和游戏快照整行格式化，支持发送背压。
`timescale 1ns/1ps
// Atomic ASCII reply stream for the EXISTING Bluetooth TX arbiter.
// Snapshot input fields on request; busy remains high through the final newline.
// request accepted only when !busy. Do NOT bypass the existing UART TX owner.
// kind 0 XOK; 1 XERR,error; 2 XGS,<11 game fields>.
module feature_report (
    input wire clk, rst_n, request,
    input wire [1:0] kind,
    input wire [3:0] error,
    input wire running, finished,
    input wire [7:0] index, count,
    input wire [6:0] target, preview,
    input wire preview_valid,
    input wire [15:0] left_ticks, hits, wrong, missed,
    input wire [2:0] fault,
    input wire tx_ready,
    output wire tx_valid,
    output wire [7:0] tx_data,
    output reg busy
);
    reg [7:0] buffer [0:63];
    reg [6:0] length, pos;
    integer p;
    // Division by decimal constants is used only while building infrequent reports.
    // Synthesis resource/timing still must be checked on the final target project.
    task number;
        input [15:0] value;
        integer divisor, digit, remainder;
        reg started;
        begin
            remainder=value; started=0;
            for(divisor=10000;divisor>=1;divisor=divisor/10) begin
                digit=remainder/divisor; remainder=remainder%divisor;
                if(digit!=0 || started || divisor==1) begin
                    buffer[p]=8'd48+digit; p=p+1; started=1;
                end
            end
        end
    endtask
    task comma; begin buffer[p]=8'd44; p=p+1; end endtask
    assign tx_valid=busy;
    assign tx_data=buffer[pos];
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin busy<=0; length<=0; pos<=0; end
        else if(!busy && request) begin
            p=0; buffer[p]="X"; p=p+1;
            case(kind)
                0: begin buffer[p]="O"; buffer[p+1]="K"; p=p+2; end
                1: begin
                    buffer[p]="E"; buffer[p+1]="R"; buffer[p+2]="R"; p=p+3;
                    comma; number({12'd0,error});
                end
                default: begin
                    buffer[p]="G"; buffer[p+1]="S"; p=p+2;
                    comma; number({15'd0,running}); comma; number({15'd0,finished});
                    comma; number({8'd0,index}); comma; number({9'd0,target});
                    comma; number(preview_valid ? {9'd0,preview} : 16'd128);
                    comma; number(left_ticks); comma; number(hits);
                    comma; number(wrong); comma; number(missed);
                    comma; number({13'd0,fault}); comma; number({8'd0,count});
                end
            endcase
            buffer[p]=10; length<=p+1; pos<=0; busy<=1;
        end else if(busy && tx_ready) begin
            if(pos+1'b1==length) begin busy<=0; pos<=0; end
            else pos<=pos+1'b1;
        end
    end
endmodule

