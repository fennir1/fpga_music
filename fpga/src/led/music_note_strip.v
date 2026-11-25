`timescale 1ns/1ps
// ============================================================================
// music_note_strip.v -- 12 键灯带取色 + 板载状态灯
// Integrated from fennir1/fpga_music/RGB灯带/note_strip.v.
//
// 像素布局（像素 0 是板载 U15；外接灯带第 1 颗是像素 1）：
//
//     上排（5 个黑键，右→左）  C#  D#      F#  G#  A#
//     下排（7 个白键，左→右）  C   D   E   F   G   A   B
//
//   像素 1..7  = 下排，左→右：C D E F G A B
//   像素 8..12 = 上排，右→左：A# G# F# D# C#
//
// 灯带在右端折返接上排，所以上排是反的。多余的 3 颗灯珠已剪掉，
// TRAIL_PIXELS 必须保持 0，否则 PIXELS 会比实际灯珠多。
//
// 键号 k 是半音顺序（0..11 = C C# D D# E F F# G G# A A# B），
// 不是面板从左到右的顺序，所以 PIX_MAP 必须把每个键指到它在面板
// 位置上那颗灯，不能直接用恒等映射。
//
// 颜色：游戏提示键为黄，自动播放提示键为蓝，手动按键为绿。
// guide 模式下手指按下的键不叠加显示。
// ============================================================================
module music_note_strip #(
    parameter integer REFRESH_CYCLES=250000,
    parameter integer LEDS_PER_KEY=1,
    parameter integer TRAIL_PIXELS=0,
    parameter [7:0] LEVEL=8'd8,
    // 键 -> 灯带像素偏移（0..11），每 4 位一个键，键 0 在最低位。
    // 键:   0=C   1=C#  2=D   3=D#  4=E   5=F   6=F#  7=G   8=G#  9=A  10=A# 11=B
    // 像素: 0     11    1     10    2     3     9     4     8     5    7     6
    parameter [47:0] PIX_MAP=48'h67584932A1B0
)(
    input wire clk,rst_n,guide_mode,
    input wire [11:0] live_keys,guide_keys,
    input wire [23:0] status_grb,
    output wire pin,
    input wire game_mode,practice_mode,
    input wire [11:0] feedback_mask,input wire [1:0] feedback
);
    localparam integer PIXELS=1+12*LEDS_PER_KEY+TRAIL_PIXELS;
    localparam integer WIDTH=PIXELS*24;
    localparam integer COUNT_W=(REFRESH_CYCLES>1)?$clog2(REFRESH_CYCLES):1;
    reg mode_q, game_q,practice_q;
    reg [11:0] feedback_mask_q;reg [1:0] feedback_q;
    reg [11:0] live_q,guide_q;
    reg [23:0] status_q;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin mode_q<=0;game_q<=0;live_q<=0;guide_q<=0;status_q<=0;practice_q<=0;feedback_mask_q<=0;feedback_q<=0;end
        else begin
            mode_q<=guide_mode;
            game_q<=game_mode;practice_q<=practice_mode;
            feedback_mask_q<=feedback_mask;feedback_q<=feedback;
            live_q<=live_keys;
            guide_q<=guide_keys;
            status_q<=status_grb;
        end
    end
    wire [11:0] shown=mode_q?guide_q:live_q;
    wire [23:0] guide_color = practice_q ? (game_q ? {LEVEL>>1,LEVEL,8'd0} : {LEVEL,LEVEL,8'd0}) : {16'd0,LEVEL};
    wire [WIDTH-1:0] colors_d;
    assign colors_d[WIDTH-1 -:24]=status_q;
    genvar k,j,t;
    generate
        for(k=0;k<12;k=k+1)begin:g_key
            wire feedback_on=practice_q && feedback_mask_q[k] && feedback_q!=0;
            // A new same-key target takes priority over old feedback.
            wire [23:0] color=(feedback_on && !game_q && feedback_q!=1) ? {8'd0,LEVEL,8'd0} :
                (mode_q && guide_q[k]) ? guide_color :
                feedback_on ? (feedback_q==1 ? {LEVEL,16'd0} : {8'd0,LEVEL,8'd0}) :
                (!shown[k] ? 24'd0 : mode_q ? guide_color : {LEVEL,16'd0});
            localparam integer GROUP=(PIX_MAP>>(k*4))&48'hf;
            for(j=0;j<LEDS_PER_KEY;j=j+1)begin:g_segment
                localparam integer PIXEL=1+GROUP*LEDS_PER_KEY+j;
                assign colors_d[WIDTH-1-PIXEL*24 -:24]=color;
            end
        end
        for(t=0;t<TRAIL_PIXELS;t=t+1)begin:g_tail
            assign colors_d[WIDTH-1-(1+12*LEDS_PER_KEY+t)*24 -:24]=24'd0;
        end
    endgenerate
    // Independent parallel pixel colors terminate at this registered frame.
    reg [WIDTH-1:0] colors_q;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)colors_q<=0;else colors_q<=colors_d;
    reg [COUNT_W-1:0] refresh;
    reg pending;
    wire ready;
    wire start=ready && pending;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin refresh<=0;pending<=1;end
        else begin
            if(start)pending<=0;
            if(refresh==REFRESH_CYCLES-1)begin refresh<=0;pending<=1;end
            else refresh<=refresh+1'b1;
        end
    end
    music_argb_ws2812 #(.PIXELS(PIXELS)) tx(
        .clk(clk),.rst_n(rst_n),.start(start),.colors(colors_q),.ready(ready),.pin(pin));
`ifndef SYNTHESIS
    integer a,b;
    initial begin
        if(REFRESH_CYCLES<1 || LEDS_PER_KEY<1 || TRAIL_PIXELS<0)$fatal(1,"Invalid strip geometry/refresh");
        for(a=0;a<12;a=a+1)begin
            if(((PIX_MAP>>(a*4))&48'hf)>11)$fatal(1,"PIX_MAP range");
            for(b=0;b<a;b=b+1)
                if(((PIX_MAP>>(a*4))&48'hf)==((PIX_MAP>>(b*4))&48'hf))$fatal(1,"PIX_MAP duplicate");
        end
    end
`endif
endmodule

