`timescale 1ns/1ps
// FSR402 continuous-pressure processor, one channel per instance, Verilog-2001.
// Digital ADC input only; not an ADC driver or voltage protection circuit.
// All ports use clk. Accept on sample_valid && sensor_valid.
// Harder pressure must give a larger unsigned raw code.
// Defaults are placeholders, not measured calibration or ADC voltage ratings.
// Accept/filter/product -> normalize -> commit: 2 clk after acceptance.
// Consecutive samples are allowed; updated can remain high for consecutive results.
// velocity_valid holds between samples; fault/timeout/reset clears gain and validity.
// pressure_active describes force only; MPR121 still owns musical note_gate.
// instrument_voice already applies velocity; do not multiply again downstream.
module pressure_to_velocity #(
    parameter integer ADC_WIDTH = 14,
    parameter integer CLK_HZ = 50000000,
    parameter integer FILTER_SHIFT = 2,
    parameter [ADC_WIDTH-1:0] RAW_ZERO = 0,
    parameter [ADC_WIDTH-1:0] RAW_FULL = 2047,
    parameter [ADC_WIDTH-1:0] PRESS_THRESHOLD = 32,
    parameter [ADC_WIDTH-1:0] RELEASE_THRESHOLD = 16,
    parameter integer TIMEOUT_CYCLES = CLK_HZ / 50
) (
    input wire clk, rst_n, sample_valid, sensor_valid,
    input wire [ADC_WIDTH-1:0] sample_raw,
    output reg [6:0] velocity,
    output reg velocity_valid, velocity_updated, pressure_active,
    output reg [ADC_WIDTH-1:0] raw_value, filtered_value,
    output reg stale
);
    localparam integer ACC_WIDTH = ADC_WIDTH + FILTER_SHIFT;
    localparam integer PRODUCT_WIDTH = ADC_WIDTH + 7;
    localparam [ADC_WIDTH-1:0] SPAN =
        RAW_FULL > RAW_ZERO ? RAW_FULL - RAW_ZERO : 1;
    reg seen;
    reg [ACC_WIDTH-1:0] filter_acc;
    wire [ACC_WIDTH-1:0] sample_extended = {{FILTER_SHIFT{1'b0}}, sample_raw};
    // Fractional accumulator preserves sub-code changes; shift=0 bypasses.
    wire [ACC_WIDTH-1:0] next_acc = seen ?
        filter_acc - (filter_acc >> FILTER_SHIFT) + sample_extended :
        (sample_extended << FILTER_SHIFT);
    wire [ADC_WIDTH-1:0] next_filtered = next_acc >> FILTER_SHIFT;
    wire [ADC_WIDTH-1:0] above_zero =
        next_filtered > RAW_ZERO ? next_filtered - RAW_ZERO : 0;
    wire [PRODUCT_WIDTH-1:0] next_product = above_zero * 7'd127;
    reg product_valid, normalize_valid;
    reg [PRODUCT_WIDTH-1:0] product;
    reg [1:0] endpoint;
    reg [6:0] normalized;
    reg [ADC_WIDTH-1:0] raw_p1, filtered_p1, raw_p2, filtered_p2;
    wire [PRODUCT_WIDTH-1:0] quotient = product / SPAN;
    reg [31:0] age;
    wire timeout_now = (TIMEOUT_CYCLES > 0) && !sample_valid &&
                       (age >= TIMEOUT_CYCLES - 1);
    wire fault_now = !sensor_valid || timeout_now;
    wire active_next = pressure_active ?
        (filtered_p2 > RELEASE_THRESHOLD) : (filtered_p2 >= PRESS_THRESHOLD);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            velocity <= 0; velocity_valid <= 0; velocity_updated <= 0;
            pressure_active <= 0; raw_value <= 0; filtered_value <= 0;
            stale <= 0; seen <= 0; filter_acc <= 0; age <= 0;
            product_valid <= 0; normalize_valid <= 0; product <= 0;
            endpoint <= 0; normalized <= 0;
            raw_p1 <= 0; filtered_p1 <= 0; raw_p2 <= 0; filtered_p2 <= 0;
        end else begin
            velocity_updated <= 0;
            if (!sensor_valid || sample_valid) age <= 0;
            else if (TIMEOUT_CYCLES > 0 && age < TIMEOUT_CYCLES) age <= age + 1'b1;
            if (fault_now) begin
                velocity <= 0; velocity_valid <= 0; pressure_active <= 0;
                raw_value <= 0; filtered_value <= 0;
                stale <= sensor_valid && timeout_now;
                seen <= 0; filter_acc <= 0;
                product_valid <= 0; normalize_valid <= 0;
            end else begin
                if (sample_valid) stale <= 0;
                product_valid <= sample_valid;
                normalize_valid <= product_valid;
                if (sample_valid) begin
                    seen <= 1; filter_acc <= next_acc; product <= next_product;
                    endpoint <= next_filtered <= RAW_ZERO ? 2'd1 :
                                next_filtered >= RAW_FULL ? 2'd2 : 2'd0;
                    raw_p1 <= sample_raw; filtered_p1 <= next_filtered;
                end
                if (product_valid) begin
                    normalized <= endpoint == 1 ? 7'd0 :
                                  endpoint == 2 ? 7'd127 : quotient[6:0];
                    raw_p2 <= raw_p1; filtered_p2 <= filtered_p1;
                end
                if (normalize_valid) begin
                    raw_value <= raw_p2; filtered_value <= filtered_p2;
                    pressure_active <= active_next;
                    velocity <= !active_next ? 7'd0 : normalized == 0 ? 7'd1 : normalized;
                    velocity_valid <= 1; velocity_updated <= 1;
                end
            end
        end
    end
`ifndef SYNTHESIS
    initial begin
        if (ADC_WIDTH < 4 || ADC_WIDTH > 24) $fatal(1, "ADC_WIDTH must be 4..24");
        if (FILTER_SHIFT < 0 || FILTER_SHIFT > 8) $fatal(1, "FILTER_SHIFT must be 0..8");
        if (CLK_HZ < 1 || TIMEOUT_CYCLES < 0 ||
            (TIMEOUT_CYCLES > 0 && TIMEOUT_CYCLES < 3))
            $fatal(1, "Use TIMEOUT_CYCLES=0 or >=3");
        if (!(RAW_ZERO <= RELEASE_THRESHOLD && RELEASE_THRESHOLD < PRESS_THRESHOLD &&
              PRESS_THRESHOLD < RAW_FULL))
            $fatal(1, "Require RAW_ZERO <= RELEASE_THRESHOLD < PRESS_THRESHOLD < RAW_FULL");
    end
`endif
endmodule
