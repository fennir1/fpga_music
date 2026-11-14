`timescale 1ns/1ps
// Passive 1024-point Hann/radix-2 DIT FFT. Input PCM16; internal Q16.2,
// each stage scales by 1/2. Busy/ack waiting drops observation samples only.
module fft_spectrum(input wire clk,rst_n,sample_valid,
    input wire signed [15:0] sample,input wire ack_toggle,
    output reg result_toggle,output reg [255:0] result);
    localparam [4:0] COLLECT=0,RA=1,LA=2,RB=3,LB=4,MUL_DIRECT=5,
        MUL_CROSS=6,ROT=7,WA=8,WB=9,ADV=10,SR=11,SL=12,SM=13,SS=14,
        PUB=15,WAIT_ACK=16;
    reg [4:0] state;
    reg [3:0] stage;
    reg [9:0] count,base,offset,half,scan_index;
    reg [4:0] band;
    reg full,ack_meta,ack_sync;
    reg win_v1,win_v2;reg [9:0] addr1,addr2;
    reg signed [15:0] raw;
    reg signed [31:0] window_product;
    wire accept=(state==COLLECT)&&!full&&sample_valid;
    wire [15:0] window_coefficient;
    wire [31:0] twiddle;
    wire [8:0] twiddle_index=offset << (9-stage);
    fft_hann_rom window_rom(.clk(clk),.addr(count),.q(window_coefficient));
    fft_twiddle_rom twiddle_rom(.clk(clk),.addr(twiddle_index),.q(twiddle));
    function [9:0] reverse10;input [9:0] a;integer k;
        begin for(k=0;k<10;k=k+1)reverse10[k]=a[9-k];end
    endfunction
    // Exclusive upper boundary for each frequency group, DC/Nyquist excluded.
    function [9:0] upper_bin;input [4:0] b;
        begin case(b)
        0:upper_bin=2;1:upper_bin=3;2:upper_bin=4;3:upper_bin=5;
        4:upper_bin=6;5:upper_bin=7;6:upper_bin=8;7:upper_bin=9;
        8:upper_bin=10;9:upper_bin=12;10:upper_bin=14;11:upper_bin=16;
        12:upper_bin=19;13:upper_bin=23;14:upper_bin=27;15:upper_bin=32;
        16:upper_bin=38;17:upper_bin=45;18:upper_bin=54;19:upper_bin=64;
        20:upper_bin=76;21:upper_bin=91;22:upper_bin=108;23:upper_bin=128;
        24:upper_bin=152;25:upper_bin=181;26:upper_bin=215;27:upper_bin=256;
        28:upper_bin=304;29:upper_bin=362;30:upper_bin=431;default:upper_bin=512;
        endcase end
    endfunction
    function [7:0] log_height;input [36:0] power;
        integer k,lead,h;reg [36:0] shifted;
        begin
            lead=0;for(k=0;k<37;k=k+1)if(power[k])lead=k;
            shifted=(lead>=3)?(power>>(lead-3)):0;
            h=(lead-6)*8+{29'd0,shifted[2:0]};
            if(power==0||lead<6)log_height=0;
            else if(h>192)log_height=192;else log_height=h;
        end
    endfunction
    reg signed [17:0] ar,ai,br,bi;
    reg signed [17:0] factor_re,factor_im;
    reg signed [35:0] product_re,product_im;
    reg signed [33:0] direct_re,direct_im;
    reg signed [18:0] tr,ti;
    wire signed [34:0] rotation_re={direct_re[33],direct_re}-{direct_im[33],direct_im};
    wire signed [34:0] rotation_im={product_re[33],product_re[33:0]}+
                                   {product_im[33],product_im[33:0]};
    wire signed [19:0] sum_re=$signed(ar)+$signed(tr),sum_im=$signed(ai)+$signed(ti);
    wire signed [19:0] dif_re=$signed(ar)-$signed(tr),dif_im=$signed(ai)-$signed(ti);
    wire signed [17:0] win_sample=window_product>>>13;
    reg ram_we,ram_re;reg [9:0] ram_addr;reg [35:0] ram_wd;wire [35:0] ram_q;
    fft_work_ram storage(clk,ram_we,ram_re,ram_addr,ram_wd,ram_q);
    always @*begin
        ram_we=0;ram_re=0;ram_addr=0;ram_wd=0;
        case(state)
        COLLECT:begin ram_we=win_v2;ram_addr=addr2;ram_wd={win_sample,18'd0};end
        RA:begin ram_re=1;ram_addr=base+offset;end
        RB:begin ram_re=1;ram_addr=base+offset+half;end
        WA:begin ram_we=1;ram_addr=base+offset;ram_wd={sum_re[18:1],sum_im[18:1]};end
        WB:begin ram_we=1;ram_addr=base+offset+half;ram_wd={dif_re[18:1],dif_im[18:1]};end
        SR:begin ram_re=1;ram_addr=scan_index;end
        endcase
    end
    reg [36:0] max_power;
    wire [36:0] power={1'b0,product_re}+{1'b0,product_im};
    wire [36:0] band_peak=(power>max_power)?power:max_power;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=COLLECT;stage<=0;count<=0;base<=0;offset<=0;half<=1;scan_index<=1;
            band<=0;full<=0;ack_meta<=0;ack_sync<=0;result_toggle<=0;result<=0;
            win_v1<=0;win_v2<=0;addr1<=0;addr2<=0;raw<=0;window_product<=0;
            ar<=0;ai<=0;br<=0;bi<=0;factor_re<=0;factor_im<=0;
            product_re<=0;product_im<=0;direct_re<=0;direct_im<=0;tr<=0;ti<=0;
            max_power<=0;
        end else begin
            ack_meta<=ack_toggle;ack_sync<=ack_meta;
            win_v1<=accept;win_v2<=win_v1;
            if(accept)begin
                raw<=sample;addr1<=reverse10(count);count<=count+1'b1;
                if(count==1023)full<=1;
            end
            if(win_v1)begin window_product<=raw*$signed(window_coefficient);addr2<=addr1;end
            // Direct, cross, and magnitude products use the same two lanes.
            if(state==MUL_DIRECT || state==MUL_CROSS || state==SM) begin
                product_re<=br*factor_re;
                product_im<=bi*factor_im;
            end
            case(state)
            COLLECT:if(win_v2&&addr2==1023)begin stage<=0;base<=0;offset<=0;half<=1;state<=RA;end
            RA:state<=LA;
            LA:begin ar<=ram_q[35:18];ai<=ram_q[17:0];state<=RB;end
            RB:state<=LB;
            LB:begin
                br<=ram_q[35:18];bi<=ram_q[17:0];
                factor_re<={{2{twiddle[31]}},twiddle[31:16]};
                factor_im<={{2{twiddle[15]}},twiddle[15:0]};
                state<=MUL_DIRECT;
            end
            MUL_DIRECT:begin
                // The multipliers use the old factors at this edge.
                factor_re<=factor_im;
                factor_im<=factor_re;
                state<=MUL_CROSS;
            end
            MUL_CROSS:begin
                direct_re<=product_re[33:0];
                direct_im<=product_im[33:0];
                state<=ROT;
            end
            ROT:begin tr<=rotation_re>>>15;ti<=rotation_im>>>15;state<=WA;end
            WA:state<=WB;
            WB:state<=ADV;
            ADV:begin
                if(offset==half-1)begin
                    offset<=0;
                    if({1'b0,base}+({1'b0,half}<<1)>=1024)begin
                        base<=0;
                        if(stage==9)begin scan_index<=1;band<=0;max_power<=0;state<=SR;end
                        else begin stage<=stage+1'b1;half<=half<<1;state<=RA;end
                    end else begin base<=base+(half<<1);state<=RA;end
                end else begin offset<=offset+1'b1;state<=RA;end
            end
            SR:state<=SL;
            SL:begin
                br<=ram_q[35:18];bi<=ram_q[17:0];
                factor_re<=ram_q[35:18];factor_im<=ram_q[17:0];
                state<=SM;
            end
            SM:state<=SS;
            SS:begin
                if(scan_index==upper_bin(band)-1)begin
                    result[band*8+:8]<=log_height(band_peak);band<=band+1'b1;max_power<=0;
                end else max_power<=band_peak;
                if(scan_index==511)state<=PUB;else begin scan_index<=scan_index+1'b1;state<=SR;end
            end
            PUB:begin result_toggle<=~result_toggle;state<=WAIT_ACK;end
            WAIT_ACK:if(ack_sync==result_toggle)begin count<=0;full<=0;state<=COLLECT;end
            endcase
        end
    end
endmodule


