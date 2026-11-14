`timescale 1ns/1ps
// Three synchronized views; RGB and DE/HS/VS have exactly TWO pixel clocks of latency.
module visualizer_render(input wire clk,rst_n,input wire [11:0] x,y,
 input wire de,hs,vs,read_bank,trace_valid,data_alive,test_source,
 input wire [18:0] stats,input wire [31:0] rd_data,
 output wire [9:0] rd_addr,output wire rd_en,
 input wire [255:0] fft_heights,input wire fft_alive,delay_xy,xy_bank,xy_valid,xy_alive,xy_rd_data,
 output wire [14:0] xy_rd_addr,output wire xy_rd_en,
 output reg [23:0] rgb,output reg out_de,out_hs,out_vs);
 wire [11:0] ram_x=x-12'd64,xx=x-12'd704,yy=y-12'd288;
 assign rd_addr={read_bank,ram_x[9:1]};
 assign rd_en=de&&x>=64&&x<960&&y>=128&&y<256;
 assign xy_rd_addr={xy_bank,yy[7:1],xx[7:1]};
 assign xy_rd_en=de&&x>=704&&x<960&&y>=288&&y<544;
 reg [11:0] fft_top;
 wire [7:0] input_height=fft_alive?(fft_heights>>(ram_x[8:4]*8)):8'd0;
 reg [11:0] px,py;reg de1,hs1,vs1;reg [23:0] next_rgb;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin px<=0;py<=0;de1<=0;hs1<=0;vs1<=0;rgb<=0;out_de<=0;out_hs<=0;out_vs<=0;
   character<=32;text_x<=0;text_y<=0;big<=0;text_area<=0;text_color<=0;fft_top<=512;end
  else begin
   character<=character_next;text_x<=text_x_next;text_y<=text_y_next;big<=big_next;text_area<=text_area_next;text_color<=text_color_next;
   fft_top<=12'd512-{4'd0,input_height};
   px<=x;py<=y;de1<=de;hs1<=hs;vs1<=vs;
   rgb<=next_rgb;out_de<=de1;out_hs<=hs1;out_vs<=vs1;end
 end
 wire signed [15:0] minimum=rd_data[15:0],maximum=rd_data[31:16];
 // One pixel per 128 PCM counts (4x zoom). The plot bounds below clip the trace.
 localparam integer WAVEFORM_SHIFT = 7;
 wire signed [16:0] upper_raw=17'sd192-($signed(maximum)>>>WAVEFORM_SHIFT);
 wire signed [16:0] lower_raw=17'sd192-($signed(minimum)>>>WAVEFORM_SHIFT);
 wire [11:0] upper=upper_raw<128?12'd128:upper_raw>255?12'd255:upper_raw[11:0];
 wire [11:0] lower=lower_raw<128?12'd128:lower_raw>255?12'd255:lower_raw[11:0];
 wire [11:0] local_x=px-12'd64,xy_x=px-12'd704,xy_y=py-12'd288;
 wire [7:0] height=fft_alive?(fft_heights>>(local_x[8:4]*8)):8'd0;
 wire [8:0] level=data_alive?stats[15:7]:9'd0;
 wire [11:0] bar_end=12'd64+{2'b0,level,1'b0};
 localparam [8*16-1:0] TITLE="HDM03 AUDIO VIEW";
 localparam [8*11-1:0] TEST="TEST SOURCE";
 localparam [8*8-1:0] LIVE="LIVE PCM";
 localparam [8*7-1:0] NODATA="NO DATA";
 localparam [8*12-1:0] FFT="FFT1024 HANN";
 localparam [8*8-1:0] DXY="DELAY XY";
 localparam [8*9-1:0] SXY="STEREO XY";
 localparam [8*4-1:0] CLIP="CLIP";
 localparam [8*10-1:0] FULL="FULL SCALE";
 localparam [8*11-1:0] PEAK="PEAK LINEAR";
 localparam [8*3-1:0] LOW="LOW";
 localparam [8*4-1:0] HIGH="HIGH";
 localparam [8*3-1:0] LOG="LOG";
 reg [7:0] character_next;reg [11:0] text_x_next,text_y_next;reg big_next,text_area_next;reg [23:0] text_color_next;
 reg [7:0] character;reg [11:0] text_x,text_y;reg big,text_area;reg [23:0] text_color;
    function [34:0] glyph;
        input [7:0] c;
        begin
            case(c)
            "0":glyph={5'b01110,5'b10001,5'b10011,5'b10101,5'b11001,5'b10001,5'b01110};
            "1":glyph={5'b00100,5'b01100,5'b00100,5'b00100,5'b00100,5'b00100,5'b01110};
            "2":glyph={5'b01110,5'b10001,5'b00001,5'b00010,5'b00100,5'b01000,5'b11111};
            "3":glyph={5'b11110,5'b00001,5'b00001,5'b01110,5'b00001,5'b00001,5'b11110};
            "4":glyph={5'b00010,5'b00110,5'b01010,5'b10010,5'b11111,5'b00010,5'b00010};
            "5":glyph={5'b11111,5'b10000,5'b10000,5'b11110,5'b00001,5'b00001,5'b11110};
            "6":glyph={5'b01110,5'b10000,5'b10000,5'b11110,5'b10001,5'b10001,5'b01110};
            "7":glyph={5'b11111,5'b00001,5'b00010,5'b00100,5'b01000,5'b01000,5'b01000};
            "8":glyph={5'b01110,5'b10001,5'b10001,5'b01110,5'b10001,5'b10001,5'b01110};
            "9":glyph={5'b01110,5'b10001,5'b10001,5'b01111,5'b00001,5'b00001,5'b01110};
            "A":glyph={5'b01110,5'b10001,5'b10001,5'b11111,5'b10001,5'b10001,5'b10001};
            "B":glyph={5'b11110,5'b10001,5'b10001,5'b11110,5'b10001,5'b10001,5'b11110};
            "C":glyph={5'b01111,5'b10000,5'b10000,5'b10000,5'b10000,5'b10000,5'b01111};
            "D":glyph={5'b11110,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b11110};
            "E":glyph={5'b11111,5'b10000,5'b10000,5'b11110,5'b10000,5'b10000,5'b11111};
            "H":glyph={5'b10001,5'b10001,5'b10001,5'b11111,5'b10001,5'b10001,5'b10001};
            "I":glyph={5'b01110,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b01110};
            "L":glyph={5'b10000,5'b10000,5'b10000,5'b10000,5'b10000,5'b10000,5'b11111};
            "M":glyph={5'b10001,5'b11011,5'b10101,5'b10101,5'b10001,5'b10001,5'b10001};
            "N":glyph={5'b10001,5'b11001,5'b10101,5'b10011,5'b10001,5'b10001,5'b10001};
            "O":glyph={5'b01110,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b01110};
            "R":glyph={5'b11110,5'b10001,5'b10001,5'b11110,5'b10100,5'b10010,5'b10001};
            "S":glyph={5'b01111,5'b10000,5'b10000,5'b01110,5'b00001,5'b00001,5'b11110};
            "T":glyph={5'b11111,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100};
            "X":glyph={5'b10001,5'b10001,5'b01010,5'b00100,5'b01010,5'b10001,5'b10001};
            "Z":glyph={5'b11111,5'b00001,5'b00010,5'b00100,5'b01000,5'b10000,5'b11111};
            ".":glyph={5'b00000,5'b00000,5'b00000,5'b00000,5'b00000,5'b00110,5'b00110};
            "F":glyph={5'b11111,5'b10000,5'b10000,5'b11110,5'b10000,5'b10000,5'b10000};
            "G":glyph={5'b01111,5'b10000,5'b10000,5'b10111,5'b10001,5'b10001,5'b01111};
            "K":glyph={5'b10001,5'b10010,5'b10100,5'b11000,5'b10100,5'b10010,5'b10001};
            "P":glyph={5'b11110,5'b10001,5'b10001,5'b11110,5'b10000,5'b10000,5'b10000};
            "U":glyph={5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b01110};
            "V":glyph={5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b01010,5'b00100};
            "W":glyph={5'b10001,5'b10001,5'b10001,5'b10101,5'b10101,5'b11011,5'b10001};
            "Y":glyph={5'b10001,5'b10001,5'b01010,5'b00100,5'b00100,5'b00100,5'b00100};
            default:glyph=0;
            endcase
        end
    endfunction
    function font_pixel;
        input [7:0] c;input [2:0] row,col;
        reg [34:0] g;
        begin g=glyph(c);font_pixel=(row<7&&col<5)?g[34-row*5-col]:1'b0;end
    endfunction


 always @*begin
  text_area_next=0;character_next=32;text_x_next=ram_x;text_y_next=0;big_next=0;text_color_next=24'hc1d3e0;
  if(y>=24&&y<52&&x>=32&&x<288)begin
   text_area_next=1;text_x_next=x-32;text_y_next=y-24;big_next=1;
   character_next=TITLE>>((15-text_x_next[8:4])*8);text_color_next=24'hffffff;
  end else if(y>=82&&y<96&&x>=64&&x<240)begin
   text_area_next=1;text_y_next=y-82;character_next=test_source?(TEST>>((10-ram_x[8:4])*8)):(LIVE>>((7-ram_x[8:4])*8));
   text_color_next=test_source?24'hf8b850:24'h00d8ac;
  end else if(!data_alive&&y>=82&&y<96&&x>=736&&x<848)begin
   text_area_next=1;text_x_next=x-736;text_y_next=y-82;character_next=NODATA>>((6-text_x_next[8:4])*8);text_color_next=24'hff7050;
  end else if(y>=288&&y<302&&x>=64&&x<256)begin
   text_area_next=1;text_y_next=y-288;character_next=FFT>>((11-ram_x[8:4])*8);text_color_next=24'h75acff;
  end else if(y>=264&&y<278&&x>=704&&x<848)begin
   text_area_next=1;text_x_next=x-704;text_y_next=y-264;
   character_next=delay_xy?(DXY>>((7-text_x_next[8:4])*8)):(SXY>>((8-text_x_next[8:4])*8));text_color_next=24'hffcc66;
  end else if(y>=518&&y<532)begin
   text_y_next=y-518;
   if(x>=64&&x<112)begin text_area_next=1;character_next=LOW>>((2-ram_x[8:4])*8);end
   else if(x>=288&&x<336)begin text_area_next=1;text_x_next=x-288;character_next=LOG>>((2-text_x_next[8:4])*8);end
   else if(x>=512&&x<576)begin text_area_next=1;text_x_next=x-512;character_next=HIGH>>((3-text_x_next[8:4])*8);end
  end else if(y>=566&&y<580&&x>=64&&x<240)begin
   text_area_next=1;text_y_next=y-566;character_next=PEAK>>((10-ram_x[8:4])*8);
  end else if(y>=566&&y<580&&x>=416&&x<576)begin
   text_area_next=1;text_x_next=x-416;text_y_next=y-566;
   character_next=(data_alive&&stats[18])?(CLIP>>((3-text_x_next[8:4])*8)):
    (data_alive&&stats[17])?(FULL>>((9-text_x_next[8:4])*8)):" ";
   text_color_next=stats[18]?24'hff4038:24'hffc050;
  end
 end
 always @*begin
  next_rgb=24'h0d1621;
  if(py>=72&&py<104)next_rgb=24'h172535;
  if(px>=63&&px<=960&&py>=127&&py<=256)begin
   next_rgb=24'h09131c;
   if(px==63||px==960||py==127||py==256)next_rgb=24'h587080;
   else if(py==192)next_rgb=24'h38556a;
   else if(py==160||py==224||((px-64)&127)==0)next_rgb=24'h203344;
   if(px>=64&&px<960&&py>=128&&py<256&&trace_valid&&py>=upper&&py<=lower)
    next_rgb=data_alive?24'h00e5c4:24'h244b50;
  end
  if(px>=63&&px<=576&&py>=319&&py<=512)begin
   next_rgb=24'h09131c;
   if(px==63||px==576||py==319||py==512)next_rgb=24'h587080;
   else if(py==368||py==416||py==464)next_rgb=24'h203344;
   if(px>=64&&px<576&&py>=320&&py<512&&py>=fft_top&&local_x[3:0]>=2&&local_x[3:0]<14)
    next_rgb=24'h498eff;
  end
  if(px>=703&&px<=960&&py>=287&&py<=544)begin
   next_rgb=24'h09131c;
   if(px==703||px==960||py==287||py==544)next_rgb=24'h587080;
   else if(px==832||py==416)next_rgb=24'h38556a;
   else if(xy_x[5:0]==0||xy_y[5:0]==0)next_rgb=24'h203344;
   if(px>=704&&px<960&&py>=288&&py<544&&xy_valid&&xy_rd_data)
    next_rgb=xy_alive?24'hffcc66:24'h55462f;
  end
  if(px>=63&&px<=576&&py>=539&&py<=552)begin
   next_rgb=24'h233241;
   if(px==63||px==576||py==539||py==552)next_rgb=24'h587080;
   else if(px<bar_end)next_rgb=px>=536?24'hff493e:px>=448?24'hffc050:24'h22cf85;
  end
  if(px>=904&&px<936&&py>=80&&py<96)next_rgb=data_alive?24'h22cf85:24'h58332f;
  if(text_area&&font_pixel(character,big?text_y[4:2]:text_y[3:1],text_x[3:1]))next_rgb=text_color;
  if(px<4||px>=1020||py<4||py>=596)next_rgb=24'hffffff;
  if(!de1)next_rgb=0;
 end
endmodule

