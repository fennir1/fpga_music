// 功能：八个远程琴键槽，含松音、心跳及超时保护。
`timescale 1ns/1ps
// Eight independent remote slots: same pitch classes in different octaves coexist.
// Commands address a slot, not pitch%12. vel=0 means release that slot.
// Heartbeat required while remote keys are held; do not renew on status TX.
// Output pulses are clk-wide; connect to a buffered allocator/router, not sample_ce gating.
module remote_note_bank #(
    parameter integer TIMEOUT_SAMPLES=48000
)(
    input wire clk, rst_n, sample_ce, enable, panic, heartbeat,
    input wire event_valid,
    input wire [2:0] slot,
    input wire [6:0] pitch, velocity,
    output reg [7:0] note_gate, note_on, note_off,
    output reg [55:0] notes, velocities,
    output reg timed_out
);
    reg [31:0] age;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            note_gate<=0; note_on<=0; note_off<=0; notes<=0; velocities<=0;
            age<=0; timed_out<=0;
        end else begin
            note_on<=0; note_off<=0;
            if(!enable || panic) begin
                note_off<=note_gate; note_gate<=0; age<=0; timed_out<=0;
            end else if(heartbeat || event_valid) begin
                age<=0; timed_out<=0;
                if(event_valid) begin
                    if(velocity==0) begin
                        note_off[slot]<=note_gate[slot]; note_gate[slot]<=0;
                    end else begin
                        // A slot may be retriggered; downstream must honour note_on.
                        note_gate[slot]<=1; note_on[slot]<=1;
                        notes[slot*7 +:7]<=pitch; velocities[slot*7 +:7]<=velocity;
                    end
                end
            end else if(sample_ce) begin
                if(age<TIMEOUT_SAMPLES) age<=age+1'b1;
                if(age>=TIMEOUT_SAMPLES-1) begin
                    note_off<=note_gate; note_gate<=0; timed_out<=1;
                end
            end
        end
    end
endmodule

