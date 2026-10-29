`timescale 1ns/1ps
module audio_visualizer #(parameter integer SAMPLE_RATE_HZ=48000,PIXEL_HZ=51250000)(
    input wire audio_clk,audio_rst_n,sample_valid,input wire signed [15:0] sample,input wire clip_in,
    input wire xy_valid,input wire signed [15:0] x_sample,y_sample,
    input wire pixel_clk,pixel_rst_n,input wire [11:0] x,y,
    input wire de,hs,vs,frame_end,test_source,delay_xy,
    output wire [23:0] rgb,output wire out_de,out_hs,out_vs);
    wire req,ack,published_bank,read_bank,wr_en,activity;
    wire [18:0] published_stats,display_stats;wire [9:0] wr_addr,rd_addr;
    wire [31:0] wr_data,rd_data;wire rd_en,trace_valid,data_alive;
    audio_scope_capture #(.SAMPLE_RATE_HZ(SAMPLE_RATE_HZ)) capture(
        .clk(audio_clk),.rst_n(audio_rst_n),.sample_valid(sample_valid),.sample(sample),.clip_in(clip_in),
        .ack_toggle(ack),.req_toggle(req),.published_bank(published_bank),.published_stats(published_stats),
        .wr_en(wr_en),.wr_addr(wr_addr),.wr_data(wr_data),.activity_toggle(activity));
    audio_scope_ram memory(.wr_clk(audio_clk),.wr_en(wr_en),.wr_addr(wr_addr),.wr_data(wr_data),
        .rd_clk(pixel_clk),.rd_en(rd_en),.rd_addr(rd_addr),.rd_data(rd_data));
    audio_scope_link #(.PIXEL_HZ(PIXEL_HZ)) link(.clk(pixel_clk),.rst_n(pixel_rst_n),.frame_end(frame_end),
        .req_toggle(req),.published_bank(published_bank),.published_stats(published_stats),.activity_toggle(activity),
        .ack_toggle(ack),.read_bank(read_bank),.trace_valid(trace_valid),.display_stats(display_stats),.data_alive(data_alive));
    wire fft_req;reg fft_ack;wire [255:0] fft_result;reg [255:0] fft_heights;
    reg fft_req_meta,fft_req_sync,fft_valid;reg [31:0] fft_age;
    fft_spectrum fft(audio_clk,audio_rst_n,sample_valid,sample,fft_ack,fft_req,fft_result);
    always @(posedge pixel_clk or negedge pixel_rst_n)begin
        if(!pixel_rst_n)begin fft_ack<=0;fft_req_meta<=0;fft_req_sync<=0;
            fft_heights<=0;fft_valid<=0;fft_age<=PIXEL_HZ/4;end
        else begin
            fft_req_meta<=fft_req;fft_req_sync<=fft_req_meta;
            if(fft_age<PIXEL_HZ/4)fft_age<=fft_age+1'b1;
            if(frame_end&&fft_req_sync!=fft_ack)begin
                fft_heights<=fft_result;fft_valid<=1;fft_age<=0;fft_ack<=fft_req_sync;
            end
        end
    end
    wire xy_req,xy_ack,xy_bank,xy_read_bank,xy_activity,xy_wr_en,xy_wr_data;
    wire [14:0] xy_wr_addr,xy_rd_addr;wire xy_rd_en,xy_rd_data,xy_trace_valid,xy_alive;
    wire [18:0] unused;
    xy_trace_capture xy_capture(audio_clk,audio_rst_n,xy_valid,x_sample,y_sample,xy_ack,
        xy_req,xy_bank,xy_activity,xy_wr_en,xy_wr_addr,xy_wr_data);
    xy_trace_ram xy_memory(audio_clk,xy_wr_en,xy_wr_addr,xy_wr_data,pixel_clk,xy_rd_en,xy_rd_addr,xy_rd_data);
    audio_scope_link #(.PIXEL_HZ(PIXEL_HZ)) xy_link(.clk(pixel_clk),.rst_n(pixel_rst_n),.frame_end(frame_end),
        .req_toggle(xy_req),.published_bank(xy_bank),.published_stats(19'd0),.activity_toggle(xy_activity),
        .ack_toggle(xy_ack),.read_bank(xy_read_bank),.trace_valid(xy_trace_valid),.display_stats(unused),.data_alive(xy_alive));
    visualizer_render render(.clk(pixel_clk),.rst_n(pixel_rst_n),.x(x),.y(y),.de(de),.hs(hs),.vs(vs),
        .read_bank(read_bank),.trace_valid(trace_valid),.data_alive(data_alive),.stats(display_stats),.test_source(test_source),
        .rd_addr(rd_addr),.rd_en(rd_en),.rd_data(rd_data),.fft_heights(fft_heights),
        .fft_alive(fft_valid&&fft_age<PIXEL_HZ/4&&data_alive),.delay_xy(delay_xy),
        .xy_bank(xy_read_bank),.xy_valid(xy_trace_valid),.xy_alive(xy_alive),
        .xy_rd_addr(xy_rd_addr),.xy_rd_en(xy_rd_en),.xy_rd_data(xy_rd_data),
        .rgb(rgb),.out_de(out_de),.out_hs(out_hs),.out_vs(out_vs));
endmodule

