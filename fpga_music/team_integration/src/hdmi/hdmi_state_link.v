`timescale 1ns/1ps
// A bit is encoded by toggling exactly one request lane (0=zero,1=one).
// Sender waits for ACK after EACH bit. No unsynchronized payload bus crosses.
// Existing SDC req_meta/ack_meta first-stage exceptions apply unchanged.
// WIDTH>=2. Resets in both domains must derive from the same common reset.
module hdmi_state_link #(parameter integer WIDTH=689,
    parameter [WIDTH-1:0] DEFAULT=0)(
    input wire a_clk,a_rst_n,a_valid,input wire [WIDTH-1:0] a_data,
    output wire a_ready,input wire b_clk,b_rst_n,b_commit,
    output reg [WIDTH-1:0] b_data);
    function integer count_bits;
        input integer value;
        begin count_bits=0;
            while(value>0)begin count_bits=count_bits+1;value=value>>1;end
            if(count_bits<1)count_bits=1;
        end
    endfunction
    localparam integer CW=count_bits(WIDTH);
    reg [WIDTH-1:0] a_shift,b_shift;
    reg [CW-1:0] remaining,received;
    reg busy,pending;
    reg [1:0] req,ack;
    (* syn_preserve=1, async_reg="true" *) reg [1:0] ack_meta,ack_sync;
    (* syn_preserve=1, async_reg="true" *) reg [1:0] req_meta,req_sync;
    assign a_ready=!busy;
    always @(posedge a_clk or negedge a_rst_n)begin
        if(!a_rst_n)begin
            a_shift<=DEFAULT;remaining<=0;busy<=0;req<=0;ack_meta<=0;ack_sync<=0;
        end else begin
            ack_meta<=ack;ack_sync<=ack_meta;
            if(!busy)begin
                if(a_valid)begin a_shift<=a_data;remaining<=WIDTH;busy<=1;end
            end else if(req==ack_sync)begin
                if(remaining==0)busy<=0;
                else begin
                    if(a_shift[0])req[1]<=!req[1];else req[0]<=!req[0];
                    a_shift<={1'b0,a_shift[WIDTH-1:1]};remaining<=remaining-1'b1;
                end
            end
        end
    end
    always @(posedge b_clk or negedge b_rst_n)begin
        if(!b_rst_n)begin
            req_meta<=0;req_sync<=0;ack<=0;b_shift<=DEFAULT;b_data<=DEFAULT;
            received<=0;pending<=0;
        end else begin
            req_meta<=req;req_sync<=req_meta;
            if(pending)begin
                if(b_commit)begin b_data<=b_shift;ack<=req_sync;received<=0;pending<=0;end
            end else if(req_sync!=ack)begin
                b_shift<={(req_sync[1]!=ack[1]),b_shift[WIDTH-1:1]};
                if(received==WIDTH-1)pending<=1;
                else begin received<=received+1'b1;ack<=req_sync;end
            end
        end
    end
endmodule
