`timescale 1ns/1ps
// ============================================================================
// tb_bt_song_writer.v -- 歌曲下载事务仿真（写入口真实连到 bt_song_ram）
//
// 直接驱动 bt_cmd_parse 的输出信号，不走串口 —— 串口那部分另有 TB。
// 写入不是接假负载，而是真的接到 bt_song_ram 上，最后再把 RAM 读回来比对，
// 这样事件字打包对不对（字段有没有错位）是一并验证的。
//
// 覆盖：
//   - 完整下载成功，检查头部和三个事件字
//   - 事件数和声明不符 → ERR,4，且整首作废
//   - 没收到 SB 就发 E → ERR,6
//   - SB 参数越界（0 条、300 条、速度 0）→ ERR,5 / ERR,1
//   - E 参数越界（时长 0、音高 200、力度 100、起始 -1）→ ERR,1
//   - E 参数个数不对 → ERR,2
//   - 中途 SA 取消
// ============================================================================
module tb_bt_song_writer;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;          // 50 MHz

    // ---- 模拟 bt_cmd_parse 的输出 ----
    reg        cmd_valid = 1'b0;
    reg [31:0] cmd_code  = 32'd0;
    reg signed [15:0] a0 = 16'sd0, a1 = 16'sd0, a2 = 16'sd0, a3 = 16'sd0;
    reg [2:0]  arg_cnt   = 3'd0;
    reg        ok        = 1'b1;

    // ---- writer 输出 ----
    wire        wr_en;
    wire [7:0]  wr_addr;
    wire [35:0] wr_data;

    wire        dl_valid;
    wire [7:0]  dl_events;
    wire [15:0] dl_fpt;
    wire [15:0] dl_length;

    wire        reply_req;
    wire [3:0]  reply_msg;
    wire [23:0] reply_n0;
    reg         reply_ack = 1'b0;

    bt_song_writer #(.MAX_EVENTS(256)) dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .cmd_valid (cmd_valid),
        .cmd_code  (cmd_code),
        .a0        (a0), .a1(a1), .a2(a2), .a3(a3),
        .arg_cnt   (arg_cnt),
        .ok        (ok),
        .wr_en     (wr_en),
        .wr_addr   (wr_addr),
        .wr_data   (wr_data),
        .dl_valid  (dl_valid),
        .dl_events (dl_events),
        .dl_fpt    (dl_fpt),
        .dl_length (dl_length),
        .reply_req (reply_req),
        .reply_msg (reply_msg),
        .reply_n0  (reply_n0),
        .reply_ack (reply_ack)
    );

    // ---- 写入真的落到 RAM 上 ----
    reg  [3:0]  song_sel = 4'd8;
    reg  [7:0]  rd_addr  = 8'd0;
    wire [35:0] ram_data;

    bt_song_ram #(.MAX_EVENTS(256)) u_ram (
        .clk      (clk),
        .song_sel (song_sel),
        .addr     (rd_addr),
        .data     (ram_data),
        .wr_en    (wr_en),
        .wr_addr  (wr_addr),
        .wr_data  (wr_data)
    );

    localparam [31:0] C_E  = 32'h4500_0000;
    localparam [31:0] C_SB = 32'h5342_0000;
    localparam [31:0] C_SE = 32'h5345_0000;
    localparam [31:0] C_SA = 32'h5341_0000;

    localparam [3:0] M_OK = 4'd0, M_RDY = 4'd2, M_ERR = 4'd3, M_DONE = 4'd4;

    localparam [23:0] ERR_ARGS  = 24'd2;
    localparam [23:0] ERR_RANGE = 24'd1;
    localparam [23:0] ERR_COUNT = 24'd4;
    localparam [23:0] ERR_FULL  = 24'd5;
    localparam [23:0] ERR_NOCTX = 24'd6;

    integer errors = 0;
    integer k;

    // ---- 抓回包 ----
    reg        r_flag = 1'b0;
    reg [3:0]  r_msg  = 4'd0;
    reg [23:0] r_n0   = 24'd0;

    always @(posedge clk) begin
        if (reply_req) begin
            r_flag <= 1'b1;
            r_msg  <= reply_msg;
            r_n0   <= reply_n0;
        end
    end

    // 发一条命令。r_flag 在发之前清，否则上一条的回包会提前置位。
    task send_cmd(
        input [31:0] code, input [2:0] nargs,
        input integer v0, input integer v1, input integer v2, input integer v3,
        input        okv
    );
        begin
            r_flag = 1'b0;
            @(negedge clk);
            cmd_code  = code;
            arg_cnt   = nargs;
            a0 = v0; a1 = v1; a2 = v2; a3 = v3;
            ok        = okv;
            cmd_valid = 1'b1;
            @(negedge clk);
            cmd_valid = 1'b0;
        end
    endtask

    task expect_reply(input [3:0] m, input [23:0] n, input [255:0] tag);
        integer guard;
        begin
            guard = 0;
            while (!r_flag && guard < 20) begin
                @(negedge clk);
                guard = guard + 1;
            end
            if (!r_flag) begin
                $display("  FAIL [%0s] no reply", tag);
                errors = errors + 1;
            end else if (r_msg !== m || r_n0 !== n) begin
                $display("  FAIL [%0s] expect msg=%0d n=%0d, got msg=%0d n=%0d",
                         tag, m, n, r_msg, r_n0);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end

            // 回一个 ack，然后把回包收走：req 必须跟着落下，
            // 否则组包器会把同一条消息重新发一遍
            @(negedge clk);
            reply_ack = 1'b1;
            @(negedge clk);
            reply_ack = 1'b0;
            @(negedge clk);
            if (reply_req !== 1'b0) begin
                $display("  FAIL [%0s] reply_req did not clear after ack", tag);
                errors = errors + 1;
            end
            r_flag = 1'b0;
        end
    endtask

    // 成功的 E 不回包，等几拍确认上行是安静的
    task no_reply(input [255:0] tag);
        integer i;
        begin
            for (i = 0; i < 5; i = i + 1) @(negedge clk);
            if (r_flag) begin
                $display("  FAIL [%0s] unexpected reply msg=%0d n=%0d", tag, r_msg, r_n0);
                errors = errors + 1;
            end
            r_flag = 1'b0;
        end
    endtask

    task rd_ram(input [7:0] a, output [35:0] d);
        begin
            @(negedge clk);
            rd_addr = a;
            @(negedge clk);
            d = ram_data;
        end
    endtask

    reg [35:0] got;

    task check_word(input [7:0] a, input [35:0] exp, input [255:0] tag);
        begin
            rd_ram(a, got);
            if (got !== exp) begin
                $display("  FAIL [%0s] addr %0d: got %09h, want %09h", tag, a, got, exp);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
        end
    endtask

    initial begin
        $dumpfile("tb_bt_song_writer.vcd");
        $dumpvars(0, tb_bt_song_writer);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== bt_song_writer test ===");

        // ==============================================================
        // 1. 完整下载成功
        // ==============================================================
        send_cmd(C_SB, 3'd2, 3, 500, 0, 0, 1'b1);
        expect_reply(M_RDY, 24'd0, "SB,3,500");

        send_cmd(C_E, 3'd4, 48, 48, 60, 20, 1'b1);
        no_reply("E 1st");
        send_cmd(C_E, 3'd4, 96, 24, 64, 18, 1'b1);
        no_reply("E 2nd");
        send_cmd(C_E, 3'd4, 120, 48, 67, 25, 1'b1);
        no_reply("E 3rd");

        send_cmd(C_SE, 3'd0, 0, 0, 0, 0, 1'b1);
        expect_reply(M_DONE, 24'd3, "SE -> DONE,3");

        if (dl_valid !== 1'b1 || dl_events !== 8'd3) begin
            $display("  FAIL header: valid=%0b events=%0d", dl_valid, dl_events);
            errors = errors + 1;
        end else if (dl_fpt !== 16'd500) begin
            $display("  FAIL header: fpt=%0d, want 500", dl_fpt);
            errors = errors + 1;
        end else if (dl_length !== 16'd168) begin
            // 三条事件的结束时刻分别是 96 / 120 / 168，取最大
            $display("  FAIL header: length=%0d, want 168", dl_length);
            errors = errors + 1;
        end else begin
            $display("  ok   header after download");
        end

        check_word(8'd0, {16'd48,  8'd48, 7'd60, 5'd20}, "word 0 packed");
        check_word(8'd1, {16'd96,  8'd24, 7'd64, 5'd18}, "word 1 packed");
        check_word(8'd2, {16'd120, 8'd48, 7'd67, 5'd25}, "word 2 packed");

        // ==============================================================
        // 2. 数量对不上：SB 声明 5 条，只发了 3 条
        // ==============================================================
        send_cmd(C_SB, 3'd2, 5, 500, 0, 0, 1'b1);
        expect_reply(M_RDY, 24'd0, "SB,5,500");
        // SB 到达时应该立刻把上一首作废
        if (dl_valid !== 1'b0) begin
            $display("  FAIL SB should invalidate previous song immediately");
            errors = errors + 1;
        end else begin
            $display("  ok   SB invalidates previous song");
        end

        send_cmd(C_E, 3'd4, 0, 48, 60, 20, 1'b1);
        no_reply("mismatch E 1st");
        send_cmd(C_E, 3'd4, 48, 48, 62, 20, 1'b1);
        no_reply("mismatch E 2nd");
        send_cmd(C_E, 3'd4, 96, 48, 64, 20, 1'b1);
        no_reply("mismatch E 3rd");

        send_cmd(C_SE, 3'd0, 0, 0, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_COUNT, "SE short -> ERR,4");
        if (dl_valid !== 1'b0) begin
            $display("  FAIL download must be invalid after count mismatch");
            errors = errors + 1;
        end else begin
            $display("  ok   failed download stays invalid");
        end

        // ==============================================================
        // 3. 没有 SB 就发 E
        // ==============================================================
        send_cmd(C_E, 3'd4, 0, 48, 60, 20, 1'b1);
        expect_reply(M_ERR, ERR_NOCTX, "E without SB -> ERR,6");

        send_cmd(C_SE, 3'd0, 0, 0, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_NOCTX, "SE without SB -> ERR,6");

        // ==============================================================
        // 4. SB 参数越界
        // ==============================================================
        send_cmd(C_SB, 3'd2, 300, 500, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_FULL, "SB 300 events -> ERR,5");

        send_cmd(C_SB, 3'd2, 0, 500, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_FULL, "SB 0 events -> ERR,5");

        send_cmd(C_SB, 3'd2, 10, 0, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_RANGE, "SB fpt=0 -> ERR,1");

        send_cmd(C_SB, 3'd1, 10, 0, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_ARGS, "SB one arg -> ERR,2");

        // ==============================================================
        // 5. E 参数越界 / 个数不对
        // ==============================================================
        send_cmd(C_SB, 3'd2, 2, 500, 0, 0, 1'b1);
        expect_reply(M_RDY, 24'd0, "SB,2,500 (for bad E)");

        send_cmd(C_E, 3'd4, 48, 0, 60, 20, 1'b1);
        expect_reply(M_ERR, ERR_RANGE, "E dur=0 -> ERR,1");

        send_cmd(C_E, 3'd4, 48, 48, 200, 20, 1'b1);
        expect_reply(M_ERR, ERR_RANGE, "E pitch=200 -> ERR,1");

        send_cmd(C_E, 3'd4, 48, 48, 60, 100, 1'b1);
        expect_reply(M_ERR, ERR_RANGE, "E vel=100 -> ERR,1");

        send_cmd(C_E, 3'd4, -1, 48, 60, 20, 1'b1);
        expect_reply(M_ERR, ERR_RANGE, "E start=-1 -> ERR,1");

        send_cmd(C_E, 3'd3, 48, 48, 60, 0, 1'b1);
        expect_reply(M_ERR, ERR_ARGS, "E three args -> ERR,2");

        // 上面几条都应该被丢掉，一条也没写进 RAM；补一条合法的再收尾
        send_cmd(C_E, 3'd4, 0, 48, 60, 20, 1'b1);
        no_reply("one valid E");
        send_cmd(C_SE, 3'd0, 0, 0, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_COUNT, "only 1 of 2 -> ERR,4");

        // ==============================================================
        // 6. 中途取消
        // ==============================================================
        send_cmd(C_SB, 3'd2, 2, 500, 0, 0, 1'b1);
        expect_reply(M_RDY, 24'd0, "SB before abort");
        send_cmd(C_E, 3'd4, 0, 48, 60, 20, 1'b1);
        no_reply("E before abort");

        send_cmd(C_SA, 3'd0, 0, 0, 0, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "SA -> OK");
        if (dl_valid !== 1'b0) begin
            $display("  FAIL abort must leave download invalid");
            errors = errors + 1;
        end else begin
            $display("  ok   abort leaves download invalid");
        end

        send_cmd(C_E, 3'd4, 0, 48, 60, 20, 1'b1);
        expect_reply(M_ERR, ERR_NOCTX, "E after abort -> ERR,6");

        // ==============================================================
        // 7. 容量边界：255 是能声明的最大值
        //    expected / count / dl_events 都是 8 位，收下 256 会截成 0，
        //    结果就是 SB 回 RDY、第一条 E 反而报"发多了"。
        // ==============================================================
        send_cmd(C_SB, 3'd2, 256, 500, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_FULL, "SB 256 events -> ERR,5");
        send_cmd(C_SB, 3'd2, 257, 500, 0, 0, 1'b1);
        expect_reply(M_ERR, ERR_FULL, "SB 257 events -> ERR,5");

        send_cmd(C_SB, 3'd2, 255, 500, 0, 0, 1'b1);
        expect_reply(M_RDY, 24'd0, "SB 255 events -> RDY");
        for (k = 0; k < 255; k = k + 1) begin
            // 起始 tick 直接用 k，正好铺满 0..254
            send_cmd(C_E, 3'd4, k, 48, 60, 20, 1'b1);
            no_reply("255-event stream");
        end

        // 声明 255 条却发第 256 条，要当场拒绝
        send_cmd(C_E, 3'd4, 255, 48, 60, 20, 1'b1);
        expect_reply(M_ERR, ERR_FULL, "E 256th -> ERR,5");

        send_cmd(C_SE, 3'd0, 0, 0, 0, 0, 1'b1);
        expect_reply(M_DONE, 24'd255, "SE -> DONE,255");

        if (dl_valid !== 1'b1 || dl_events !== 8'd255) begin
            $display("  FAIL header: valid=%0b events=%0d, want 1/255", dl_valid, dl_events);
            errors = errors + 1;
        end else begin
            $display("  ok   header after 255-event download");
        end
        check_word(8'd254, {16'd254, 8'd48, 7'd60, 5'd20}, "last event word");

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
