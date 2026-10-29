`timescale 1ns/1ps
// ============================================================================
// tb_effect_control_v2.v -- dual-key effect selector / bypass regression.
//
// Key behavior under test:
//   reset          dry, selected = REVERB
//   bypass on      brings up REVERB (commit at wet = 0)
//   type key       REVERB -> CHORUS -> DELAY -> REVERB
//   type key while bypassed changes only the selection (silent)
//   bypass on      brings up whatever was pre-selected
//   bypass off     fades to dry (commit at wet = 0)
//   wet != 0       no mode commit until the wet path reaches zero
//   rapid bypass   latest request wins, no lock-up
//   effect_ready=0 wet_mute stays asserted
// ============================================================================
module tb_effect_control_v2;

    reg clk = 1'b0;
    reg rst_n = 1'b0;

    reg        next_event = 1'b0;
    reg        bypass_toggle = 1'b0;
    reg        sample_en = 1'b0;
    reg  [8:0] wet_gain_q8 = 9'd0;
    reg        effect_ready = 1'b1;

    wire [1:0] requested_mode;
    wire [1:0] effect_mode;
    wire       mode_changed;
    wire       wet_mute;
    wire       switching;

    effect_control_v2 dut (
        .clk(clk),
        .rst_n(rst_n),
        .next_event(next_event),
        .bypass_toggle(bypass_toggle),
        .sample_en(sample_en),
        .wet_gain_q8(wet_gain_q8),
        .effect_ready(effect_ready),
        .requested_mode(requested_mode),
        .effect_mode(effect_mode),
        .mode_changed(mode_changed),
        .wet_mute(wet_mute),
        .switching(switching)
    );

    always #5 clk = ~clk;

    // One sample_en pulse every 4 clocks.
    reg [1:0] ce_cnt = 2'd0;
    always @(posedge clk) begin
        ce_cnt    <= ce_cnt + 1'b1;
        sample_en <= (ce_cnt == 2'd3);
    end

    task press_type;
        begin
            @(negedge clk); next_event = 1'b1;
            @(negedge clk); next_event = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task press_bypass;
        begin
            @(negedge clk); bypass_toggle = 1'b1;
            @(negedge clk); bypass_toggle = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task check_effect;
        input [1:0]    expected;
        input [255:0]  label;
        begin
            #1;
            if (effect_mode !== expected) begin
                $display("FAIL [%0s]: effect_mode=%0d expected=%0d",
                         label, effect_mode, expected);
                $fatal(1);
            end else
                $display("PASS [%0s]: effect_mode=%0d", label, effect_mode);
        end
    endtask

    task check_requested;
        input [1:0]    expected;
        input [255:0]  label;
        begin
            #1;
            if (requested_mode !== expected) begin
                $display("FAIL [%0s]: requested_mode=%0d expected=%0d",
                         label, requested_mode, expected);
                $fatal(1);
            end else
                $display("PASS [%0s]: requested_mode=%0d", label, requested_mode);
        end
    endtask

    task check_mute;
        input          expected;
        input [255:0]  label;
        begin
            #1;
            if (wet_mute !== expected) begin
                $display("FAIL [%0s]: wet_mute=%0b expected=%0b",
                         label, wet_mute, expected);
                $fatal(1);
            end else
                $display("PASS [%0s]: wet_mute=%0b", label, wet_mute);
        end
    endtask

    task wait_effect;
        input [1:0]    expected;
        input integer  max_cycles;
        input [255:0]  label;
        integer i;
        reg found;
        begin
            found = 1'b0;
            for (i = 0; i < max_cycles && !found; i = i + 1) begin
                @(posedge clk); #1;
                if (effect_mode === expected)
                    found = 1'b1;
            end
            if (!found) begin
                $display("FAIL [%0s]: timeout waiting effect_mode=%0d, got %0d",
                         label, expected, effect_mode);
                $fatal(1);
            end else
                $display("PASS [%0s]: effect_mode=%0d after %0d cycles",
                         label, effect_mode, i);
        end
    endtask

    initial begin
        $dumpfile("tb_effect_control_v2.vcd");
        $dumpvars(0, tb_effect_control_v2);

        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        check_effect(2'd0, "reset dry");
        check_requested(2'd0, "reset request");
        check_mute(1'b1, "reset mute");

        // ------------------------------------------------------------
        // 1. First bypass press brings up the default REVERB.
        // ------------------------------------------------------------
        wet_gain_q8 = 9'd0;
        press_bypass;
        check_requested(2'd2, "bypass on request");
        wait_effect(2'd2, 8, "bypass on commits reverb");
        check_mute(1'b0, "bypass on unmuted");

        // ------------------------------------------------------------
        // 2. Type key while active: REVERB -> CHORUS, but only after wet=0.
        // ------------------------------------------------------------
        wet_gain_q8 = 9'd128;
        press_type;
        check_requested(2'd3, "type request chorus");
        repeat (12) @(posedge clk);
        check_effect(2'd2, "no commit while wet!=0");
        wet_gain_q8 = 9'd0;
        wait_effect(2'd3, 8, "chorus commits at wet=0");

        // ------------------------------------------------------------
        // 3. Bypass off: fade to dry, commit only at wet=0.
        // ------------------------------------------------------------
        wet_gain_q8 = 9'd128;
        press_bypass;
        check_requested(2'd0, "bypass off request");
        repeat (12) @(posedge clk);
        check_effect(2'd3, "no bypass commit while wet!=0");
        wet_gain_q8 = 9'd0;
        wait_effect(2'd0, 8, "dry commits at wet=0");
        check_mute(1'b1, "bypass off muted");

        // ------------------------------------------------------------
        // 4. Type key while bypassed: silent pre-selection only.
        //    selected was CHORUS(3); two presses -> DELAY(1) -> REVERB(2).
        // ------------------------------------------------------------
        press_type;
        check_requested(2'd0, "silent preselect keeps request dry");
        check_effect(2'd0, "silent preselect keeps effect dry");
        press_type;
        check_requested(2'd0, "silent preselect second press");
        check_effect(2'd0, "silent preselect second effect");

        // ------------------------------------------------------------
        // 5. Bypass on brings up the pre-selected REVERB.
        // ------------------------------------------------------------
        press_bypass;
        check_requested(2'd2, "un-bypass pre-selected reverb");
        wait_effect(2'd2, 8, "un-bypass commits reverb");

        // ------------------------------------------------------------
        // 6. Type cycle while active: REVERB -> CHORUS -> DELAY -> REVERB.
        // ------------------------------------------------------------
        press_type;
        check_requested(2'd3, "cycle reverb->chorus");
        wait_effect(2'd3, 8, "cycle commits chorus");
        press_type;
        check_requested(2'd1, "cycle chorus->delay");
        wait_effect(2'd1, 8, "cycle commits delay");
        press_type;
        check_requested(2'd2, "cycle delay->reverb");
        wait_effect(2'd2, 8, "cycle commits reverb");

        // ------------------------------------------------------------
        // 7. Rapid bypass toggles: dry -> reverb, latest request wins.
        // ------------------------------------------------------------
        wet_gain_q8 = 9'd0;
        press_bypass;
        press_bypass;
        wait_effect(2'd2, 12, "rapid bypass returns to reverb");

        // ------------------------------------------------------------
        // 8. effect_ready low forces wet_mute, then releases.
        // ------------------------------------------------------------
        effect_ready = 1'b0;
        #1;
        check_mute(1'b1, "not ready forces mute");
        effect_ready = 1'b1;
        #1;
        check_mute(1'b0, "ready releases mute");

        $display("ALL EFFECT_CONTROL_V2 TESTS PASSED");
        $finish;
    end

endmodule
