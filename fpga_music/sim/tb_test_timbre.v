`timescale 1ns/1ps
module tb_test_timbre;
    reg [2:0] timbre_sel = 6;
    reg [4:0] partial_index = 0;
    reg [6:0] brightness = 96;
    wire preset_valid, legacy, partial_valid;
    wire [5:0] partial_count;
    wire [20:0] ratio;
    wire [15:0] level;
    wire [24:0] decay;
    wire [31:0] phase;
    integer i;
    timbre_presets presets (
        .timbre_sel(timbre_sel), .partial_index(partial_index),
        .custom_brightness(brightness), .preset_valid(preset_valid),
        .use_legacy_wave(legacy), .partial_count(partial_count),
        .partial_valid(partial_valid), .ratio_q16(ratio), .level_q15(level),
        .decay_mul_q24(decay), .initial_phase(phase)
    );
    instrument_voice_shared #(.VOICES_PER_ENGINE(1)) dut (
        .clk(1'b0), .rst_n(1'b0), .sample_ce(1'b0),
        .note_gate(1'b0), .note_trigger(1'b0), .freq_words(32'd0),
        .velocities(7'd0), .timbre_sel(timbre_sel), .custom_brightness(brightness)
    );
    initial begin
        for (i=0; i<32; i=i+1) begin
            partial_index=i; #1;
            if (preset_valid !== 1'b1 || legacy !== 1'b0 ||
                partial_count !== 6'd32 || partial_valid !== 1'b1 ||
                ratio !== (21'd65536 + i*21'd32768) || level !== 16'd512 ||
                decay !== 25'd16777216 || phase !== (i << 27))
                $fatal(1, "test partial %0d mismatch", i);
        end
        // The test recipe must also ignore the custom timbre slider.
        brightness=0; #1;
        if (level !== 16'd512) $fatal(1,"test level changed with brightness");
        timbre_sel=3; partial_index=30; #1;
        if (partial_count !== 31 || !preset_valid || !partial_valid)
            $fatal(1,"piano must retain 31 partials");
        partial_index=31; #1;
        if (partial_valid !== 0 || ratio !== 0) $fatal(1,"piano slot 31 must be invalid");
        timbre_sel=5; partial_index=7; #1;
        if (partial_count !== 8 || !preset_valid || !partial_valid)
            $fatal(1,"custom timbre must retain 8 partials");
        partial_index=8; #1;
        if (partial_valid !== 0) $fatal(1,"custom slot 8 must be invalid");
        timbre_sel=7; #1;
        if (preset_valid !== 0 || partial_count !== 0 || partial_valid !== 0 ||
            ratio !== 0 || level !== 0 || decay !== 0 || phase !== 0)
            $fatal(1,"timbre 7 must remain invalid");
        force dut.frame_timbre=3'd6; #1;
        if (dut.timbre_trim !== 17'sd32768) $fatal(1,"test trim is not unity");
        release dut.frame_timbre;
        $display("PASS: test timbre, piano/custom/default regression and shared-engine trim");
        $finish;
    end
endmodule
