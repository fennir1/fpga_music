`timescale 1ns/1ps
// Audio-domain observer. No ready/backpressure output; audio is never stalled.
module audio_scope_capture #(
    parameter integer SAMPLE_RATE_HZ=48000,COLUMNS=448,BIN_SAMPLES=4,
    parameter integer AUTO_SAMPLES=SAMPLE_RATE_HZ/10,
    parameter integer METER_SAMPLES=SAMPLE_RATE_HZ/100
)(input wire clk,rst_n,sample_valid,input wire signed [15:0] sample,
    input wire clip_in,ack_toggle,
    output reg req_toggle,published_bank,output reg [18:0] published_stats,
    output reg wr_en,output reg [9:0] wr_addr,output reg [31:0] wr_data,
    output reg activity_toggle);
    localparam ARM=0,CAPTURE=1,PUBLISH=2,WAIT_ACK=3;
    reg [1:0] state;
    reg write_bank;
    reg ack_meta,ack_sync;
    reg [8:0] column;
    reg [7:0] bin_count;
    reg [31:0] auto_count,meter_count,clip_count,rail_count;
    reg [8:0] activity_count;
    reg signed [15:0] bin_min,bin_max,previous;
    reg triggered;
    reg [15:0] peak_window,peak_hold;
    wire [15:0] magnitude=sample[15]?(~sample+16'd1):sample;
    wire [15:0] current_peak=(magnitude>peak_window)?magnitude:peak_window;
    wire signed [15:0] next_min=(sample<bin_min)?sample:bin_min;
    wire signed [15:0] next_max=(sample>bin_max)?sample:bin_max;
    wire crossing=(previous<=0)&&(sample>0);
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=ARM;write_bank<=0;ack_meta<=0;ack_sync<=0;
            req_toggle<=0;published_bank<=0;published_stats<=0;
            wr_en<=0;wr_addr<=0;wr_data<=0;column<=0;bin_count<=0;
            bin_min<=0;bin_max<=0;previous<=0;triggered<=0;
            auto_count<=0;meter_count<=0;clip_count<=0;rail_count<=0;
            peak_window<=0;peak_hold<=0;activity_count<=0;activity_toggle<=0;
        end else begin
            ack_meta<=ack_toggle;ack_sync<=ack_meta;wr_en<=0;
            if(sample_valid)begin
                previous<=sample;
                if(activity_count==511)begin activity_count<=0;activity_toggle<=~activity_toggle;end
                else activity_count<=activity_count+1'b1;
                if(clip_in)clip_count<=SAMPLE_RATE_HZ;
                else if(clip_count!=0)clip_count<=clip_count-1'b1;
                if(sample==16'sh7fff||sample==16'sh8000)rail_count<=SAMPLE_RATE_HZ;
                else if(rail_count!=0)rail_count<=rail_count-1'b1;
                if(meter_count==METER_SAMPLES-1)begin
                    meter_count<=0;peak_window<=0;
                    if(current_peak>=peak_hold)peak_hold<=current_peak;
                    else if(peak_hold>512)peak_hold<=peak_hold-16'd512;
                    else peak_hold<=0;
                end else begin meter_count<=meter_count+1'b1;peak_window<=current_peak;end
            end
            case(state)
                ARM:if(sample_valid)begin
                    if(crossing||auto_count>=AUTO_SAMPLES-1)begin
                        triggered<=crossing;auto_count<=0;column<=0;
                        bin_min<=sample;bin_max<=sample;bin_count<=1;
                        if(BIN_SAMPLES==1)begin
                            wr_en<=1;wr_addr<={write_bank,9'd0};wr_data<={sample,sample};
                            bin_count<=0;column<=1;
                            if(COLUMNS==1)state<=PUBLISH;else state<=CAPTURE;
                        end else state<=CAPTURE;
                    end else auto_count<=auto_count+1'b1;
                end
                CAPTURE:if(sample_valid)begin
                    if(bin_count==0)begin
                        // Include the preceding endpoint so transitions at bin boundaries
                        // remain connected. Each column consumes exactly BIN_SAMPLES new samples.
                        bin_min<=(sample<previous)?sample:previous;
                        bin_max<=(sample>previous)?sample:previous;bin_count<=1;
                        if(BIN_SAMPLES==1)begin
                            wr_en<=1;wr_addr<={write_bank,column};wr_data<={sample,sample};bin_count<=0;
                            if(column==COLUMNS-1)state<=PUBLISH;else column<=column+1'b1;
                        end
                    end else if(bin_count==BIN_SAMPLES-1)begin
                        wr_en<=1;wr_addr<={write_bank,column};wr_data<={next_max,next_min};bin_count<=0;
                        if(column==COLUMNS-1)state<=PUBLISH;else column<=column+1'b1;
                    end else begin bin_min<=next_min;bin_max<=next_max;bin_count<=bin_count+1'b1;end
                end
                // Last registered write commits to RAM on this edge, BEFORE publication crosses clocks.
                PUBLISH:begin
                    published_bank<=write_bank;
                    published_stats<={(clip_count!=0),(rail_count!=0),triggered,peak_hold};
                    req_toggle<=~req_toggle;state<=WAIT_ACK;
                end
                WAIT_ACK:if(ack_sync==req_toggle)begin
                    write_bank<=~write_bank;auto_count<=0;state<=ARM;
                end
            endcase
        end
    end
endmodule


