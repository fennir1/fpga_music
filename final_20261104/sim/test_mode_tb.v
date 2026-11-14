`timescale 1ns/1ps
// 测试模式三件事一起验：
//   1. test_mode_control 的组合键：单键不触发、双键按满才翻转、松开再按能翻回来；
//   2. test_mode_policy 的强制表：音色变 6，其余全部置 1；
//   3. timbre_presets 的 3'd6：32 分音全部有效，频率比 1.0x..16.5x，幅度 512，不衰减。
module test_mode_tb;
    localparam integer HOLD = 10;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    // ---- 1. test_mode_control ----
    reg timbre_held = 1'b0, vibrato_held = 1'b0, entry_en = 1'b1;
    wire tm_key;
    test_mode_control #(.HOLD_CYCLES(HOLD)) u_ctrl (
        .clk(clk), .rst_n(rst_n),
        .timbre_held(timbre_held), .vibrato_held(vibrato_held),
        .key_entry_enable(entry_en),
        .bt_set(1'b0), .bt_value(1'b0),
        .test_mode(tm_key)
    );

    // ---- 2. test_mode_policy ----
    reg [2:0] sel_in = 3'd2;
    wire [2:0] sel_out;
    wire fx_bp, vib_dis, frz, oct_dis, ap_dis;
    test_mode_policy #(.TEST_TIMBRE(3'd6)) u_pol (
        .test_mode(tm_key), .timbre_sel_in(sel_in),
        .timbre_sel_out(sel_out),
        .fx_bypass(fx_bp), .vibrato_disable(vib_dis), .freeze(frz),
        .octave_disable(oct_dis), .autoplay_disable(ap_dis)
    );

    // ---- 3. timbre_presets 的 6 号 ----
    reg [4:0] pidx = 5'd0;
    wire preset_valid, use_legacy, partial_valid;
    wire [5:0] partial_count;
    wire [20:0] ratio;
    wire [15:0] level;
    wire [24:0] decay;
    wire [31:0] phase;
    timbre_presets u_preset (
        .timbre_sel(3'd6), .partial_index(pidx), .custom_brightness(7'd64),
        .preset_valid(preset_valid), .use_legacy_wave(use_legacy),
        .partial_count(partial_count), .partial_valid(partial_valid),
        .ratio_q16(ratio), .level_q15(level), .decay_mul_q24(decay),
        .initial_phase(phase),
        .attack_mul_q24(), .release_mul_q24(), .release_on_gate(),
        .natural_stop_samples(), .release_tail_samples(), .mix_gain_q15(),
        .hammer_enable(), .hammer_level_q15(), .hammer_attack_mul_q24(),
        .hammer_decay_mul_q24(), .hammer_length_samples()
    );

    integer errors = 0;

    task check(input cond, input [8*64-1:0] what);
        begin
            if (cond) $display("ok   %0s", what);
            else begin $display("FAIL %0s", what); errors = errors + 1; end
        end
    endtask

    integer i;

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1'b1;

        // --- 单键不触发 ---
        @(negedge clk); timbre_held = 1'b1;
        repeat (HOLD * 3) @(negedge clk);
        check(tm_key === 1'b0, "timbre alone does not enter test mode");
        @(negedge clk); timbre_held = 1'b0;

        @(negedge clk); vibrato_held = 1'b1;
        repeat (HOLD * 3) @(negedge clk);
        check(tm_key === 1'b0, "vibrato alone does not enter test mode");
        @(negedge clk); vibrato_held = 1'b0;

        // --- 双键按满才翻转 ---
        @(negedge clk); timbre_held = 1'b1; vibrato_held = 1'b1;
        repeat (HOLD - 2) @(negedge clk);
        check(tm_key === 1'b0, "not toggled before hold expires");
        repeat (4) @(negedge clk);
        check(tm_key === 1'b1, "toggles after hold expires");

        // 继续按住不应重复翻转
        repeat (HOLD * 2) @(negedge clk);
        check(tm_key === 1'b1, "held keys do not retrigger");

        // --- 松开再按，翻回去 ---
        @(negedge clk); timbre_held = 1'b0; vibrato_held = 1'b0;
        repeat (3) @(negedge clk);
        @(negedge clk); timbre_held = 1'b1; vibrato_held = 1'b1;
        repeat (HOLD + 4) @(negedge clk);
        check(tm_key === 1'b0, "second hold toggles back out");

        // --- 策略表（此时 test_mode=0，应原样透传）---
        check(sel_out === 3'd2, "policy passes timbre through when idle");
        check({fx_bp, vib_dis, frz, oct_dis, ap_dis} === 5'b0, "policy all clear when idle");

        // --- 再进一次，验证策略表 ---
        @(negedge clk); timbre_held = 1'b0; vibrato_held = 1'b0;
        repeat (3) @(negedge clk);
        @(negedge clk); timbre_held = 1'b1; vibrato_held = 1'b1;
        repeat (HOLD + 4) @(negedge clk);
        check(tm_key === 1'b1, "re-entered test mode");
        check(sel_out === 3'd6, "policy forces timbre 6");
        check({fx_bp, vib_dis, frz, oct_dis, ap_dis} === 5'b11111,
              "policy disables fx/vibrato/freeze/octave/autoplay");
        @(negedge clk); timbre_held = 1'b0; vibrato_held = 1'b0;

        // --- timbre_presets 的 6 号 ---
        #1;
        check(preset_valid === 1'b1, "timbre 6 preset_valid");
        check(use_legacy === 1'b0, "timbre 6 is additive");
        check(partial_count === 6'd32, "timbre 6 has 32 partials");
        check(partial_valid === 1'b1, "partial 0 valid");

        pidx = 5'd0; #1;
        check(ratio === 21'd65536,  "partial 0 ratio = 1.0x");
        check(level === 16'd512,    "partial 0 level = 512");
        check(decay === 25'd16777216, "partial 0 no decay");
        check(phase === 32'd0,      "partial 0 phase 0");

        pidx = 5'd1; #1;
        check(ratio === 21'd65536 + 21'd32768, "partial 1 ratio = 1.5x");
        check(phase === 32'h08000000, "partial 1 phase = 1/32 circle");

        pidx = 5'd31; #1;
        check(partial_valid === 1'b1, "partial 31 valid (all 32 slots used)");
        check(ratio === 21'd65536 + 21'd1015808, "partial 31 ratio = 16.5x");
        check(phase === 32'hF8000000, "partial 31 phase = 31/32 circle");

        // 幅度总和 32*512 = 16384 = 32768/2，留 6 dB 余量
        check(level * 32 === 16'd16384, "32 partials sum to half scale");

        // 无效音色 7 仍应是空
        pidx = 5'd0;

        if (errors == 0) $display("PASS");
        else $display("FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
