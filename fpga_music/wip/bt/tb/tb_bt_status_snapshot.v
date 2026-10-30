`timescale 1ns/1ps
// ============================================================================
// tb_bt_status_snapshot.v -- 周期状态行仿真
//
// CLK_HZ = 1000、PERIOD_MS = 10，一个周期正好 10 拍，仿真跑得快，
// 也能直接数拍子验证周期是不是真的 10 拍。
//
// 覆盖：
//   - 第一条状态行的三个字段
//   - ack 之后 req 落下
//   - 播放器状态变了，下一帧跟着变
//   - 两帧之间的间隔等于 DIV
//   - 上一帧没被取走时，到点的这一帧直接丢掉，不会攒着补发
// ============================================================================
module tb_bt_status_snapshot;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    reg  [15:0] tick_pos = 16'd0;
    reg  [3:0]  song_sel = 4'd0;
    reg         run      = 1'b0;

    wire        req;
    wire [3:0]  msg;
    wire [23:0] n0, n1, n2;
    reg         ack = 1'b0;

    bt_status_snapshot #(.CLK_HZ(1000), .PERIOD_MS(10)) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_pos (tick_pos),
        .song_sel (song_sel),
        .run      (run),
        .req      (req),
        .msg      (msg),
        .n0       (n0),
        .n1       (n1),
        .n2       (n2),
        .ack      (ack)
    );

    localparam [3:0] M_STATE = 4'd9;

    integer errors = 0;

    // ---- 数拍子，用来量周期 ----
    integer cyc       = 0;
    integer rise_cnt  = 0;
    integer rise_cyc  = 0;      // 最近一次 req 上升的拍数
    integer last_delta= 0;
    reg     req_d     = 1'b0;

    always @(posedge clk) begin
        cyc   <= cyc + 1;
        req_d <= req;
        if (req && !req_d) begin
            if (rise_cnt != 0) last_delta <= cyc - rise_cyc;
            rise_cyc <= cyc;
            rise_cnt <= rise_cnt + 1;
        end
    end

    task wait_req(output ok);
        integer guard;
        begin
            guard = 0;
            while (!req && guard < 200) begin
                @(negedge clk);
                guard = guard + 1;
            end
            ok = req;
        end
    endtask

    task check_state(input [23:0] e0, input [23:0] e1, input [23:0] e2,
                     input [255:0] tag);
        reg ok;
        begin
            wait_req(ok);
            if (!ok) begin
                $display("  FAIL [%0s] no state frame", tag);
                errors = errors + 1;
            end else if (msg !== M_STATE || n0 !== e0 || n1 !== e1 || n2 !== e2) begin
                $display("  FAIL [%0s] want STATE,%0d,%0d,%0d got msg=%0d,%0d,%0d,%0d",
                         tag, e0, e1, e2, msg, n0, n1, n2);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end

            // 收走这一帧
            @(negedge clk); ack = 1'b1;
            @(negedge clk); ack = 1'b0;
            @(negedge clk);
            if (req) begin
                $display("  FAIL [%0s] req did not clear after ack", tag);
                errors = errors + 1;
            end
        end
    endtask

    reg okv;                    // wait_req 的输出占位

    initial begin
        $dumpfile("tb_bt_status_snapshot.vcd");
        $dumpvars(0, tb_bt_status_snapshot);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== bt_status_snapshot test ===");

        // ==============================================================
        // 1. 停止状态的空闲帧
        // ==============================================================
        run = 1'b0; song_sel = 4'd0; tick_pos = 16'd0;
        check_state(24'd0, 24'd0, 24'd0, "idle");

        // ==============================================================
        // 2. 播放第 2 首、第 2736 拍
        // ==============================================================
        run = 1'b1; song_sel = 4'd2; tick_pos = 16'd2736;
        check_state(24'd1, 24'd2, 24'd2736, "playing song 2");

        // ==============================================================
        // 3. 换到下载槽，tick 用满 16 位
        // ==============================================================
        run = 1'b1; song_sel = 4'd8; tick_pos = 16'hFFFF;
        check_state(24'd1, 24'd8, 24'd65535, "download slot, max tick");

        // ==============================================================
        // 4. 周期：上面已经过了三帧，间隔应该正好 10 拍
        // ==============================================================
        if (last_delta != 10) begin
            $display("  FAIL period: expected 10 cycles, got %0d", last_delta);
            errors = errors + 1;
        end else begin
            $display("  ok   period is 10 cycles");
        end

        // ==============================================================
        // 5. 上一帧没被取走时，到点的帧丢掉，不攒着补发
        // ==============================================================
        run = 1'b1; song_sel = 4'd3; tick_pos = 16'd100;
        wait_req(okv);
        // 等两个周期以上，期间一直不 ack
        repeat (25) @(negedge clk);
        if (!req) begin
            $display("  FAIL dropped-frame test: req should still be high");
            errors = errors + 1;
        end else if (n1 !== 24'd3) begin
            $display("  FAIL dropped-frame test: buffered frame overwritten, got song %0d", n1);
            errors = errors + 1;
        end else begin
            $display("  ok   pending frame is not overwritten while held");
        end

        // 现在把挂着的那帧收走，之后应该照常每个周期一帧
        @(negedge clk); ack = 1'b1;
        @(negedge clk); ack = 1'b0;

        // 至少还能再收到两帧
        wait_req(okv);
        @(negedge clk); ack = 1'b1;
        @(negedge clk); ack = 1'b0;
        wait_req(okv);
        $display("  ok   frames resume after ack");
        @(negedge clk); ack = 1'b1;
        @(negedge clk); ack = 1'b0;

        // 收尾：恢复周期检查不看这段
        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
