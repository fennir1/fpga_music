`timescale 1ns/1ps
// 测试音色（3'd6）的 32 路分音自检：
//   - partial_count = 32，0..31 全部有效；
//   - ratio_q16 = 1.0 + 0.5*index，32 个值互不相同；
//   - 等幅 512、无自然衰减、初相位按 1/32 圈错开。
// 同时确认旧音色（方波/三角波/木琴）和无效音色 7 的行为未被测试音色影响。
module tb_timbre32;
    reg [2:0]  timbre_sel;
    reg [4:0]  partial_index;
    reg [6:0]  custom_brightness = 7'd64;

    wire        preset_valid;
    wire        use_legacy_wave;
    wire [5:0]  partial_count;
    wire        partial_valid;
    wire [20:0] ratio_q16;
    wire [15:0] level_q15;
    wire [24:0] decay_mul_q24;
    wire [31:0] initial_phase;
    wire [24:0] attack_mul_q24;
    wire [24:0] release_mul_q24;
    wire        release_on_gate;
    wire [23:0] natural_stop_samples;
    wire [23:0] release_tail_samples;
    wire [15:0] mix_gain_q15;
    wire        hammer_enable;
    wire [15:0] hammer_level_q15;
    wire [24:0] hammer_attack_mul_q24;
    wire [24:0] hammer_decay_mul_q24;
    wire [23:0] hammer_length_samples;

    integer errors = 0;
    integer i, j;
    reg [20:0] seen [0:31];

    timbre_presets dut (
        .timbre_sel(timbre_sel),
        .partial_index(partial_index),
        .custom_brightness(custom_brightness),
        .preset_valid(preset_valid),
        .use_legacy_wave(use_legacy_wave),
        .partial_count(partial_count),
        .partial_valid(partial_valid),
        .ratio_q16(ratio_q16),
        .level_q15(level_q15),
        .decay_mul_q24(decay_mul_q24),
        .initial_phase(initial_phase),
        .attack_mul_q24(attack_mul_q24),
        .release_mul_q24(release_mul_q24),
        .release_on_gate(release_on_gate),
        .natural_stop_samples(natural_stop_samples),
        .release_tail_samples(release_tail_samples),
        .mix_gain_q15(mix_gain_q15),
        .hammer_enable(hammer_enable),
        .hammer_level_q15(hammer_level_q15),
        .hammer_attack_mul_q24(hammer_attack_mul_q24),
        .hammer_decay_mul_q24(hammer_decay_mul_q24),
        .hammer_length_samples(hammer_length_samples)
    );

    task fail;
        input [8*48-1:0] what;
        begin
            $display("FAIL: %0s (timbre=%0d index=%0d ratio=%0d count=%0d valid=%b)",
                what, timbre_sel, partial_index, ratio_q16, partial_count, partial_valid);
            errors = errors + 1;
        end
    endtask

    initial begin
        // ---- 旧音色 0/1：仍走 legacy 波形 ----
        timbre_sel = 3'd0;
        partial_index = 5'd0;
        #1;
        if (!preset_valid || !use_legacy_wave || partial_count !== 6'd0 || partial_valid)
            fail("legacy square changed");
        timbre_sel = 3'd1;
        #1;
        if (!preset_valid || !use_legacy_wave || partial_count !== 6'd0 || partial_valid)
            fail("legacy triangle changed");

        // ---- 木琴 2：4 个分音，第 5 个槽位无效 ----
        timbre_sel = 3'd2;
        for (i = 0; i < 5; i = i + 1) begin
            partial_index = i[4:0];
            #1;
            if (i < 4 && !partial_valid) fail("xylophone partial missing");
            if (i == 4 && partial_valid) fail("xylophone over-count");
        end
        if (partial_count !== 6'd4) fail("xylophone partial_count");

        // ---- 测试音色 6：32 路互不相同的等幅分音 ----
        timbre_sel = 3'd6;
        for (i = 0; i < 32; i = i + 1) begin
            partial_index = i[4:0];
            #1;
            if (!preset_valid)                 fail("test preset not valid");
            if (use_legacy_wave)               fail("test preset must not be legacy");
            if (partial_count !== 6'd32)       fail("test partial_count must be 32");
            if (!partial_valid)                fail("test partial missing");
            if (ratio_q16 !== (21'd65536 + i * 32768))
                fail("test ratio mismatch");
            if (level_q15 !== 16'd512)         fail("test level must be equal");
            if (decay_mul_q24 !== 25'd16777216) fail("test decay must be none");
            if (initial_phase !== (i << 27))   fail("test initial phase mismatch");
            seen[i] = ratio_q16;
        end

        if (mix_gain_q15 !== 16'd32768)        fail("test mix gain");
        if (attack_mul_q24 !== 25'd16300000)   fail("test attack");
        if (release_mul_q24 !== 25'd16700000)  fail("test release");
        if (!release_on_gate)                  fail("test release_on_gate");
        if (release_tail_samples !== 24'd48000) fail("test release tail");

        for (i = 0; i < 32; i = i + 1)
            for (j = i + 1; j < 32; j = j + 1)
                if (seen[i] == seen[j]) begin
                    $display("FAIL: duplicate ratio %0d at %0d and %0d", seen[i], i, j);
                    errors = errors + 1;
                end

        // ---- 无效音色 7：必须全部归零 ----
        timbre_sel = 3'd7;
        partial_index = 5'd0;
        #1;
        if (preset_valid || partial_valid || partial_count !== 6'd0)
            fail("invalid timbre 7 must stay invalid");

        if (errors == 0) $display("PASS: test timbre 32 distinct partials");
        else             $display("FAILED with %0d error(s)", errors);
        $finish;
    end
endmodule
