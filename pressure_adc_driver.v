`timescale 1ns/1ps
// One-channel digital acquisition wrapper. Reuses the repository sampler.
// Connect these handshake ports to ONE ADC backend; analog pads/channel selection
// remain outside this module. Inputs follow slider_sampler's ready/data contract.
// adc_value_async must be stable before ready rises and through sample capture.
module pressure_adc_driver #(
    parameter integer CLK_HZ = 50000000,
    parameter integer RESET_CYCLES = CLK_HZ / 50000,
    parameter integer SETTLE_CYCLES = CLK_HZ / 50000,
    parameter integer REQUEST_CYCLES = CLK_HZ / 1000000,
    parameter integer ADC_TIMEOUT_CYCLES = CLK_HZ / 500,
    parameter integer GAP_CYCLES = CLK_HZ / 1000,
    parameter integer REVERSE = 0,
    // Bypass smoothing for the short onset peak window by default.
    parameter integer FILTER_SHIFT = 0,
    // Calibration placeholders inherited from pressure_to_velocity, NOT measured.
    parameter [13:0] RAW_ZERO = 14'd0,
    parameter [13:0] RAW_FULL = 14'd2047,
    parameter [13:0] PRESS_THRESHOLD = 14'd32,
    parameter [13:0] RELEASE_THRESHOLD = 14'd16,
    parameter integer SAMPLE_TIMEOUT_CYCLES = CLK_HZ / 50
)(
    input wire clk, rst_n,
    input wire adc_ready_async,
    input wire [13:0] adc_value_async,
    output wire adc_reset_n, adc_enable, adc_request,
    output wire [1:0] error_code,
    output wire [15:0] timeout_count,
    output wire [13:0] adc_raw, sample_raw,
    output wire sample_valid, sensor_valid,
    output reg [31:0] sample_count,
    output wire [13:0] raw_value, filtered_value,
    output wire [6:0] velocity,
    output wire velocity_valid, velocity_updated, pressure_active, stale
);
    wire sampler_strobe, sampler_valid;
    slider_sampler #(
        .CLK_HZ(CLK_HZ), .RESET_CYCLES(RESET_CYCLES),
        .SETTLE_CYCLES(SETTLE_CYCLES), .REQUEST_CYCLES(REQUEST_CYCLES),
        .TIMEOUT_CYCLES(ADC_TIMEOUT_CYCLES), .GAP_CYCLES(GAP_CYCLES)
    ) sampler (
        .clk(clk), .rst_n(rst_n),
        .adc_ready_async(adc_ready_async), .adc_value_async(adc_value_async),
        .adc_reset_n(adc_reset_n), .adc_enable(adc_enable), .adc_request(adc_request),
        .sample_valid(sampler_strobe), .data_valid(sampler_valid),
        .sample_value(adc_raw), .error_code(error_code), .timeout_count(timeout_count)
    );
    // data_valid holds between successful conversions, including ADC power-down.
    // It describes digital acquisition health, not physical sensor presence.
    assign sensor_valid = sampler_valid && (error_code == 2'd0);
    assign sample_valid = sampler_strobe && sensor_valid;
    // Invert the entire 14-bit code range; calibrate endpoints AFTER inversion.
    assign sample_raw = REVERSE ? (14'h3FFF - adc_raw) : adc_raw;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) sample_count <= 0;
        else if(sample_valid) sample_count <= sample_count + 1'b1;
    end
    pressure_to_velocity #(
        .ADC_WIDTH(14), .CLK_HZ(CLK_HZ), .FILTER_SHIFT(FILTER_SHIFT),
        .RAW_ZERO(RAW_ZERO), .RAW_FULL(RAW_FULL),
        .PRESS_THRESHOLD(PRESS_THRESHOLD), .RELEASE_THRESHOLD(RELEASE_THRESHOLD),
        .TIMEOUT_CYCLES(SAMPLE_TIMEOUT_CYCLES)
    ) pressure (
        .clk(clk), .rst_n(rst_n),
        .sample_valid(sample_valid), .sensor_valid(sensor_valid), .sample_raw(sample_raw),
        .velocity(velocity), .velocity_valid(velocity_valid),
        .velocity_updated(velocity_updated), .pressure_active(pressure_active),
        .raw_value(raw_value), .filtered_value(filtered_value), .stale(stale)
    );
`ifndef SYNTHESIS
    initial begin
        if(CLK_HZ < 1 || RESET_CYCLES < 1 || SETTLE_CYCLES < 1 ||
           REQUEST_CYCLES < 1 || ADC_TIMEOUT_CYCLES < 1 || GAP_CYCLES < 1)
            $fatal(1,"ADC timing parameters must be positive");
        if(REVERSE != 0 && REVERSE != 1)
            $fatal(1,"REVERSE must be 0 or 1");
    end
`endif
endmodule
