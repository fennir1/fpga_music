`timescale 1ns/1ps
// GW5AST-138 PG484A Bank2 GPIO ADC frontend. ONE shared ADCLRC.
// Each p/n input MUST be one genuine Bank2 A/B differential pad pair.
// For single-ended 0..1V sensing, wire the negative PIN to analog ground.
// Do not replace adc_n with a Verilog constant: the real negative pad is needed.
module adc15_bank2 #(
    parameter integer CLK_HZ=50000000,
    parameter integer SLIDER_PERIOD_CYCLES=CLK_HZ/200,
    parameter integer STALE_MS=100,
    parameter integer RESET_CYCLES=CLK_HZ/50000,
    parameter integer SETTLE_CYCLES=CLK_HZ/50000,
    parameter integer REQUEST_CYCLES=CLK_HZ/1000000,
    parameter integer TIMEOUT_CYCLES=CLK_HZ/50,
    // Retain the repository's Bank2 hardware profile; measure conversion time.
    parameter [2:0] SAMPLE_COUNT=3'd3,
    parameter [2:0] RATE_CHANGE=3'd3,
    parameter [1:0] ADC_DIV=2'd0,
    parameter [9:0] FSCAL=10'd653,
    parameter [11:0] OFFSET=12'd0,
    parameter [14:0] REVERSE_MASK=15'd0,
    parameter [209:0] LOW_CODES={15{14'd0}},
    parameter [209:0] HIGH_CODES={{3{14'd1572}},{12{14'd2047}}},
    parameter [167:0] PRESS_ON_CODES={12{14'd32}},
    parameter [167:0] PRESS_OFF_CODES={12{14'd16}}
)(
    input wire clk,rst_n,
    input wire [14:0] adc_p,adc_n,
    input wire [11:0] pressure_capture, // high only during onset capture
    output wire [83:0] pressure_value,
    output wire [11:0] pressure_valid,pressure_updated,pressure_active,
    output wire [20:0] slider_position,
    output wire [2:0] slider_valid,slider_updated,
    output wire [14:0] channel_valid,channel_overrange,channel_stale,
    output wire [209:0] raw_values,filtered_values,
    output wire [14:0] pad_enable_debug,
    output wire [11:0] pending_debug,
    output wire [3:0] active_channel,
    output wire sample_valid_debug,sample_error_debug,
    output wire [3:0] sample_channel_debug,
    output wire [1:0] error_code,
    output wire [15:0] timeout_count,
    output wire pressure_round_done,superframe_done,
    output wire [31:0] last_slot_cycles,last_pressure_round_cycles,
    output wire processing_overrun
);
    wire adc_reset_n,adc_enable,adc_request,adc_ready;
    wire [13:0] adc_value,sample_value;
    wire sample_valid,sample_error,sample_ready;
    wire [3:0] sample_channel;
    assign sample_valid_debug=sample_valid;
    assign sample_error_debug=sample_error;
    assign sample_channel_debug=sample_channel;
    genvar pad;
    generate for(pad=0;pad<15;pad=pad+1) begin:g_adc_pad
        (* keep = 1 *) TLVDS_IBUF_ADC u_pad(
            .I(adc_p[pad]),.IB(adc_n[pad]),.ADCEN(pad_enable_debug[pad]));
    end endgenerate
    ADCLRC #(
        .DYN_BKEN("TRUE"),.BUF_BK2_EN(6'b000001),.BUF_BK3_EN(6'b000001),
        .ADC_MODE(1'b1),.CLK_SEL(1'b0),.PIOCLK_SEL(1'b0),.DIV_CTL(ADC_DIV),
        .VSEN_CTL_SEL(1'b0),.VSEN_CTL(3'b010),
        .SAMPLE_CNT_SEL(SAMPLE_COUNT),.RATE_CHANGE_CTRL(RATE_CHANGE)
    ) u_adc_hard (
        .ADCINBK2A(1'b0),.ADCINBK2B(1'b0),.ADCINBK3A(1'b0),.ADCINBK3B(1'b0),
        .ADCINBK4A(1'b0),.ADCINBK4B(1'b0),.ADCINBK5A(1'b0),.ADCINBK5B(1'b0),
        .VSENCTL(3'b010),.FSCAL_VALUE(FSCAL),.OFFSET_VALUE(OFFSET),
        .ADCEN(adc_enable),.CLK(1'b0),.DRSTN(adc_reset_n),.ADCREQI(adc_request),
        .ADCRDY(adc_ready),.ADCVALUE(adc_value));
    adc15_scan #(
        .CLK_HZ(CLK_HZ),.SLIDER_PERIOD_CYCLES(SLIDER_PERIOD_CYCLES),
        .RESET_CYCLES(RESET_CYCLES),.SETTLE_CYCLES(SETTLE_CYCLES),
        .REQUEST_CYCLES(REQUEST_CYCLES),.TIMEOUT_CYCLES(TIMEOUT_CYCLES)
    ) u_scan (
        .clk(clk),.rst_n(rst_n),.pressure_capture(pressure_capture),
        .adc_ready_async(adc_ready),.adc_value_async(adc_value),.sample_ready(sample_ready),
        .pad_en(pad_enable_debug),.adc_reset_n(adc_reset_n),.adc_enable(adc_enable),
        .adc_request(adc_request),.sample_valid(sample_valid),.sample_channel(sample_channel),
        .sample_value(sample_value),.sample_error(sample_error),.error_code(error_code),
        .timeout_count(timeout_count),.pressure_round_done(pressure_round_done),
        .superframe_done(superframe_done),.last_slot_cycles(last_slot_cycles),
        .last_pressure_round_cycles(last_pressure_round_cycles),
        .pending_debug(pending_debug),.active_channel(active_channel));
    adc15_process #(
        .CLK_HZ(CLK_HZ),.STALE_MS(STALE_MS),.REVERSE_MASK(REVERSE_MASK),
        .LOW_CODES(LOW_CODES),.HIGH_CODES(HIGH_CODES),
        .PRESS_ON_CODES(PRESS_ON_CODES),.PRESS_OFF_CODES(PRESS_OFF_CODES)
    ) u_process (
        .clk(clk),.rst_n(rst_n),.pressure_capture(pressure_capture),
        .sample_valid(sample_valid),.sample_error(sample_error),
        .sample_channel(sample_channel),.sample_value(sample_value),.sample_ready(sample_ready),
        .pressure_value(pressure_value),.pressure_valid(pressure_valid),
        .pressure_updated(pressure_updated),.pressure_active(pressure_active),
        .slider_position(slider_position),.slider_valid(slider_valid),.slider_updated(slider_updated),
        .channel_valid(channel_valid),.channel_overrange(channel_overrange),.channel_stale(channel_stale),
        .raw_values(raw_values),.filtered_values(filtered_values),.processing_overrun(processing_overrun));
endmodule

