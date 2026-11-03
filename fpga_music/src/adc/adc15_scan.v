`timescale 1ns/1ps
// One converter, 15 analog inputs. Verilog-2001, all digital state uses clk.
// SLIDER_DECIMATE=1: P0..P11,S0; P0..P11,S1; P0..P11,S2.
// SLIDER_DECIMATE=0: P0..P11,S0,S1,S2.
// key_on sets pending requests. At most one priority slot is inserted before
// each background slot; priority selection itself is round-robin.
// No active conversion is preempted. Tags and pad_en are stable until complete.
module adc15_scan #(
    parameter integer CLK_HZ=50000000,
    parameter integer SLIDER_DECIMATE=1,
    parameter integer PRIORITY_ENABLE=1,
    parameter integer RESET_CYCLES=CLK_HZ/50000,
    parameter integer SETTLE_CYCLES=CLK_HZ/50000,
    parameter integer REQUEST_CYCLES=CLK_HZ/1000000,
    parameter integer TIMEOUT_CYCLES=CLK_HZ/50
)(
    input wire clk,rst_n,
    input wire [11:0] key_on,
    input wire adc_ready_async,
    input wire [13:0] adc_value_async,
    input wire sample_ready,
    output reg [14:0] pad_en,
    output reg adc_reset_n,adc_enable,adc_request,
    output reg sample_valid,
    output reg [3:0] sample_channel,
    output reg [13:0] sample_value,
    output reg sample_error,
    output reg [1:0] error_code,
    output reg [15:0] timeout_count,
    output reg pressure_round_done,superframe_done,
    output reg [31:0] last_slot_cycles,last_pressure_round_cycles,
    output wire [11:0] pending_debug,
    output wire [3:0] active_channel
);
    localparam SELECT=0,BLANK=1,SETTLE=2,REQUEST=3,WAIT_RESULT=4,CAPTURE=5;
    reg [2:0] state;
    reg [1:0] ready_sync;
    reg [31:0] count,slot_age,round_age;
    reg [3:0] selected,bg_channel,priority_cursor;
    reg [1:0] slider_cursor;
    reg selected_priority,priority_allowed,seen_low,seen_done;
    reg [11:0] pending;
    reg priority_found;
    reg [3:0] priority_choice;
    integer n;
    reg [3:0] priority_low,priority_high;
    wire [11:0] priority_requests = pending | key_on;
    wire [11:0] priority_above = priority_requests & (12'hfff << priority_cursor);
    assign pending_debug=pending;
    assign active_channel=selected;
    always @(*) begin
        priority_low=0; priority_high=0;
        // Two fixed priority encoders avoid 12 variable-index additions,
        // comparisons and a dependent mux chain on the pending-register path.
        for(n=11;n>=0;n=n-1) begin
            if(priority_requests[n]) priority_low=n;
            if(priority_above[n]) priority_high=n;
        end
        priority_found=|priority_requests;
        priority_choice=(|priority_above) ? priority_high : priority_low;
    end
    wire pick_priority=PRIORITY_ENABLE && priority_allowed && priority_found;
    wire [3:0] background_choice=(SLIDER_DECIMATE && bg_channel==12) ?
                                  4'd12+{2'b00,slider_cursor} : bg_channel;
    wire [3:0] next_choice=pick_priority ? priority_choice : background_choice;
    always @(posedge clk or negedge rst_n)
        if(!rst_n) ready_sync<=0;
        else ready_sync<={ready_sync[0],adc_ready_async};
    task finish_slot;
        begin
            pad_en<=0;adc_enable<=0;adc_reset_n<=0;adc_request<=0;
            // One SELECT clock plus clocks through completion. Steady-state
            // finish-to-finish interval when slot timings are equal.
            last_slot_cycles<=slot_age+2;
            if(!selected_priority && selected==11) begin
                pressure_round_done<=1;
                last_pressure_round_cycles<=round_age+1'b1;
                round_age<=0;
            end
            if(!selected_priority && selected==14) superframe_done<=1;
            count<=0;state<=SELECT;
        end
    endtask
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=SELECT;
            count<=0;slot_age<=0;round_age<=0;
            selected<=0;bg_channel<=0;slider_cursor<=0;priority_cursor<=0;
            selected_priority<=0;priority_allowed<=1;pending<=0;
            seen_low<=0;seen_done<=0;
            pad_en<=0;adc_reset_n<=0;adc_enable<=0;adc_request<=0;
            sample_valid<=0;sample_channel<=0;sample_value<=0;
            sample_error<=0;error_code<=0;timeout_count<=0;
            pressure_round_done<=0;superframe_done<=0;
            last_slot_cycles<=0;last_pressure_round_cycles<=0;
        end else begin
            sample_valid<=0;sample_error<=0;
            pressure_round_done<=0;superframe_done<=0;
            pending<=pending|key_on;
            slot_age<=slot_age+1'b1;round_age<=round_age+1'b1;
            case(state)
                SELECT: begin
                    selected<=next_choice;selected_priority<=pick_priority;
                    pad_en<=0;adc_reset_n<=0;adc_enable<=0;adc_request<=0;
                    count<=0;slot_age<=0;seen_low<=0;seen_done<=0;
                    if(pick_priority) begin
                        pending<=(pending|key_on)&~(12'b1<<priority_choice);
                        priority_cursor<=priority_choice==11 ? 0 : priority_choice+1'b1;
                        priority_allowed<=0;
                    end else begin
                        priority_allowed<=1;
                        // A background visit also satisfies a queued request.
                        if(next_choice<12)
                            pending<=(pending|key_on)&~(12'b1<<next_choice);
                        if(SLIDER_DECIMATE) begin
                            if(bg_channel==12) begin
                                bg_channel<=0;
                                slider_cursor<=slider_cursor==2 ? 0 : slider_cursor+1'b1;
                            end else bg_channel<=bg_channel+1'b1;
                        end else bg_channel<=bg_channel==14 ? 0 : bg_channel+1'b1;
                    end
                    state<=BLANK;
                end
                BLANK: begin
                    if(count==RESET_CYCLES-1) begin
                        count<=0;pad_en<=15'b1<<selected;
                        adc_enable<=1;adc_reset_n<=1;state<=SETTLE;
                    end else count<=count+1'b1;
                end
                SETTLE: begin
                    if(count==SETTLE_CYCLES-1) begin
                        count<=0;adc_request<=1;seen_low<=!ready_sync[1];
                        state<=REQUEST;
                    end else count<=count+1'b1;
                end
                REQUEST: begin
                    // Observe ready throughout the request pulse, including fast ADCs.
                    if(!ready_sync[1]) seen_low<=1;
                    if(seen_low && ready_sync[1]) seen_done<=1;
                    if(count==REQUEST_CYCLES-1) begin
                        adc_request<=0;count<=0;
                        state<=(seen_done || (seen_low && ready_sync[1])) ? CAPTURE : WAIT_RESULT;
                    end else count<=count+1'b1;
                end
                WAIT_RESULT: begin
                    if(!ready_sync[1]) seen_low<=1;
                    if(seen_low && ready_sync[1]) begin count<=0;state<=CAPTURE;end
                    else if(count==TIMEOUT_CYCLES-1) begin
                        sample_channel<=selected;sample_error<=1;
                        error_code<=seen_low ? 2'd2 : 2'd1;
                        if(timeout_count!=16'hffff) timeout_count<=timeout_count+1'b1;
                        finish_slot();
                    end else count<=count+1'b1;
                end
                CAPTURE: if(sample_ready) begin
                    // ready is synchronized; data has remained stable for >=2 clk.
                    sample_value<=adc_value_async;sample_channel<=selected;
                    sample_valid<=1;error_code<=0;finish_slot();
                end
                default: begin
                    state<=SELECT;pad_en<=0;adc_enable<=0;adc_reset_n<=0;adc_request<=0;
                end
            endcase
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(CLK_HZ<1 || RESET_CYCLES<1 || SETTLE_CYCLES<1 ||
           REQUEST_CYCLES<1 || TIMEOUT_CYCLES<1) $fatal(1,"ADC timing must be positive");
    end
`endif
endmodule
