`timescale 1ns/1ps
// ============================================================================
// effect_control_v2.v -- effect mode selection for the independent-slider
// effects subsystem.
//
// Modes
//   0 OFF, 1 DELAY, 2 REVERB, 3 CHORUS, then back to OFF.
//
// next_event is the debounced button press.  requested_mode changes on the
// press; effect_mode changes only on an audio-sample boundary while the wet
// gain is exactly zero.  That gives a click-free transition:
//
//   press -> wet_mute=1 -> fx_wet_control fades wet to 0
//         -> effect_mode commits -> wet_mute=0 -> wet fades back up
//
// If the button is pressed several times during the fade, the latest request
// wins; requests coalesce instead of queueing.
//
// wet_mute also forces dry-only while the selected engine is not ready
// (effect_ready low, for example during the reverb BRAM clear).
// ============================================================================
module effect_control_v2 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       next_event,
    input  wire       sample_en,
    input  wire [8:0] wet_gain_q8,
    input  wire       effect_ready,
    output reg  [1:0] requested_mode,
    output reg  [1:0] effect_mode,
    output reg        mode_changed,
    output wire       wet_mute,
    output wire       switching
);

    wire [1:0] request_now = next_event ? (requested_mode + 2'd1)
                                        : requested_mode;
    wire       pending_now = (request_now != effect_mode);

    assign wet_mute  = pending_now || (effect_mode == 2'd0) || !effect_ready;
    assign switching = (requested_mode != effect_mode);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            requested_mode <= 2'd0;
            effect_mode    <= 2'd0;
            mode_changed   <= 1'b0;
        end else begin
            mode_changed <= 1'b0;

            if (next_event)
                requested_mode <= request_now;

            // Only commit when the wet path has reached silence, so the old
            // effect cannot jump into the new one.
            if (sample_en && pending_now && (wet_gain_q8 == 9'd0)) begin
                effect_mode  <= request_now;
                mode_changed <= 1'b1;
            end
        end
    end

endmodule
