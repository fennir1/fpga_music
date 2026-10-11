`timescale 1ns/1ps
module tb_note_voice;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0;
    reg sample_ce = 0;
    reg [6:0] note_id = 7'bxxxxxxx;
    reg note_gate = 0;
    reg [6:0] velocity = 0;
    wire signed [15:0] sample_out;
    wire sample_valid;
    wire [31:0] freq_word_debug, phase_debug;
    reg [31:0] reference_phase = 0;
    reg [31:0] reference_step;
    reg signed [15:0] reference_sample;
    reg [31:0] held_phase;
    reg signed [15:0] held_sample;
    integer i, cycles, previous_sample, log_file, sample_index, selected_note_number, amplitude_value;
    real target_frequency;

    note_voice_top dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .note_id(note_id), .note_gate(note_gate), .velocity(velocity),
        .sample_out(sample_out), .sample_valid(sample_valid),
        .freq_word_debug(freq_word_debug), .phase_debug(phase_debug)
    );

    task choose_note;
        input [6:0] selected_note;
        begin
            note_id = selected_note;
            selected_note_number = selected_note;
            // Independent reference calculation: only the TB uses real math.
            target_frequency = 440.0 * (2.0 ** (($itor(selected_note_number) - 69.0) / 12.0));
            reference_step = $rtoi(target_frequency * 4294967296.0 / 48000.0 + 0.5);
            #1;
            if (freq_word_debug !== reference_step)
                $fatal(1, "lookup/wiring mismatch: note %0d", selected_note);
        end
    endtask

    // Accelerated: each tick represents one audio sample, not 1/48000 sec.
    task tick;
        begin
            @(negedge clk); sample_ce = 1;
            if (!note_gate) begin
                reference_phase = 0;
                reference_sample = 0;
            end else begin
                reference_phase = reference_phase + reference_step;
                amplitude_value = velocity * 256;
                if (reference_phase[31]) reference_sample = -amplitude_value;
                else reference_sample = amplitude_value;
            end
            @(posedge clk); #1;
            if (sample_valid !== 1'b1) $fatal(1, "missing valid");
            if (phase_debug !== reference_phase) $fatal(1, "phase continuity/wiring mismatch");
            if (sample_out !== reference_sample) $fatal(1, "PCM sign/amplitude mismatch");
            $fdisplay(log_file, "%0d,%0d,%0d,%0d,%0d,%0d", sample_index,
                note_id, velocity, freq_word_debug, phase_debug, sample_out);
            sample_index = sample_index + 1;
            held_phase = phase_debug;
            held_sample = sample_out;
            @(negedge clk); sample_ce = 0;
            @(posedge clk); #1;
            if (sample_valid !== 1'b0) $fatal(1, "valid must drop");
            if (phase_debug !== held_phase || sample_out !== held_sample)
                $fatal(1, "state changed without sample_ce");
        end
    endtask

    initial begin
        $dumpfile("joint.vcd");
        $dumpvars(0, clk, rst_n, sample_ce, note_id, note_gate, velocity,
            freq_word_debug, phase_debug, sample_out, sample_valid);
        log_file = $fopen("joint_samples.csv", "w");
        if (log_file == 0) $fatal(1, "cannot open sample log");
        $fdisplay(log_file, "sample_index,note_id,velocity,freq_word,phase,pcm");
        sample_index = 0;
        #1; rst_n = 1; #1; rst_n = 0; #1;
        if (phase_debug !== 0 || sample_out !== 0 || sample_valid !== 0)
            $fatal(1, "reset failed");
        @(negedge clk); rst_n = 1;
        choose_note(69); tick();
        if (sample_out !== 0) $fatal(1, "initial mute failed");

        note_gate = 1; velocity = 32;
        cycles = 0; previous_sample = 8192;
        for (i = 0; i < 24000; i = i + 1) begin
            tick();
            if (previous_sample < 0 && sample_out > 0) cycles = cycles + 1;
            previous_sample = sample_out;
        end
        if (cycles < 219 || cycles > 220) $fatal(1, "A4 cycle count mismatch");
        $display("PASS: note 69 -> step 39370534 -> 440 Hz, amplitude +/-8192; cycles=%0d", cycles);

        // Change pitch only, keeping gate and amplitude unchanged.
        choose_note(81);
        for (i = 0; i < 64; i = i + 1) tick();
        $display("PASS: changing note with gate held preserves phase and amplitude");
        // Change velocity only, keeping note and gate unchanged.
        velocity = 96;
        for (i = 0; i < 64; i = i + 1) tick();
        $display("PASS: velocity 32 -> 96 changes amplitude only (+/-24576)");

        note_gate = 0; tick();
        if (sample_out !== 0 || phase_debug !== 0) $fatal(1, "gate mute failed");
        note_gate = 1;
        cycles = 0; previous_sample = 24576;
        for (i = 0; i < 24000; i = i + 1) begin
            tick();
            if (previous_sample < 0 && sample_out > 0) cycles = cycles + 1;
            previous_sample = sample_out;
        end
        if (cycles < 439 || cycles > 440) $fatal(1, "A5 cycle count mismatch");
        $display("PASS: note 81 -> step 78741067 -> 880 Hz, amplitude +/-24576; cycles=%0d", cycles);

        // Another note verifies this is not a hard-wired two-tone path.
        choose_note(60);
        for (i = 0; i < 64; i = i + 1) tick();
        note_gate = 0;
        for (i = 0; i < 4; i = i + 1) tick();
        $display("PASS: note 60, note-off silence/reset, sample_valid and sample hold");
        $fclose(log_file);
        $display("ALL JOINT CHECKS PASSED");
        $finish;
    end
endmodule
