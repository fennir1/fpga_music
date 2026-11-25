`timescale 1ns/1ps
// Digital integration test top: real MPR121 I2C + one ADC handshake backend.
// One selected electrode / one FSR association; not a polyphonic synthesizer.
// Board wrapper must provide the ADC backend, clock/reset and physical pin mapping.
module pressure_test_top #(
    parameter integer CLK_HZ = 50000000,
    parameter integer TEST_KEY = 0,
    parameter integer BASE_NOTE = 60,
    parameter integer BAUD = 115200,
    parameter integer REPORT_CYCLES = CLK_HZ / 10,
    parameter integer REPORT_FIFO_DEPTH = 8,
    parameter integer CAPTURE_CYCLES = CLK_HZ / 500,
    parameter integer PRE_CAPTURE_CYCLES = CLK_HZ / 500,
    parameter [6:0] DEFAULT_VELOCITY = 7'd96,
    parameter [6:0] MIN_VELOCITY = 7'd1,
    parameter integer ADC_RESET_CYCLES = CLK_HZ / 50000,
    parameter integer ADC_SETTLE_CYCLES = CLK_HZ / 50000,
    parameter integer ADC_REQUEST_CYCLES = CLK_HZ / 1000000,
    parameter integer ADC_TIMEOUT_CYCLES = CLK_HZ / 500,
    parameter integer ADC_GAP_CYCLES = CLK_HZ / 1000,
    parameter integer SAMPLE_TIMEOUT_CYCLES = CLK_HZ / 50,
    parameter integer REVERSE = 0,
    parameter integer FILTER_SHIFT = 0,
    parameter [13:0] RAW_ZERO = 14'd0,
    parameter [13:0] RAW_FULL = 14'd2047,
    parameter [13:0] PRESS_THRESHOLD = 14'd32,
    parameter [13:0] RELEASE_THRESHOLD = 14'd16,
    parameter integer I2C_HZ = 100000,
    parameter [6:0] TOUCH_ADDR = 7'h5A,
    parameter [7:0] TOUCH_THRESHOLD = 8'd12,
    parameter [7:0] TOUCH_RELEASE_THRESHOLD = 8'd6,
    parameter integer TOUCH_POWERUP_CYCLES = CLK_HZ / 20,
    parameter integer TOUCH_RESET_WAIT_CYCLES = CLK_HZ / 1000,
    parameter integer TOUCH_SETTLE_CYCLES = CLK_HZ / 50,
    parameter integer TOUCH_POLL_CYCLES = CLK_HZ / 500,
    parameter integer I2C_TIMEOUT_CYCLES = CLK_HZ / 100
)(
    input wire sys_clk, rst_n,
    inout wire scl, sda,
    input wire adc_ready_async,
    input wire [13:0] adc_value_async,
    output wire adc_reset_n, adc_enable, adc_request,
    output wire uart_tx_out,
    output wire note_gate, note_trigger,
    output wire [6:0] note_id, note_velocity,
    output wire note_velocity_valid,
    output wire [13:0] raw_value, filtered_value,
    output wire [6:0] pressure_velocity,
    output wire pressure_valid, pressure_updated, pressure_active, pressure_stale,
    output wire [1:0] adc_error_code,
    output wire [15:0] adc_timeout_count,
    output wire [31:0] sample_count,
    output wire [11:0] touch_state,
    output wire touch_sample_valid, touch_ready, touch_error,
    output wire [3:0] touch_error_code,
    output wire capture_busy, capture_done, capture_cancelled, fallback_used,
    output wire report_busy, report_overflow,
    output wire [31:0] report_dropped_events,
    output wire [7:0] report_queued_events
);
    localparam [3:0] REPORT_KEY = TEST_KEY;
    wire [11:0] touch_raw, touch_on;
    wire [83:0] mapped_note_ids;
    wire selected_gate = touch_state[TEST_KEY];
    wire selected_trigger = touch_on[TEST_KEY];
    wire adc_sample_valid, adc_sensor_valid;
    wire [13:0] adc_raw, adc_sample_raw;
    wire [11:0] unused_touch_off;
    wire unused_event_valid;
    wire [83:0] unused_fixed_velocities;
    wire [7:0] unused_touch_error_register;

    mpr121_ctrl #(
        .CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ), .DEVICE_ADDR(TOUCH_ADDR),
        .TOUCH_THRESHOLD(TOUCH_THRESHOLD), .RELEASE_THRESHOLD(TOUCH_RELEASE_THRESHOLD),
        .POWERUP_CYCLES(TOUCH_POWERUP_CYCLES),
        .RESET_WAIT_CYCLES(TOUCH_RESET_WAIT_CYCLES), .SETTLE_CYCLES(TOUCH_SETTLE_CYCLES),
        .POLL_CYCLES(TOUCH_POLL_CYCLES), .I2C_TIMEOUT_CYCLES(I2C_TIMEOUT_CYCLES)
    ) touch (
        .clk(sys_clk), .rst_n(rst_n), .scl(scl), .sda(sda),
        .touch_state(touch_raw), .touch_valid(touch_sample_valid),
        .ready(touch_ready), .error(touch_error), .error_code(touch_error_code),
        .error_register(unused_touch_error_register)
    );
    touch_note_mapper #(.BASE_NOTE(BASE_NOTE),.FIXED_VELOCITY(96)) mapper (
        .clk(sys_clk), .rst_n(rst_n),
        .touch_state(touch_raw), .touch_valid(touch_sample_valid),
        .sensor_ready(touch_ready), .sensor_error(touch_error),
        .note_gate(touch_state), .note_on(touch_on), .note_off(unused_touch_off),
        .event_valid(unused_event_valid), .note_ids(mapped_note_ids),
        .velocities(unused_fixed_velocities)
    );
    // Mapper constants identify the selected key; mapper fixed velocities are unused.
    assign note_id = mapped_note_ids[TEST_KEY*7 +: 7];

    pressure_adc_driver #(
        .CLK_HZ(CLK_HZ), .RESET_CYCLES(ADC_RESET_CYCLES),
        .SETTLE_CYCLES(ADC_SETTLE_CYCLES), .REQUEST_CYCLES(ADC_REQUEST_CYCLES),
        .ADC_TIMEOUT_CYCLES(ADC_TIMEOUT_CYCLES), .GAP_CYCLES(ADC_GAP_CYCLES),
        .SAMPLE_TIMEOUT_CYCLES(SAMPLE_TIMEOUT_CYCLES), .REVERSE(REVERSE),
        .FILTER_SHIFT(FILTER_SHIFT), .RAW_ZERO(RAW_ZERO), .RAW_FULL(RAW_FULL),
        .PRESS_THRESHOLD(PRESS_THRESHOLD), .RELEASE_THRESHOLD(RELEASE_THRESHOLD)
    ) acquisition (
        .clk(sys_clk), .rst_n(rst_n),
        .adc_ready_async(adc_ready_async), .adc_value_async(adc_value_async),
        .adc_reset_n(adc_reset_n), .adc_enable(adc_enable), .adc_request(adc_request),
        .error_code(adc_error_code), .timeout_count(adc_timeout_count),
        .adc_raw(adc_raw), .sample_raw(adc_sample_raw),
        .sample_valid(adc_sample_valid), .sensor_valid(adc_sensor_valid),
        .sample_count(sample_count), .raw_value(raw_value), .filtered_value(filtered_value),
        .velocity(pressure_velocity), .velocity_valid(pressure_valid),
        .velocity_updated(pressure_updated), .pressure_active(pressure_active),
        .stale(pressure_stale)
    );
    note_velocity_capture #(
        .CLK_HZ(CLK_HZ), .CAPTURE_CYCLES(CAPTURE_CYCLES),
        .PRE_CAPTURE_CYCLES(PRE_CAPTURE_CYCLES),
        .DEFAULT_VELOCITY(DEFAULT_VELOCITY), .MIN_VELOCITY(MIN_VELOCITY)
    ) onset (
        .clk(sys_clk), .rst_n(rst_n),
        .note_gate_in(selected_gate), .note_trigger_in(selected_trigger),
        .pressure_value(pressure_velocity), .pressure_valid(pressure_valid),
        .pressure_updated(pressure_updated),
        .note_gate_out(note_gate), .note_trigger_out(note_trigger),
        .note_velocity(note_velocity), .note_velocity_valid(note_velocity_valid),
        .capture_busy(capture_busy), .capture_done(capture_done),
        .capture_cancelled(capture_cancelled), .fallback_used(fallback_used)
    );
    pressure_report #(
        .CLK_HZ(CLK_HZ), .BAUD(BAUD),
        .REPORT_CYCLES(REPORT_CYCLES), .FIFO_DEPTH(REPORT_FIFO_DEPTH)
    ) report (
        .clk(sys_clk), .rst_n(rst_n),
        .raw_value(raw_value), .filtered_value(filtered_value),
        .pressure_value(pressure_velocity), .pressure_valid(pressure_valid),
        .pressure_updated(pressure_updated), .touch_state(touch_state),
        .key_index(REPORT_KEY), .note_gate_in(selected_gate), .note_gate_out(note_gate),
        .capture_busy(capture_busy), .capture_done(capture_done),
        .capture_cancelled(capture_cancelled), .fallback_used(fallback_used),
        .note_velocity(note_velocity), .adc_error(adc_error_code),
        .tx(uart_tx_out), .dropped_events(report_dropped_events),
        .event_overflow(report_overflow), .queued_events(report_queued_events),
        .report_busy(report_busy)
    );
`ifndef SYNTHESIS
    initial begin
        if(TEST_KEY < 0 || TEST_KEY > 11)
            $fatal(1,"TEST_KEY must be 0..11");
    end
`endif
endmodule
