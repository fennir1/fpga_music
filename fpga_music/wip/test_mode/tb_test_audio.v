`timescale 1ns/1ps
// One held note through the unmodified four-context shared engine.
// 562.5 Hz is coherent with a 4096-point/48 kHz FFT (fundamental bin 48).
module tb_test_audio;
    reg clk=0, rst_n=0, sample_ce=0;
    reg [3:0] gate=0, trigger=0;
    wire valid, busy, overrun;
    wire signed [15:0] pcm;
    wire [63:0] voice_samples;
    assign pcm = voice_samples[15:0];
    integer frame, file_handle;
    always #10 clk=~clk;
    instrument_voice_shared #(.VOICES_PER_ENGINE(4)) dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .note_gate(gate), .note_trigger(trigger),
        .freq_words({96'd0,32'd50331648}), .velocities({21'd0,7'd127}),
        .timbre_sel(3'd6), .custom_brightness(7'd96),
        .voice_samples(voice_samples), .sample_out(),
        .sample_valid(valid), .busy(busy), .overrun(overrun)
    );
    initial begin
        file_handle=$fopen("fpga_music/wip/test_mode/build/test_audio.txt","w");
        if (!file_handle) $fatal(1,"cannot create PCM output");
        repeat (4) @(negedge clk);
        rst_n=1; gate=1; trigger=1;
        for(frame=0;frame<4608;frame=frame+1) begin
            @(negedge clk);
            if (busy) $fatal(1,"engine missed frame %0d",frame);
            sample_ce=1;
            @(negedge clk); sample_ce=0; trigger=0;
            wait(valid); #1;
            if (overrun || (^pcm === 1'bx)) $fatal(1,"invalid audio frame %0d",frame);
            if (frame>=512) $fdisplay(file_handle,"%0d",pcm);
            // Complete the 1042-clock sample interval (4 voices: 988-clock engine).
            repeat(53) @(negedge clk);
        end
        $fclose(file_handle);
        $display("PASS: four-context engine slot 0, one note, 4096 PCM samples, no overrun");
        $finish;
    end
    initial begin
        #300000000; $fatal(1,"audio test timeout");
    end
endmodule
