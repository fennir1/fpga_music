`timescale 1ns/1ps
// ============================================================================
// tb_bt_note_monitor.v -- 琴键回显仿真
//
// CLK_HZ 参数故意设成 1000，这样 MS_DIV = 1，毫秒计数每拍 +1，
// 时间戳是第几拍一算就知道，可以断言"后一条的时间戳比前一条大"。
//
// 覆盖：
//   - 单音起音 / 收音
//   - 同时按下三个键（和弦）：三条消息一条都不能丢，顺序按键号升序
//   - 同时松开三个键
//   - 同一个键同时收音 + 重按：先报旧音的 KO，再报新音的 K
//   - ack 之后 req 必须落下，不能重复发同一条
//   - 时间戳单调不减
// ============================================================================
module tb_bt_note_monitor;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;          // 50 MHz

    reg  [11:0] on    = 12'd0;
    reg  [11:0] off   = 12'd0;
    reg  [83:0] notes = 84'd0;
    reg  [83:0] vels  = 84'd0;

    wire        req;
    wire [3:0]  msg;
    wire [23:0] n0, n1, n2;
    reg         ack = 1'b0;

    bt_note_monitor #(.CLK_HZ(1000)) dut (
        .clk   (clk),
        .rst_n (rst_n),
        .on    (on),
        .off   (off),
        .notes (notes),
        .vels  (vels),
        .req   (req),
        .msg   (msg),
        .n0    (n0),
        .n1    (n1),
        .n2    (n2),
        .ack   (ack)
    );

    localparam [3:0] M_K = 4'd6, M_KO = 4'd7;

    integer errors = 0;
    reg [23:0] last_ts = 24'd0;     // 上一条消息的时间戳，用来查单调性

    // ---- 给某个槽设音高和力度 ----
    task set_slot(input integer k, input [6:0] note, input [6:0] vel);
        begin
            notes[k*7 +: 7] = note;
            vels [k*7 +: 7] = vel;
        end
    endtask

    // ---- 单拍脉冲 ----
    task pulse_on(input [11:0] m);
        begin
            @(negedge clk); on = m;
            @(negedge clk); on = 12'd0;
        end
    endtask

    task pulse_off(input [11:0] m);
        begin
            @(negedge clk); off = m;
            @(negedge clk); off = 12'd0;
        end
    endtask

    // ---- 收一条消息并回 ack ----
    task take_msg(output [3:0] m, output [23:0] a, output [23:0] b,
                  output [23:0] c, output ok);
        integer guard;
        begin
            guard = 0;
            while (!req && guard < 40) begin
                @(negedge clk);
                guard = guard + 1;
            end
            if (!req) begin
                m = 4'hF; a = 24'd0; b = 24'd0; c = 24'd0; ok = 1'b0;
            end else begin
                m = msg; a = n0; b = n1; c = n2; ok = 1'b1;
                @(negedge clk); ack = 1'b1;
                @(negedge clk); ack = 1'b0;
            end
        end
    endtask

    task expect_k(input [6:0] pitch, input [4:0] vel, input [255:0] tag);
        reg [3:0] m; reg [23:0] a, b, c; reg g;
        begin
            take_msg(m, a, b, c, g);
            if (!g) begin
                $display("  FAIL [%0s] no message", tag);
                errors = errors + 1;
            end else if (m !== M_K || a !== pitch || b !== vel) begin
                $display("  FAIL [%0s] want K,%0d,%0d got msg=%0d,%0d,%0d",
                         tag, pitch, vel, m, a, b);
                errors = errors + 1;
            end else if (c < last_ts) begin
                $display("  FAIL [%0s] timestamp went backwards: %0d -> %0d",
                         tag, last_ts, c);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
                last_ts = c;
            end
        end
    endtask

    task expect_ko(input [6:0] pitch, input [255:0] tag);
        reg [3:0] m; reg [23:0] a, b, c; reg g;
        begin
            take_msg(m, a, b, c, g);
            if (!g) begin
                $display("  FAIL [%0s] no message", tag);
                errors = errors + 1;
            end else if (m !== M_KO || a !== pitch) begin
                $display("  FAIL [%0s] want KO,%0d got msg=%0d,%0d", tag, pitch, m, a);
                errors = errors + 1;
            end else if (b < last_ts) begin
                $display("  FAIL [%0s] timestamp went backwards: %0d -> %0d",
                         tag, last_ts, b);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
                last_ts = b;
            end
        end
    endtask

    // ---- 确认上行安静，而且 req 已经被 ack 拉低 ----
    task quiet(input [255:0] tag);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) @(negedge clk);
            if (req) begin
                $display("  FAIL [%0s] req still high after ack (msg=%0d)", tag, msg);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
        end
    endtask

    initial begin
        $dumpfile("tb_bt_note_monitor.vcd");
        $dumpvars(0, tb_bt_note_monitor);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== bt_note_monitor test ===");

        set_slot(0, 7'd60, {5'd20, 2'b00});
        set_slot(1, 7'd62, {5'd15, 2'b00});
        set_slot(2, 7'd64, {5'd25, 2'b00});
        set_slot(3, 7'd65, {5'd30, 2'b00});
        set_slot(5, 7'd67, {5'd18, 2'b00});

        // ==============================================================
        // 1. 单音
        // ==============================================================
        pulse_on(12'b1 << 0);
        expect_k(7'd60, 7'd20, "key0 on");
        quiet("after key0 on");

        // 故意等一会儿，时间戳应该明显变大
        repeat (100) @(negedge clk);
        pulse_off(12'b1 << 0);
        expect_ko(7'd60, "key0 off");
        quiet("after key0 off");

        // ==============================================================
        // 2. 和弦：三个键同一拍按下
        // ==============================================================
        pulse_on((12'b1 << 1) | (12'b1 << 2) | (12'b1 << 3));
        expect_k(7'd62, 7'd15, "chord on key1");
        expect_k(7'd64, 7'd25, "chord on key2");
        expect_k(7'd65, 7'd30, "chord on key3");
        quiet("after chord on");

        pulse_off((12'b1 << 1) | (12'b1 << 2) | (12'b1 << 3));
        expect_ko(7'd62, "chord off key1");
        expect_ko(7'd64, "chord off key2");
        expect_ko(7'd65, "chord off key3");
        quiet("after chord off");

        // ==============================================================
        // 3. 同一个键同时收音 + 重按（换音重复触发）
        //    真实顺序是"松开旧音、按下新音"，所以必须先 KO 再 K。
        //    先发 K 的话旧音的 KO 会被挤掉，App 会看到新音刚按下就被松开。
        // ==============================================================
        pulse_on(12'b1 << 5);
        expect_k(7'd67, 7'd18, "retrigger: first press");

        // 同一拍上：旧音（67）收音 + 新音（64）起音
        set_slot(5, 7'd64, {5'd21, 2'b00});
        @(negedge clk);
        on  = 12'b1 << 5;
        off = 12'b1 << 5;
        @(negedge clk);
        on  = 12'd0;
        off = 12'd0;

        expect_ko(7'd67, "retrigger: KO of old note first");
        expect_k(7'd64, 7'd21, "retrigger: then K of new note");
        quiet("after retrigger");

        // ==============================================================
        // 4. 两个键同时挂上，键号差得远：先发键号小的那个
        // ==============================================================
        set_slot(4,  7'd69, {5'd22, 2'b00});
        set_slot(11, 7'd71, {5'd10, 2'b00});
        pulse_on((12'b1 << 11) | (12'b1 << 4));
        expect_k(7'd69, 7'd22, "lowest key number first");
        expect_k(7'd71, 7'd10, "then key11");
        quiet("after priority");

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
