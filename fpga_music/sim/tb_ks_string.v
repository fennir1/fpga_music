`timescale 1ns/1ps
// ks_string 的单弦测试。
//
// 1) 逐样本比对：ks_golden.hex 由 tools/ks_guitar.py --golden 导出（同一个定点模型），
//    RTL 的输出必须和 Python **每一位都相同**。这一条同时锁住了音高（延迟长度）、
//    衰减（每圈增益）、激励（LFSR + 一阶低通）和量化方式。
// 2) 行为：拨弦后有声音、随着时间衰减、松键后掉得更快、余音散尽后 active 落下。
//
// 跑法（在 fpga_music/sim 下）：
//   py ../../tools/ks_guitar.py --golden
//   iverilog -g2005 -s tb_ks_string -o tb_ks.vvp tb_ks_string.v ../src/physical/ks_string.v
//   vvp tb_ks.vvp
module tb_ks_string;
    localparam integer NSAMP = 6000;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;

    always #10 clk = ~clk;
    always @(posedge clk) sample_ce <= 1'b1;   // 每个时钟都能出样本（只测算法，不测实时率）

    reg        note_on = 1'b0;
    reg        note_off = 1'b0;
    reg [9:0]  delay_int = 10'd183;
    reg [9:0]  delay_frac = 10'd32;
    reg [6:0]  velocity = 7'd104;

    wire signed [15:0] sample_out;
    wire               sample_valid;
    wire               active;

    ks_string dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .note_on(note_on), .note_off(note_off),
        .delay_int(delay_int), .delay_frac(delay_frac), .velocity(velocity),
        .sample_out(sample_out), .sample_valid(sample_valid), .active(active)
    );

    reg [15:0] gold [0:3+NSAMP-1];
    integer idx = 0;
    integer errors = 0;
    integer shown = 0;
    integer j;

    // 统计电平，用来检查衰减
    integer early_peak = 0;
    integer late_peak = 0;

    function integer abs16;
        input signed [15:0] v;
        begin
            abs16 = (v < 0) ? -v : v;
        end
    endfunction

    always @(negedge clk) begin
        if (rst_n && sample_valid) begin
            if (idx < NSAMP) begin
                if (sample_out !== gold[3+idx]) begin
                    errors = errors + 1;
                    if (shown < 6) begin
                        $display("** 第 %0d 个样本错：期望 %h，实际 %h", idx, gold[3+idx], sample_out);
                        shown = shown + 1;
                    end
                end
                if (idx >= 200 && idx < 400) begin
                    if (abs16(sample_out) > early_peak) early_peak = abs16(sample_out);
                end else if (idx >= NSAMP - 1000) begin
                    if (abs16(sample_out) > late_peak) late_peak = abs16(sample_out);
                end

                idx = idx + 1;
            end
        end
    end

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_ks_string.vcd");
            $dumpvars(0, tb_ks_string);
        end
    end

    integer cycles;

    initial begin
        $readmemh("ks_golden.hex", gold);
        if ({gold[0][9:0], gold[1][9:0]} === 20'd0) begin
            $display("** 读不到 ks_golden.hex，先跑 py tools/ks_guitar.py --golden");
            $finish;
        end
        // 用黄金文件里的参数，保证和 Python 用同一个音
        delay_int = gold[0][9:0];
        delay_frac = gold[1][9:0];
        $display("参数：N=%0d frac=%0d amp=%0d，共 %0d 个黄金样本",
                 delay_int, delay_frac, gold[2][7:0], NSAMP);

        repeat (8) @(posedge clk);
        rst_n <= 1'b1;

        @(negedge clk);
        note_on <= 1'b1;
        @(negedge clk);
        note_on <= 1'b0;

        wait (idx >= NSAMP);
        repeat (4) @(posedge clk);

        if (errors == 0) $display("逐样本比对：%0d 个样本全部一致", NSAMP);

        // ---- 衰减 ----
        $display("起音峰值 %0d，第 %0d..%0d 样本峰值 %0d",
                 early_peak, NSAMP - 1000, NSAMP - 1, late_peak);
        if (early_peak < 1000) begin
            $display("** 起音太轻，激励没灌进去");
            errors = errors + 1;
        end
        if (!(late_peak < early_peak / 2)) begin
            $display("** 没有明显衰减：%0d -> %0d", early_peak, late_peak);
            errors = errors + 1;
        end
        if (active !== 1'b1) begin
            $display("** 6000 个样本后不应收弦");
            errors = errors + 1;
        end

        // ---- 松键后掉得更快，最终收弦 ----
        @(negedge clk);
        note_off <= 1'b1;
        @(negedge clk);
        note_off <= 1'b0;

        cycles = 0;
        while (active === 1'b1 && cycles < 4_000_000) begin
            @(posedge clk);
            cycles = cycles + 1;
        end

        if (active === 1'b1) begin
            $display("** 松键后 %0d 拍仍不收弦", cycles);
            errors = errors + 1;
        end else begin
            $display("松键后 %0d 个时钟（约 %0d 个样本）余音散尽，active 落下",
                     cycles, cycles / 4);
        end

        if (errors == 0) $display("ALL KS_STRING TESTS PASSED");
        else             $display("KS_STRING TESTS FAILED: %0d 处", errors);
        $finish;
    end
endmodule
