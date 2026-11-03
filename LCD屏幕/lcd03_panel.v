`timescale 1ns/1ps
// First draw is full-screen, subsequent updates touch only changed regions.
module lcd03_panel #(parameter integer CLK_HZ=50000000,SPI_HALF_CYCLES=4)(
 input wire clk,rst_n,input wire [79:0] state_bus,
 output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,lcd_rst_n,lcd_bl,
 output wire initialized,output reg region_done,output reg [15:0] updates);
 localparam IDLE=0,REQUEST=1,PIXELS=2;
 reg [1:0] state;reg boot;
 reg [2:0] region;reg [79:0] snapshot,last[0:6];integer i;
 reg first_drawn;
 wire ready,done,pixel_ready,err,busy;
 wire [15:0] x,y,rgb;
 reg [15:0] y0,y1;
 always @*if(boot)begin y0=0;y1=319;end else case(region)
  0:begin y0=0;y1=110;end 1:begin y0=111;y1=143;end
  2:begin y0=144;y1=169;end 3:begin y0=170;y1=194;end
  4:begin y0=195;y1=235;end 5:begin y0=236;y1=283;end
  default:begin y0=284;y1=319;end
 endcase
 function dirty;input [2:0] n;input [79:0] p,q;
 begin case(n)
  0:dirty=p[24:18]!=q[24:18] || p[70]!=q[70] || p[78]!=q[78];1:dirty=p[36:25]!=q[36:25];
  2:dirty=(p[39:37]!=q[39:37]) || p[66]!=q[66];
  3:dirty=(p[47:40]!=q[47:40]) || p[67]!=q[67];
  4:dirty=(p[56:48]!=q[56:48]) || p[68]!=q[68];
  5:dirty=p[57]!=q[57] || p[69]!=q[69] || p[77:71]!=q[77:71];
  default:dirty=p[65:58]!=q[65:58];
 endcase end endfunction
 reg [2:0] pixel_wait;reg [15:0] rgb_q;
 always @(posedge clk or negedge rst_n)if(!rst_n)begin pixel_wait<=0;rgb_q<=0;end
 else begin pixel_wait<={pixel_wait[1:0],pixel_ready};rgb_q<=rgb;end
 lcd03_render render(.clk(clk),.x(x),.y(y),.s(snapshot),.rgb(rgb));
 st7789_driver #(.CLK_HZ(CLK_HZ),.SPI_HALF_CYCLES(SPI_HALF_CYCLES)) driver(
  .clk(clk),.rst_n(rst_n),.req_valid(state==REQUEST),.x0(16'd0),.y0(y0),.x1(16'd239),.y1(y1),
  .req_ready(ready),.req_error(err),.pixel_valid(state==PIXELS && (&pixel_wait)),.pixel_data(rgb_q),
  .pixel_ready(pixel_ready),.pixel_x(x),.pixel_y(y),.init_done(initialized),
  .update_done(done),.busy(busy),.lcd_sclk(lcd_sclk),.lcd_mosi(lcd_mosi),
  .lcd_cs_n(lcd_cs_n),.lcd_dc(lcd_dc),.lcd_rst_n(lcd_rst_n));
 assign lcd_bl=first_drawn;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin state<=IDLE;boot<=1;region<=0;snapshot<=0;first_drawn<=0;
   region_done<=0;updates<=0;for(i=0;i<7;i=i+1)last[i]<=0;end
  else begin
   region_done<=0;
   case(state)
    IDLE:if(initialized)begin
     if(boot || dirty(region,state_bus,last[region]))begin snapshot<=state_bus;state<=REQUEST;end
     else region<=(region==6)?3'd0:region+1'b1;
    end
    REQUEST:if(ready)state<=PIXELS;
    PIXELS:if(done)begin
     state<=IDLE;region_done<=1;updates<=updates+1'b1;first_drawn<=1;
     if(boot)begin boot<=0;for(i=0;i<7;i=i+1)last[i]<=snapshot;end
     else begin last[region]<=snapshot;region<=(region==6)?3'd0:region+1'b1;end
    end
   endcase
  end
 end
endmodule
