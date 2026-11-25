`timescale 1ns/1ps
// One FSR channel and one selected note capture. Inputs are synchronous to clk.
// This module reports digital values; it does not drive ADC or sensor pins.
module pressure_report #(
    parameter integer CLK_HZ = 50000000,
    parameter integer BAUD = 115200,
    parameter integer REPORT_CYCLES = CLK_HZ / 10, // 0 disables status reports
    parameter integer FIFO_DEPTH = 8             // power of two, 2..16
)(
    input wire clk, input wire rst_n,
    input wire [13:0] raw_value, filtered_value,
    input wire [6:0] pressure_value,
    input wire pressure_valid, pressure_updated,
    input wire [11:0] touch_state,
    input wire [3:0] key_index,
    input wire note_gate_in, note_gate_out,
    input wire capture_busy, capture_done, capture_cancelled, fallback_used,
    input wire [6:0] note_velocity,
    input wire [1:0] adc_error,
    output wire tx,
    output reg [31:0] dropped_events,
    output reg event_overflow,
    output wire [7:0] queued_events,
    output wire report_busy
);
    localparam integer US_DIV = CLK_HZ / 1000000;
    localparam integer PTR_W = (FIFO_DEPTH <= 2) ? 1 :
                              (FIFO_DEPTH <= 4) ? 2 :
                              (FIFO_DEPTH <= 8) ? 3 : 4;
    localparam integer RECORD_W = 168;
    localparam integer FRAME_LEN = 111;
    localparam [1:0] IDLE=0, ISSUE=1, WAIT_DONE=2;
    reg [31:0] us_count, timestamp_us, sample_count, report_count;
    reg previous_valid;
    reg [1:0] previous_error;
    reg [RECORD_W-1:0] fifo [0:FIFO_DEPTH-1];
    reg [PTR_W-1:0] read_ptr, write_ptr;
    reg [PTR_W:0] fifo_count;
    reg [RECORD_W-1:0] status_record;
    reg status_pending;
    reg [2:0] event_burst;
    reg [1:0] state;
    reg [FRAME_LEN*8-1:0] message;
    reg [6:0] byte_index;
    reg uart_start;
    reg [7:0] uart_data;
    wire uart_busy, uart_done;
    wire periodic_tick = (REPORT_CYCLES > 0) &&
                         (report_count == REPORT_CYCLES-1);
    wire event_request = capture_done || capture_cancelled ||
                         (previous_valid && !pressure_valid) ||
                         ((adc_error != 0) && (adc_error != previous_error));
    wire pop_status = (state == IDLE) && status_pending &&
                      ((fifo_count == 0) || (event_burst >= 4));
    wire pop_event = (state == IDLE) && (fifo_count != 0) && !pop_status;
    wire push_event = event_request && ((fifo_count < FIFO_DEPTH) || pop_event);
    wire [31:0] next_sample_count = sample_count + {31'b0, pressure_updated};
    wire [RECORD_W-1:0] current_record = {
        timestamp_us, 2'b0,raw_value, 2'b0,filtered_value,
        pressure_value,pressure_valid, next_sample_count, touch_state,key_index,
        note_gate_in,note_gate_out,capture_busy,capture_done,
        capture_cancelled,fallback_used,note_velocity,
        dropped_events,adc_error,event_overflow
    };
    assign queued_events = fifo_count;
    assign report_busy = (state != IDLE) || (fifo_count != 0) || status_pending;

    function [7:0] hex_digit;
        input [3:0] x;
        begin hex_digit = (x < 10) ? (8'h30+x) : (8'h41+x-10); end
    endfunction
    function [FRAME_LEN*8-1:0] render;
        input [RECORD_W-1:0] record;
        input is_event;
        reg [31:0] stamp, samples, dropped;
        reg [15:0] raw, filtered;
        reg [6:0] pressure, velocity;
        reg valid, gate_in, gate_out, busy, done, cancelled, fallback, overflow;
        reg [11:0] touch;
        reg [3:0] key;
        reg [1:0] error;
        reg [FRAME_LEN*8-1:0] text_line;
        integer i;
        begin
            {stamp,raw,filtered,pressure,valid,samples,touch,key,
             gate_in,gate_out,busy,done,cancelled,fallback,velocity,
             dropped,error,overflow} = record;
            text_line = "PRS1 S T=00000000 R=0000 F=0000 P=00 V=0 U=00000000 G=000 K=0 I=0 O=0 B=0 N=0 C=0 L=0 A=00 D=00000000 X=0 Q=0\015\012";
            text_line[(FRAME_LEN-5)*8-1 -: 8] = is_event ? "E" : "S";
            for(i=0;i<8;i=i+1) begin
                text_line[(FRAME_LEN-9-i)*8-1 -: 8] = hex_digit(stamp[(7-i)*4 +: 4]);
                text_line[(FRAME_LEN-43-i)*8-1 -: 8] = hex_digit(samples[(7-i)*4 +: 4]);
                text_line[(FRAME_LEN-93-i)*8-1 -: 8] = hex_digit(dropped[(7-i)*4 +: 4]);
            end
            for(i=0;i<4;i=i+1) begin
                text_line[(FRAME_LEN-20-i)*8-1 -: 8] = hex_digit(raw[(3-i)*4 +: 4]);
                text_line[(FRAME_LEN-27-i)*8-1 -: 8] = hex_digit(filtered[(3-i)*4 +: 4]);
            end
            for(i=0;i<3;i=i+1)
                text_line[(FRAME_LEN-54-i)*8-1 -: 8] = hex_digit(touch[(2-i)*4 +: 4]);
            text_line[(FRAME_LEN-34)*8-1 -: 16] = {hex_digit({1'b0,pressure[6:4]}),hex_digit(pressure[3:0])};
            text_line[(FRAME_LEN-88)*8-1 -: 16] = {hex_digit({1'b0,velocity[6:4]}),hex_digit(velocity[3:0])};
            text_line[(FRAME_LEN-39)*8-1 -: 8] = valid ? "1" : "0";
            text_line[(FRAME_LEN-60)*8-1 -: 8] = hex_digit(key);
            text_line[(FRAME_LEN-64)*8-1 -: 8] = gate_in ? "1" : "0";
            text_line[(FRAME_LEN-68)*8-1 -: 8] = gate_out ? "1" : "0";
            text_line[(FRAME_LEN-72)*8-1 -: 8] = busy ? "1" : "0";
            text_line[(FRAME_LEN-76)*8-1 -: 8] = done ? "1" : "0";
            text_line[(FRAME_LEN-80)*8-1 -: 8] = cancelled ? "1" : "0";
            text_line[(FRAME_LEN-84)*8-1 -: 8] = fallback ? "1" : "0";
            text_line[(FRAME_LEN-104)*8-1 -: 8] = hex_digit({2'b0,error});
            text_line[(FRAME_LEN-108)*8-1 -: 8] = overflow ? "1" : "0";
            render = text_line;
        end
    endfunction
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) u_uart (
        .clk(clk),.rst_n(rst_n),.start(uart_start),.data(uart_data),
        .tx(tx),.busy(uart_busy),.done(uart_done)
    );
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            us_count<=0; timestamp_us<=0; sample_count<=0; report_count<=0;
            previous_valid<=0; previous_error<=0;
            read_ptr<=0; write_ptr<=0; fifo_count<=0;
            status_record<=0; status_pending<=0; event_burst<=0;
            dropped_events<=0; event_overflow<=0;
            state<=IDLE; message<=0; byte_index<=0; uart_start<=0; uart_data<=0;
        end else begin
            uart_start<=0;
            previous_valid<=pressure_valid;
            previous_error<=adc_error;
            sample_count<=next_sample_count;
            if(us_count == US_DIV-1) begin us_count<=0; timestamp_us<=timestamp_us+1'b1; end
            else us_count<=us_count+1'b1;
            if(REPORT_CYCLES > 0) begin
                if(periodic_tick) report_count<=0;
                else report_count<=report_count+1'b1;
            end else report_count<=0;
            if(pop_status) status_pending<=0;
            if(periodic_tick) begin status_record<=current_record; status_pending<=1; end
            if(push_event) begin
                fifo[write_ptr]<=current_record;
                write_ptr<=write_ptr+1'b1;
            end
            if(pop_event) read_ptr<=read_ptr+1'b1;
            case({push_event,pop_event})
                2'b10: fifo_count<=fifo_count+1'b1;
                2'b01: fifo_count<=fifo_count-1'b1;
                default: ;
            endcase
            if(event_request && !push_event) begin
                if(dropped_events != 32'hFFFFFFFF) dropped_events<=dropped_events+1'b1;
                event_overflow<=1;
            end
            case(state)
                IDLE: begin
                    if(pop_event) begin
                        message<=render(fifo[read_ptr],1'b1);
                        byte_index<=0; state<=ISSUE;
                        if(event_burst < 4) event_burst<=event_burst+1'b1;
                    end else if(pop_status) begin
                        message<=render(status_record,1'b0);
                        byte_index<=0; state<=ISSUE; event_burst<=0;
                    end
                end
                ISSUE: if(!uart_busy) begin
                    uart_data<=message[(FRAME_LEN-byte_index)*8-1 -: 8];
                    uart_start<=1; state<=WAIT_DONE;
                end
                WAIT_DONE: if(uart_done) begin
                    if(byte_index == FRAME_LEN-1) state<=IDLE;
                    else begin byte_index<=byte_index+1'b1; state<=ISSUE; end
                end
                default: state<=IDLE;
            endcase
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(CLK_HZ < 1000000 || CLK_HZ % 1000000 != 0)
            $fatal(1,"CLK_HZ must be a positive multiple of 1 MHz");
        if(BAUD <= 0 || (CLK_HZ+BAUD/2)/BAUD < 2)
            $fatal(1,"Invalid UART divider");
        if(REPORT_CYCLES < 0 || FIFO_DEPTH < 2 || FIFO_DEPTH > 16 ||
           ((FIFO_DEPTH & (FIFO_DEPTH-1)) != 0))
            $fatal(1,"Invalid report period or FIFO depth");
    end
`endif
endmodule
