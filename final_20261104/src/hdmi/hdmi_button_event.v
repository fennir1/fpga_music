`timescale 1ns/1ps
// One debounced physical press produces one sys_clk pulse.
module hdmi_button_event #(
    parameter integer STABLE_CYCLES=250000,
    parameter ACTIVE_LEVEL=1'b1
)(input wire clk,rst_n,button,output reg press_event);
    (* syn_preserve=1, async_reg="true" *) reg button_meta,button_sync;
    reg stable,armed;
    reg [31:0] count;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            button_meta<=!ACTIVE_LEVEL;button_sync<=!ACTIVE_LEVEL;
            stable<=!ACTIVE_LEVEL;armed<=1;count<=0;press_event<=0;
        end else begin
            button_meta<=button;button_sync<=button_meta;press_event<=0;
            if(button_sync==stable) begin
                count<=0;if(stable!=ACTIVE_LEVEL)armed<=1;
            end else if(STABLE_CYCLES<=1 || count==STABLE_CYCLES-1) begin
                count<=0;stable<=button_sync;
                if(button_sync==ACTIVE_LEVEL && armed)begin press_event<=1;armed<=0;end
            end else count<=count+1'b1;
        end
    end
endmodule
