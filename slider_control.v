`timescale 1ns/1ps
// slider_control: slider_driver -> live custom-timbre brightness (Verilog-2001).
// Add this file to src/controls. No ADC primitive or audio processing here.
// Same clk/rst_n domain as slider_driver and poly_voice_square is required.
// Connect slider_driver.control_strobe/value/valid to the three slider_* inputs.
// slider_driver already filters/calibrates ADC and maps position to 0..127.
// LOW_CODE/HIGH_CODE/REVERSE remain parameters of slider_driver, not this block.
//
// Output -> poly_voice_square.custom_brightness (replace the fixed constant).
// Timbre 5 only: fundamental unchanged, harmonics 2..8 multiplied by B/128.
// B=0: fundamental only; B=127: nearly full preset harmonic amplitudes.
// Pitch, ADSR times, velocity and master volume are unchanged.
// Brightening can increase RMS/loudness; this is not loudness normalization.
// instrument_voice captures brightness per sample, including while a key is held.
// Do not gate this controller with timbre_sel: keep following the slider always.
//
// At defaults a new target arrives every 5ms; output slews by 1 per millisecond.
// A full-range change takes at most about 127ms after the target arrives.
// This reduces abrupt coefficient jumps but is not an audio crossfade.
// Before first valid data: DEFAULT_BRIGHTNESS. On invalid input: freeze output
// and discard the unfinished ramp. On recovery: slew toward the latest value.
module slider_control #(
    parameter integer CLK_HZ = 50000000,
    parameter integer SLEW_CYCLES = CLK_HZ / 1000,
    parameter [6:0] DEFAULT_BRIGHTNESS = 7'd96
)(
    input wire clk,
    input wire rst_n,
    input wire slider_strobe,
    input wire slider_valid,
    input wire [6:0] slider_value,
    output reg [6:0] custom_brightness,
    output reg brightness_changed,
    output reg brightness_valid
);
    localparam integer STEP_CYCLES = (SLEW_CYCLES < 1) ? 1 : SLEW_CYCLES;
    reg [31:0] step_count;
    reg [6:0] target;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            custom_brightness <= DEFAULT_BRIGHTNESS;
            target <= DEFAULT_BRIGHTNESS;
            step_count <= 32'd0;
            brightness_changed <= 1'b0;
            brightness_valid <= 1'b0;
        end else begin
            brightness_changed <= 1'b0;
            if (!slider_valid) begin
                target <= custom_brightness;
                step_count <= 32'd0;
                brightness_valid <= 1'b0;
            end else begin
                if (slider_strobe) begin
                    target <= slider_value;
                    brightness_valid <= 1'b1;
                end
                if (step_count == STEP_CYCLES - 1) begin
                    step_count <= 32'd0;
                    if (brightness_valid && custom_brightness < target) begin
                        custom_brightness <= custom_brightness + 7'd1;
                        brightness_changed <= 1'b1;
                    end else if (brightness_valid && custom_brightness > target) begin
                        custom_brightness <= custom_brightness - 7'd1;
                        brightness_changed <= 1'b1;
                    end
                end else begin
                    step_count <= step_count + 1'b1;
                end
            end
        end
    end
endmodule
