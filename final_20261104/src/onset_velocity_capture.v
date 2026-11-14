`timescale 1ns/1ps
// onset_velocity_capture.v -- one onset, one latched velocity. Verilog-2001.
// One instance per logical key/associated pressure channel; no ADC or voice allocation.
// All ports must already be synchronous to clk.
// pressure_value/valid/updated connect to pressure_to_velocity outputs.
// A rising note_gate_in or note_trigger_in while held starts/restarts capture.
// CAPTURE_CYCLES counts clock edges including the start edge (1 = immediate).
// Default capture is about 2ms. Only NEW valid pressure updates enter the peak.
// PRE_CAPTURE_CYCLES allows the latest cached sample within that many previous
// clocks to seed capture. This is ONE recent sample, not a full pre-trigger peak FIFO.
// Held retriggers do not seed from a previous hit cached before the trigger.
// A source fault invalidates the cache and any uncommitted peak.
// No usable sample by deadline: use DEFAULT_VELOCITY and assert fallback_used.
// A valid zero-pressure sample clamps to MIN_VELOCITY and is NOT a sensor fault.
// A gate release before commit cancels the new onset; there is no late ghost note.
// A held-note retrigger keeps the old output gate/velocity until the new commit.
// Commit changes note_velocity, raises note_gate_out, and pulses note_trigger_out.
// Use the DELAYED gate/trigger outputs for the synth. Do not also send its raw onset.
// After commit, subsequent pressure changes/faults do not alter latched velocity.
// Gate release drops note_gate_out but retains velocity/valid for the synth release.
// For reallocated voices, latch note ID/frequency with the same commit in the parent.
// captured_samples: usable NEW samples since the last fault in this capture, saturates 255.
// zero_peak and captured_samples latch at commit; held pressure does not change them.
// Source freshness/ADC faults remain the responsibility of the upstream valid flag.
module onset_velocity_capture #(
    parameter integer CLK_HZ = 50000000,
    parameter integer CAPTURE_CYCLES = CLK_HZ / 500,
    parameter integer PRE_CAPTURE_CYCLES = CLK_HZ / 500,
    parameter [6:0] DEFAULT_VELOCITY = 7'd96,
    parameter [6:0] MIN_VELOCITY = 7'd1
) (
    input wire clk, rst_n,
    input wire note_gate_in, note_trigger_in,
    input wire [6:0] pressure_value,
    input wire pressure_valid, pressure_updated,
    output reg note_gate_out, note_trigger_out,
    output reg [6:0] note_velocity,
    output reg note_velocity_valid,
    output reg capture_busy, capture_done, capture_cancelled, fallback_used,
    output reg [7:0] captured_samples,
    output reg zero_peak
);
    function integer clog2;
        input integer value;
        integer rest;
        begin
            rest=value-1; clog2=0;
            while(rest>0)begin rest=rest>>1;clog2=clog2+1;end
        end
    endfunction
    localparam integer COUNT_WIDTH = CAPTURE_CYCLES>1 ? clog2(CAPTURE_CYCLES) : 1;
    localparam integer AGE_WIDTH = PRE_CAPTURE_CYCLES>0 ?
                                   clog2(PRE_CAPTURE_CYCLES)+1 : 1;
    reg gate_previous;
    reg [COUNT_WIDTH-1:0] remaining;
    reg [6:0] peak;
    reg peak_seen;
    reg [7:0] usable_count;
    wire [7:0] next_count = !pressure_valid ? 8'd0 :
        (fresh && usable_count!=255) ? usable_count+1'b1 : usable_count;
    reg [6:0] recent_value;
    reg recent_valid;
    reg [AGE_WIDTH-1:0] recent_age;
    wire fresh = pressure_valid && pressure_updated;
    wire start_event = note_gate_in && (note_trigger_in || !gate_previous);
    wire recent_usable = PRE_CAPTURE_CYCLES>0 && recent_valid &&
                         pressure_valid && recent_age<PRE_CAPTURE_CYCLES &&
                         !(note_trigger_in && gate_previous);
    wire seed_seen = fresh || recent_usable;
    wire [6:0] seed_peak = !fresh ? recent_value : !recent_usable ? pressure_value :
                          pressure_value>recent_value ? pressure_value : recent_value;
    wire next_seen = pressure_valid && (peak_seen || fresh);
    wire [6:0] next_peak = !pressure_valid ? 7'd0 :
                          fresh && (!peak_seen || pressure_value>peak) ? pressure_value : peak;

    task commit_note;
        input [6:0] value;
        input seen;
        input [7:0] count;
        begin
            note_velocity <= seen ? (value<MIN_VELOCITY ? MIN_VELOCITY : value) :
                                    DEFAULT_VELOCITY;
            captured_samples <= count;
            zero_peak <= seen && value==0;
            note_velocity_valid <= 1'b1;
            note_gate_out <= 1'b1;
            note_trigger_out <= 1'b1;
            capture_done <= 1'b1;
            fallback_used <= !seen;
            capture_busy <= 1'b0;
            remaining <= 0;
        end
    endtask

    // Independent latest-sample cache. A release edge discards the previous hit.
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin
            recent_value<=0;recent_valid<=0;recent_age<=0;
        end else if(!pressure_valid || (gate_previous && !note_gate_in) ||
                    PRE_CAPTURE_CYCLES==0)begin
            recent_valid<=0;recent_age<=0;
        end else if(fresh)begin
            recent_value<=pressure_value;recent_valid<=1;recent_age<=0;
        end else if(recent_valid)begin
            if(recent_age>=PRE_CAPTURE_CYCLES-1)begin
                recent_valid<=0;recent_age<=0;
            end else recent_age<=recent_age+1'b1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin
            gate_previous<=0;remaining<=0;peak<=0;peak_seen<=0;
            usable_count<=0;captured_samples<=0;zero_peak<=0;
            note_gate_out<=0;note_trigger_out<=0;
            note_velocity<=DEFAULT_VELOCITY;note_velocity_valid<=0;
            capture_busy<=0;capture_done<=0;capture_cancelled<=0;fallback_used<=0;
        end else begin
            gate_previous<=note_gate_in;
            note_trigger_out<=0;capture_done<=0;capture_cancelled<=0;
            if(!note_gate_in)begin
                note_gate_out<=0;
                if(capture_busy)capture_cancelled<=1;
                capture_busy<=0;remaining<=0;peak_seen<=0;peak<=0;usable_count<=0;
            end else if(start_event)begin
                peak<=seed_seen ? seed_peak : 7'd0;
                peak_seen<=seed_seen;
                usable_count<=fresh ? 8'd1 : 8'd0;
                if(CAPTURE_CYCLES==1)commit_note(seed_peak,seed_seen,fresh ? 8'd1 : 8'd0);
                else begin
                    capture_busy<=1;
                    remaining<=CAPTURE_CYCLES-1;
                end
            end else if(capture_busy)begin
                peak<=next_peak;peak_seen<=next_seen;usable_count<=next_count;
                if(remaining<=1)commit_note(next_peak,next_seen,next_count);
                else remaining<=remaining-1'b1;
            end
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(CLK_HZ<1 || CAPTURE_CYCLES<1 || PRE_CAPTURE_CYCLES<0)
            $fatal(1,"Require CLK_HZ>0, CAPTURE_CYCLES>=1, PRE_CAPTURE_CYCLES>=0");
        if(DEFAULT_VELOCITY<MIN_VELOCITY)
            $fatal(1,"Require DEFAULT_VELOCITY>=MIN_VELOCITY");
    end
`endif
endmodule


