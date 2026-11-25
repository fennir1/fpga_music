`timescale 1ns/1ps
module audio_scope_link #(
    parameter integer PIXEL_HZ=51250000,STALE_CYCLES=PIXEL_HZ/10
)(input wire clk,rst_n,frame_end,req_toggle,published_bank,activity_toggle,
    input wire [18:0] published_stats,
    output reg ack_toggle,read_bank,trace_valid,
    output reg [18:0] display_stats,output wire data_alive);
    reg req_meta,req_sync,hb_meta,hb_sync,hb_last;
    reg [31:0] age;
    assign data_alive=(age<STALE_CYCLES);
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin req_meta<=0;req_sync<=0;ack_toggle<=0;
            hb_meta<=0;hb_sync<=0;hb_last<=0;age<=STALE_CYCLES;
            read_bank<=1;trace_valid<=0;display_stats<=0;end
        else begin
            req_meta<=req_toggle;req_sync<=req_meta;
            hb_meta<=activity_toggle;hb_sync<=hb_meta;hb_last<=hb_sync;
            if(hb_sync!=hb_last)age<=0;else if(age<STALE_CYCLES)age<=age+1'b1;
            // Mailbox payload is held stable until this acknowledgement returns.
            if(frame_end&&req_sync!=ack_toggle)begin
                read_bank<=published_bank;display_stats<=published_stats;
                trace_valid<=1;ack_toggle<=req_sync;
            end
        end
    end
endmodule


