`timescale 1ns/1ps
// One shared text pipeline and aligned margins; both scenes have three-clock latency.
(* syn_dspstyle="logic" *) module dual_view_render #(parameter integer PIXEL_HZ=25625000)(
 input wire clk,rst_n,input wire [11:0] x,y,input wire de,guide,input wire [863:0] s,
 input wire read_bank,trace_valid,data_alive,input wire [31:0] rd_data,
 output wire [9:0] rd_addr,output wire rd_en,input wire [255:0] fft_heights,input wire fft_alive,
 input wire xy_bank,xy_valid,xy_alive,xy_rd_data,output wire [14:0] xy_rd_addr,output wire xy_rd_en,
 output reg [23:0] rgb);
 localparam DARK=24'h0d1722,LIGHT=24'hf4f5f3,GREEN=24'h267d6a,SELECT=24'he0ebe3;
 wire test_spectrum_view=(s[689:688]==3 && s[691:690]!=0);
 wire poly_practice_view=(s[689:688]==1 || s[689:688]==2);
 reg [11:0] px,py;reg d1,g1;
 wire [28:0] xmap;
 wire [11:0] xx=x-12'd758,yy=y-12'd378;
 assign rd_addr={read_bank,xmap[28:20]};assign rd_en=d1&&px>=70&&px<966&&py>=128&&py<257;
 // XY bitmap 128x128, displayed in a 180x180 square.
 wire [16:0] xysx={xx,5'd0},xysy={yy,5'd0};
 wire [16:0] xysx_div=xysx/17'd45,xysy_div=xysy/17'd45;
 wire [6:0] xc=xysx_div[6:0],yc=xysy_div[6:0];
 assign xy_rd_addr={xy_bank,yc,xc};assign xy_rd_en=de&&x>=758&&x<938&&y>=378&&y<558;
 wire [31:0] static_bits;
 ui_static_labels labels(clk,guide,x,y,static_bits);
 ui_xmap coordinates(clk,x[9:0],xmap);
 wire [23:0] bpm_text;
 ui_bpm_rom bpm_digits(clk,s[653:645],bpm_text);
 reg [7:0] code;reg [3:0] gx;reg [4:0] gy;
 wire [15:0] glyph_bits;
 wire [12:0] glyph_address={5'd0,code}*13'd24+{8'd0,gy};
 ui_dynamic_font font(clk,glyph_address,glyph_bits);
 reg [23:0] base,ink,base1,ink1;reg text_on,text1;reg [3:0] gx1;
 reg [31:0] timer;
 always @(posedge clk or negedge rst_n)if(!rst_n)timer<=0;
 else if(timer==PIXEL_HZ-1)timer<=0;else timer<=timer+1'b1;
 wire [15:0] shown_index=s[791:784]==0?16'd0:{8'd0,s[783:776]}+16'd1;
 wire [11:0] status_y=guide?12'd76:12'd64;
 reg [63:0] text;reg [11:0] tx,ty,evx;reg signed [12:0] evy,ny;
 reg [11:0] text_x;
 reg signed [13:0] dx,dy;reg [3:0] len,ci;reg rr;
 integer n,cw,col,rel,steps,i,k,bar;
 reg [35:0] ev;reg note_selected,note_visible,head,stem,ledger,active_key;
 reg [23:0] note_color;reg signed [7:0] diatonic;
 reg selection_hit,current_line_hit,regular_hit,current_hit,mark;
 reg [11:0] note_x[0:15];reg signed [12:0] note_y[0:15];
 reg signed [7:0] note_dia[0:15];reg [7:0] note_duration[0:15];
 reg [15:0] note_on,note_row,note_selected_mask,note_sharp;
 integer j;reg [35:0] prepare_event;reg [11:0] prepare_column;
 function signed [7:0] dia;
  input [6:0] p;
  reg [6:0] pc;
  reg [7:0] oct;
  reg signed [7:0] base_dia;
  begin
   pc=p%7'd12;
   oct={1'b0,p}/8'd12;
   base_dia=($signed(oct)-8'sd5)*8'sd7;
   case(pc)
    0,1:dia=base_dia;
    2,3:dia=base_dia+8'sd1;
    4:dia=base_dia+8'sd2;
    5,6:dia=base_dia+8'sd3;
    7,8:dia=base_dia+8'sd4;
    9,10:dia=base_dia+8'sd5;
    default:dia=base_dia+8'sd6;
   endcase
  end
 endfunction
 function sharp;input [6:0] p;begin case(p%12)1,3,6,8,10:sharp=1;default:sharp=0;endcase end endfunction
 function [7:0] digit;input [15:0] value;begin digit=8'd48+value%10;end endfunction
 function [31:0] decimal4;
  input [15:0] value;
  begin decimal4={digit(value/16'd1000),digit(value/16'd100),digit(value/16'd10),digit(value)};end
 endfunction
 // State changes at frame boundary. Geometry settles during the title area,
 // well before the first staff pixel, without adding pixel-path latency.
 always @(posedge clk or negedge rst_n)if(!rst_n)begin
  note_on<=0;note_row<=0;note_selected_mask<=0;note_sharp<=0;
  for(j=0;j<16;j=j+1)begin note_x[j]<=0;note_y[j]<=0;note_dia[j]<=0;note_duration[j]<=0;end
 end else begin
  for(j=0;j<16;j=j+1)begin
   prepare_event=s[j*36+:36];
   prepare_column=poly_practice_view?{9'd0,prepare_event[2:0]}:{9'd0,j[2:0]};
   note_x[j]<=12'd138+prepare_column*12'd102;
   note_dia[j]<=dia(prepare_event[11:5]);
   note_y[j]<=((poly_practice_view?prepare_event[3]:(j>=8))?13'sd350:13'sd214)-dia(prepare_event[11:5])*13'sd6;
   note_duration[j]<=prepare_event[19:12];note_sharp[j]<=sharp(prepare_event[11:5]);
   note_on[j]<=s[576+j];note_row[j]<=poly_practice_view?prepare_event[3]:(j>=8);
   note_selected_mask[j]<=poly_practice_view?s[672+j]:(s[662]&&s[595:592]==j[3:0]);
  end
 end
 always @*begin
  base=guide?LIGHT:DARK;ink=guide?24'h28332f:24'he0e9ee;
  text_on=0;code=32;gx=0;gy=0;text=0;tx=0;ty=0;len=0;cw=16;col=0;ci=0;n=0;text_x=0;
  evx=0;evy=0;rel=0;rr=0;steps=0;dx=0;dy=0;ny=0;ev=0;note_selected=0;note_visible=0;
  head=0;stem=0;ledger=0;active_key=0;note_color=0;diatonic=0;bar=0;
  selection_hit=0;current_line_hit=0;regular_hit=0;current_hit=0;mark=0;
  if(y==66&&x>=28&&x<996)base=guide?24'hdce1dc:24'h293845;
  if(guide)begin
   // Full-width staff area above the twelve target slots.
   if(x>=44&&x<980)begin
    for(k=0;k<5;k=k+1)if(y==154+k*12||y==290+k*12)base=24'ha7b3a4;
    if((x==548||x==979)&&((y>=154&&y<=202)||(y>=290&&y<=338)))base=24'hb8c2b6;
   end
   for(i=0;i<16;i=i+1)begin
    ev=0;ev[19:12]=note_duration[i];note_visible=note_on[i];rr=note_row[i];
    evx=note_x[i];diatonic=note_dia[i];evy=note_y[i];
    note_selected=note_selected_mask[i];note_color=note_selected?(s[689:688]==2?24'he28622:GREEN):24'h344330;
    if(note_visible&&evy>=106&&evy<=385)begin
     if(note_selected&&x>=evx-16&&x<evx+17&&y>=(rr?284:148)&&y<(rr?374:238))begin
      selection_hit=1;if(x==evx)current_line_hit=1;
     end
     dx=$signed({1'b0,x})-evx;dy=$signed({1'b0,y})-evy;
     head=(dy>=-1&&dy<=1&&dx>=-7&&dx<=7)||(dy>=-3&&dy<=3&&dx>=-5&&dx<=5)||(dy>=-4&&dy<=4&&dx>=-2&&dx<=2);
     mark=head&&(ev[19:12]<96||dx<=-5||dx>=5||dy<=-3||dy>=3);
     stem=ev[19:12]<192&&((diatonic<6&&x==evx+6&&y>=evy-30&&y<=evy)||(diatonic>=6&&x==evx-6&&y>=evy&&y<=evy+30));
     if(stem)mark=1;
     if(ev[19:12]<48&&diatonic<6&&x>evx+6&&x<evx+16&&y>=evy-30&&y<evy-26+(x-evx-7)/2)mark=1;
     for(k=-5;k<=10;k=k+1)begin
      ny=(rr?13'sd290:13'sd154)+$signed(k[12:0])*13'sd12;
      if((k<0&&evy<=ny)||(k>4&&evy>=ny))if(y==ny&&x>=evx-11&&x<=evx+11)mark=1;
     end
     if(note_sharp[i]&&x>=evx-24&&x<evx-8&&y>=evy-10&&y<evy+10)
      if(x==evx-22||x==evx-15||y==evy-4||y==evy+3)mark=1;
     if(mark)begin if(note_selected)current_hit=1;else regular_hit=1;end
    end
   end
   if(selection_hit)base=SELECT;
   if(regular_hit)base=24'h344330;
   if(current_hit||current_line_hit)base=s[689:688]==2?24'he28622:GREEN;
   if(y==390&&x>=28&&x<996)base=24'hdce1dc;
   if(x==896&&y>=410&&y<574)base=24'hdce1dc;
   // Dynamic title belongs to the upstream song identifier.
   if(x>=200&&x<328&&y>=26&&y<50)begin tx=200;ty=26;case(s[644:641])
    0:begin text=24'h88898a;len=3;end 1:begin text=24'h868787;len=3;end
    2:begin text=16'h8b8c;len=2;end 3:begin text=32'h8d8e8f90;len=4;end
    4:begin text="EXODUS";len=6;end
    5:begin text="TONIGHT";len=7;end
    default:begin text="CUSTOM";len=6;end endcase end
   if(x>=916&&x<980&&y>=433&&y<457)begin
    tx=916;ty=433;len=1;text=48+s[611:608];
    if(s[662]&&s[615:612]!=s[611:608])begin text=s[615:612]>s[611:608]?"+":"-";ink=GREEN;if(timer>=PIXEL_HZ/2)len=0;end
   end
   if(x>=916&&x<980&&y>=493&&y<517)begin tx=916;ty=493;ink=GREEN;case(s[618:616])
    0:begin text="pp";len=2;end 1:begin text="p";len=1;end 2:begin text="mp";len=2;end
    3:begin text="mf";len=2;end 4:begin text="f";len=1;end default:begin text="ff";len=2;end endcase end
   if(x>=916&&x<968&&y>=550&&y<574)begin tx=916;ty=550;cw=16;len=3;
    text=bpm_text;end
   if(x>=978&&x<=984&&y>=558&&y<=564)base=s[661]&&s[640:635]<8?GREEN:24'hc3d9d1;
   if(s[591:576]==0&&x>=420&&x<612&&y>=205&&y<229)begin text="NO SCORE";len=8;tx=420;ty=205;cw=16;end
  end else begin
   if(x>=70&&x<=966&&y>=128&&y<=256)begin
    if(y==128||y==160||y==224||y==256||x==70||x==294||x==518||x==742||x==966)base=24'h233441;
    if(y==192)base=24'h40525f;
   end
   if(x>=70&&x<=630&&y>=378&&y<=526)begin
    if(y==378||y==452||y==526)base=24'h233441;
    if(x==70||x==135||x==200||x==285||x==350||x==415||x==500||x==565||x==630)base=24'h233441;
   end
   if(x>=758&&x<=938&&y>=378&&y<=558)begin
    if(x==758||x==938||y==378||y==558)base=24'h233441;
    if(x==848||y==468)base=24'h40525f;
   end
  end
  if(guide&&x>=28&&x<190&&y>=26&&y<50)begin
   tx=28;ty=26;cw=16;text=s[689:688]==2?"GAME":"GUIDE";len=s[689:688]==2?4:5;
  end
  if(guide&&x>=400&&x<528&&y>=26&&y<50)begin
   tx=400;ty=26;cw=16;len=6;
   text={"NOTE",digit(s[s[595:592]*36+5+:7]/7'd10),digit({9'd0,s[s[595:592]*36+5+:7]})};
  end
  if(guide&&x>=600&&x<728&&y>=26&&y<50)begin
   tx=600;ty=26;cw=16;len=7;
   text={digit(shown_index/16'd100),digit(shown_index/16'd10),digit(shown_index),
      "/",digit({8'd0,s[791:784]}/16'd100),digit({8'd0,s[791:784]}/16'd10),digit({8'd0,s[791:784]})};
  end
  if(!guide && test_spectrum_view && x>=200&&x<630&&y>=342&&y<366)begin
   tx=200;ty=342;len=8;text="PART1-32";
  end
  if(!guide && test_spectrum_view && y>=550&&y<574)begin
   ty=550;
   if(x>=70&&x<86)begin tx=70;len=1;text="1";end
   if(x>=192&&x<208)begin tx=192;len=1;text="8";end
   if(x>=325&&x<357)begin tx=325;len=2;text="16";end
   if(x>=465&&x<497)begin tx=465;len=2;text="24";end
   if(x>=596&&x<628)begin tx=596;len=2;text="32";end
  end
  // Quarter-note phase, driven by the same fixed transport as the judge.
  if(guide&&s[689:688]==2&&s[661]&&y>=108&&y<112&&x>=70&&x<70+s[640:635]*18)base=24'he28622;
  // Shared status is visible on monitor and score pages, including SHIFT.
  if(y>=status_y&&y<status_y+12'd24)begin
   if(x>=32&&x<176)begin tx=32;ty=status_y;cw=16;
    case(s[689:688])
     0:begin text=0;len=0;end 1:begin text="GUIDE";len=5;end
     2:begin text="GAME";len=4;end default:begin text="TEST32";len=6;end
    endcase
   end
   if(s[689:688]!=0 && x>=200&&x<344)begin tx=200;ty=status_y;cw=16;
    case(s[691:690])
     0:begin text=s[689:688]==3?"START":"READY";len=5;end
     1:begin text=s[689:688]==3?"PRESSKEY":"RUNNING";len=s[689:688]==3?8:7;end
     2:begin text="PAUSED";len=6;end default:begin text="RESULT";len=6;end
    endcase
   end
   if((s[689:688]==1 || s[689:688]==2) && x>=376&&x<520)begin tx=376;ty=status_y;cw=16;
    if(s[802:800]!=0)begin text="FAILED";len=6;ink=24'hd84536;end
    else case(s[804:803])
     1:begin text="HIT";len=3;ink=GREEN;end
     2:begin text="WRONG";len=5;ink=24'hd84536;end
     3:begin text="MISS";len=4;ink=24'hd84536;end
     default:begin text=0;len=0;end
    endcase
   end
   if((s[689:688]==1 || s[689:688]==2) && x>=550&&x<678)begin tx=550;ty=status_y;cw=16;len=7;
    text={"LEVEL ",8'd49+{6'd0,s[695:694]}};
   end
   if(x>=710&&x<806)begin tx=710;ty=status_y;cw=16;len=6;
    text=s[805]?"APP ON":"APP --";
   end
   if(x>=816&&x<976)begin tx=816;ty=status_y;cw=16;
    text=s[693]?"SHIFT ON":"SHIFT --";len=8;
   end
  end
  if(guide&&y>=560&&y<584&&x>=32&&x<816)begin
   ty=560;cw=16;
   if(x>=32&&x<160)begin tx=32;text={"HIT ",decimal4(s[711:696])};len=8;end
   if(x>=192&&x<336)begin tx=192;text={"COM ",decimal4(s[759:744])};len=8;end
   if(x>=352&&x<496)begin tx=352;text={"MAX ",decimal4(s[775:760])};len=8;end
   if(x>=512&&x<656)begin tx=512;text={"ERR ",decimal4(s[727:712])};len=8;end
   if(x>=672&&x<816)begin tx=672;text={"MISS",decimal4(s[743:728])};len=8;end
  end
  if(s[693]&&y>=588&&y<600&&x>=32&&x<992)base=24'hd0a72c;
  if(len>0&&x>=tx&&x<tx+{len,4'b0}&&y>=ty&&y<ty+12'd24)begin
   text_x=x-tx;ci=text_x[7:4];code=text[{(len-4'd1-ci),3'b0}+:8];
   gx=text_x[3:0];gy=y[4:0]-ty[4:0];text_on=1;
  end
  if(!de)base=0;
 end
 // The audio observer normalizes the display samples before capture.
 localparam integer WAVEFORM_SHIFT = 9;
 wire signed [17:0] upper = 18'sd192 - ($signed(rd_data[31:16]) >>> WAVEFORM_SHIFT);
 wire signed [17:0] lower = 18'sd192 - ($signed(rd_data[15:0]) >>> WAVEFORM_SHIFT);
 reg [11:0] px2,py2;reg d2,g2;reg [23:0] base2,ink2;reg static2,glyph2,key2,dark2,gap2,xy2;
 reg [15:0] height2;
 wire [4:0] band=xmap[17:13];wire [7:0] fh=fft_heights[band*8+:8];
 reg [23:0] paint;reg key_text;
 always @*begin
  paint=base2;key_text=g2&&py2>=438&&py2<547&&key2;
  if(g2&&py2>=438&&py2<547&&dark2)paint=key_text?GREEN:gap2?24'hdce1da:24'he7eae5;
  if(!g2)begin
   if(trace_valid&&data_alive&&px2>=70&&px2<966&&py2>=128&&py2<257&&$signed({1'b0,py2})>=upper&&$signed({1'b0,py2})<=lower)paint=24'h50d8c7;
   if(fft_alive&&px2>=70&&px2<630&&py2>=378&&py2<526&&py2>=526-(height2>>8)&&gap2)paint=24'h6c9fff;
   if(xy_valid&&xy_alive&&px2>=758&&px2<938&&py2>=378&&py2<558&&xy2)paint=24'heccb81;
  end
  if(static2 && !(g2&&px2>=28&&px2<190&&py2<66) &&
     !(!g2&&test_spectrum_view&&py2>=540&&px2>=70&&px2<640))paint=g2?(key_text?24'hffffff:py2<66?24'h28332f:24'h6e7971):(py2<66?24'he0e9ee:24'h9cabb7);
  if(glyph2)paint=ink2;
  if(!d2)paint=0;
 end
 always @(posedge clk or negedge rst_n)if(!rst_n)begin px<=0;py<=0;d1<=0;g1<=0;base1<=0;ink1<=0;gx1<=0;text1<=0;rgb<=0;end
 else begin px<=x;py<=y;d1<=de;g1<=guide;base1<=base;ink1<=ink;gx1<=gx;text1<=text_on;rgb<=paint;end
 always @(posedge clk or negedge rst_n)if(!rst_n)begin px2<=0;py2<=0;d2<=0;g2<=0;base2<=0;ink2<=0;static2<=0;glyph2<=0;key2<=0;dark2<=0;gap2<=0;xy2<=0;height2<=0;end
 else begin px2<=px;py2<=py;d2<=d1;g2<=g1;base2<=base1;ink2<=ink1;
  static2<=static_bits[31-px[4:0]];glyph2<=text1&&glyph_bits[15-gx1];
  key2<=s[662]&&|(s[607:596]&xmap[11:0]);dark2<=|xmap[11:0];gap2<=g1?xmap[12]:xmap[19];xy2<=xy_rd_data;height2<=fh*16'd198;
 end
endmodule

