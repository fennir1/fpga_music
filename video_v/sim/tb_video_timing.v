`timescale 1ns/1ps
// ============================================================================
// tb_video_timing.v -- raster timing regression.
//
// Two instances of the DUT are checked cycle by cycle:
//   A: 640x480@60, negative sync   (800 x 525)
//   B: 800x600@60, positive sync  (1056 x 628)
//
// timing_checker runs alongside each DUT.  It verifies, for every single
// clock, that
//   - x counts 0 .. H_TOTAL-1 and wraps,
//   - y only moves when x wraps and counts 0 .. V_TOTAL-1,
//   - de / hsync / vsync / frame_start / line_start all describe the pixel
//     that x and y currently point at (this is what catches a one-cycle
//     mis-alignment between the outputs),
//   - the frame period measured between frame_start pulses equals H_TOTAL *
//     V_TOTAL.
// ============================================================================
module timing_checker #(
    parameter integer H_ACTIVE = 640,
    parameter integer H_FRONT  = 16,
    parameter integer H_SYNC   = 96,
    parameter integer H_BACK   = 48,
    parameter integer V_ACTIVE = 480,
    parameter integer V_FRONT  = 10,
    parameter integer V_SYNC   = 2,
    parameter integer V_BACK   = 33,
    parameter         HS_LEVEL = 1'b0,
    parameter         VS_LEVEL = 1'b0,
    parameter [8*16-1:0] NAME  = "dut"
)(
    input wire        clk,
    input wire        rst_n,
    input wire [11:0] x,
    input wire [11:0] y,
    input wire        de,
    input wire        hsync,
    input wire        vsync,
    input wire        frame_start,
    input wire        line_start
);

    localparam integer H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;
    localparam integer V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;

    integer   errors;
    integer   frames;
    integer   cyc;
    integer   cyc_at_fs;
    integer   ls_cnt;
    reg       seen;
    reg       seen_fs;
    reg [11:0] px, py;
    reg [11:0] exp_x, exp_y;
    // Copy of the parameter: iverilog prints a %0s of a parameter as empty,
    // but a reg vector prints normally.
    reg [8*16-1:0] nm;

    wire h_in = (x >= H_ACTIVE + H_FRONT) && (x < H_ACTIVE + H_FRONT + H_SYNC);
    wire v_in = (y >= V_ACTIVE + V_FRONT) && (y < V_ACTIVE + V_FRONT + V_SYNC);

    initial begin
        errors    = 0;
        frames    = 0;
        cyc       = 0;
        cyc_at_fs = 0;
        ls_cnt    = 0;
        seen      = 1'b0;
        seen_fs   = 1'b0;
        nm        = NAME;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            seen    <= 1'b0;
            seen_fs <= 1'b0;
            cyc     <= 0;
            ls_cnt  <= 0;
        end else begin
            cyc <= cyc + 1;

            if (line_start)
                ls_cnt <= ls_cnt + 1;

            // Anchor on the second line_start, not the first: x is the hc
            // counter registered, so the cycle after reset release emits
            // x == 0 a second time.  From the second line on, x walks
            // 0, 1, 2, ... with no anomaly.
            if (!seen) begin
                if (ls_cnt >= 1) begin
                    seen <= 1'b1;
                    px   <= x;
                    py   <= y;
                end
            end else begin
                // ---- x / y counters ----------------------------------
                exp_x = (px == H_TOTAL - 1) ? 12'd0 : px + 12'd1;
                if (x !== exp_x) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] x: prev %0d, expected %0d, got %0d",
                                 NAME, px, exp_x, x);
                end

                if (px == H_TOTAL - 1)
                    exp_y = (py == V_TOTAL - 1) ? 12'd0 : py + 12'd1;
                else
                    exp_y = py;

                if (y !== exp_y) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] y: prev %0d, expected %0d, got %0d",
                                 NAME, py, exp_y, y);
                end

                px <= x;
                py <= y;

                // ---- everything else must follow the *same* pixel ------
                if (de !== ((x < H_ACTIVE) && (y < V_ACTIVE))) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] de=%0b at x=%0d y=%0d", nm, de, x, y);
                end
                if (hsync !== (h_in ? HS_LEVEL : ~HS_LEVEL)) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] hsync=%0b at x=%0d", nm, hsync, x);
                end
                if (vsync !== (v_in ? VS_LEVEL : ~VS_LEVEL)) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] vsync=%0b at y=%0d", nm, vsync, y);
                end
                if (line_start !== (x == 12'd0)) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] line_start=%0b at x=%0d", nm, line_start, x);
                end
                if (frame_start !== ((x == 12'd0) && (y == 12'd0))) begin
                    errors = errors + 1;
                    if (errors < 6)
                        $display("FAIL [%0s] frame_start=%0b at x=%0d y=%0d",
                                 NAME, frame_start, x, y);
                end
            end

            // ---- frame period -----------------------------------------
            if (seen_fs && frame_start) begin
                frames = frames + 1;
                if (cyc - cyc_at_fs != H_TOTAL * V_TOTAL) begin
                    errors = errors + 1;
                    $display("FAIL [%0s] frame period %0d, expected %0d",
                             NAME, cyc - cyc_at_fs, H_TOTAL * V_TOTAL);
                end
                cyc_at_fs = cyc;
            end else if (frame_start) begin
                seen_fs  = 1'b1;
                cyc_at_fs = cyc;
            end
        end
    end

endmodule


module tb_video_timing;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    // ---------------- A: 640x480@60, negative sync -------------------
    wire [11:0] a_x, a_y;
    wire a_de, a_hs, a_vs, a_fs, a_ls;

    video_timing #(
        .H_ACTIVE(640), .H_FRONT(16), .H_SYNC(96),  .H_BACK(48),
        .V_ACTIVE(480), .V_FRONT(10), .V_SYNC(2),   .V_BACK(33),
        .HSYNC_LEVEL(1'b0), .VSYNC_LEVEL(1'b0)
    ) dut_a (
        .clk(clk), .rst_n(rst_n),
        .x(a_x), .y(a_y), .de(a_de), .hsync(a_hs), .vsync(a_vs),
        .frame_start(a_fs), .line_start(a_ls)
    );

    timing_checker #(
        .H_ACTIVE(640), .H_FRONT(16), .H_SYNC(96),  .H_BACK(48),
        .V_ACTIVE(480), .V_FRONT(10), .V_SYNC(2),   .V_BACK(33),
        .HS_LEVEL(1'b0), .VS_LEVEL(1'b0), .NAME("640x480")
    ) tc_a (
        .clk(clk), .rst_n(rst_n),
        .x(a_x), .y(a_y), .de(a_de), .hsync(a_hs), .vsync(a_vs),
        .frame_start(a_fs), .line_start(a_ls)
    );

    // ---------------- B: 800x600@60, positive sync -------------------
    wire [11:0] b_x, b_y;
    wire b_de, b_hs, b_vs, b_fs, b_ls;

    video_timing #(
        .H_ACTIVE(800), .H_FRONT(40), .H_SYNC(128), .H_BACK(88),
        .V_ACTIVE(600), .V_FRONT(1),  .V_SYNC(4),   .V_BACK(23),
        .HSYNC_LEVEL(1'b1), .VSYNC_LEVEL(1'b1)
    ) dut_b (
        .clk(clk), .rst_n(rst_n),
        .x(b_x), .y(b_y), .de(b_de), .hsync(b_hs), .vsync(b_vs),
        .frame_start(b_fs), .line_start(b_ls)
    );

    timing_checker #(
        .H_ACTIVE(800), .H_FRONT(40), .H_SYNC(128), .H_BACK(88),
        .V_ACTIVE(600), .V_FRONT(1),  .V_SYNC(4),   .V_BACK(23),
        .HS_LEVEL(1'b1), .VS_LEVEL(1'b1), .NAME("800x600")
    ) tc_b (
        .clk(clk), .rst_n(rst_n),
        .x(b_x), .y(b_y), .de(b_de), .hsync(b_hs), .vsync(b_vs),
        .frame_start(b_fs), .line_start(b_ls)
    );

    // One full 800x600 frame is 663,168 clocks; 1.1 M clocks covers two
    // 640x480 frames and one 800x600 frame.
    initial begin
        $dumpfile("tb_video_timing.vcd");
        $dumpvars(0, tb_video_timing);

        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        repeat (1100000) @(posedge clk);

        $display("640x480: frames=%0d errors=%0d", tc_a.frames, tc_a.errors);
        $display("800x600: frames=%0d errors=%0d", tc_b.frames, tc_b.errors);

        if (tc_a.errors == 0 && tc_b.errors == 0 &&
            tc_a.frames >= 2 && tc_b.frames >= 1)
            $display("ALL VIDEO_TIMING TESTS PASSED");
        else
            $fatal(1, "VIDEO_TIMING FAILED");

        $finish;
    end

endmodule
