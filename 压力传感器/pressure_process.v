`timescale 1ns/1ps
module pressure_process #(
    parameter [13:0] LOW_CODE=14'd0,HIGH_CODE=14'd1552,
    parameter integer REVERSE=0,
    parameter [6:0] ON_LEVEL=7'd12,OFF_LEVEL=7'd8
)(
    input wire clk,rst_n,sample_valid,data_valid,
    input wire [13:0] sample_value,
    output reg [13:0] raw,filtered,minimum,maximum,
    output reg [6:0] pressure,
    output reg active,pressed,released,overrange,
    output reg [15:0] samples,press_count,release_count
);
    reg seen;
    reg map_pending,event_pending,event_bad;
    reg [15:0] acc;
    reg [15:0] next_acc;
    // Voltage mode is unsigned. Preserve high codes so OV cannot be hidden.
    wire [13:0] clamped=sample_value;
    wire [13:0] next_filtered=next_acc[15:2];
    wire [6:0] mapped_level=REVERSE ? 7'd127-normalize(filtered) : normalize(filtered);
    function [6:0] normalize(input [13:0] value);
        reg [20:0] scaled,quotient;
        begin
            if(HIGH_CODE<=LOW_CODE || value<=LOW_CODE) normalize=0;
            else if(value>=HIGH_CODE) normalize=127;
            else begin
                scaled=(value-LOW_CODE)*7'd127;quotient=scaled/(HIGH_CODE-LOW_CODE);
                normalize=quotient[6:0];
            end
        end
    endfunction
    always @* begin
        next_acc=seen ? acc-{2'b00,acc[15:2]}+{2'b00,clamped} : {clamped,2'b00};
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            raw<=0;filtered<=0;minimum<=14'h3fff;maximum<=0;acc<=0;seen<=0;
            pressure<=0;active<=0;pressed<=0;released<=0;overrange<=0;
            samples<=0;press_count<=0;release_count<=0;
            map_pending<=0;event_pending<=0;event_bad<=0;
        end else begin
            pressed<=0;released<=0;
            map_pending<=sample_valid && data_valid;
            event_pending<=map_pending && data_valid;
            if(!data_valid) begin
                seen<=0;acc<=0;pressure<=0;active<=0;
                map_pending<=0;event_pending<=0;event_bad<=0;
                if(active) begin released<=1;release_count<=release_count+1'b1;end
            end
            if(sample_valid && data_valid) begin
                raw<=sample_value;filtered<=next_filtered;acc<=next_acc;seen<=1;
                samples<=samples+1'b1;
                if(clamped<minimum)minimum<=clamped;
                if(clamped>maximum)maximum<=clamped;
                overrange<=sample_value>14'd2048;
            end
            // Filter, scale, and hysteresis/counters are separate pipeline stages.
            if(map_pending && data_valid) begin
                pressure<=overrange ? 7'd0 : mapped_level;
                event_bad<=overrange;
            end
            if(event_pending && data_valid) begin
                if(event_bad) begin
                    active<=0;
                    if(active) begin released<=1;release_count<=release_count+1'b1;end
                end else if(!active && pressure>=ON_LEVEL) begin
                    active<=1;pressed<=1;press_count<=press_count+1'b1;
                end else if(active && pressure<=OFF_LEVEL) begin
                    active<=0;released<=1;release_count<=release_count+1'b1;
                end
            end
        end
    end
endmodule
