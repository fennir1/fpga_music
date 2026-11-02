// 功能：原演奏与远程琴键输入选择，模式切换先松音。
`timescale 1ns/1ps
// Exclusive remote keyboard adapter to the old 12-slot allocator interface.
// remote_select=0: original merged physical/auto events pass through (1 clk delay).
// remote_select=1: remote slots 0..7 are padded to 12, NO pitch%12 aliasing.
// On switch, first submit all-release and wait 1024 clk for old allocator to drain.
// Remote batches are spaced 1024 clocks; faster same-slot reattacks coalesce.
// event_overflow flags this limitation; standard 115200 ASCII events are much slower.
module performance_router (
    input wire clk, rst_n, remote_select,
    input wire original_valid,
    input wire [11:0] original_gate, original_on,
    input wire [83:0] original_notes, original_velocities,
    input wire [7:0] remote_gate, remote_on, remote_off,
    input wire [55:0] remote_notes, remote_velocities,
    output reg event_valid,
    output reg [11:0] key_gate, key_on,
    output reg [83:0] key_notes, key_velocities,
    output reg event_overflow
);
    reg selected, dirty;
    reg [10:0] wait_count;
    reg [7:0] pending_on;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            selected<=0; dirty<=0; wait_count<=0; pending_on<=0;
            event_valid<=0; key_gate<=0; key_on<=0;
            key_notes<=0; key_velocities<=0; event_overflow<=0;
        end else begin
            event_valid<=0; key_on<=0;
            if(remote_select!=selected) begin
                selected<=remote_select; event_valid<=1; key_gate<=0;
                pending_on<=0; dirty<=1; wait_count<=1024;
            end else begin
                if(wait_count!=0) wait_count<=wait_count-1'b1;
                if(remote_select) begin
                    if((pending_on & remote_on)!=0) event_overflow<=1;
                    pending_on<=pending_on|remote_on;
                    if(remote_on!=0 || remote_off!=0) dirty<=1;
                    if(wait_count==0 && dirty) begin
                        event_valid<=1; key_gate<={4'd0,remote_gate};
                        key_on<={4'd0,(pending_on|remote_on)&remote_gate};
                        key_notes<={28'd0,remote_notes}; key_velocities<={28'd0,remote_velocities};
                        pending_on<=0; dirty<=0; wait_count<=1024;
                    end
                end else if(wait_count==0 && (original_valid || dirty)) begin
                    event_valid<=1; key_gate<=original_gate;
                    key_on<=dirty ? original_gate : original_on;
                    key_notes<=original_notes; key_velocities<=original_velocities;
                    dirty<=0;
                end
            end
        end
    end
endmodule

