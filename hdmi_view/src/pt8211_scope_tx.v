`timescale 1ns/1ps
// 50 MHz only. Rational clock-enable divider: exact AVERAGE 1.536 MHz BCK / 48 kHz frames.
// Half-bit duration is 16 or 17 system cycles; this is not a jitter-free audio clock.
module pt8211_scope_tx(input wire clk,rst_n,
    input wire signed [15:0] sample_in,input wire valid_in,clip_in,
    output reg sample_req,output reg HP_BCK,HP_WS,HP_DIN,
    output reg signed [15:0] played_sample,output reg played_valid,played_clip);
    reg [11:0] phase;
    reg [4:0] bit_index;
    reg signed [15:0] pending_sample,frame_sample;
    reg pending_clip;
    wire [12:0] phase_next={1'b0,phase}+13'd192;
    wire signed [15:0] selected=valid_in?sample_in:pending_sample;
    wire selected_clip=valid_in?clip_in:pending_clip;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin phase<=0;bit_index<=0;pending_sample<=0;frame_sample<=0;pending_clip<=0;
            sample_req<=0;HP_BCK<=0;HP_WS<=0;HP_DIN<=0;played_sample<=0;played_valid<=0;played_clip<=0;end
        else begin
            sample_req<=0;played_valid<=0;
            if(valid_in)begin pending_sample<=sample_in;pending_clip<=clip_in;end
            if(phase_next>=3125)begin
                phase<=phase_next-13'd3125;HP_BCK<=~HP_BCK;
                if(HP_BCK)begin
                    HP_WS<=bit_index[4];bit_index<=bit_index+1'b1;
                    if(bit_index==0)begin
                        frame_sample<=selected;HP_DIN<=selected[15];sample_req<=1;
                        played_sample<=selected;played_clip<=selected_clip;played_valid<=1;
                    end else HP_DIN<=frame_sample[4'd15-bit_index[3:0]];
                end
            end else phase<=phase_next[11:0];
        end
    end
endmodule
