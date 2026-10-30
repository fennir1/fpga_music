`timescale 1ns/1ps
// ============================================================================
// tb_bt_song_ram.v -- song_rom 替身仿真
//
// 检查三件事：
//   1. 还没下载过的时候，下载槽读到的是填充字（0xFFFFFFFFF），不是 X
//   2. 写进去的字能原样读出来，而且读延迟和 ROM 一致（都是一拍）
//   3. 内置的 4 首曲子完全没被影响 —— 和直接例化的 song_rom 逐字比较
//
// 第 3 点最重要：这个模块要能直接换掉 song_rom，内置曲必须一字不差。
// ============================================================================
module tb_bt_song_ram;

    reg clk = 1'b0;
    always #10 clk = ~clk;          // 50 MHz

    reg  [3:0]  song_sel = 4'd0;
    reg  [7:0]  addr     = 8'd0;
    wire [35:0] data;

    reg         wr_en    = 1'b0;
    reg  [7:0]  wr_addr  = 8'd0;
    reg  [35:0] wr_data  = 36'd0;

    // 参考模型：直接例化原始 song_rom，用来逐字比内置曲
    wire [35:0] ref_data;

    bt_song_ram #(.MAX_EVENTS(256)) dut (
        .clk      (clk),
        .song_sel (song_sel),
        .addr     (addr),
        .data     (data),
        .wr_en    (wr_en),
        .wr_addr  (wr_addr),
        .wr_data  (wr_data)
    );

    song_rom ref_rom (
        .clk      (clk),
        .song_sel (song_sel),
        .addr     (addr),
        .data     (ref_data)
    );

    integer errors = 0;

    task rd(input [3:0] sel, input [7:0] a, output [35:0] d);
        begin
            @(negedge clk);
            song_sel = sel;
            addr     = a;
            @(negedge clk);
            d = data;
        end
    endtask

    task wr(input [7:0] a, input [35:0] d);
        begin
            @(negedge clk);
            wr_en   = 1'b1;
            wr_addr = a;
            wr_data = d;
            @(negedge clk);
            wr_en   = 1'b0;
        end
    endtask

    reg [35:0] got, ref;
    integer i, j;

    initial begin
        $dumpfile("tb_bt_song_ram.vcd");
        $dumpvars(0, tb_bt_song_ram);

        #200;
        $display("=== bt_song_ram test ===");

        // ---- 1. 未下载时读到填充字 ----
        rd(4'd8, 8'd0, got);
        if (got !== 36'hFFFFFFFFF) begin
            $display("  FAIL empty download slot: expect FFFFFFFFF, got %09h", got);
            errors = errors + 1;
        end else begin
            $display("  ok   empty download slot reads pad word");
        end

        // ---- 2. 写入后读回 ----
        // 注意力度只有 5 位（0..31），这里用 20/18/25 都在范围内
        wr(8'd0, {16'd48,  8'd48, 7'd60, 5'd20});
        wr(8'd1, {16'd96,  8'd24, 7'd64, 5'd18});
        wr(8'd2, {16'd120, 8'd48, 7'd67, 5'd25});

        rd(4'd8, 8'd0, got);
        if (got !== {16'd48, 8'd48, 7'd60, 5'd20}) begin
            $display("  FAIL word 0: got %09h", got);
            errors = errors + 1;
        end else begin
            $display("  ok   write/read back word 0");
        end

        rd(4'd8, 8'd1, got);
        if (got !== {16'd96, 8'd24, 7'd64, 5'd18}) begin
            $display("  FAIL word 1: got %09h", got);
            errors = errors + 1;
        end else begin
            $display("  ok   write/read back word 1");
        end

        rd(4'd8, 8'd2, got);
        if (got !== {16'd120, 8'd48, 7'd67, 5'd25}) begin
            $display("  FAIL word 2: got %09h", got);
            errors = errors + 1;
        end else begin
            $display("  ok   write/read back word 2");
        end

        // 没写过的地址仍是填充字
        rd(4'd8, 8'd200, got);
        if (got !== 36'hFFFFFFFFF) begin
            $display("  FAIL untouched addr 200: got %09h", got);
            errors = errors + 1;
        end else begin
            $display("  ok   untouched address still pad word");
        end

        // ---- 3. 内置曲不受影响 ----
        // 4 首曲子各比前 16 个字，和第 100 个字（跨过第一首的尾部）
        begin : check_rom
            reg bad;
            bad = 1'b0;
            for (i = 0; i < 4; i = i + 1) begin
                for (j = 0; j < 16; j = j + 1) begin
                    rd(i[3:0], j[7:0], got);
                    @(negedge clk);
                    ref = ref_data;
                    if (got !== ref) begin
                        $display("  FAIL builtin sel=%0d addr=%0d: got %09h, want %09h",
                                 i, j, got, ref);
                        bad = 1'b1;
                    end
                end
                rd(i[3:0], 8'd100, got);
                @(negedge clk);
                ref = ref_data;
                if (got !== ref) begin
                    $display("  FAIL builtin sel=%0d addr=100: got %09h, want %09h",
                             i, got, ref);
                    bad = 1'b1;
                end
            end
            if (bad) errors = errors + 1;
            else     $display("  ok   builtin songs unaffected");
        end

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
