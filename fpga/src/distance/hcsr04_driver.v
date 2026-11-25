`timescale 1ns/1ps
// One clock domain. Echo is asynchronous; only the second synchronizer stage is consumed.
module hcsr04_driver #(
    parameter integer CLK_HZ=50000000, PERIOD_US=100000,
    TRIG_US=12, TIMEOUT_US=40000, QUIET_US=200
)(input wire clk,rst_n,echo_async,
  output reg trig, output reg sample_done,
  output reg [15:0] echo_us, output reg [2:0] status,
  output wire echo_level);
    localparam integer US_DIV=CLK_HZ/1000000;
    localparam IDLE=0,TRIGGER=1,RISE=2,HIGH=3;
    (* syn_preserve=1, syn_keep=1 *) reg echo_meta,echo_sync;
    reg echo_prev;
    assign echo_level=echo_sync;
    wire rising=echo_sync && !echo_prev;
    wire falling=!echo_sync && echo_prev;
    integer sub_us,frame_us,age_us,trig_us,quiet_us;
    reg [15:0] width_us;
    reg [1:0] state;
    wire tick=sub_us==US_DIV-1;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin echo_meta<=0;echo_sync<=0;echo_prev<=0;end
        else begin echo_meta<=echo_async;echo_sync<=echo_meta;echo_prev<=echo_sync;end
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            sub_us<=0;frame_us<=0;age_us<=0;trig_us<=0;quiet_us<=0;
            width_us<=0;state<=IDLE;trig<=0;sample_done<=0;echo_us<=0;status<=5;
        end else begin
            sample_done<=0;
            if(tick)sub_us<=0;else sub_us<=sub_us+1;
            if(tick) begin
                if(frame_us<PERIOD_US-1)frame_us<=frame_us+1;
                if(echo_sync)quiet_us<=0;
                else if(quiet_us<QUIET_US)quiet_us<=quiet_us+1;
                if(state!=IDLE)age_us<=age_us+1;
            end
            // Immediate reset of low qualification: even a brief sampled high counts.
            if(echo_sync)quiet_us<=0;
            case(state)
                IDLE: if(tick && frame_us==PERIOD_US-1)begin
                    frame_us<=0;echo_us<=0;width_us<=0;age_us<=0;
                    if(echo_sync || quiet_us<QUIET_US)begin
                        status<=3;sample_done<=1;
                    end else begin trig<=1;trig_us<=0;state<=TRIGGER;end
                end
                TRIGGER: if(tick)begin
                    if(trig_us==TRIG_US-1)begin trig<=0;state<=RISE;end
                    else trig_us<=trig_us+1;
                end
                RISE: begin
                    if(tick && age_us>=TIMEOUT_US-1)begin
                        status<=1;sample_done<=1;state<=IDLE;
                    end else if(rising)begin width_us<=tick ? 16'd1 : 16'd0;state<=HIGH;end
                    // An Echo already high when Trig ends must not become a false measurement.
                    else if(echo_sync)begin status<=3;sample_done<=1;state<=IDLE;end
                end
                HIGH: begin
                    if(tick && age_us>=TIMEOUT_US-1)begin
                        echo_us<=width_us;status<=2;sample_done<=1;state<=IDLE;
                    end else if(falling)begin
                        echo_us<=width_us;status<=0;sample_done<=1;state<=IDLE;
                    end else if(tick && width_us!=65535)width_us<=width_us+1'b1;
                end
            endcase
        end
    end
endmodule

