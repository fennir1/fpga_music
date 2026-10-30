`timescale 1ns/1ps
// ============================================================================
// tb_bt_uplink_fmt.v -- 上行组包器仿真
//
// 对每种消息发一次请求，把 out_valid 打出来的字节按顺序收集起来，
// 和期望的整行字符串逐字节比较。
//
// 覆盖：
//   - 8 种消息的完整格式
//   - 0 值、1 位数、多位数的拆位
//   - 24 位最大值 16777215（拆位状态机的最坏情况）
//   - out_ready 间歇拉低（模拟串口忙），不能丢字节也不能重复
// ============================================================================
module tb_bt_uplink_fmt;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    reg         req = 1'b0;
    reg  [3:0]  msg = 4'd0;
    reg  [23:0] n0  = 24'd0;
    reg  [23:0] n1  = 24'd0;
    reg  [23:0] n2  = 24'd0;
    reg  [83:0] keys= 84'd0;

    wire        out_valid;
    wire [7:0]  out_data;
    reg         out_ready = 1'b1;
    wire        busy;
    wire        done;

    always #10 clk = ~clk;

    bt_uplink_fmt dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .req       (req),
        .msg       (msg),
        .n0        (n0),
        .n1        (n1),
        .n2        (n2),
        .keys      (keys),
        .out_valid (out_valid),
        .out_data  (out_data),
        .out_ready (out_ready),
        .busy      (busy),
        .done      (done)
    );

    // ---- 消息类型编号，和 DUT 里一致 ----
    localparam [3:0] M_OK = 4'd0, M_PONG = 4'd1, M_RDY = 4'd2, M_ERR = 4'd3,
                     M_DONE = 4'd4, M_KEYS = 4'd5, M_K = 4'd6, M_KO = 4'd7,
                     M_VER = 4'd8, M_STATE = 4'd9;

    // ---- 收集输出 ----
    reg [7:0] cap [0:127];
    integer   cap_n;
    reg       done_seen;

    always @(posedge clk) begin
        if (out_valid && out_ready) begin
            cap[cap_n] = out_data;
            cap_n      = cap_n + 1;
        end
        if (done) done_seen <= 1'b1;
    end

    // ---- 可选：每拍翻转 ready，制造背压 ----
    reg stall_mode = 1'b0;
    always @(posedge clk) begin
        if (stall_mode) out_ready <= ~out_ready;
        else            out_ready <= 1'b1;
    end

    integer errors = 0;

    task run_msg(
        input [3:0]   m,
        input [23:0]  a,
        input [23:0]  b,
        input [23:0]  c,
        input [83:0]  k,
        input [511:0] exp,
        input integer elen,
        input [255:0] tag
    );
        integer i, guard;
        reg bad;
        begin
            cap_n     = 0;
            done_seen = 1'b0;

            @(negedge clk);
            msg = m; n0 = a; n1 = b; n2 = c; keys = k; req = 1'b1;
            @(negedge clk);
            req = 1'b0;

            guard = 0;
            while (!done_seen && guard < 4000) begin
                @(negedge clk);
                guard = guard + 1;
            end

            if (!done_seen) begin
                $display("  FAIL [%0s] timeout, no done", tag);
                errors = errors + 1;
            end else begin
                bad = 1'b0;
                if (cap_n != elen) begin
                    $display("  FAIL [%0s] length expect %0d, got %0d", tag, elen, cap_n);
                    bad = 1'b1;
                end else begin
                    for (i = 0; i < elen; i = i + 1) begin
                        if (cap[i] !== exp[8*(elen-1-i) +: 8]) begin
                            $display("  FAIL [%0s] byte %0d expect '%s'(0x%02X), got '%s'(0x%02X)",
                                     tag, i,
                                     exp[8*(elen-1-i) +: 8], exp[8*(elen-1-i) +: 8],
                                     cap[i], cap[i]);
                            bad = 1'b1;
                        end
                    end
                end
                if (bad) begin
                    // 把实际收到的整行打出来，方便肉眼对比
                    $write("       actual = \"");
                    for (i = 0; i < cap_n && i < 80; i = i + 1) $write("%s", cap[i]);
                    $write("\"\n");
                    errors = errors + 1;
                end else begin
                    $display("  ok   [%0s]", tag);
                end
            end
        end
    endtask

    initial begin
        $dumpfile("tb_bt_uplink_fmt.vcd");
        $dumpvars(0, tb_bt_uplink_fmt);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== bt_uplink_fmt test ===");

        run_msg(M_OK,   24'd0, 24'd0, 24'd0, 84'd0,
                "OK\n", 3, "OK");
        run_msg(M_PONG, 24'd0, 24'd0, 24'd0, 84'd0,
                "PONG\n", 5, "PONG");
        run_msg(M_RDY,  24'd0, 24'd0, 24'd0, 84'd0,
                "RDY\n", 4, "RDY");
        run_msg(M_VER,  24'd0, 24'd0, 24'd0, 84'd0,
                "VER,v2\n", 7, "VER");

        run_msg(M_ERR,  24'd3,  24'd0, 24'd0, 84'd0,
                "ERR,3\n", 6, "ERR,3");
        run_msg(M_ERR,  24'd1,  24'd0, 24'd0, 84'd0,
                "ERR,1\n", 6, "ERR,1");

        run_msg(M_DONE, 24'd42, 24'd0, 24'd0, 84'd0,
                "DONE,42\n", 8, "DONE,42");
        run_msg(M_DONE, 24'd0,  24'd0, 24'd0, 84'd0,
                "DONE,0\n", 7, "DONE,0");

        run_msg(M_K, 24'd60, 24'd20, 24'd1234, 84'd0,
                "K,60,20,1234\n", 13, "K,60,20,1234");
        run_msg(M_K, 24'd60, 24'd20, 24'd16777215, 84'd0,
                "K,60,20,16777215\n", 17, "K,max ms");

        run_msg(M_KO, 24'd64, 24'd0, 24'd0, 84'd0,
                "KO,64,0\n", 8, "KO,64,0");

        // 周期状态行：S,T,A,T,E,',' 6 字节前缀 + 三个数 + 两个逗号 + 换行
        run_msg(M_STATE, 24'd1, 24'd8, 24'd2736, 84'd0,
                "STATE,1,8,2736\n", 15, "STATE playing");
        run_msg(M_STATE, 24'd0, 24'd0, 24'd0, 84'd0,
                "STATE,0,0,0\n", 12, "STATE idle");

        // 键位表回读：60..71 依次排开（默认表，全是两位数）
        run_msg(M_KEYS, 24'd0, 24'd0, 24'd0,
                {7'd71, 7'd70, 7'd69, 7'd68, 7'd67, 7'd66,
                 7'd65, 7'd64, 7'd63, 7'd62, 7'd61, 7'd60},
                "KEYS,60,61,62,63,64,65,66,67,68,69,70,71\n",
                41, "KEYS 60..71");

        // 全三位数：53 字节，是 64 字节缓冲的实际最坏情况
        run_msg(M_KEYS, 24'd0, 24'd0, 24'd0,
                {7'd111, 7'd110, 7'd109, 7'd108, 7'd107, 7'd106,
                 7'd105, 7'd104, 7'd103, 7'd102, 7'd101, 7'd100},
                "KEYS,100,101,102,103,104,105,106,107,108,109,110,111\n",
                53, "KEYS 100..111");

        // 同样的内容，但 ready 每拍翻转 —— 有背压也不能丢字节或重复
        $display("-- with back-pressure --");
        stall_mode = 1'b1;
        run_msg(M_K, 24'd60, 24'd20, 24'd1234, 84'd0,
                "K,60,20,1234\n", 13, "K stalled");
        run_msg(M_KEYS, 24'd0, 24'd0, 24'd0,
                {7'd71, 7'd70, 7'd69, 7'd68, 7'd67, 7'd66,
                 7'd65, 7'd64, 7'd63, 7'd62, 7'd61, 7'd60},
                "KEYS,60,61,62,63,64,65,66,67,68,69,70,71\n",
                41, "KEYS stalled");
        stall_mode = 1'b0;

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
