`timescale 1ns/1ps
// effect_control.v -- 效果器选择与干湿系数控制，可综合Verilog-2001。
// 关闭(0) -> 延迟(1) -> 混响(2) -> 合唱(3) -> 关闭。
// 本文件不处理音频、不实现效果算法，也不读取原始ADC或物理按钮。
// next_event 接已有button_event.press_event；推子输入为已归一化的0..127。
// 后续audio_effects必须同步保存每个音频样本的mode/系数，并处理缓存和切换。
//
// All inputs must be synchronous to clk (normally 50MHz).
// sample_ce is one pulse per accepted audio sample, normally 48kHz. It is NOT
// a new clock, the raw DAC bit clock, nor the much slower ADC update pulse.
// With the current poly_voice_square, use its sample_valid as sample_ce.
// If the audio processing domain differs, transfer controls coherently first.
//
// slider_valid is a LEVEL: the current slider value is healthy, not a pulse.
// effect_ready is a LEVEL for the CURRENT active effect_mode. Hold low while
// that algorithm's RAM/state/output is unready; the wrapper must also suppress
// invalid wet audio. Set it low for a new mode until the new state is ready.
//
// requested_mode changes on each next_event. effect_mode changes ONLY on an
// accepted audio sample while wet_gain_q8=0. New requests while fading coalesce:
// the latest requested mode wins, rather than a queue of old selections.
// Same-edge next_event + sample_ce uses the NEW request on that edge.
//
// wet_gain_q8 and dry_gain_q8 are UNSIGNED Q8 coefficients: gain = code/256.
// Wet range 0..128 (0..50%); dry = 256-wet (50..100%).
// Mapping: slider 0..126 -> wet target 0..126; slider127 -> 128 exactly.
// This inexpensive endpoint mapping deliberately has a 2-code final step.
// OFF, invalid slider, or !effect_ready requests zero wet gain.
// Gains slew by one code every SLEW_INTERVAL_SAMPLES accepted moving samples.
// Default 4 gives a full 0->128 ramp of 512 samples = 10.667ms at 48kHz.
// No accepted samples => no gain/active-mode movement. This does not delay audio.
//
// Mode transition: fade old wet to zero -> commit latest mode -> fade new wet
// toward the slider target once ready. Only one algorithm is audible at a time.
// mode_changed is a clk-cycle notification for the future audio wrapper.
// switching only means requested_mode != effect_mode; it is NOT a RAM-ready
// flag or "gain has reached target" flag. Reset returns to OFF, dry gain 256.
module effect_control #(
    parameter integer SLEW_INTERVAL_SAMPLES = 4
)(
    input wire clk, rst_n,
    input wire next_event,
    input wire sample_ce,
    input wire [6:0] slider_value,
    input wire slider_valid,
    input wire effect_ready,
    output reg [1:0] requested_mode,
    output reg [1:0] effect_mode,
    output reg [7:0] wet_gain_q8,
    output wire [8:0] dry_gain_q8,
    output wire switching,
    output reg mode_changed
);
    function integer clog2;
        input integer value;
        integer n;
        begin
            n = value - 1;
            clog2 = 0;
            while(n > 0) begin
                n = n >> 1;
                clog2 = clog2 + 1;
            end
            if(clog2 < 1) clog2 = 1;
        end
    endfunction
    localparam integer COUNT_W = clog2(SLEW_INTERVAL_SAMPLES);
    localparam [COUNT_W-1:0] SLEW_LAST = SLEW_INTERVAL_SAMPLES - 1;
    reg [COUNT_W-1:0] slew_count;

    wire [1:0] request_now = next_event ?
                            requested_mode + 2'd1 : requested_mode;
    wire pending_now = (request_now != effect_mode);
    wire [7:0] slider_target = {1'b0, slider_value} +
                              ((slider_value == 7'd127) ? 8'd1 : 8'd0);
    wire [7:0] target_gain = (pending_now || effect_mode == 2'd0 ||
                             !slider_valid || !effect_ready) ? 8'd0 : slider_target;

    assign dry_gain_q8 = 9'd256 - {1'b0, wet_gain_q8};
    assign switching = (requested_mode != effect_mode);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            requested_mode <= 2'd0;
            effect_mode <= 2'd0;
            wet_gain_q8 <= 8'd0;
            slew_count <= 0;
            mode_changed <= 1'b0;
        end else begin
            mode_changed <= 1'b0;
            if(next_event) requested_mode <= request_now;
            if(sample_ce) begin
                if(pending_now && wet_gain_q8 == 8'd0) begin
                    effect_mode <= request_now;
                    mode_changed <= 1'b1;
                    slew_count <= 0;
                end else if(wet_gain_q8 == target_gain) begin
                    slew_count <= 0;
                end else if(slew_count == SLEW_LAST) begin
                    slew_count <= 0;
                    if(wet_gain_q8 < target_gain)
                        wet_gain_q8 <= wet_gain_q8 + 8'd1;
                    else
                        wet_gain_q8 <= wet_gain_q8 - 8'd1;
                end else begin
                    slew_count <= slew_count + 1'b1;
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if(SLEW_INTERVAL_SAMPLES < 1 || SLEW_INTERVAL_SAMPLES > 65535)
            $fatal(1,"SLEW_INTERVAL_SAMPLES must be 1..65535");
    end
`endif
endmodule
