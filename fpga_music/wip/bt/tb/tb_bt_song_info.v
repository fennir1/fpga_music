`timescale 1ns/1ps
// ============================================================================
// tb_bt_song_info.v -- song_info 替身仿真
//
// 检查三件事：
//   1. 内置槽 0..3 的输出和原始 song_info 完全一致（要能直接换实例）
//   2. dl_valid = 0 时，下载槽报告 0 个事件 —— 音序器会把它当成空曲，
//      不会去读下载到一半的 RAM
//   3. dl_valid = 1 时，三个头部字段原样透传
//
// 这个模块是纯组合逻辑，不需要时钟。
// ============================================================================
module tb_bt_song_info;

    reg  [3:0]  song_sel = 4'd0;

    reg         dl_valid  = 1'b0;
    reg  [7:0]  dl_events = 8'd0;
    reg  [15:0] dl_fpt    = 16'd0;
    reg  [15:0] dl_length = 16'd0;

    wire [7:0]  events;
    wire [15:0] frames_per_tick;
    wire [15:0] length_ticks;

    wire [7:0]  ref_events;
    wire [15:0] ref_fpt;
    wire [15:0] ref_len;

    bt_song_info dut (
        .song_sel        (song_sel),
        .events          (events),
        .frames_per_tick (frames_per_tick),
        .length_ticks    (length_ticks),
        .dl_valid        (dl_valid),
        .dl_events       (dl_events),
        .dl_fpt          (dl_fpt),
        .dl_length       (dl_length)
    );

    song_info ref_info (
        .song_sel        (song_sel),
        .events          (ref_events),
        .frames_per_tick (ref_fpt),
        .length_ticks    (ref_len)
    );

    integer errors = 0;
    integer i;

    initial begin
        $dumpfile("tb_bt_song_info.vcd");
        $dumpvars(0, tb_bt_song_info);

        #200;
        $display("=== bt_song_info test ===");

        // ---- 1. 内置槽必须和原始模块一致 ----
        begin : check_builtin
            reg bad;
            bad = 1'b0;
            for (i = 0; i < 4; i = i + 1) begin
                song_sel = i[3:0];
                #10;
                if (events !== ref_events ||
                    frames_per_tick !== ref_fpt ||
                    length_ticks !== ref_len) begin
                    $display("  FAIL builtin sel=%0d: got (%0d,%0d,%0d), want (%0d,%0d,%0d)",
                             i, events, frames_per_tick, length_ticks,
                             ref_events, ref_fpt, ref_len);
                    bad = 1'b1;
                end
            end
            if (bad) errors = errors + 1;
            else     $display("  ok   builtin slots match song_info");
        end

        // ---- 2. 下载槽无效：必须报告空曲 ----
        song_sel  = 4'd8;
        dl_valid  = 1'b0;
        dl_events = 8'd42;
        dl_fpt    = 16'd600;
        dl_length = 16'd1234;
        #10;
        if (events !== 8'd0) begin
            $display("  FAIL invalid slot: events should be 0, got %0d", events);
            errors = errors + 1;
        end else if (frames_per_tick !== 16'd500) begin
            $display("  FAIL invalid slot: fpt should fall back to 500, got %0d",
                     frames_per_tick);
            errors = errors + 1;
        end else if (length_ticks !== 16'd0) begin
            $display("  FAIL invalid slot: length should be 0, got %0d", length_ticks);
            errors = errors + 1;
        end else begin
            $display("  ok   invalid download slot reports empty song");
        end

        // ---- 3. 下载槽有效：三个字段透传 ----
        dl_valid = 1'b1;
        #10;
        if (events !== 8'd42 || frames_per_tick !== 16'd600 || length_ticks !== 16'd1234) begin
            $display("  FAIL valid slot: got (%0d,%0d,%0d), want (42,600,1234)",
                     events, frames_per_tick, length_ticks);
            errors = errors + 1;
        end else begin
            $display("  ok   valid download slot passes header through");
        end

        // ---- 4. 高档位（song_sel >= 8）都落到下载槽，不会回绕到内置曲 ----
        song_sel = 4'd15;
        #10;
        if (events !== 8'd42) begin
            $display("  FAIL sel=15 should still hit download slot, got events=%0d", events);
            errors = errors + 1;
        end else begin
            $display("  ok   sel 8..15 all map to download slot");
        end

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
