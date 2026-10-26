`timescale 1ns/1ps
// audio_reverb.v -- 单声道Schroeder型混响湿声，可综合Verilog-2001。
// 四路不同长度的低通反馈梳状滤波器，平均后串联两级真正的全通滤波器。
// 复用一块18位同步RAM，分时计算；无预录音频、无干声混合、无按钮/ADC。
// 默认参数用于48kHz音频，听感待上板/试听调节，不代表实测房间模型。
//
// Accepted-sample equations (all Q8 divisions truncate toward zero):
//   c_i = comb_history_i[n-C_i]
//   l_i = ((256-DAMP)*c_i + DAMP*previous_l_i)/256
//   comb_history_i[n] = ((256-FB)*input[n] + FB*l_i)/256
//   a = trunc_zero((c_0+c_1+c_2+c_3)/4)
// Each allpass stage: d=history[n-A], v=a+G*d/256,
//                    y=d-G*v/256, history[n]=v.
// Exact real-arithmetic transfer is (-g+z^-A)/(1-g*z^-A).
// Fixed-point internal writes saturate to 18-bit; final wet output to 16-bit.
// A sticky clipped flag reports either internal or final saturation.
// Normalized comb input/feedback weights reserve headroom. Allpass transients
// may still exceed 16-bit: use clipped during integration/listening calibration.
//
// STREAM: same ports as audio_delay plus clipped. Inputs synchronous to clk.
// ready means enabled/initialized; accepts only valid && ready && !busy.
// Fixed output latency 18 clk after acceptance; minimum input gap 19 clk.
// Over-fast valid pulses are dropped, sticky overrun is set. At 50MHz/48kHz
// one sample is normally ~1041/1042 clk apart. No new sample clock is generated.
// sample_out is WET ONLY. Future audio_effects must align dry/mode/gains to valid.
//
// LIFECYCLE: clear/disable cancels any in-flight result/write and invalidates
// history. Disabled RAM is untouched. Enable after invalidation zeroes the RAM,
// one address/clk, TOTAL_SAMPLES clocks. No input accepted on the final clear
// write. All LP/filter registers reset too. RAM itself has no array reset.
// clear is synchronous high; holding high delays scanning until released.
// clear/global reset clear sticky overrun+clipped; disable preserves them.
// Future wrapper: enable=(effect_mode==2), clear=mode_changed && effect_mode==2;
// selected ready feeds effect_control. Preserve dry audio while wet is unready.
module audio_reverb #(
    parameter integer COMB0_SAMPLES=1423,
    parameter integer COMB1_SAMPLES=1559,
    parameter integer COMB2_SAMPLES=1747,
    parameter integer COMB3_SAMPLES=1999,
    parameter integer ALLPASS0_SAMPLES=149,
    parameter integer ALLPASS1_SAMPLES=211,
    parameter integer FEEDBACK_Q8=192,
    parameter integer DAMPING_Q8=128,
    parameter integer ALLPASS_Q8=128
)(
    input wire clk,rst_n,
    input wire enable,clear,
    input wire signed [15:0] sample_in,
    input wire sample_valid_in,
    output reg signed [15:0] sample_out,
    output reg sample_valid_out,
    output wire ready,busy,
    output reg overrun,clipped
);
    function integer clog2;
        input integer value;
        integer n;
        begin
            n=value-1; clog2=0;
            while(n>0) begin n=n>>1; clog2=clog2+1; end
            if(clog2<1) clog2=1;
        end
    endfunction
    localparam integer B1=COMB0_SAMPLES;
    localparam integer B2=B1+COMB1_SAMPLES;
    localparam integer B3=B2+COMB2_SAMPLES;
    localparam integer B4=B3+COMB3_SAMPLES;
    localparam integer B5=B4+ALLPASS0_SAMPLES;
    localparam integer TOTAL_SAMPLES=B5+ALLPASS1_SAMPLES;
    localparam integer AW=clog2(TOTAL_SAMPLES);
    localparam [AW-1:0] BASE1=B1,BASE2=B2,BASE3=B3,BASE4=B4,BASE5=B5;
    localparam [AW-1:0] END0=B1-1,END1=B2-1,END2=B3-1,
                             END3=B4-1,END4=B5-1,LAST=TOTAL_SAMPLES-1;
    localparam signed [9:0] FB=FEEDBACK_Q8,IN_GAIN=256-FEEDBACK_Q8;
    localparam signed [9:0] DAMP=DAMPING_Q8,LP_GAIN=256-DAMPING_Q8;
    localparam signed [9:0] AP=ALLPASS_Q8;
    localparam [2:0] IDLE=0,C_READ=1,C_FILTER=2,C_WRITE=3,
                             A_READ=4,A_VALUE=5,A_WRITE=6;
    reg [2:0] state;
    reg clearing;
    reg [AW-1:0] clear_addr,p0,p1,p2,p3,p4,p5;
    reg [1:0] line_index;
    reg signed [15:0] input_latched;
    reg signed [17:0] lp0,lp1,lp2,lp3,lp_candidate;
    reg signed [19:0] comb_sum;
    reg signed [17:0] stage_input,ap_store;
    reg [17:0] history [0:TOTAL_SAMPLES-1];
    reg signed [17:0] read_sample;
    reg [AW-1:0] comb_addr;
    reg signed [17:0] old_lp;

    always @* begin
        case(line_index)
            2'd0: begin comb_addr=p0; old_lp=lp0; end
            2'd1: begin comb_addr=p1; old_lp=lp1; end
            2'd2: begin comb_addr=p2; old_lp=lp2; end
            default: begin comb_addr=p3; old_lp=lp3; end
        endcase
    end
    assign ready=rst_n && enable && !clear && !clearing;
    assign busy=(state!=IDLE);
    wire accept_sample=sample_valid_in && ready && !busy;

    function signed [28:0] q8;
        input signed [28:0] value;
        begin q8=(value<0) ? ((value+29'sd255) >>> 8) : (value >>> 8); end
    endfunction
    function [17:0] sat18;
        input signed [28:0] value;
        begin
            if(value>29'sd131071) sat18=18'h1ffff;
            else if(value < -29'sd131072) sat18=18'h20000;
            else sat18=value[17:0];
        end
    endfunction
    function outside18;
        input signed [28:0] value;
        begin outside18=(value>29'sd131071 || value < -29'sd131072); end
    endfunction
    function [15:0] sat16;
        input signed [28:0] value;
        begin
            if(value>29'sd32767) sat16=16'h7fff;
            else if(value < -29'sd32768) sat16=16'h8000;
            else sat16=value[15:0];
        end
    endfunction
    function outside16;
        input signed [28:0] value;
        begin outside16=(value>29'sd32767 || value < -29'sd32768); end
    endfunction

    wire signed [27:0] lp_direct=read_sample*LP_GAIN;
    wire signed [27:0] lp_feedback=old_lp*DAMP;
    wire signed [28:0] lp_value=q8({lp_direct[27],lp_direct}+
                                             {lp_feedback[27],lp_feedback});
    wire signed [25:0] comb_direct=input_latched*IN_GAIN;
    wire signed [27:0] comb_feedback=lp_candidate*FB;
    wire signed [28:0] comb_value=q8({{3{comb_direct[25]}},comb_direct}+
                                                   {comb_feedback[27],comb_feedback});
    wire signed [19:0] comb_total=comb_sum+{{2{read_sample[17]}},read_sample};
    wire signed [19:0] average_bias=comb_total[19] ? comb_total+20'sd3 : comb_total;
    wire signed [27:0] ap_read_product=read_sample*AP;
    wire signed [28:0] ap_value={{11{stage_input[17]}},stage_input}+
                                                    q8({ap_read_product[27],ap_read_product});
    wire signed [27:0] ap_store_product=ap_store*AP;
    wire signed [28:0] ap_result={{11{read_sample[17]}},read_sample}-
                                                    q8({ap_store_product[27],ap_store_product});

    wire read_enable=rst_n && enable && !clear && !clearing &&
                                              (state==C_READ || state==A_READ);
    wire [AW-1:0] ap_addr=line_index[0] ? p5 : p4;
    wire [AW-1:0] read_addr=(state==A_READ) ? ap_addr : comb_addr;
    wire write_enable=rst_n && enable && !clear &&
                                      (clearing || state==C_WRITE || state==A_WRITE);
    wire [AW-1:0] write_addr=clearing ? clear_addr :
                                      ((state==A_WRITE) ? ap_addr : comb_addr);
    wire [17:0] write_data=clearing ? 18'd0 :
                                      ((state==C_WRITE) ? sat18(comb_value) : ap_store);
    // Inferred single shared synchronous RAM. No global/whole-array RAM reset.
    always @(posedge clk) begin
        if(write_enable) history[write_addr]<=write_data;
        if(read_enable) read_sample<=history[read_addr];
    end

    task invalidate_history;
        begin
            clearing<=1'b1; clear_addr<=0; state<=IDLE; line_index<=0;
            p0<=0; p1<=BASE1; p2<=BASE2; p3<=BASE3; p4<=BASE4; p5<=BASE5;
            lp0<=0; lp1<=0; lp2<=0; lp3<=0; lp_candidate<=0;
            input_latched<=0; comb_sum<=0; stage_input<=0; ap_store<=0;
            sample_out<=0;
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            invalidate_history;
            sample_valid_out<=1'b0; overrun<=1'b0; clipped<=1'b0;
        end else begin
            sample_valid_out<=1'b0;
            if(clear) begin overrun<=1'b0; clipped<=1'b0; end
            if(!enable || clear) invalidate_history;
            else if(clearing) begin
                if(clear_addr==LAST) begin clearing<=1'b0; clear_addr<=0; end
                else clear_addr<=clear_addr+1'b1;
            end else begin
                if(sample_valid_in && busy) overrun<=1'b1;
                case(state)
                    IDLE: if(accept_sample) begin
                        input_latched<=sample_in; comb_sum<=0;
                        line_index<=0; state<=C_READ;
                    end
                    C_READ: state<=C_FILTER;
                    C_FILTER: begin
                        lp_candidate<=sat18(lp_value);
                        if(outside18(lp_value)) clipped<=1'b1;
                        case(line_index)
                            0:lp0<=sat18(lp_value); 1:lp1<=sat18(lp_value);
                            2:lp2<=sat18(lp_value); 3:lp3<=sat18(lp_value);
                        endcase
                        state<=C_WRITE;
                    end
                    C_WRITE: begin
                        if(outside18(comb_value)) clipped<=1'b1;
                        comb_sum<=comb_total;
                        case(line_index)
                            0: if(p0==END0) p0<=0; else p0<=p0+1'b1;
                            1: if(p1==END1) p1<=BASE1; else p1<=p1+1'b1;
                            2: if(p2==END2) p2<=BASE2; else p2<=p2+1'b1;
                            3: if(p3==END3) p3<=BASE3; else p3<=p3+1'b1;
                        endcase
                        if(line_index==3) begin
                            stage_input<=average_bias[19:2];
                            line_index<=0; state<=A_READ;
                        end else begin line_index<=line_index+1'b1; state<=C_READ; end
                    end
                    A_READ: state<=A_VALUE;
                    A_VALUE: begin
                        ap_store<=sat18(ap_value);
                        if(outside18(ap_value)) clipped<=1'b1;
                        state<=A_WRITE;
                    end
                    A_WRITE: begin
                        if(outside18(ap_result)) clipped<=1'b1;
                        if(!line_index[0]) begin
                            stage_input<=sat18(ap_result); line_index<=1;
                            if(p4==END4) p4<=BASE4; else p4<=p4+1'b1;
                            state<=A_READ;
                        end else begin
                            sample_out<=sat16(ap_result); sample_valid_out<=1'b1;
                            if(outside16(ap_result)) clipped<=1'b1;
                            if(p5==LAST) p5<=BASE5; else p5<=p5+1'b1;
                            state<=IDLE;
                        end
                    end
                    default: invalidate_history;
                endcase
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if(COMB0_SAMPLES<1 || COMB1_SAMPLES<1 || COMB2_SAMPLES<1 ||
           COMB3_SAMPLES<1 || ALLPASS0_SAMPLES<1 || ALLPASS1_SAMPLES<1 ||
           TOTAL_SAMPLES<6 || TOTAL_SAMPLES>65536)
            $fatal(1,"All delay lengths must be positive; total must be 6..65536");
        if(FEEDBACK_Q8<0 || FEEDBACK_Q8>224 ||
           DAMPING_Q8<0 || DAMPING_Q8>224 || ALLPASS_Q8<0 || ALLPASS_Q8>128)
            $fatal(1,"Require FB/DAMP=0..224, ALLPASS=0..128");
    end
`endif
endmodule
