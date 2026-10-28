`timescale 1ns/1ps
module pressure_report #(parameter integer CLK_HZ=50000000,BAUD=115200,REPORT_CYCLES=5000000)(
    input wire clk,rst_n,data_valid,active,overrange,
    input wire [1:0] error_code,
    input wire [13:0] raw,filtered,minimum,maximum,
    input wire [6:0] pressure,
    input wire [15:0] samples,timeout_count,press_count,release_count,
    output wire tx
);
    localparam integer LEN=106;
    localparam [LEN*8-1:0] TEMPLATE="PRS02 V=0 E=0 RAW=0000 FIL=0000 P=00 MIN=0000 MAX=0000 A=0 OV=0 N=0000 TO=0000 PC=0000 RC=0000 B138 GPIO\015\012";
    reg [LEN*8-1:0] message;
    reg [31:0] timer;
    reg [6:0] index;
    reg [1:0] state;
    reg send;
    reg [7:0] data;
    wire busy,done;
    function [7:0] hd(input [3:0] n); begin hd=n<10?"0"+n:"A"+n-10;end endfunction
    function [31:0] hw(input [15:0] n); begin hw={hd(n[15:12]),hd(n[11:8]),hd(n[7:4]),hd(n[3:0])};end endfunction
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) uart(.clk(clk),.rst_n(rst_n),.start(send),.data(data),.tx(tx),.busy(busy),.done(done));
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin timer<=0;index<=0;state<=0;send<=0;data<=0;message<=TEMPLATE;end
        else begin
            send<=0;
            case(state)
                0:if(timer==REPORT_CYCLES-1) begin
                    timer<=0;index<=0;state<=1;message<=TEMPLATE;
                    message[(LEN-8)*8-1 -:8]<=data_valid?"1":"0";
                    message[(LEN-12)*8-1 -:8]<=hd({2'b00,error_code});
                    message[(LEN-18)*8-1 -:32]<=hw({2'b00,raw});
                    message[(LEN-27)*8-1 -:32]<=hw({2'b00,filtered});
                    message[(LEN-34)*8-1 -:16]<={hd({1'b0,pressure[6:4]}),hd(pressure[3:0])};
                    message[(LEN-41)*8-1 -:32]<=hw({2'b00,minimum});
                    message[(LEN-50)*8-1 -:32]<=hw({2'b00,maximum});
                    message[(LEN-57)*8-1 -:8]<=active?"1":"0";
                    message[(LEN-62)*8-1 -:8]<=overrange?"1":"0";
                    message[(LEN-66)*8-1 -:32]<=hw(samples);
                    message[(LEN-74)*8-1 -:32]<=hw(timeout_count);
                    message[(LEN-82)*8-1 -:32]<=hw(press_count);
                    message[(LEN-90)*8-1 -:32]<=hw(release_count);
                end else timer<=timer+1'b1;
                1:if(!busy)begin data<=message[(LEN-index)*8-1 -:8];send<=1;state<=2;end
                2:if(done)begin if(index==LEN-1)state<=0;else begin index<=index+1'b1;state<=1;end end
                default:state<=0;
            endcase
        end
    end
endmodule

