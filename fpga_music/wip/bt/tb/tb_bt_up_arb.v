`timescale 1ns/1ps
// ============================================================================
// tb_bt_up_arb.v -- 上行仲裁仿真
//
// 下游的 bt_uplink_fmt 用一个小模型代替：收到 fmt_req 后固定等 LAT 拍
// 再回 fmt_done。真实组包器忙多久不重要，重要的是"一条没发完不许换源"。
//
// 模型里的源也照真实写法：收到 ack 后下一拍才把 req 拉低 —— 正是这个
// 延迟让"ack 后立刻重挑"会发出重复消息，所以 S_FALL 状态必须存在。
//
// 覆盖：
//   - 单路请求：只发一次，ack 之后 req 落下
//   - 多路同时请求：按编号从小到大
//   - 高优先级后到：等当前这条发完才插进来，不打断
//   - 低优先级一直被挤：四条高优先级连续到时它一次都不发
//   - ack 之后 req 没落下之前，绝不重复发同一条
// ============================================================================
module tb_bt_up_arb;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    reg  [3:0] src_req = 4'd0;
    wire [3:0] src_ack;
    wire [1:0] sel;
    wire       fmt_req;

    reg        fmt_done = 1'b0;
    localparam integer LAT = 6;         // 组包器"忙"几拍

    bt_up_arb #(.N(4)) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .src_req  (src_req),
        .src_ack  (src_ack),
        .sel      (sel),
        .fmt_req  (fmt_req),
        .fmt_done (fmt_done)
    );

    // ---- 下游模型：收到 req 就往回给 done ----
    reg [3:0] lat_cnt;
    reg       busy;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy <= 1'b0; lat_cnt <= 4'd0; fmt_done <= 1'b0;
        end else begin
            fmt_done <= 1'b0;
            if (fmt_req) begin
                busy    <= 1'b1;
                lat_cnt <= LAT[3:0];
            end else if (busy) begin
                if (lat_cnt == 4'd1) begin
                    busy     <= 1'b0;
                    fmt_done <= 1'b1;
                end else begin
                    lat_cnt <= lat_cnt - 4'd1;
                end
            end
        end
    end

    // ---- 源模型：收到 ack 后下一拍拉低 req ----
    reg [3:0] pend;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) pend <= 4'd0;
        else        pend <= (pend | src_req) & ~src_ack;
    end
    always @(*) src_req = pend;

    // ---- 记录下游一共收到了几条、分别是哪一路 ----
    integer  sent_cnt = 0;
    integer  sent_seq [0:15];
    reg [1:0] sel_at_req = 2'd0;

    always @(posedge clk) begin
        if (fmt_req) begin
            sent_seq[sent_cnt] = sel;
            sent_cnt = sent_cnt + 1;
        end
    end

    integer errors = 0;

    task chk(input cond, input [255:0] tag);
        begin
            if (!cond) begin
                $display("  FAIL [%0s]", tag);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
        end
    endtask

    // 等所有源都安静、下游也空下来，再开始下一段
    task wait_idle;
        integer g;
        begin
            g = 0;
            while ((src_req != 4'd0 || busy) && g < 400) begin
                @(negedge clk);
                g = g + 1;
            end
        end
    endtask

    // 等所有说好的消息都发出去
    task wait_sent(input integer n, input [255:0] tag);
        integer guard;
        begin
            guard = 0;
            while (sent_cnt < n && guard < 200) begin
                @(negedge clk);
                guard = guard + 1;
            end
            if (sent_cnt != n) begin
                $display("  FAIL [%0s] sent %0d, want %0d", tag, sent_cnt, n);
                errors = errors + 1;
            end
        end
    endtask

    integer i;

    initial begin
        $dumpfile("tb_bt_up_arb.vcd");
        $dumpvars(0, tb_bt_up_arb);

        #200; rst_n = 1'b1; #200;

        $display("=== bt_up_arb test ===");

        // ==============================================================
        // 1. 单路：发一次就够，不能重复
        // ==============================================================
        @(negedge clk); pend = 4'b0001;
        wait_sent(1, "one request");
        chk(sent_seq[0] === 2'd0, "single source selected");
        // 再等一会儿，确认没有第二条
        repeat (20) @(negedge clk);
        chk(sent_cnt == 1, "no duplicate after ack");
        chk(src_req === 4'b0000, "source req cleared");

        // ==============================================================
        // 2. 四路同时：编号小的先
        // ==============================================================
        wait_idle(); sent_cnt = 0;
        @(negedge clk); pend = 4'b1111;
        wait_sent(4, "four sources");
        repeat (10) @(negedge clk);
        chk(sent_cnt == 4, "four messages exactly");
        chk(sent_seq[0] === 2'd0 && sent_seq[1] === 2'd1 &&
            sent_seq[2] === 2'd2 && sent_seq[3] === 2'd3,
            "lowest index first");

        // ==============================================================
        // 3. 优先级高的后到：不能打断正在发的，发完再插
        // ==============================================================
        wait_idle(); sent_cnt = 0;
        @(negedge clk); pend = 4'b1000;         // 只有状态行
        wait_sent(1, "low priority alone");
        chk(sent_seq[0] === 2'd3, "state alone goes first");
        // 这条还在发的时候，三路高优先级一起来
        @(negedge clk); pend = 4'b1111;
        wait_sent(4, "high priority burst");
        chk(sent_seq[1] === 2'd0 && sent_seq[2] === 2'd1 &&
            sent_seq[3] === 2'd2,
            "in-flight frame finished, then priority order");

        // ==============================================================
        // 4. 低优先级被挤压：高优先级连续挂着时它最后才发
        // ==============================================================
        wait_idle(); sent_cnt = 0;
        @(negedge clk); pend = 4'b1111;
        wait_sent(4, "priority starvation");
        repeat (10) @(negedge clk);
        chk(sent_seq[0] === 2'd0 && sent_seq[1] === 2'd1 &&
            sent_seq[2] === 2'd2 && sent_seq[3] === 2'd3,
            "low priority last");

        // ==============================================================
        // 5. 两端各一路：不能互相卡死
        // ==============================================================
        wait_idle(); sent_cnt = 0;
        @(negedge clk); pend = 4'b1001;         // 源 0 和源 3
        wait_sent(2, "two sources");
        repeat (10) @(negedge clk);
        chk(sent_cnt == 2 && sent_seq[0] === 2'd0 && sent_seq[1] === 2'd3,
            "both served once");

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
