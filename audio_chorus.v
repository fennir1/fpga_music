`timescale 1ns/1ps
// audio_chorus.v -- 双路调制短延迟合唱湿声，可综合Verilog-2001。
// 两个不同速率/相位的三角LFO，Q8小数延迟线性插值，湿声为两路平均。
// 不混干声，不反馈，不读取按钮/推子，不直接驱动DAC。
// 默认48kHz：声部0为15ms +/-2ms、0.6Hz；声部1为23ms +/-3ms、0.9Hz。
// 听感参数尚待试听/上板调整。推子仍由effect_control控制后级干湿比例。
//
// Per ACCEPTED audio sample n (all signed divisions truncate toward zero):
// triangle(p) = p[30:15] in first half-cycle, complemented in second half.
// delay_Q8 = (BASE-DEPTH)*256 + floor(triangle*DEPTH/128).
// d=delay_Q8>>8, f=delay_Q8&255.
// voice = trunc_zero(((256-f)*input[n-d] + f*input[n-d-1])/256).
// wet = trunc_zero((voice0+voice1)/2). The history stores unprocessed input.
// Input-history writes occur on acceptance; pointer advances on output.
// Phases advance ONCE per accepted audio sample, using rounded 32-bit increments.
// SAMPLE_RATE describes that input rate; it does not generate a sample clock.
//
// STREAM: same common wet-engine interface as reverb. clk normally 50MHz.
// Accept only sample_valid_in && ready && !busy. Output exactly7 clk later;
// minimum accepted-input gap8 clk. Busy-time samples dropped, overrun sticky.
// ready means enabled/initialized, independent of busy. No queuing/backpressure
// retries are performed. At 48kHz/50MHz the normal gap is ~1041/1042 clk.
//
// LIFECYCLE: reset/clear/disable invalidate all history and reset both LFOs.
// After enable, BUFFER_SAMPLES clocked writes clear RAM before ready rises.
// No input accepted on the last clearing-write edge. No RAM accesses disabled.
// clear is synchronous high; held clear delays scanning until released.
// clear/disable cancels any in-flight output; prior accepted history writes are
// discarded by full reinitialization. clear/reset clear overrun+clipped;
// disable alone preserves diagnostics. RAM itself has no array/async reset.
// clipped is defensive: convex interpolation/averaging cannot clip valid16-bit
// inputs with legal parameters. Zero remains zero, including signed tiny values.
//
// Future wrapper: enable=(effect_mode==3), clear=mode_changed && effect_mode==3;
// feed selected ready to effect_control, align dry/mode/gains to7-clk wet valid.
// Preserve dry output while wet is disabled/unready. Keep valid audio flowing
// (zeros during silence) so modulation and short tails continue naturally.
module audio_chorus #(
    parameter integer BUFFER_SAMPLES=2048,
    parameter integer SAMPLE_RATE=48000,
    parameter integer BASE0_SAMPLES=720,
    parameter integer DEPTH0_SAMPLES=96,
    parameter integer BASE1_SAMPLES=1104,
    parameter integer DEPTH1_SAMPLES=144,
    parameter integer LFO0_MILLIHZ=600,
    parameter integer LFO1_MILLIHZ=900,
    parameter [31:0] PHASE0_INIT=32'h00000000,
    parameter [31:0] PHASE1_INIT=32'h40000000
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
    localparam integer AW=clog2(BUFFER_SAMPLES);
    localparam [AW-1:0] LAST=BUFFER_SAMPLES-1;
    localparam [63:0] DENOM=64'd1000*SAMPLE_RATE;
    localparam [63:0] STEP0_CALC=(64'd4294967296*LFO0_MILLIHZ+(DENOM>>1))/DENOM;
    localparam [63:0] STEP1_CALC=(64'd4294967296*LFO1_MILLIHZ+(DENOM>>1))/DENOM;
    localparam [31:0] STEP0=STEP0_CALC[31:0],STEP1=STEP1_CALC[31:0];
    localparam [31:0] MIN0_Q8=(BASE0_SAMPLES-DEPTH0_SAMPLES)*256;
    localparam [31:0] MIN1_Q8=(BASE1_SAMPLES-DEPTH1_SAMPLES)*256;
    localparam [2:0] IDLE=0,R0A=1,R0B=2,MIX0=3,R1A=4,R1B=5,MIX1=6,OUTPUT=7;

    reg [2:0] state;
    reg clearing;
    reg [AW-1:0] clear_addr,write_ptr,addr0,addr1;
    reg [31:0] phase0,phase1;
    reg [7:0] fraction0,fraction1;
    reg signed [15:0] tap_a,voice0,voice1;
    reg [15:0] history[0:BUFFER_SAMPLES-1];
    reg signed [15:0] read_sample;
    reg [AW-1:0] read_addr;
    wire [15:0] triangle0=phase0[31] ? ~phase0[30:15] : phase0[30:15];
    wire [15:0] triangle1=phase1[31] ? ~phase1[30:15] : phase1[30:15];
    wire [31:0] mod_product0={16'd0,triangle0}*DEPTH0_SAMPLES;
    wire [31:0] mod_product1={16'd0,triangle1}*DEPTH1_SAMPLES;
    wire [31:0] delay0_q8=MIN0_Q8+(mod_product0>>7);
    wire [31:0] delay1_q8=MIN1_Q8+(mod_product1>>7);
    wire [AW-1:0] delay0_integer=delay0_q8[8 +: AW];
    wire [AW-1:0] delay1_integer=delay1_q8[8 +: AW];

    assign ready=rst_n && enable && !clear && !clearing;
    assign busy=(state!=IDLE);
    wire accept_sample=sample_valid_in && ready && !busy;
    wire [7:0] fraction=(state==MIX0) ? fraction0 : fraction1;
    // Algebraically identical to weighted interpolation, one shared multiplier.
    wire signed [16:0] tap_delta={read_sample[15],read_sample}-{tap_a[15],tap_a};
    wire signed [8:0] fraction_signed={1'b0,fraction};
    wire signed [25:0] delta_product=tap_delta*fraction_signed;
    wire signed [26:0] interpolation_sum={{3{tap_a[15]}},tap_a,8'd0}+
                                                        {delta_product[25],delta_product};
    wire signed [26:0] interpolation_bias=interpolation_sum[26] ?
                                            interpolation_sum+27'sd255 : interpolation_sum;
    wire signed [26:0] interpolated=interpolation_bias >>> 8;
    wire signed [16:0] voice_sum={voice0[15],voice0}+{voice1[15],voice1};
    wire signed [16:0] average_bias=voice_sum[16] ? voice_sum+17'sd1 : voice_sum;

    function [15:0] sat16;
        input signed [26:0] value;
        begin
            if(value>27'sd32767) sat16=16'h7fff;
            else if(value < -27'sd32768) sat16=16'h8000;
            else sat16=value[15:0];
        end
    endfunction
    function outside16;
        input signed [26:0] value;
        begin outside16=(value>27'sd32767 || value < -27'sd32768); end
    endfunction

    always @* begin
        case(state)
            R0A:read_addr=addr0;
            R0B:read_addr=addr0-1'b1;
            R1A:read_addr=addr1;
            R1B:read_addr=addr1-1'b1;
            default:read_addr=0;
        endcase
    end
    wire read_enable=rst_n && enable && !clear && !clearing &&
                              (state==R0A || state==R0B || state==R1A || state==R1B);
    wire write_enable=rst_n && enable && !clear && (clearing || accept_sample);
    wire [AW-1:0] write_addr=clearing ? clear_addr : write_ptr;
    wire [15:0] write_data=clearing ? 16'd0 : sample_in;
    // Single synchronous RAM; no async or whole-array storage reset.
    always @(posedge clk) begin
        if(write_enable) history[write_addr]<=write_data;
        if(read_enable) read_sample<=history[read_addr];
    end

    task invalidate_history;
        begin
            clearing<=1'b1; clear_addr<=0; write_ptr<=0; state<=IDLE;
            phase0<=PHASE0_INIT; phase1<=PHASE1_INIT;
            addr0<=0; addr1<=0; fraction0<=0; fraction1<=0;
            tap_a<=0; voice0<=0; voice1<=0; sample_out<=0;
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
                        addr0<=write_ptr-delay0_integer;
                        addr1<=write_ptr-delay1_integer;
                        fraction0<=delay0_q8[7:0]; fraction1<=delay1_q8[7:0];
                        phase0<=phase0+STEP0; phase1<=phase1+STEP1;
                        state<=R0A;
                    end
                    R0A:state<=R0B;
                    R0B:begin tap_a<=read_sample; state<=MIX0; end
                    MIX0:begin
                        voice0<=sat16(interpolated);
                        if(outside16(interpolated)) clipped<=1'b1;
                        state<=R1A;
                    end
                    R1A:state<=R1B;
                    R1B:begin tap_a<=read_sample; state<=MIX1; end
                    MIX1:begin
                        voice1<=sat16(interpolated);
                        if(outside16(interpolated)) clipped<=1'b1;
                        state<=OUTPUT;
                    end
                    OUTPUT:begin
                        sample_out<=average_bias[16:1]; sample_valid_out<=1'b1;
                        write_ptr<=write_ptr+1'b1; state<=IDLE;
                    end
                    default:invalidate_history;
                endcase
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if(BUFFER_SAMPLES<4 || BUFFER_SAMPLES>65536 ||
           (BUFFER_SAMPLES & (BUFFER_SAMPLES-1))!=0)
            $fatal(1,"BUFFER_SAMPLES must be a power of two in 4..65536");
        if(SAMPLE_RATE<8000 || SAMPLE_RATE>192000 ||
           LFO0_MILLIHZ<0 || LFO0_MILLIHZ>5000 || LFO1_MILLIHZ<0 || LFO1_MILLIHZ>5000)
            $fatal(1,"Require SAMPLE_RATE=8000..192000, LFO=0..5000mHz");
        if(DEPTH0_SAMPLES<0 || DEPTH1_SAMPLES<0 ||
           DEPTH0_SAMPLES>BUFFER_SAMPLES || DEPTH1_SAMPLES>BUFFER_SAMPLES ||
           BASE0_SAMPLES<1 || BASE1_SAMPLES<1 ||
           BASE0_SAMPLES>BUFFER_SAMPLES || BASE1_SAMPLES>BUFFER_SAMPLES ||
           BASE0_SAMPLES-DEPTH0_SAMPLES<1 || BASE1_SAMPLES-DEPTH1_SAMPLES<1 ||
           BASE0_SAMPLES+DEPTH0_SAMPLES+1>=BUFFER_SAMPLES ||
           BASE1_SAMPLES+DEPTH1_SAMPLES+1>=BUFFER_SAMPLES)
            $fatal(1,"Delay must stay >=1 sample; max delay+1 must be < buffer");
    end
`endif
endmodule
