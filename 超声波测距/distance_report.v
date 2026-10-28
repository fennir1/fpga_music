`timescale 1ns/1ps
module distance_report #(parameter integer CLK_HZ=50000000,BAUD=115200,REPORT_CYCLES=5000000)(
    input wire clk,rst_n,valid,input wire [2:0] status,
    input wire [15:0] echo_us,distance_mm,filtered_mm,samples,bad_samples,
    input wire [6:0] target,control,output wire tx
);
    localparam integer LEN=75;
    localparam [LEN*8-1:0] TEMPLATE="HCS01 V=0 E=5 US=0000 MM=0000 FIL=0000 TGT=00 CTL=00 N=0000 BAD=0000 B138\015\012";
    reg [LEN*8-1:0] message;
    reg [31:0] timer;
    reg [6:0] index;
    reg [1:0] state;
    reg send;
    reg [7:0] data;
    wire busy,done;
    function [7:0] hd(input [3:0] n);begin hd=n<10?"0"+n:"A"+n-10;end endfunction
    function [15:0] hb(input [7:0] n);begin hb={hd(n[7:4]),hd(n[3:0])};end endfunction
    function [31:0] hw(input [15:0] n);begin hw={hb(n[15:8]),hb(n[7:0])};end endfunction
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) uart(.clk(clk),.rst_n(rst_n),.start(send),.data(data),.tx(tx),.busy(busy),.done(done));
    // Snapshot all fields at once. Timer runs independently of UART frame length.
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin timer<=0;index<=0;state<=0;send<=0;data<=0;message<=TEMPLATE;end
        else begin
            send<=0;
            if(timer==REPORT_CYCLES-1)timer<=0;else timer<=timer+1'b1;
            case(state)
                0:if(timer==REPORT_CYCLES-1)begin
                    index<=0;state<=1;message<=TEMPLATE;
                    message[(LEN-8)*8-1 -:8]<=valid?"1":"0";
                    message[(LEN-12)*8-1 -:8]<=hd({1'b0,status});
                    message[(LEN-17)*8-1 -:32]<=hw(echo_us);
                    message[(LEN-25)*8-1 -:32]<=hw(distance_mm);
                    message[(LEN-34)*8-1 -:32]<=hw(filtered_mm);
                    message[(LEN-43)*8-1 -:16]<=hb({1'b0,target});
                    message[(LEN-50)*8-1 -:16]<=hb({1'b0,control});
                    message[(LEN-55)*8-1 -:32]<=hw(samples);
                    message[(LEN-64)*8-1 -:32]<=hw(bad_samples);
                end
                1:if(!busy)begin data<=message[(LEN-index)*8-1 -:8];send<=1;state<=2;end
                2:if(done)begin
                    if(index==LEN-1)state<=0;else begin index<=index+1'b1;state<=1;end
                end
                default:state<=0;
            endcase
        end
    end
endmodule
