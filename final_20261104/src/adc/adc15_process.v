`timescale 1ns/1ps
// Shared calibration/divider, independent per-channel filter/health state.
// Channels 0..11 pressure; 12 brightness, 13 bend, 14 wet.
// ADC voltage codes are unsigned V*2048, NOT a 14-bit full-scale ADC range.
// One shared 21-cycle restoring divider avoids 15 parallel division datapaths.
// LOW/HIGH/threshold codes are calibrated AFTER optional code inversion.
module adc15_process #(
    parameter integer CLK_HZ=50000000,
    parameter integer STALE_MS=100,
    parameter [13:0] MAX_VALID_CODE=14'd2048,
    parameter [14:0] REVERSE_MASK=15'd0,
    parameter [209:0] LOW_CODES={{3{14'd0}},{12{14'd64}}},
    parameter [209:0] HIGH_CODES={{3{14'd1572}},{12{14'd1900}}},
    parameter [167:0] PRESS_ON_CODES={12{14'd96}},
    parameter [167:0] PRESS_OFF_CODES={12{14'd64}},
    // Trial calibration for the former 3.3V / 24.7k series / 10k shunt circuit.
    // Set ENABLE=0 to restore the original linear map, with the chosen LOW/HIGH.
    // These parameters belong to this processor, not to the top/bank wrapper.
    parameter integer PRESSURE_CURVE_ENABLE=0,
    parameter [13:0] PRESSURE_CURVE_TOP_CODE=14'd1948,
    parameter [6:0] PRESSURE_CURVE_NUM=7'd10,
    parameter [3:0] PRESSURE_CURVE_DEN=4'd3
)(
    input wire clk,rst_n,
    input wire [11:0] pressure_capture,
    input wire sample_valid,sample_error,
    input wire [3:0] sample_channel,
    input wire [13:0] sample_value,
    output wire sample_ready,
    output reg [83:0] pressure_value,
    output wire [11:0] pressure_valid,
    output reg [11:0] pressure_updated,pressure_active,
    output reg [20:0] slider_position,
    output wire [2:0] slider_valid,
    output reg [2:0] slider_updated,
    output reg [14:0] channel_valid,channel_overrange,channel_stale,
    output reg [209:0] raw_values,filtered_values,
    output reg processing_overrun
);
    localparam IDLE=0,MAP=1,DIVIDE=2,COMMIT=3;
    localparam integer TICK_CYCLES=CLK_HZ/1000<1 ? 1 : CLK_HZ/1000;
    reg [1:0] state;
    reg [14:0] seen;
    reg [14:0] filter_acc[0:14];
    reg [7:0] age_ms[0:14];
    reg [31:0] tick_count;
    reg [3:0] channel;
    reg [13:0] filtered,low_code,high_code,span;
    reg [20:0] quotient;
    reg [14:0] remainder;
    reg [4:0] bits_left;
    reg [6:0] result;
    integer k;
    integer check_index;
    wire tick_ms=tick_count==TICK_CYCLES-1;
    wire [13:0] oriented=REVERSE_MASK[sample_channel] ?
                         MAX_VALID_CODE-sample_value : sample_value;
    wire [14:0] next_acc=seen[sample_channel] ?
         filter_acc[sample_channel]-(filter_acc[sample_channel]>>1)+{1'b0,oriented} :
         {oriented,1'b0};
    wire [13:0] next_filtered=sample_channel<12 ? oriented : next_acc[14:1];
    wire [13:0] delta=filtered-low_code;
    wire [20:0] delta_wide={{7{1'b0}},delta};
    wire [20:0] product=(delta_wide<<7)-delta_wide;
    // Reuse the existing restoring divider: velocity ~ (C-L)/(C_inf-C).
    // At the default constants these are constant x10/x3, not new dividers.
    wire [13:0] curve_gap=PRESSURE_CURVE_TOP_CODE-filtered;
    wire [20:0] curve_product=delta_wide*PRESSURE_CURVE_NUM;
    wire [27:0] curve_divisor=curve_gap*PRESSURE_CURVE_DEN;
    wire [14:0] shifted_remainder={remainder[13:0],quotient[20]};
    wire subtract_now=shifted_remainder>={1'b0,span};
    wire [20:0] quotient_next={quotient[19:0],subtract_now};
    wire [14:0] remainder_next=subtract_now ?
                          shifted_remainder-{1'b0,span} : shifted_remainder;
    wire [14:0] capture_or_slider={3'b111,pressure_capture};
    assign sample_ready=state==IDLE;
    assign pressure_valid=channel_valid[11:0];
    assign slider_valid=channel_valid[14:12];
    task invalidate_channel;
        input [3:0] index;
        begin
            channel_valid[index]<=0;seen[index]<=0;filter_acc[index]<=0;
            if(index<12) begin
                pressure_value[index*7 +:7]<=0;pressure_active[index]<=0;
            end
        end
    endtask
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=IDLE;seen<=0;tick_count<=0;channel<=0;
            filtered<=0;low_code<=0;high_code<=0;span<=1;
            quotient<=0;remainder<=0;bits_left<=0;result<=0;
            pressure_value<=0;pressure_updated<=0;pressure_active<=0;
            slider_position<={7'd64,7'd64,7'd96};slider_updated<=0;
            channel_valid<=0;channel_overrange<=0;channel_stale<=0;
            raw_values<=0;filtered_values<=0;processing_overrun<=0;
            for(k=0;k<15;k=k+1) begin filter_acc[k]<=0;age_ms[k]<=0;end
        end else begin
            pressure_updated<=0;slider_updated<=0;
            if(tick_ms) tick_count<=0;else tick_count<=tick_count+1'b1;
            if(tick_ms) begin
                for(k=0;k<15;k=k+1) begin
                    if(channel_valid[k] && capture_or_slider[k]) begin
                        if(age_ms[k]>=STALE_MS-1) begin
                            invalidate_channel(k);
                            channel_stale[k]<=1;
                        end else age_ms[k]<=age_ms[k]+1'b1;
                    end
                end
            end
            if(sample_error && sample_channel<15) begin
                invalidate_channel(sample_channel);
                if(state!=IDLE && channel==sample_channel) state<=IDLE;
            end
            if(sample_valid && !sample_ready) processing_overrun<=1;
            case(state)
                IDLE: if(sample_valid && sample_channel<15 && !sample_error &&
                         capture_or_slider[sample_channel]) begin
                    raw_values[sample_channel*14 +:14]<=sample_value;
                    channel_overrange[sample_channel]<=sample_value>MAX_VALID_CODE;
                    if(sample_value>MAX_VALID_CODE ||
                       HIGH_CODES[sample_channel*14 +:14]<=LOW_CODES[sample_channel*14 +:14] ||
                       HIGH_CODES[sample_channel*14 +:14]>MAX_VALID_CODE) begin
                        invalidate_channel(sample_channel);
                    end else begin
                        channel<=sample_channel;filtered<=next_filtered;
                        filtered_values[sample_channel*14 +:14]<=next_filtered;
                        low_code<=LOW_CODES[sample_channel*14 +:14];
                        high_code<=HIGH_CODES[sample_channel*14 +:14];
                        span<=HIGH_CODES[sample_channel*14 +:14]-LOW_CODES[sample_channel*14 +:14];
                        seen[sample_channel]<=1;
                        if(sample_channel>=12) filter_acc[sample_channel]<=next_acc;
                        state<=MAP;
                    end
                end
                MAP: begin
                    if(filtered<=low_code) begin result<=0;state<=COMMIT;end
                    else if(filtered>=high_code) begin result<=127;state<=COMMIT;end
                    else begin
                        if(channel<12 && PRESSURE_CURVE_ENABLE!=0) begin
                            quotient<=curve_product;
                            span<=curve_divisor[13:0];
                        end else quotient<=product;
                        remainder<=0;bits_left<=21;state<=DIVIDE;
                    end
                end
                DIVIDE: begin
                    quotient<=quotient_next;remainder<=remainder_next;
                    if(bits_left==1) begin
                        result<=|quotient_next[20:7] ? 7'd127 : quotient_next[6:0];
                        state<=COMMIT;
                    end
                    else bits_left<=bits_left-1'b1;
                end
                COMMIT: begin
                    state<=IDLE;
                    if(!(sample_error && sample_channel==channel) &&
                       capture_or_slider[channel]) begin
                        channel_valid[channel]<=1;channel_stale[channel]<=0;age_ms[channel]<=0;
                        if(channel<12) begin
                            pressure_updated[channel]<=1;
                            if(pressure_active[channel] ?
                               filtered>PRESS_OFF_CODES[channel*14 +:14] :
                               filtered>=PRESS_ON_CODES[channel*14 +:14]) begin
                                pressure_active[channel]<=1;
                                pressure_value[channel*7 +:7]<=result==0 ? 7'd1 : result;
                            end else begin
                                pressure_active[channel]<=0;pressure_value[channel*7 +:7]<=0;
                            end
                        end else begin
                            slider_position[(channel-12)*7 +:7]<=result;
                            slider_updated[channel-12]<=1;
                        end
                    end
                end
                default: state<=IDLE;
            endcase
            // Preserve the onset-only capture policy: reset idle pressure state
            // while retaining RAW diagnostics; discard post-window conversions.
            for(k=0;k<12;k=k+1) begin
                if(!pressure_capture[k]) begin
                    channel_valid[k]<=0;channel_stale[k]<=0;channel_overrange[k]<=0;
                    pressure_active[k]<=0;pressure_updated[k]<=0;
                    pressure_value[k*7 +:7]<=0;filter_acc[k]<=0;seen[k]<=0;age_ms[k]<=0;
                end
            end
            if(state!=IDLE && channel<12 && !pressure_capture[channel]) state<=IDLE;
            // Fault wins over an in-flight mapping, including MAP/DIVIDE.
            if(sample_error && state!=IDLE && sample_channel==channel) state<=IDLE;
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(CLK_HZ<1 || STALE_MS<2 || STALE_MS>255) $fatal(1,"STALE_MS must be 2..255");
        for(check_index=0;check_index<15;check_index=check_index+1)
            if(HIGH_CODES[check_index*14 +:14]<=LOW_CODES[check_index*14 +:14] || HIGH_CODES[check_index*14 +:14]>MAX_VALID_CODE)
                $fatal(1,"Invalid per-channel calibration");
        for(check_index=0;check_index<12;check_index=check_index+1)
            if(PRESS_OFF_CODES[check_index*14 +:14]>=PRESS_ON_CODES[check_index*14 +:14] ||
               PRESS_ON_CODES[check_index*14 +:14]>=HIGH_CODES[check_index*14 +:14])
                $fatal(1,"Invalid pressure thresholds");
        if(PRESSURE_CURVE_ENABLE!=0) begin
            if(PRESSURE_CURVE_NUM==0 || PRESSURE_CURVE_DEN==0 ||
               PRESSURE_CURVE_TOP_CODE>MAX_VALID_CODE)
                $fatal(1,"Invalid pressure curve coefficients");
            for(check_index=0;check_index<12;check_index=check_index+1) begin
                if(PRESSURE_CURVE_TOP_CODE<=HIGH_CODES[check_index*14 +:14] ||
                   (PRESSURE_CURVE_TOP_CODE-LOW_CODES[check_index*14 +:14])*PRESSURE_CURVE_DEN>16383 ||
                   (HIGH_CODES[check_index*14 +:14]-LOW_CODES[check_index*14 +:14])*PRESSURE_CURVE_NUM>2097151)
                    $fatal(1,"Curve calibration exceeds divider/velocity range");
            end
        end
    end
`endif
endmodule

