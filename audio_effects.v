`timescale 1ns/1ps
// audio_effects.v -- 效果器统一封装：控制、三个湿声引擎、干湿混合与对齐。
// 所有输入同步到clk（当前50MHz），16位单声道，持续有效音频流（当前48kHz）。
// next_event接button_event.press_event；slider为已归一化0..127及健康有效电平。
// 本模块内部实例化effect_control，不要在外部再串联一份控制器。
// 依赖effect_control.v/audio_delay.v/audio_reverb.v/audio_chorus.v。
// 输出交给后续总音量和DAC，包含OFF/初始化旁通；不含采集、音源、引脚。
//
// FRAME CONTRACT:
// accept = sample_valid_in && sample_ready. Exactly one output22 clk later,
// all modes including OFF/init. Minimum input gap23 clk. A busy-time input is
// dropped at the wrapper and sets sticky overrun; it never reaches engines or
// advances the control gain/LFO sample count. No generic output backpressure.
// Snapshot dry sample, OLD active mode and OLD gain on acceptance. The control
// updates on that same edge for later samples. A mode commit always has wet0;
// therefore an old engine cancelled by that commit is not needed for this frame.
// Button/slider changes during an in-flight frame do not change its mix.
//
// PIPELINE:
// Capture selected wet result (engines1/18/7 clk; wrapper observes +1 clk).
// t+20 select wet or full-dry fallback; t+21 registered products; t+22 mix/output.
// If required wet is missing, use FULL dry and set alignment_error; never reuse
// stale wet data or attenuate dry without a valid wet counterpart.
// Correct frames compute trunc_zero(((256-w)*dry+w*wet)/256), w=0..128.
// Coefficients are explicitly positive signed10 bits (dry256 must not be signed9).
//
// INITIALIZATION/TRANSITIONS:
// Only active engine enabled. mode_changed clears the newly selected engine.
// OFF or unavailable wet always passes full dry at the same22-clk latency.
// Each engine's ready reports initialization, not busy; effect_ready selects
// current engine ready (OFF=1). Silence must still send valid zero/audio frames.
//
// DIAGNOSTICS:
// engine bits [0]=delay,[1]=reverb,[2]=chorus. Delay has no clipped output ->0.
// overrun includes wrapper/engine overrun; clipped includes engine/mixer clipping.
// alignment_error reports missing/duplicate required wet or unexpected busy/unready
// while a nonzero wet coefficient was requested. All aggregate flags are sticky
// until global reset; per-engine flags retain their own clear/enable semantics.
// Only global reset flushes the wrapper/control and cancels an in-flight frame.
// Fixed timing relies on the supplied v1 engine contracts, not arbitrary latency.
module audio_effects #(
    parameter integer SAMPLE_RATE=48000,
    parameter integer SLEW_INTERVAL_SAMPLES=4,
    parameter integer DELAY_SAMPLES=14400,
    parameter integer DELAY_FEEDBACK_Q8=128,
    parameter integer REVERB_COMB0_SAMPLES=1423,
    parameter integer REVERB_COMB1_SAMPLES=1559,
    parameter integer REVERB_COMB2_SAMPLES=1747,
    parameter integer REVERB_COMB3_SAMPLES=1999,
    parameter integer REVERB_ALLPASS0_SAMPLES=149,
    parameter integer REVERB_ALLPASS1_SAMPLES=211,
    parameter integer REVERB_FEEDBACK_Q8=192,
    parameter integer REVERB_DAMPING_Q8=128,
    parameter integer REVERB_ALLPASS_Q8=128,
    parameter integer CHORUS_BUFFER_SAMPLES=2048,
    parameter integer CHORUS_BASE0_SAMPLES=720,
    parameter integer CHORUS_DEPTH0_SAMPLES=96,
    parameter integer CHORUS_BASE1_SAMPLES=1104,
    parameter integer CHORUS_DEPTH1_SAMPLES=144,
    parameter integer CHORUS_LFO0_MILLIHZ=600,
    parameter integer CHORUS_LFO1_MILLIHZ=900,
    parameter [31:0] CHORUS_PHASE0_INIT=32'h00000000,
    parameter [31:0] CHORUS_PHASE1_INIT=32'h40000000
)(
    input wire clk,rst_n,
    input wire next_event,
    input wire [6:0] slider_value,
    input wire slider_valid,
    input wire signed [15:0] sample_in,
    input wire sample_valid_in,
    output reg signed [15:0] sample_out,
    output reg sample_valid_out,
    output wire sample_ready,busy,
    output wire [1:0] requested_mode,effect_mode,
    output wire [7:0] wet_gain_q8,
    output wire [8:0] dry_gain_q8,
    output wire switching,mode_changed,effect_ready,
    output wire [2:0] engine_ready,engine_busy,engine_overrun,engine_clipped,
    output reg overrun,alignment_error,clipped
);
    reg frame_active;
    reg [4:0] age;
    reg signed [15:0] frame_dry,wet_capture,mix_wet;
    reg [1:0] frame_mode;
    reg [7:0] frame_gain,mix_wet_gain;
    reg [8:0] mix_dry_gain;
    reg frame_needs_wet,wet_seen;
    reg signed [25:0] dry_product,wet_product;

    wire signed [15:0] delay_sample,reverb_sample,chorus_sample;
    wire delay_valid,reverb_valid,chorus_valid;
    wire delay_ready,reverb_ready,chorus_ready;
    wire delay_busy,reverb_busy,chorus_busy;
    wire delay_overrun,reverb_overrun,chorus_overrun,reverb_clipped,chorus_clipped;
    wire delay_enable=(effect_mode==2'd1);
    wire reverb_enable=(effect_mode==2'd2);
    wire chorus_enable=(effect_mode==2'd3);
    assign engine_ready={chorus_ready,reverb_ready,delay_ready};
    assign engine_busy={chorus_busy,reverb_busy,delay_busy};
    assign engine_overrun={chorus_overrun,reverb_overrun,delay_overrun};
    assign engine_clipped={chorus_clipped,reverb_clipped,1'b0};
    assign effect_ready=(effect_mode==1) ? delay_ready :
                        (effect_mode==2) ? reverb_ready :
                        (effect_mode==3) ? chorus_ready : 1'b1;
    wire selected_busy=(effect_mode==1) ? delay_busy :
                       (effect_mode==2) ? reverb_busy :
                       (effect_mode==3) ? chorus_busy : 1'b0;
    wire selected_available=effect_ready && !selected_busy;
    assign busy=frame_active;
    assign sample_ready=rst_n && !frame_active;
    wire accept_sample=sample_valid_in && sample_ready;

    effect_control #(.SLEW_INTERVAL_SAMPLES(SLEW_INTERVAL_SAMPLES)) control(
        .clk(clk),.rst_n(rst_n),.next_event(next_event),.sample_ce(accept_sample),
        .slider_value(slider_value),.slider_valid(slider_valid),.effect_ready(effect_ready),
        .requested_mode(requested_mode),.effect_mode(effect_mode),
        .wet_gain_q8(wet_gain_q8),.dry_gain_q8(dry_gain_q8),
        .switching(switching),.mode_changed(mode_changed));

    audio_delay #(.DELAY_SAMPLES(DELAY_SAMPLES),.FEEDBACK_Q8(DELAY_FEEDBACK_Q8)) delay_engine(
        .clk(clk),.rst_n(rst_n),.enable(delay_enable),.clear(mode_changed && delay_enable),
        .sample_in(sample_in),.sample_valid_in(accept_sample),
        .sample_out(delay_sample),.sample_valid_out(delay_valid),
        .ready(delay_ready),.busy(delay_busy),.overrun(delay_overrun));
    audio_reverb #(
        .COMB0_SAMPLES(REVERB_COMB0_SAMPLES),.COMB1_SAMPLES(REVERB_COMB1_SAMPLES),
        .COMB2_SAMPLES(REVERB_COMB2_SAMPLES),.COMB3_SAMPLES(REVERB_COMB3_SAMPLES),
        .ALLPASS0_SAMPLES(REVERB_ALLPASS0_SAMPLES),.ALLPASS1_SAMPLES(REVERB_ALLPASS1_SAMPLES),
        .FEEDBACK_Q8(REVERB_FEEDBACK_Q8),.DAMPING_Q8(REVERB_DAMPING_Q8),
        .ALLPASS_Q8(REVERB_ALLPASS_Q8)) reverb_engine(
        .clk(clk),.rst_n(rst_n),.enable(reverb_enable),.clear(mode_changed && reverb_enable),
        .sample_in(sample_in),.sample_valid_in(accept_sample),
        .sample_out(reverb_sample),.sample_valid_out(reverb_valid),
        .ready(reverb_ready),.busy(reverb_busy),.overrun(reverb_overrun),.clipped(reverb_clipped));
    audio_chorus #(
        .BUFFER_SAMPLES(CHORUS_BUFFER_SAMPLES),.SAMPLE_RATE(SAMPLE_RATE),
        .BASE0_SAMPLES(CHORUS_BASE0_SAMPLES),.DEPTH0_SAMPLES(CHORUS_DEPTH0_SAMPLES),
        .BASE1_SAMPLES(CHORUS_BASE1_SAMPLES),.DEPTH1_SAMPLES(CHORUS_DEPTH1_SAMPLES),
        .LFO0_MILLIHZ(CHORUS_LFO0_MILLIHZ),.LFO1_MILLIHZ(CHORUS_LFO1_MILLIHZ),
        .PHASE0_INIT(CHORUS_PHASE0_INIT),.PHASE1_INIT(CHORUS_PHASE1_INIT)) chorus_engine(
        .clk(clk),.rst_n(rst_n),.enable(chorus_enable),.clear(mode_changed && chorus_enable),
        .sample_in(sample_in),.sample_valid_in(accept_sample),
        .sample_out(chorus_sample),.sample_valid_out(chorus_valid),
        .ready(chorus_ready),.busy(chorus_busy),.overrun(chorus_overrun),.clipped(chorus_clipped));

    wire frame_wet_valid=(frame_mode==1) ? delay_valid :
                         (frame_mode==2) ? reverb_valid :
                         (frame_mode==3) ? chorus_valid : 1'b0;
    wire signed [15:0] frame_wet_sample=(frame_mode==1) ? delay_sample :
                                      (frame_mode==2) ? reverb_sample : chorus_sample;
    wire signed [9:0] dry_coefficient={1'b0,mix_dry_gain};
    wire signed [9:0] wet_coefficient={2'b00,mix_wet_gain};
    wire signed [26:0] mix_sum={dry_product[25],dry_product}+{wet_product[25],wet_product};
    wire signed [26:0] mix_bias=mix_sum[26] ? mix_sum+27'sd255 : mix_sum;
    wire signed [26:0] mixed=mix_bias >>> 8;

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

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            frame_active<=1'b0; age<=0;
            frame_dry<=0; frame_mode<=0; frame_gain<=0;
            frame_needs_wet<=1'b0; wet_seen<=1'b0;
            wet_capture<=0; mix_wet<=0; mix_wet_gain<=0; mix_dry_gain<=9'd256;
            dry_product<=0; wet_product<=0;
            sample_out<=0; sample_valid_out<=1'b0;
            overrun<=1'b0; alignment_error<=1'b0; clipped<=1'b0;
        end else begin
            sample_valid_out<=1'b0;
            if((sample_valid_in && !sample_ready) || (|engine_overrun)) overrun<=1'b1;
            if(|engine_clipped) clipped<=1'b1;
            if(accept_sample) begin
                frame_active<=1'b1; age<=0;
                frame_dry<=sample_in; frame_mode<=effect_mode; frame_gain<=wet_gain_q8;
                frame_needs_wet<=(effect_mode!=0 && wet_gain_q8!=0 && selected_available);
                wet_seen<=1'b0; wet_capture<=0;
                if(effect_mode!=0 && wet_gain_q8!=0 && !selected_available)
                    alignment_error<=1'b1;
            end else if(frame_active) begin
                age<=age+1'b1;
                if(frame_needs_wet && frame_wet_valid) begin
                    if(wet_seen) alignment_error<=1'b1;
                    else begin wet_capture<=frame_wet_sample; wet_seen<=1'b1; end
                end
                case(age)
                    5'd19: begin // t+20: latest reverb was captured at t+19.
                        if(frame_needs_wet && wet_seen) begin
                            mix_wet<=wet_capture;
                            mix_wet_gain<=frame_gain;
                            mix_dry_gain<=9'd256-{1'b0,frame_gain};
                        end else begin
                            mix_wet<=0; mix_wet_gain<=0; mix_dry_gain<=9'd256;
                            if(frame_needs_wet) alignment_error<=1'b1;
                        end
                    end
                    5'd20: begin // t+21: registered full-width signed products.
                        dry_product<=frame_dry*dry_coefficient;
                        wet_product<=mix_wet*wet_coefficient;
                    end
                    5'd21: begin // t+22: one output frame, including bypass.
                        sample_out<=sat16(mixed); sample_valid_out<=1'b1;
                        frame_active<=1'b0; age<=0;
                        if(outside16(mixed)) clipped<=1'b1;
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
