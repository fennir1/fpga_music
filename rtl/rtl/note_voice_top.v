`timescale 1ns/1ps
// Connect note lookup and one square-wave voice.
// Assumptions: 32-bit phase, audio sample rate = 48000 Hz.
module note_voice_top (
    input wire clk,
    input wire rst_n,
    input wire sample_ce,
    input wire [6:0] note_id,
    input wire note_gate,
    input wire [6:0] velocity,
    output wire signed [15:0] sample_out,
    output wire sample_valid,
    output wire [31:0] freq_word_debug,
    output wire [31:0] phase_debug
);
    // This wire carries the lookup result into the voice.
    wire [31:0] selected_step;

    note_to_freq_word u_note_map (
        .note_id(note_id),
        .freq_word(selected_step)
    );

    single_voice_square u_voice (
        .clk(clk),
        .rst_n(rst_n),
        .sample_ce(sample_ce),
        .note_gate(note_gate),
        .freq_word(selected_step),
        .velocity(velocity),
        .sample_out(sample_out),
        .sample_valid(sample_valid),
        .phase_debug(phase_debug)
    );

    assign freq_word_debug = selected_step;
endmodule
