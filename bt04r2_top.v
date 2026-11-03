`timescale 1ns/1ps
module bt04r2_top #(
 parameter CLK_HZ=50000000, BAUD=9600, STATE_PERIOD_MS=500, POR_CYCLES=65536
)(input sys_clk,bt_rx,output bt_tx,uart_tx_out,rgb_out);
 reg [31:0] por=0;
 wire rst_n=(por>=POR_CYCLES);
 always @(posedge sys_clk) if(!rst_n) por<=por+1'b1;
 wire [7:0] rx_data; wire rx_valid;
 uart_rx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) receiver(
  .clk(sys_clk),.rst_n(rst_n),.rx(bt_rx),.rx_data(rx_data),.rx_valid(rx_valid));
 reg [63:0] command;
 reg [3:0] count;
 reg pending; reg [1:0] reply_kind;
 reg state_pending;
 reg [31:0] state_count;
 localparam STATE_DIV=(CLK_HZ/1000)*STATE_PERIOD_MS;
 reg active; reg [1:0] kind; reg [3:0] index;
 reg tx_start; reg [7:0] tx_byte;
 wire bt_busy,usb_busy;
 function [3:0] length;
 input [1:0] k;
 begin case(k) 0:length=12;1:length=5;2:length=11;default:length=6;endcase end
 endfunction
 function [7:0] character;
 input [1:0] k; input [3:0] i;
 begin case(k)
 0: case(i)
  0:character=8'd83;
  1:character=8'd84;
  2:character=8'd65;
  3:character=8'd84;
  4:character=8'd69;
  5:character=8'd44;
  6:character=8'd48;
  7:character=8'd44;
  8:character=8'd48;
  9:character=8'd44;
  10:character=8'd48;
  11:character=8'd10;
  default:character=8'd10;endcase
 1: case(i)
  0:character=8'd80;
  1:character=8'd79;
  2:character=8'd78;
  3:character=8'd71;
  4:character=8'd10;
  default:character=8'd10;endcase
 2: case(i)
  0:character=8'd86;
  1:character=8'd69;
  2:character=8'd82;
  3:character=8'd44;
  4:character=8'd66;
  5:character=8'd84;
  6:character=8'd48;
  7:character=8'd52;
  8:character=8'd82;
  9:character=8'd50;
  10:character=8'd10;
  default:character=8'd10;endcase
 3: case(i)
  0:character=8'd69;
  1:character=8'd82;
  2:character=8'd82;
  3:character=8'd44;
  4:character=8'd50;
  5:character=8'd10;
  default:character=8'd10;endcase
 default:character=8'd10;endcase end
 endfunction
 always @(posedge sys_clk) begin
  if(!rst_n) begin
   command<=0;count<=0;pending<=1;reply_kind<=2;
   state_pending<=0;state_count<=0;active<=0;kind<=0;index<=0;tx_start<=0;tx_byte<=0;
  end else begin
   tx_start<=0;
   if(state_count==STATE_DIV-1) begin state_count<=0;state_pending<=1;end
   else state_count<=state_count+1'b1;
   if(!active) begin
    if(pending) begin kind<=reply_kind;pending<=0;active<=1;index<=0;end
    else if(state_pending) begin kind<=0;state_pending<=0;active<=1;index<=0;end
   end else if(!bt_busy && !usb_busy && !tx_start) begin
    tx_byte<=character(kind,index);tx_start<=1;
    if(index==length(kind)-1) active<=0;
    else index<=index+1'b1;
   end
   if(rx_valid) begin
    if(rx_data==10) begin
     if(count!=0 && !pending) begin
      pending<=1;
      if(count==4 && command==64'h50494e47) reply_kind<=1;
      else if(count==3 && command==64'h564552) reply_kind<=2;
      else reply_kind<=3;
     end
     command<=0;count<=0;
    end else if(rx_data!=13) begin
     if(count<9) count<=count+1'b1;
     command<={command[55:0],rx_data};
    end
   end
  end
 end
 uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) phone_sender(
  .clk(sys_clk),.rst_n(rst_n),.start(tx_start),.data(tx_byte),.tx(bt_tx),.busy(bt_busy),.done());
 uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(115200)) usb_sender(
  .clk(sys_clk),.rst_n(rst_n),.start(tx_start),.data(tx_byte),.tx(uart_tx_out),.busy(usb_busy),.done());
 reg [31:0] heartbeat;
 always @(posedge sys_clk) if(!rst_n) heartbeat<=0;
 else if(heartbeat==CLK_HZ-1) heartbeat<=0;else heartbeat<=heartbeat+1'b1;
 wire [23:0] color=heartbeat<CLK_HZ/2 ? 24'h080000:24'h000000;
 status_rgb led(.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
endmodule
