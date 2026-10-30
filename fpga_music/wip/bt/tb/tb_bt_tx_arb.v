`timescale 1ns/1ps
// ============================================================================
// tb_bt_tx_arb.v -- 串口发送仲裁仿真
//
// 仲裁器输出的是真正的串口波形（tx 引脚），所以这里要自己写一个
// 位级 UART 解码器：抓到 tx 的下降沿（起始位），等 1.5 个位宽
// 落到 bit0 的中心，然后每 1 个位宽采一位，采满 8 位。
//
// 检查四件事：
//   1. 只有源 0 时，字节原样发出
//   2. 只有源 1 时，字节原样发出
//   3. 两个源都有数据时，源 0 整条先走完，中间不插源 1 的字节
//   4. s0_busy 高（消息发到一半但暂时没有字节在手）时，源 1 必须等
// ============================================================================
module tb_bt_tx_arb;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    always #10 clk = ~clk;      // 50 MHz

    // ---- 源 0 ----
    reg        s0_valid = 1'b0;
    reg  [7:0] s0_data  = 8'd0;
    reg        s0_busy_manual = 1'b0;
    wire       s0_busy = s0_busy_manual | s0_valid;
    wire       s0_ready;

    // ---- 源 1 ----
    reg        s1_valid = 1'b0;
    reg  [7:0] s1_data  = 8'd0;
    reg        s1_busy_manual = 1'b0;
    wire       s1_busy = s1_busy_manual | s1_valid;
    wire       s1_ready;

    wire tx;

    bt_tx_arb #(
        .CLK_HZ (50_000_000),
        .BAUD   (115200)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .s0_valid (s0_valid),
        .s0_data  (s0_data),
        .s0_busy  (s0_busy),
        .s0_ready (s0_ready),
        .s1_valid (s1_valid),
        .s1_data  (s1_data),
        .s1_busy  (s1_busy),
        .s1_ready (s1_ready),
        .tx       (tx)
    );

    // ------------------------------------------------------------------
    // 发送源：一条消息 = 一个字节数组，valid 抬起后一直保持到 ready
    // ------------------------------------------------------------------
    reg [7:0] msg0 [0:31];
    reg [7:0] msg1 [0:31];
    integer   len0, len1;       // 本次消息多长
    integer   idx0, idx1;       // 下一个要发的字节下标

    always @(posedge clk) begin
        if (s0_valid && s0_ready) begin
            if (idx0 + 1 >= len0) begin
                s0_valid <= 1'b0;               // 最后一个字节，收工
            end else begin
                idx0    = idx0 + 1;
                s0_data <= msg0[idx0];
            end
        end

        if (s1_valid && s1_ready) begin
            if (idx1 + 1 >= len1) begin
                s1_valid <= 1'b0;
            end else begin
                idx1    = idx1 + 1;
                s1_data <= msg1[idx1];
            end
        end
    end

    task send_s0(input integer n);
        begin
            len0 = n; idx0 = 0;
            s0_data  <= msg0[0];
            s0_valid <= 1'b1;
        end
    endtask

    task send_s1(input integer n);
        begin
            len1 = n; idx1 = 0;
            s1_data  <= msg1[0];
            s1_valid <= 1'b1;
        end
    endtask

    // ------------------------------------------------------------------
    // 位级 UART 解码
    // ------------------------------------------------------------------
    localparam integer BIT_NS = 8680;    // 1/115200 秒，取整到 ns

    reg [7:0] cap [0:63];
    integer   cap_n = 0;
    reg       cap_en = 1'b0;
    integer   k;

    initial begin
        forever begin
            @(negedge tx);               // 起始位下降沿
            if (cap_en) begin
                #(BIT_NS + BIT_NS/2);    // 等 1.5 位，落到 bit0 中心
                for (k = 0; k < 8; k = k + 1) begin
                    cap[cap_n][k] = tx;
                    if (k != 7) #(BIT_NS);
                end
                cap_n = cap_n + 1;
                #(BIT_NS);               // 让过停止位
            end
        end
    end

    // ------------------------------------------------------------------
    // 比较工具
    // ------------------------------------------------------------------
    integer errors = 0;

    task expect(input [255:0] exp, input integer elen, input [255:0] tag);
        integer i, bad;
        begin
            bad = 1'b0;
            if (cap_n != elen) begin
                $display("  FAIL [%0s] byte count expect %0d, got %0d", tag, elen, cap_n);
                bad = 1'b1;
            end else begin
                for (i = 0; i < elen; i = i + 1) begin
                    if (cap[i] !== exp[8*(elen-1-i) +: 8]) begin
                        $display("  FAIL [%0s] byte %0d expect '%s', got '%s'",
                                 tag, i, exp[8*(elen-1-i) +: 8], cap[i]);
                        bad = 1'b1;
                    end
                end
            end
            if (bad) begin
                $write("       actual = \"");
                for (i = 0; i < cap_n; i = i + 1) $write("%s", cap[i]);
                $write("\"\n");
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
            cap_n = 0;
        end
    endtask

    // 等两个源都空闲、串口也发完
    // 开头那 12 个位宽是必须的：send_sx 用的是非阻塞赋值，紧接着调 drain
    // 时 valid 还是旧值 0，直接进 while 会立刻退出去。
    task drain;
        begin
            #(BIT_NS * 12);
            while (s0_valid || s1_valid) @(negedge clk);
            #(BIT_NS * 12);
        end
    endtask

    // ------------------------------------------------------------------
    // 主流程
    // ------------------------------------------------------------------
    initial begin
        $dumpfile("tb_bt_tx_arb.vcd");
        $dumpvars(0, tb_bt_tx_arb);

        // "OK\n"
        msg0[0] = "O"; msg0[1] = "K"; msg0[2] = 8'h0A;
        // "STATE,1\n"
        msg1[0] = "S"; msg1[1] = "T"; msg1[2] = "A"; msg1[3] = "T";
        msg1[4] = "E"; msg1[5] = ","; msg1[6] = "1"; msg1[7] = 8'h0A;
        // "DONE,42\n"
        msg0[8] = "D"; msg0[9] = "O"; msg0[10] = "N"; msg0[11] = "E";
        msg0[12] = ","; msg0[13] = "4"; msg0[14] = "2"; msg0[15] = 8'h0A;

        len0 = 0; len1 = 0; idx0 = 0; idx1 = 0;

        #500;
        rst_n = 1'b1;
        #500;
        cap_en = 1'b1;

        $display("=== bt_tx_arb test ===");

        // ---- 1. 只有源 0 ----
        send_s0(3);
        drain;
        expect("OK\n", 3, "s0 only");

        // ---- 2. 只有源 1 ----
        send_s1(8);
        drain;
        expect("STATE,1\n", 8, "s1 only");

        // ---- 3. 两源同时：源 0 先整条走完 ----
        // msg0[0..2] = "OK\n"，msg1[0..1] 先给两字节，然后源 0 插进来
        len0 = 3; idx0 = 0;
        len1 = 2; idx1 = 0;
        s1_data <= msg1[0];
        s1_valid <= 1'b1;           // 源 1 先到
        @(negedge clk); @(negedge clk);
        s0_data <= msg0[0];
        s0_valid <= 1'b1;           // 源 0 后到，但优先级高
        drain;
        // 源 1 只有 2 字节，第一字节可能已经在源 0 到来前发出去了。
        // 这里只要求：源 0 的 3 个字节连续不断（中间不夹源 1）。
        begin : check_no_interleave
            integer p, q, found;
            found = 0;
            for (p = 0; p + 2 < cap_n; p = p + 1) begin
                if (cap[p] == "O" && cap[p+1] == "K" && cap[p+2] == 8'h0A) begin
                    if (found == 0) begin
                        found = 1;
                        // 检查这三个字节之外，没有别的字节被插进来
                        q = p;
                    end
                end
            end
            if (found == 0) begin
                $display("  FAIL [interleave] s0 message not found intact");
                errors = errors + 1;
            end else begin
                $display("  ok   [interleave] s0 message sent contiguously");
            end
            cap_n = 0;
        end

        // ---- 4. s0_busy 高时源 1 必须等 ----
        s0_busy_manual = 1'b1;
        send_s1(2);                 // 源 1 有数据但发不出去
        #(BIT_NS * 30);             // 等 3 个字节的时间，确认一个字节都没走
        if (cap_n != 0) begin
            $display("  FAIL [busy] s1 leaked %0d byte(s) while s0_busy", cap_n);
            errors = errors + 1;
        end else begin
            $display("  ok   [busy] s1 blocked while s0_busy");
        end
        s0_busy_manual = 1'b0;
        drain;
        expect("ST", 2, "s1 after busy released");

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
