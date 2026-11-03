// Simulation fixtures for external ADC and HDMI only; excluded from synthesis.
module adc15_bank2 #(
    parameter integer CLK_HZ=50000000,
    parameter integer SLIDER_DECIMATE=1,
    parameter integer PRIORITY_ENABLE=1,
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
    input wire [11:0] key_on,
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
assign pressure_value=0;
assign pressure_valid=0;
assign pressure_updated=0;
assign pressure_active=0;
assign slider_position=0;
assign slider_valid=0;
assign slider_updated=0;
assign channel_valid=0;
assign channel_overrange=0;
assign channel_stale=0;
assign raw_values=0;
assign filtered_values=0;
assign pad_enable_debug=0;
assign pending_debug=0;
assign active_channel=0;
assign sample_valid_debug=0;
assign sample_error_debug=0;
assign sample_channel_debug=0;
assign error_code=0;
assign timeout_count=0;
assign pressure_round_done=0;
assign superframe_done=0;
assign last_slot_cycles=0;
assign last_pressure_round_cycles=0;
assign processing_overrun=0;
endmodule
module hdmi_view #(
    parameter integer SAMPLE_RATE_HZ = 48000,
    parameter integer PIXEL_HZ       = 51250000
)(
    input  wire               sys_clk,
    input  wire               sys_rst_n,

    // 音频观察口，全部在 sys_clk 域，二补码 signed16，零点 0。
    input  wire               sample_valid,
    input  wire signed [15:0] sample_l,
    input  wire signed [15:0] sample_r,

    output wire               tmds_clk_p,
    output wire               tmds_clk_n,
    output wire [2:0]         tmds_d_p,
    output wire [2:0]         tmds_d_n
);
assign tmds_clk_p=0;
assign tmds_clk_n=0;
assign tmds_d_p=0;
assign tmds_d_n=0;
endmodule
