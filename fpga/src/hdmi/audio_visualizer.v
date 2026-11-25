`timescale 1ns/1ps
module audio_visualizer #(parameter integer SAMPLE_RATE_HZ=48000,PIXEL_HZ=25625000)(
    input wire audio_clk,audio_rst_n,sample_valid,input wire signed [15:0] sample,input wire signed [15:0] scope_sample,input wire clip_in,
    input wire fft_clk,fft_rst_n,
    input wire test_active,input wire [6:0] test_pitch,
    input wire xy_valid,input wire signed [15:0] x_sample,y_sample,
    input wire pixel_clk,pixel_rst_n,input wire [11:0] x,y,
    input wire de,hs,vs,frame_end,guide,input wire [863:0] guide_state,
    output wire [23:0] rgb,output wire out_de,out_hs,out_vs);
    wire req,ack,published_bank,read_bank,wr_en,activity;
    wire [18:0] published_stats,display_stats;wire [9:0] wr_addr,rd_addr;
    wire [31:0] wr_data,rd_data;wire rd_en,trace_valid,data_alive;
    wire scope_plot_valid;
    wire signed [15:0] scope_plot_sample;
    reg [1:0] scope_clip_pipe;
    always @(posedge audio_clk or negedge audio_rst_n) begin
        if (!audio_rst_n) scope_clip_pipe <= 2'd0;
        else scope_clip_pipe <= {scope_clip_pipe[0],clip_in};
    end
    hdmi_plot_gain scope_gain (
        .clk(audio_clk), .rst_n(audio_rst_n), .valid_in(sample_valid),
        .sample_x(scope_sample), .sample_y(16'sd0),
        .valid_out(scope_plot_valid), .plot_x(scope_plot_sample), .plot_y()
    );
    audio_scope_capture #(.SAMPLE_RATE_HZ(SAMPLE_RATE_HZ),.COLUMNS(480),.BIN_SAMPLES(2)) capture(
        .clk(audio_clk),.rst_n(audio_rst_n),.sample_valid(scope_plot_valid),.sample(scope_plot_sample),.clip_in(scope_clip_pipe[1]),
        .ack_toggle(ack),.req_toggle(req),.published_bank(published_bank),.published_stats(published_stats),
        .wr_en(wr_en),.wr_addr(wr_addr),.wr_data(wr_data),.activity_toggle(activity));
    audio_scope_ram memory(.wr_clk(audio_clk),.wr_en(wr_en),.wr_addr(wr_addr),.wr_data(wr_data),
        .rd_clk(pixel_clk),.rd_en(rd_en),.rd_addr(rd_addr),.rd_data(rd_data));
    audio_scope_link #(.PIXEL_HZ(PIXEL_HZ)) link(.clk(pixel_clk),.rst_n(pixel_rst_n),.frame_end(frame_end),
        .req_toggle(req),.published_bank(published_bank),.published_stats(published_stats),.activity_toggle(activity),
        .ack_toggle(ack),.read_bank(read_bank),.trace_valid(trace_valid),.display_stats(display_stats),.data_alive(data_alive));
    // 50 MHz PCM -> held-data handshake -> 100 MHz FFT -> held result
    // handshake -> pixel-domain staging -> commit only at frame_end.
    wire fft_sample_valid;wire [7:0] fft_meta;
    wire signed [15:0] fft_sample;
    wire fft_sample_ready,fft_sample_overrun;
    fft_sample_cdc u_fft_samples (
        .audio_clk(audio_clk), .audio_rst_n(audio_rst_n),
        .sample_valid(sample_valid), .sample(sample),.meta({test_active,test_pitch}),.fft_meta(fft_meta),
        .sample_ready(fft_sample_ready), .overrun(fft_sample_overrun),
        .fft_clk(fft_clk), .fft_rst_n(fft_rst_n),
        .fft_valid(fft_sample_valid), .fft_sample(fft_sample)
    );
    wire fft_req,fft_ack,fft_alive;
    wire [255:0] fft_result,fft_heights;
    fft_spectrum fft (
        .clk(fft_clk), .rst_n(fft_rst_n),
        .sample_valid(fft_sample_valid), .sample(fft_sample),
        .test_mode(fft_meta[7]),.test_pitch(fft_meta[6:0]),
        .ack_toggle(fft_ack), .result_toggle(fft_req), .result(fft_result)
    );
    fft_result_cdc #(.PIXEL_HZ(PIXEL_HZ)) u_fft_results (
        .pixel_clk(pixel_clk), .pixel_rst_n(pixel_rst_n), .frame_end(frame_end),
        .result_toggle(fft_req), .result(fft_result),
        .ack_toggle(fft_ack), .heights(fft_heights), .alive(fft_alive)
    );
    wire xy_req,xy_ack,xy_bank,xy_read_bank,xy_activity,xy_wr_en,xy_wr_data;
    wire [14:0] xy_wr_addr,xy_rd_addr;wire xy_rd_en,xy_rd_data,xy_trace_valid,xy_alive;
    wire [18:0] unused;
    wire xy_plot_valid;
    wire signed [15:0] xy_plot_x, xy_plot_y;
    hdmi_plot_gain xy_gain (
        .clk(audio_clk), .rst_n(audio_rst_n), .valid_in(xy_valid),
        .sample_x(x_sample), .sample_y(y_sample),
        .valid_out(xy_plot_valid), .plot_x(xy_plot_x), .plot_y(xy_plot_y)
    );
    xy_trace_capture xy_capture(audio_clk,audio_rst_n,xy_plot_valid,xy_plot_x,xy_plot_y,xy_ack,
        xy_req,xy_bank,xy_activity,xy_wr_en,xy_wr_addr,xy_wr_data);
    xy_trace_ram xy_memory(audio_clk,xy_wr_en,xy_wr_addr,xy_wr_data,pixel_clk,xy_rd_en,xy_rd_addr,xy_rd_data);
    audio_scope_link #(.PIXEL_HZ(PIXEL_HZ)) xy_link(.clk(pixel_clk),.rst_n(pixel_rst_n),.frame_end(frame_end),
        .req_toggle(xy_req),.published_bank(xy_bank),.published_stats(19'd0),.activity_toggle(xy_activity),
        .ack_toggle(xy_ack),.read_bank(xy_read_bank),.trace_valid(xy_trace_valid),.display_stats(unused),.data_alive(xy_alive));
    dual_view_render #(.PIXEL_HZ(PIXEL_HZ)) render(
        .clk(pixel_clk),.rst_n(pixel_rst_n),.x(x),.y(y),.de(de),
        .guide(guide),.s(guide_state),
        .read_bank(read_bank),.trace_valid(trace_valid),.data_alive(data_alive),
        .rd_addr(rd_addr),.rd_en(rd_en),.rd_data(rd_data),.fft_heights(fft_heights),
        .fft_alive(fft_alive&&data_alive),
        .xy_bank(xy_read_bank),.xy_valid(xy_trace_valid),.xy_alive(xy_alive),
        .xy_rd_addr(xy_rd_addr),.xy_rd_en(xy_rd_en),.xy_rd_data(xy_rd_data),.rgb(rgb));
    // Matched to the new renderer, including synchronous RAM/font reads.
    reg [2:0] dpipe,hpipe,vpipe;
    always @(posedge pixel_clk or negedge pixel_rst_n)begin
        if(!pixel_rst_n)begin dpipe<=0;hpipe<=0;vpipe<=0;end
        else begin dpipe<={dpipe[1:0],de};hpipe<={hpipe[1:0],hs};vpipe<={vpipe[1:0],vs};end
    end
    assign out_de=dpipe[2];assign out_hs=hpipe[2];assign out_vs=vpipe[2];
endmodule

// Display-only peak normalization. Use one gain for both XY axes to keep
// their relative amplitudes. The mono scope instance ties sample_y to zero.
module hdmi_plot_gain (
    input  wire clk, rst_n, valid_in,
    input  wire signed [15:0] sample_x, sample_y,
    output reg valid_out,
    output reg signed [15:0] plot_x, plot_y
);
    function [15:0] magnitude;
        input [15:0] sample_bits;
        begin
            magnitude = sample_bits[15] ? (~sample_bits + 16'd1) : sample_bits;
        end
    endfunction

    function [3:0] gain_for_peak;
        input [15:0] peak;
        begin
            casez (peak)
                16'b1???_????_????_????,
                16'b01??_????_????_????: gain_for_peak = 4'd0;
                16'b001?_????_????_????: gain_for_peak = 4'd1;
                16'b0001_????_????_????: gain_for_peak = 4'd2;
                16'b0000_1???_????_????: gain_for_peak = 4'd3;
                16'b0000_01??_????_????: gain_for_peak = 4'd4;
                16'b0000_001?_????_????: gain_for_peak = 4'd5;
                16'b0000_0001_????_????: gain_for_peak = 4'd6;
                16'b0000_0000_1???_????: gain_for_peak = 4'd7;
                16'b0000_0000_01??_????: gain_for_peak = 4'd8;
                16'b0000_0000_001?_????: gain_for_peak = 4'd9;
                16'b0000_0000_0001_????: gain_for_peak = 4'd10;
                16'b0000_0000_0000_1???: gain_for_peak = 4'd11;
                default: gain_for_peak = 4'd0; // Ignore sub-eight-count noise.
            endcase
        end
    endfunction

    function signed [15:0] saturate;
        input [26:0] scaled;
        begin
            if (scaled[26:15] == {12{scaled[26]}})
                saturate = scaled[15:0];
            else
                saturate = scaled[26] ? 16'sh8000 : 16'sh7fff;
        end
    endfunction

    reg magnitude_valid, peak_valid, update_peak, scaled_valid;
    reg [15:0] mag_x, mag_y, sample_peak;
    reg [8:0] window_count;
    reg [15:0] window_peak, measured_peak, held_peak, release_step;
    wire [15:0] next_peak = sample_peak > window_peak ? sample_peak : window_peak;
    reg signed [26:0] scaled_x, scaled_y;
    reg [3:0] gain_shift;
    wire signed [26:0] wide_x = {{11{sample_x[15]}},sample_x};
    wire signed [26:0] wide_y = {{11{sample_y[15]}},sample_y};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            magnitude_valid <= 1'b0;
            peak_valid <= 1'b0;
            update_peak <= 1'b0;
            scaled_valid <= 1'b0;
            valid_out <= 1'b0;
            mag_x <= 16'd0;
            mag_y <= 16'd0;
            sample_peak <= 16'd0;
            window_count <= 9'd0;
            window_peak <= 16'd0;
            measured_peak <= 16'd0;
            held_peak <= 16'd0;
            release_step <= 16'd0;
            gain_shift <= 4'd0;
            scaled_x <= 27'sd0;
            scaled_y <= 27'sd0;
            plot_x <= 16'sd0;
            plot_y <= 16'sd0;
        end else begin
            magnitude_valid <= valid_in;
            peak_valid <= magnitude_valid;
            update_peak <= 1'b0;
            if (valid_in) begin
                mag_x <= magnitude(sample_x);
                mag_y <= magnitude(sample_y);
            end
            if (magnitude_valid)
                sample_peak <= mag_x > mag_y ? mag_x : mag_y;
            if (peak_valid) begin
                window_count <= window_count + 1'b1;
                if (&window_count) begin
                    measured_peak <= next_peak;
                    window_peak <= 16'd0;
                    update_peak <= 1'b1;
                end else begin
                    window_peak <= next_peak;
                end
            end
            // Immediate attack at the window boundary, slower release to reduce flicker.
            if (update_peak) begin
                if (measured_peak < 16'd8)
                    held_peak <= 16'd0;
                else
                    held_peak <= measured_peak > release_step ? measured_peak : release_step;
            end
            release_step <= held_peak - (held_peak >> 2);
            gain_shift <= gain_for_peak(held_peak);

            scaled_valid <= valid_in;
            valid_out <= scaled_valid;
            if (valid_in) begin
                scaled_x <= wide_x <<< gain_shift;
                scaled_y <= wide_y <<< gain_shift;
            end
            if (scaled_valid) begin
                plot_x <= saturate(scaled_x);
                plot_y <= saturate(scaled_y);
            end
        end
    end
endmodule

