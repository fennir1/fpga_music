`timescale 1ns/1ps
// ============================================================================
// tb_bt_key_table.v -- 键位表仿真
//
// 检查三件事：
//   1. 复位后就是 60..71，和 touch_note_mapper 的硬编码完全一致
//   2. 写入某个键后，只有那个槽变，modified 置 1
//   3. 越界写（idx >= 12）被忽略，不破坏其它槽
// ============================================================================
module tb_bt_key_table;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    reg        wr_en    = 1'b0;
    reg [3:0]  wr_idx   = 4'd0;
    reg [6:0]  wr_pitch = 7'd0;

    wire [83:0] notes;
    wire        modified;

    always #10 clk = ~clk;

    bt_key_table dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .wr_en    (wr_en),
        .wr_idx   (wr_idx),
        .wr_pitch (wr_pitch),
        .notes    (notes),
        .modified (modified)
    );

    integer errors = 0;
    integer i;
    reg [6:0] got;

    task write_key(input [3:0] idx, input [6:0] pitch);
        begin
            @(negedge clk);
            wr_en    = 1'b1;
            wr_idx   = idx;
            wr_pitch = pitch;
            @(negedge clk);
            wr_en    = 1'b0;
        end
    endtask

    initial begin
        $dumpfile("tb_bt_key_table.vcd");
        $dumpvars(0, tb_bt_key_table);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== bt_key_table test ===");

        // ---- 1. 复位值 ----
        for (i = 0; i < 12; i = i + 1) begin
            got = notes[i*7 +: 7];
            if (got !== (60 + i[6:0])) begin
                $display("  FAIL slot %0d after reset: expect %0d, got %0d", i, 60+i, got);
                errors = errors + 1;
            end
        end
        if (modified !== 1'b0) begin
            $display("  FAIL modified should be 0 after reset");
            errors = errors + 1;
        end
        $display("  ok   reset = 60..71, modified = 0");

        // ---- 2. 写单个键 ----
        write_key(4'd3, 7'd72);
        got = notes[3*7 +: 7];
        if (got !== 7'd72) begin
            $display("  FAIL KEY,3,72: expect 72, got %0d", got);
            errors = errors + 1;
        end else if (modified !== 1'b1) begin
            $display("  FAIL modified should be 1 after write");
            errors = errors + 1;
        end else begin
            $display("  ok   KEY,3,72 applied, modified = 1");
        end

        // 其它槽不受影响
        for (i = 0; i < 12; i = i + 1) begin
            if (i != 3) begin
                got = notes[i*7 +: 7];
                if (got !== (60 + i[6:0])) begin
                    $display("  FAIL slot %0d disturbed: got %0d", i, got);
                    errors = errors + 1;
                end
            end
        end

        // ---- 3. 写全部 12 个键（模拟音阶库整体换） ----
        for (i = 0; i < 12; i = i + 1) begin
            write_key(i[3:0], 7'd48 + i[6:0]);
        end
        begin : check_all
            reg bad;
            bad = 1'b0;
            for (i = 0; i < 12; i = i + 1) begin
                if (notes[i*7 +: 7] !== (48 + i[6:0])) bad = 1'b1;
            end
            if (bad) begin
                $display("  FAIL full rewrite 48..59");
                errors = errors + 1;
            end else begin
                $display("  ok   full rewrite 48..59");
            end
        end

        // ---- 4. 越界写被忽略 ----
        write_key(4'd12, 7'd99);
        write_key(4'd15, 7'd99);
        begin : check_oob
            reg bad;
            bad = 1'b0;
            for (i = 0; i < 12; i = i + 1) begin
                if (notes[i*7 +: 7] !== (48 + i[6:0])) bad = 1'b1;
            end
            if (bad) begin
                $display("  FAIL out-of-range write modified the table");
                errors = errors + 1;
            end else begin
                $display("  ok   idx >= 12 ignored");
            end
        end

        // ---- 5. 复位清回默认 ----
        @(negedge clk);
        rst_n = 1'b0;
        @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        if (notes[0*7 +: 7] !== 7'd60 || modified !== 1'b0) begin
            $display("  FAIL reset did not restore defaults");
            errors = errors + 1;
        end else begin
            $display("  ok   reset restores defaults");
        end

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
