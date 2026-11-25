`timescale 1ns/1ps
// ============================================================================
// fx_wet_control.v -- maps the dedicated effects slider to a smoothed
// wet/dry mix coefficient.
//
// Slider interface (already sampled and debounced upstream):
//   fx_wet_position  0..127
//   fx_wet_valid     level; low means the reading is not trustworthy
//   fx_wet_strobe    one-clock pulse when a new reading is available
//
// Mapping: 0 -> 0 (dry only), 127 -> 256 (wet only) in Q8.
// The gain slews one Q8 step every SLEW_INTERVAL_SAMPLES samples, so a full
// sweep takes about 43 ms at 48 kHz.  That is fast enough to feel immediate
// but slow enough to avoid zipper noise.
//
// mute forces the effective target to zero.  It is driven by effect_control_v2
// during mode changes and while the selected engine is not ready.  The slider
// target itself is still tracked while muted, so the wet level returns to the
// current slider position after the mode commit.
//
// wet_valid is high when the smoothed gain has reached the effective target.
// The audio mixer does not need to gate on it; it is provided for diagnostics
// and for preset/mode changes.
// ============================================================================
module fx_wet_control #(
    parameter integer SLEW_INTERVAL_SAMPLES = 8
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,
    input  wire [6:0]  fx_wet_position,
    input  wire        fx_wet_valid,
    input  wire        fx_wet_strobe,
    input  wire        mute,
    output reg  [8:0]  wet_gain_q8,
    output reg         wet_valid
);

    reg [8:0] wet_target_q8;
    reg [7:0] slew_count;

    wire [8:0] position_q8;
    wire [8:0] effective_target_q8;
    wire       slew_tick;

    // 127 is the only odd endpoint, so it needs the explicit 256 mapping;
    // every other position maps to 2 * position without rounding error.
    assign position_q8 = (fx_wet_position == 7'd127)
                       ? 9'd256
                       : {1'b0, fx_wet_position, 1'b0};

    assign effective_target_q8 = mute ? 9'd0 : wet_target_q8;

    assign slew_tick = sample_ce &&
                       (slew_count == SLEW_INTERVAL_SAMPLES - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wet_target_q8 <= 9'd0;
            wet_gain_q8   <= 9'd0;
            wet_valid     <= 1'b1;
            slew_count    <= 8'd0;
        end else begin
            if (sample_ce) begin
                if (slew_count == SLEW_INTERVAL_SAMPLES - 1)
                    slew_count <= 8'd0;
                else
                    slew_count <= slew_count + 1'b1;
            end

            // A new reading is accepted only when the driver marks it valid.
            // Invalid readings leave the target untouched (hold last value).
            if (fx_wet_strobe && fx_wet_valid)
                wet_target_q8 <= position_q8;

            if (slew_tick) begin
                if (wet_gain_q8 < effective_target_q8)
                    wet_gain_q8 <= wet_gain_q8 + 1'b1;
                else if (wet_gain_q8 > effective_target_q8)
                    wet_gain_q8 <= wet_gain_q8 - 1'b1;
            end

            wet_valid <= (wet_gain_q8 == effective_target_q8);
        end
    end

endmodule

