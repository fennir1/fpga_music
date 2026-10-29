`timescale 1ns/1ps
// ============================================================================
// video_timing.v -- raster timing generator.
//
// One pixel per clk.  Every output is registered and describes the SAME pixel
// at the same time, so a content module can take (x, y, de) and return RGB in
// the same cycle.
//
//   x, y   : absolute scan counters, 0 .. H_TOTAL-1 / V_TOTAL-1.
//            x is NOT clamped to the active area; use de (or x < H_ACTIVE).
//   de     : active-video window.
//   hsync  : sync pulse at HSYNC_LEVEL, idle at ~HSYNC_LEVEL.
//   vsync  : same for the field.
//   frame_start : one-clock pulse on the first pixel of every frame.
//   line_start  : one-clock pulse on x == 0 (blanking included).
//
// Standard timings (pixel clock in brackets):
//   640x480@60  H 640/16/96/48  V 480/10/2/33  sync negative  [25.175 MHz]
//   720x480@60  H 720/16/62/60  V 480/9/6/30   sync negative  [27.000 MHz]
//   800x600@60  H 800/40/128/88 V 600/1/4/23   sync positive  [40.000 MHz]
//   1024x768@60 H 1024/24/136/160 V 768/3/6/29 sync negative  [65.000 MHz]
// ============================================================================
module video_timing #(
    parameter integer H_ACTIVE = 640,
    parameter integer H_FRONT  = 16,
    parameter integer H_SYNC   = 96,
    parameter integer H_BACK   = 48,
    parameter integer V_ACTIVE = 480,
    parameter integer V_FRONT  = 10,
    parameter integer V_SYNC   = 2,
    parameter integer V_BACK   = 33,
    parameter         HSYNC_LEVEL = 1'b0,   // level during the sync pulse
    parameter         VSYNC_LEVEL = 1'b0
)(
    input  wire        clk,
    input  wire        rst_n,
    output reg  [11:0] x,
    output reg  [11:0] y,
    output reg         de,
    output reg         hsync,
    output reg         vsync,
    output reg         frame_start,
    output reg         line_start
);

    localparam integer H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;
    localparam integer V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;

    reg [11:0] hc, vc;

    wire [11:0] hc_next = (hc == H_TOTAL - 1) ? 12'd0 : hc + 12'd1;
    wire [11:0] vc_next = (hc != H_TOTAL - 1) ? vc :
                          ((vc == V_TOTAL - 1) ? 12'd0 : vc + 12'd1);

    wire hsync_raw = (hc >= H_ACTIVE + H_FRONT) &&
                     (hc <  H_ACTIVE + H_FRONT + H_SYNC);
    wire vsync_raw = (vc >= V_ACTIVE + V_FRONT) &&
                     (vc <  V_ACTIVE + V_FRONT + V_SYNC);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hc <= 12'd0;
            vc <= 12'd0;
        end else begin
            hc <= hc_next;
            vc <= vc_next;
        end
    end

    // One register stage: all outputs are computed from the counter value that
    // is being displayed, so they stay mutually aligned.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x           <= 12'd0;
            y           <= 12'd0;
            de          <= 1'b0;
            hsync       <= ~HSYNC_LEVEL;
            vsync       <= ~VSYNC_LEVEL;
            frame_start <= 1'b0;
            line_start  <= 1'b0;
        end else begin
            x           <= hc;
            y           <= vc;
            de          <= (hc < H_ACTIVE) && (vc < V_ACTIVE);
            hsync       <= hsync_raw ? HSYNC_LEVEL : ~HSYNC_LEVEL;
            vsync       <= vsync_raw ? VSYNC_LEVEL : ~VSYNC_LEVEL;
            frame_start <= (hc == 12'd0) && (vc == 12'd0);
            line_start  <= (hc == 12'd0);
        end
    end

endmodule
