`timescale 1ns/1ps
module lcd03_render(input wire clk,input wire [15:0] x,y,input wire [79:0] s,output wire [15:0] rgb);
 localparam BG=16'h0862,FG=16'he75d,MUTED=16'h7c51,KEY=16'h8dd5,
 TRACK=16'h2145,VOL=16'hccd5,FX=16'hcd71,BLUE=16'hb63b,SEL=16'h1946;
 reg [7:0] code;reg [3:0] row,col;reg text_on;
 reg [15:0] base,ink;
 reg [255:0] str;integer len,startx,starty,scale,width,index,i;
 wire [8:0] dx=x[8:0]-startx[8:0],dy=y[8:0]-starty[8:0];
 reg [7:0] digit;
 function [7:0] pct;input [6:0] v;input integer n;
 begin case(n)
  0:pct=(v==100)?"1":" ";1:pct=(v>=10)?8'd48+v/10%10:" ";
  2:pct=8'd48+v%10;default:pct="%";endcase end endfunction
 function [255:0] tone_name;input [2:0] n;
 begin case(n)0:tone_name="Square";1:tone_name="Triangle";2:tone_name="Xylophone";
  3:tone_name="Piano";4:tone_name="Organ";5:tone_name="Custom";7:tone_name="Guitar";default:tone_name="Unknown";endcase end endfunction
 function integer tone_len;input [2:0] n;
 begin case(n)0:tone_len=6;1:tone_len=8;2:tone_len=9;3:tone_len=5;4:tone_len=5;5:tone_len=6;7:tone_len=6;default:tone_len=7;endcase end endfunction
 always @*begin
  code=32;row=0;col=0;text_on=0;base=BG;ink=FG;str=0;len=0;startx=0;starty=0;scale=1;width=8;index=0;digit=32;i=0;
  if(y>=120 && y<=136 && x>=18 && x<222)begin
   i=(x-18)/17;
   if(i<12 && (x-18)%17<13)base=s[25+i]?KEY:TRACK;
  end
  if(y>=285 && y<=285 && x>=18 && x<222)base=TRACK;
  if(s[66] && y>=145 && y<=171 && x>=12 && x<228)begin base=SEL;ink=BLUE;end
  if(s[67] && y>=176 && y<=202 && x>=12 && x<228)begin base=SEL;ink=BLUE;end
  if(s[68] && y>=207 && y<=249 && x>=12 && x<228)begin base=SEL;ink=BLUE;end
  if(s[69] && y>=253 && y<=279 && x>=12 && x<228)begin base=SEL;ink=BLUE;end
  if(x>=12 && x<=13 && ((s[66]&&y>=150&&y<=166)||(s[67]&&y>=181&&y<=197)||
     (s[68]&&y>=212&&y<=228)||(s[69]&&y>=258&&y<=274)))base=BLUE;
  if(s[0])begin
   if(y>=20 && y<68)begin
    str=s[9]?{s[8:1],8'h23}:s[8:1];len=s[9]?2:1;
    startx=s[9]?82:94;starty=20;scale=3;
   end
   if(y>=40 && y<72 && x>=146 && x<162)begin str=s[17:10];len=1;startx=146;starty=40;scale=2;end
   if(y>=74 && y<90)begin
    if(x<150)begin str="VOLUME";len=6;startx=24;starty=74;ink=MUTED;end
    else begin index=(x-184)/8;if(x>=184 && x<216)begin code=pct(s[24:18],index);text_on=1;row=y-74;col=(x-184)%8;ink=MUTED;end end
   end
   if(y>=93 && y<=100 && x>=24 && x<216)base=((x-24)*100<s[24:18]*192)?VOL:16'h1082;
  end else if(y>=32 && y<64)begin str="play me!";len=8;startx=56;starty=32;scale=2;end
  if(y>=150 && y<166)begin
   starty=150;if(x<112)begin str="Tone:";len=5;startx=22;if(!s[66])ink=MUTED;end
   else begin str=tone_name(s[39:37]);len=tone_len(s[39:37]);startx=218-len*8;end
  end
  if(y>=181 && y<197)begin
   starty=181;if(x<112)begin str="Octave:";len=7;startx=22;if(!s[67])ink=MUTED;end
   else begin str=s[47:40];len=1;startx=210;end
  end
  if(y>=212 && y<228)begin
   starty=212;if(x<96)begin str="Effect:";len=7;startx=22;if(!s[68])ink=MUTED;end
   else begin
    case(s[49:48])0:begin str="Bypass";len=6;end 1:begin str="Delay";len=5;end
     2:begin str="Reverb";len=6;end 3:begin str="Chorus";len=6;end endcase
    startx=134;
    if(x>=186 && x<218)begin index=(x-186)/8;code=pct(s[56:50],index);text_on=1;row=y-212;col=(x-186)%8;end
   end
  end
  if(y>=236 && y<=243 && x>=24 && x<216)base=((x-24)*100<s[56:50]*192)?FX:TRACK;
  if(y>=258 && y<274)begin
   starty=258;if(x<116)begin str="Expression:";len=11;startx=22;if(!s[69])ink=MUTED;end
   else begin str=s[57]?"Vibrato":"Off";len=s[57]?7:3;startx=218-len*8;end
  end
  // Chinese footer uses 12-pixel characters; ASCII prefix uses 8 pixels.
  if(y>=294 && y<310)begin
   ink=MUTED;len=0;
   if(x>=14 && x<46)begin code=(32'h48444d49>>((3-(x-14)/8)*8));col=(x-14)%8;text_on=1;end
   if(x>=50 && x<110)begin
    index=(x-50)/12;col=(x-50)%12;text_on=1;
    if(!s[59])case(index)0:code=140;1:code=141;2:code=142;default:code=32;endcase
    else if(s[58])case(index)0:code=132;1:code=133;2:code=134;3:code=130;default:code=131;endcase
    else case(index)0:code=128;1:code=129;2:code=130;3:code=131;default:code=32;endcase
   end
   if(x>=126 && x<186)begin index=(x-126)/12;code=135+index;col=(x-126)%12;text_on=1;end
   if(x>=194 && x<210)begin code=8'd48+((x<202)?s[65:60]/10:s[65:60]%10);col=(x-194)%8;text_on=1;end
   row=y-294;
  end
  if(len>0 && x>=startx && x<startx+len*8*scale && y>=starty && y<starty+16*scale)begin
   if(scale==3)begin index=dx/9'd24;row=dy/9'd3;col=(dx/9'd3)%8;end
   else if(scale==2)begin index=dx>>4;row=dy>>1;col=(dx>>1)%8;end
   else begin index=dx>>3;row=dy;col=dx%8;end
   code=str>>((len-1-index)*8);text_on=1;
  end
 end
 reg [7:0] code_q;reg [3:0] row_q,col_q;reg on_q;reg [15:0] base_q,ink_q;
 always @(posedge clk)begin code_q<=code;row_q<=row;col_q<=col;on_q<=text_on;base_q<=base;ink_q<=ink;end
 wire [11:0] bits;
 lcd03_font font(.code(code_q),.row(row_q),.bits(bits));
 assign rgb=(on_q && bits[11-col_q])?ink_q:base_q;
endmodule
