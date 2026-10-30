`timescale 1ns/1ps
module hc05_report #(
    parameter integer CLK_HZ=50000000, BAUD=115200, PERIOD=50000000
)(input wire clk,rst_n,output wire tx);
    localparam integer LEN=31;
    localparam [LEN*8-1:0] TEXT="BT02 RAW_LOOP RX=AB21 TX=AB22\r\n";
    reg [31:0] wait_count;
    reg [5:0] pos;
    reg [1:0] state;
    reg start;
    reg [7:0] data;
    wire busy,done;
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) serial(
        .clk(clk),.rst_n(rst_n),.start(start),.data(data),.tx(tx),.busy(busy),.done(done));
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin wait_count<=0;pos<=0;state<=0;start<=0;data<=0;end
        else begin
            start<=0;
            case(state)
                0: if(wait_count==PERIOD-1) begin wait_count<=0;pos<=0;state<=1;end
                   else wait_count<=wait_count+1'b1;
                1: if(!busy) begin data<=TEXT[(LEN-pos)*8-1 -: 8];start<=1;state<=2;end
                2: if(done) begin
                       if(pos==LEN-1)state<=0;
                       else begin pos<=pos+1'b1;state<=1;end
                   end
                default:state<=0;
            endcase
        end
    end
endmodule
