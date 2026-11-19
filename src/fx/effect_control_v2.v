`timescale 1ns/1ps
// ============================================================================
// effect_control_v2.v -- effect type selection and bypass for the
// independent-slider effects subsystem.
//
// Modes
//   0 OFF (dry), 1 DELAY, 2 REVERB, 3 CHORUS
//
// Two keys
//   next_event     effect-type key.  Cycles DELAY -> REVERB -> CHORUS ->
//                  DELAY.  OFF is deliberately not in this cycle, so changing
//                  the effect never has to pass through the dry state.
//   bypass_toggle  bypass key.  Toggles dry <-> the selected effect.  The
//                  selected effect is remembered while bypassed, so the type
//                  key can pre-select silently.
//
// Switching
//   requested_mode changes on a key press; effect_mode changes only on an
//   audio-sample boundary while the wet gain is exactly zero.  That gives a
//   click-free transition:
//
//     press -> wet_mute=1 -> fx_wet_control fades wet to 0
//           -> effect_mode commits -> wet_mute=0 -> wet fades back up
//
//   If a key is pressed several times during the fade, the latest request
//   wins; requests coalesce instead of queueing.
//
//   wet_mute also forces dry-only while the selected engine is not ready
//   (effect_ready low, for example during the reverb BRAM clear).
//
// Reset
//   selected_mode = REVERB, bypass = 1 (dry).  The first bypass press
//   therefore brings up reverb.
// ============================================================================
module effect_control_v2 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       next_event,
    input  wire       bypass_toggle,
    input  wire       sample_en,
    input  wire [8:0] wet_gain_q8,
    input  wire       effect_ready,
    input wire ext_set, force_bypass,
    input wire [1:0] ext_value,
    // 蓝牙 FXB：直接设/清旁路，不改已选效果类型
    input  wire       bypass_set,
    input  wire       bypass_val,
    output reg  [1:0] requested_mode,
    output reg  [1:0] effect_mode,
    output wire [1:0] selected_mode_out,
    output wire       bypass_state,
    output reg  [1:0] mode_src,
    output wire [1:0] bypass_src,
    output reg        mode_changed,
    output wire       wet_mute,
    output wire       switching
);

    // Selected effect while bypassed.  Never 0; the dry state lives in
    // `bypass`, not in this register.
    reg [1:0] selected_mode;
    reg       bypass;          // 1 = dry only
    reg [1:0] bypass_source;

    // Effect-type cycle: DELAY -> REVERB -> CHORUS -> DELAY.
    function [1:0] next_type_mode;
        input [1:0] cur;
        begin
            case (cur)
                2'd1:    next_type_mode = 2'd2; // DELAY  -> REVERB
                2'd2:    next_type_mode = 2'd3; // REVERB -> CHORUS
                default: next_type_mode = 2'd1; // CHORUS/OFF -> DELAY
            endcase
        end
    endfunction

    wire [1:0] sel_next = (ext_set === 1'b1 && ext_value!=0) ? ext_value :
                         next_event ? next_type_mode(selected_mode) : selected_mode;
    wire bypass_next = (bypass_set === 1'b1) ? bypass_val :
                       (ext_set === 1'b1) ? (ext_value==0) :
                       bypass_toggle ? ~bypass : bypass;

    // 回读：已选效果类型、当前有效旁路（测试模式强制旁路）
    assign selected_mode_out = selected_mode;
    assign bypass_state      = force_bypass ? 1'b1 : bypass;
    assign bypass_src        = force_bypass ? 2'd2 : bypass_source;

    // A type press while bypassed only updates selected_mode; it must not
    // bring the wet path up.  A bypass press requests either dry or the
    // selected effect.
    // F,n sends ext_set and bypass_set together: use the NEW selected type.
    // Keep the stored request intact under a temporary test-mode bypass.
    wire [1:0] desired_request = bypass_next ? 2'd0 : sel_next;

    wire [1:0] request_now =
        (force_bypass === 1'b1) ? 2'd0 : desired_request;

    wire pending_now = (request_now != effect_mode);

    assign wet_mute  = pending_now || (effect_mode == 2'd0) || !effect_ready;
    assign switching = (requested_mode != effect_mode);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            selected_mode  <= 2'd2; // REVERB
            bypass         <= 1'b1; // start dry
            requested_mode <= 2'd0;
            effect_mode    <= 2'd0;
            mode_src       <= 2'd2;
            bypass_source  <= 2'd2;
            mode_changed   <= 1'b0;
        end else begin
            mode_changed <= 1'b0;

            if (ext_set === 1'b1) begin
                if (ext_value != 2'd0)
                    selected_mode <= ext_value;
                if(ext_value!=0)mode_src <= 2'd1;
            end else if (next_event) begin
                selected_mode <= sel_next;
                mode_src      <= 2'd0;
            end

            if (bypass_set || ext_set) bypass_source <= 2'd1;
            else if (bypass_toggle)    bypass_source <= 2'd0;

            if (bypass_set === 1'b1)
                bypass <= bypass_val;
            else if (ext_set === 1'b1)
                bypass <= (ext_value == 2'd0);
            else if (bypass_toggle)
                bypass <= bypass_next;

            if (next_event || bypass_toggle || bypass_set || (ext_set === 1'b1))
                requested_mode <= desired_request;

            // Only commit when the wet path has reached silence, so the old
            // effect cannot jump into the new one.
            if (sample_en && pending_now && (wet_gain_q8 == 9'd0)) begin
                effect_mode  <= request_now;
                mode_changed <= 1'b1;
            end
        end
    end

endmodule


