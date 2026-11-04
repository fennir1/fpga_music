`timescale 1ns/1ps
// Pressure 0..11: scan ONLY while the corresponding capture bit is high.
// Slider 12..14: independent staggered periodic requests (5 ms per slider).
// Requests coalesce when service is slow. Period is a request interval, not
// a conversion-completion guarantee. Never interrupt an in-flight conversion.
// At a tie, pressure/slider slots alternate; each class uses round-robin.
module adc15_scan #(
    parameter integer CLK_HZ=50000000,
    parameter integer SLIDER_PERIOD_CYCLES=CLK_HZ/200,
    parameter integer RESET_CYCLES=CLK_HZ/50000,
    parameter integer SETTLE_CYCLES=CLK_HZ/50000,
    parameter integer REQUEST_CYCLES=CLK_HZ/1000000,
    parameter integer TIMEOUT_CYCLES=CLK_HZ/50
)(
    input wire clk,rst_n,
    input wire [11:0] pressure_capture,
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
    localparam integer PHASE_W=SLIDER_PERIOD_CYCLES>3 ? $clog2(SLIDER_PERIOD_CYCLES) : 2;
    localparam [PHASE_W:0] PERIOD_CODE=SLIDER_PERIOD_CYCLES;
    reg [2:0] state;
    reg [1:0] ready_sync;
    reg [31:0] count,slot_age,round_age;
    reg [3:0] selected,pressure_cursor;
    reg [1:0] slider_cursor,release_cursor;
    reg pressure_turn,seen_low,seen_done;
    reg slot_cancelled;
    reg [PHASE_W-1:0] slider_phase;
    reg [2:0] slider_due,sliders_served;
    reg [11:0] pressures_served;
    reg pressure_found,slider_found;
    reg [3:0] pressure_choice;
    reg [1:0] slider_choice;
    integer n,candidate;
    integer s,slider_candidate;
    wire [PHASE_W:0] phase_sum={1'b0,slider_phase}+2'd3;
    wire slider_tick=phase_sum>=PERIOD_CODE;
    wire [PHASE_W:0] phase_wrapped=phase_sum-PERIOD_CODE;
    wire [2:0] slider_requests=slider_due | (slider_tick ? (3'b001<<release_cursor) : 3'b000);
    wire choose_pressure=pressure_found && (!slider_found || pressure_turn);
    wire work_available=pressure_found || slider_found;
    wire [3:0] next_choice=choose_pressure ? pressure_choice :
                           4'd12+{2'b00,slider_choice};
    wire [11:0] selected_pressure_bit=12'b1<<selected;
    wire [11:0] served_after=(pressures_served|selected_pressure_bit)&pressure_capture;
    wire [2:0] served_sliders_after=sliders_served|(3'b001<<(selected-4'd12));
    wire selected_usable=selected>=12 || (!slot_cancelled && pressure_capture[selected]);
    assign pending_debug=pressure_capture; // level: active onset-capture set
    assign active_channel=selected;

    always @* begin
        pressure_found=0;pressure_choice=0;candidate=0;
        for(n=0;n<12;n=n+1) begin
            candidate=pressure_cursor+n;
            if(candidate>=12) candidate=candidate-12;
            if(!pressure_found && pressure_capture[candidate]) begin
                pressure_found=1;pressure_choice=candidate[3:0];
            end
        end
        slider_found=0;slider_choice=0;slider_candidate=0;
        for(s=0;s<3;s=s+1) begin
            slider_candidate=slider_cursor+s;
            if(slider_candidate>=3) slider_candidate=slider_candidate-3;
            if(!slider_found && slider_requests[slider_candidate]) begin
                slider_found=1;slider_choice=slider_candidate[1:0];
            end
        end
    end
    always @(posedge clk or negedge rst_n)
        if(!rst_n) ready_sync<=0;
        else ready_sync<={ready_sync[0],adc_ready_async};

    task finish_slot;
        begin
            pad_en<=0;adc_enable<=0;adc_reset_n<=0;adc_request<=0;
            // Excludes scheduler idle time; counts one selected conversion slot.
            last_slot_cycles<=slot_age+2;
            if(selected<12 && selected_usable) begin
                // Coverage of the CURRENT capture set, not a fixed 12-key round.
                // Completed attempts include timeout, as with the previous scan.
                if(served_after==pressure_capture) begin
                    pressure_round_done<=1;
                    last_pressure_round_cycles<=round_age+1'b1;
                    pressures_served<=0;round_age<=0;
                end else pressures_served<=served_after;
            end
            if(selected>=12 && selected<15) begin
                if(served_sliders_after==3'b111) begin
                    superframe_done<=1;sliders_served<=0;
                end else sliders_served<=served_sliders_after;
            end
            count<=0;state<=SELECT;
        end
    endtask
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=SELECT;count<=0;slot_age<=0;round_age<=0;
            selected<=0;pressure_cursor<=0;slider_cursor<=0;release_cursor<=0;
            pressure_turn<=1;slider_phase<=0;slot_cancelled<=0;
            slider_due<=3'b111;sliders_served<=0;pressures_served<=0;
            pad_en<=0;adc_reset_n<=0;adc_enable<=0;adc_request<=0;
            sample_valid<=0;sample_channel<=0;sample_value<=0;
            sample_error<=0;error_code<=0;timeout_count<=0;
            pressure_round_done<=0;superframe_done<=0;
            last_slot_cycles<=0;last_pressure_round_cycles<=0;
        end else begin
            sample_valid<=0;sample_error<=0;
            pressure_round_done<=0;superframe_done<=0;
            // Three staggered release events per period, one for each slider.
            // Individual slider releases are exactly PERIOD clocks apart.
            if(slider_tick) begin
                slider_phase<=phase_wrapped[PHASE_W-1:0];
                release_cursor<=release_cursor==2'd2 ? 2'd0 : release_cursor+1'b1;
            end else slider_phase<=phase_sum[PHASE_W-1:0];
            slider_due<=slider_requests;
            pressures_served<=pressures_served&pressure_capture;
            if(|pressure_capture) round_age<=round_age+1'b1;
            else begin round_age<=0;pressures_served<=0;end
            if(state!=SELECT) slot_age<=slot_age+1'b1;
            // A release/expired window invalidates this slot even if the same
            // key starts another capture before this conversion finishes.
            if(state!=SELECT && selected<12 && !pressure_capture[selected]) slot_cancelled<=1;
            case(state)
                SELECT: begin
                    pad_en<=0;adc_reset_n<=0;adc_enable<=0;adc_request<=0;
                    count<=0;slot_age<=0;seen_low<=0;seen_done<=0;
                    if(work_available) begin
                        slot_cancelled<=0;
                        selected<=next_choice;
                        if(choose_pressure) begin
                            pressure_cursor<=pressure_choice==4'd11 ? 4'd0 : pressure_choice+1'b1;
                            pressure_turn<=0;
                        end else begin
                            slider_due<=slider_requests&~(3'b001<<slider_choice);
                            slider_cursor<=slider_choice==2'd2 ? 2'd0 : slider_choice+1'b1;
                            pressure_turn<=1;
                        end
                        state<=BLANK;
                    end
                end
                BLANK: begin
                    if(count==RESET_CYCLES-1) begin
                        count<=0;pad_en<=15'b1<<selected;
                        adc_enable<=1;adc_reset_n<=1;state<=SETTLE;
                    end else count<=count+1'b1;
                end
                SETTLE: begin
                    if(count==SETTLE_CYCLES-1) begin
                        count<=0;adc_request<=1;seen_low<=!ready_sync[1];state<=REQUEST;
                    end else count<=count+1'b1;
                end
                REQUEST: begin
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
                        sample_channel<=selected;sample_error<=selected_usable;
                        error_code<=seen_low ? 2'd2 : 2'd1;
                        if(timeout_count!=16'hffff) timeout_count<=timeout_count+1'b1;
                        finish_slot();
                    end else count<=count+1'b1;
                end
                CAPTURE: if(sample_ready) begin
                    sample_value<=adc_value_async;sample_channel<=selected;
                    sample_valid<=selected_usable;error_code<=0;finish_slot();
                end
                default: begin
                    state<=SELECT;pad_en<=0;adc_enable<=0;adc_reset_n<=0;adc_request<=0;
                end
            endcase
        end
    end
`ifndef SYNTHESIS
    initial if(CLK_HZ<1 || SLIDER_PERIOD_CYCLES<3 || RESET_CYCLES<1 ||
               SETTLE_CYCLES<1 || REQUEST_CYCLES<1 || TIMEOUT_CYCLES<1)
        $fatal(1,"ADC timing must be positive; slider period must be >=3 clocks");
`endif
endmodule
