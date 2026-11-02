// 功能：旧乐音与鼓音选择；普通模式逐位透传。
`timescale 1ns/1ps
// Put AFTER the existing musical source's final mux and BEFORE the effects chain.
// Preserves original sample and valid EXACTLY when drum_mode=0.
// Drum mode is exclusive in this release; no change to old synth state machines.
module feature_audio_mix (
    input wire drum_mode,
    input wire signed [15:0] music_sample, drum_sample,
    input wire music_valid, drum_valid,
    output wire signed [15:0] sample_out,
    output wire sample_valid
);
    assign sample_out=drum_mode ? drum_sample : music_sample;
    assign sample_valid=drum_mode ? drum_valid : music_valid;
endmodule

