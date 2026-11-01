`timescale 1ns/1ps
// LCD04: standalone test of the approved new UI. All values below are DEMO.
module lcd04_ui_top #(parameter integer CLK_HZ=50000000,SPI_HALF_CYCLES=4)(
 input wire sys_clk,
 output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,lcd_rst_n,lcd_bl,
 output wire uart_tx_out,rgb_out);
 reg [15:0] por=0;
 always @(posedge sys_clk)if(!(&por))por<=por+1'b1;
 wire rst_n=&por;
 reg [31:0] timer;reg [2:0] phase;
 always @(posedge sys_clk or negedge rst_n)begin
  if(!rst_n)begin timer<=0;phase<=0;end
  else if(timer==CLK_HZ*2-1)begin timer<=0;phase<=phase+1'b1;end
  else timer<=timer+1'b1;
 end
 reg [79:0] demo;
 always @*begin
  demo={10'd0,4'b0000,6'd3,1'b1,1'b1,1'b1,7'd80,2'd2,8'h34,3'd7,12'h052,7'd75,8'h34,1'b1,8'h43,1'b1};
  case(phase)
   1:begin demo[39:37]=3;demo[66]=1;end
   2:begin demo[47:40]="5";demo[17:10]="5";demo[8:1]="G";demo[9]=0;demo[67]=1;end
   3:begin demo[49:48]=1;demo[56:50]=35;demo[68]=1;end
   4:begin demo[57]=0;demo[69]=1;end
   5:begin demo[0]=0;demo[65:60]=0;demo[36:25]=0;demo[57]=0;end
   6:begin demo[58]=0;demo[65:60]=1;demo[36:25]=12'h080;end
   7:begin demo[24:18]=40;demo[56:50]=100;end
  endcase
 end
 wire initialized,done;wire [15:0] updates;
 lcd03_panel #(.CLK_HZ(CLK_HZ),.SPI_HALF_CYCLES(SPI_HALF_CYCLES)) panel(
  .clk(sys_clk),.rst_n(rst_n),.state_bus(demo),.lcd_sclk(lcd_sclk),.lcd_mosi(lcd_mosi),
  .lcd_cs_n(lcd_cs_n),.lcd_dc(lcd_dc),.lcd_rst_n(lcd_rst_n),.lcd_bl(lcd_bl),
  .initialized(initialized),.region_done(done),.updates(updates));
 lcd_report #(.CLK_HZ(CLK_HZ)) report(.clk(sys_clk),.rst_n(rst_n),
  .locked(initialized),.frames_alive(lcd_bl),.frames(updates),.tx(uart_tx_out));
 status_rgb led(.clk(sys_clk),.rst_n(rst_n),.grb(lcd_bl?24'h080000:24'h000800),.pin(rgb_out));
endmodule
