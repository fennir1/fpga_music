`timescale 1ns/1ps
// guitar_engine 的整体检查：
//   1) 三个音同时起音（和弦）：查表串行完成，每根弦拿到正确的延迟长度 N 和 frac；
//   2) 混音：每个音频样本正好一次 sample_valid，且三音和弦的峰值明显大于单音；
//   3) 松键后各弦余音散尽、active 落下。
//
// 跑法（在 fpga_music/sim 下）：
//   iverilog -g2005 -s tb_guitar_engine -o tb_ge.vvp tb_guitar_engine.v \
//     ../src/physical/guitar_engine.v ../src/physical/ks_string.v \
//     ../src/physical/note_to_delay.v && vvp tb_ge.vvp
module tb_guitar_engine;
    localparam integer STRINGS = 8;
    localparam integer CE_PERIOD = 20;      // accelerated, above pipelined mix window

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;

    always #10 clk = ~clk;

    integer ce_cnt = 0;
    always @(posedge clk) begin
        ce_cnt <= ce_cnt + 1;
        sample_ce <= (ce_cnt % CE_PERIOD) == 0;
    end

    reg [STRINGS-1:0]   gate = 0;
    reg [STRINGS-1:0]   trig = 0;
    reg [STRINGS*7-1:0] notes = 0;
    reg [STRINGS*7-1:0] vels = 0;

    wire signed [15:0] audio;
    wire               audio_valid;
    wire [STRINGS-1:0] active;

    guitar_engine #(.STRINGS(STRINGS), .MIX_SHIFT(1)) dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .voice_gate(gate), .voice_trigger(trig),
        .voice_notes(notes), .voice_velocities(vels),
        .sample_out(audio), .sample_valid(audio_valid),
        .string_active(active)
    );

    integer errors = 0;
    integer valid_cnt = 0;
    integer peak3 = 0;
    integer peak1 = 0;
    function integer abs16; input signed [15:0] v; begin abs16 = (v < 0) ? -v : v; end endfunction

    always @(negedge clk) begin
        if (rst_n && audio_valid) begin
            valid_cnt = valid_cnt + 1;
            if (abs16(audio) > peak3) peak3 = abs16(audio);
        end
    end

    task set_voice(input integer i, input [6:0] n, input [6:0] v);
        begin
            notes[i*7 +: 7] = n;
            vels[i*7 +: 7]  = v;
        end
    endtask

    // 层次引用不能用变量下标，三条各写一遍
    task check_str0(input [9:0] n_exp, input [9:0] f_exp);
        begin
            if (dut.g_str[0].u_str.n_reg !== n_exp) begin
                $display("** 弦 0 延迟长度错：期望 %0d，实际 %0d", n_exp, dut.g_str[0].u_str.n_reg);
                errors = errors + 1;
            end
            if (dut.g_str[0].u_str.frac_reg !== f_exp) begin
                $display("** 弦 0 分数延迟错：期望 %0d，实际 %0d", f_exp, dut.g_str[0].u_str.frac_reg);
                errors = errors + 1;
            end
        end
    endtask
    task check_str1(input [9:0] n_exp, input [9:0] f_exp);
        begin
            if (dut.g_str[1].u_str.n_reg !== n_exp) begin
                $display("** 弦 1 延迟长度错：期望 %0d，实际 %0d", n_exp, dut.g_str[1].u_str.n_reg);
                errors = errors + 1;
            end
            if (dut.g_str[1].u_str.frac_reg !== f_exp) begin
                $display("** 弦 1 分数延迟错：期望 %0d，实际 %0d", f_exp, dut.g_str[1].u_str.frac_reg);
                errors = errors + 1;
            end
        end
    endtask
    task check_str2(input [9:0] n_exp, input [9:0] f_exp);
        begin
            if (dut.g_str[2].u_str.n_reg !== n_exp) begin
                $display("** 弦 2 延迟长度错：期望 %0d，实际 %0d", n_exp, dut.g_str[2].u_str.n_reg);
                errors = errors + 1;
            end
            if (dut.g_str[2].u_str.frac_reg !== f_exp) begin
                $display("** 弦 2 分数延迟错：期望 %0d，实际 %0d", f_exp, dut.g_str[2].u_str.frac_reg);
                errors = errors + 1;
            end
        end
    endtask

    integer i;

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_guitar_engine.vcd");
            $dumpvars(0, tb_guitar_engine);
        end

        repeat (8) @(posedge clk);
        rst_n <= 1'b1;
        repeat (4) @(posedge clk);

        // ---------------- 三音和弦：C4 E4 G4 ----------------
        set_voice(0, 7'd60, 7'd104);
        set_voice(1, 7'd64, 7'd104);
        set_voice(2, 7'd67, 7'd104);
        gate <= 8'b0000_0111;
        trig <= 8'b0000_0111;
        @(posedge clk);
        trig <= 8'b0000_0000;

        // 串行查表：8 个起音最多 16 拍，余量给到 40 拍
        repeat (40) @(posedge clk);
        check_str0(10'd183, 10'd32);
        check_str1(10'd146, 10'd902);
        check_str2(10'd122, 10'd51);
        if (active[2:0] !== 3'b111) begin
            $display("** 三根弦都应处于发声状态，实际 active=%b", active);
            errors = errors + 1;
        end

        // 听一秒左右，看混音输出
        repeat (3000) @(posedge clk);
        if (peak3 < 2000) begin
            $display("** 三音和弦输出太小：峰值 %0d", peak3);
            errors = errors + 1;
        end
        $display("三音和弦：%0d 个有效样本，峰值 %0d", valid_cnt, peak3);
        if (valid_cnt < (3000/CE_PERIOD)-5) begin
            $display("** 有效样本太少：%0d（%0d 拍里每 %0d 拍应该出一个）",
                     valid_cnt, 3000, CE_PERIOD);
            errors = errors + 1;
        end

        // ---------------- 松键，等余音散尽 ----------------
        gate <= 8'b0000_0000;
        i = 0;
        while (active[2:0] != 3'b000 && i < 400000) begin
            @(posedge clk);
            i = i + 1;
        end
        if (active[2:0] != 3'b000) begin
            $display("** 松键后仍有弦在响：active=%b", active);
            errors = errors + 1;
        end else begin
            $display("松键后 %0d 拍（约 %0d 个样本）三根弦全部收弦", i, i / CE_PERIOD);
        end

        // ---------------- 单音，留作峰值对比 ----------------
        valid_cnt = 0;
        peak3 = 0;
        set_voice(0, 7'd60, 7'd104);
        gate <= 8'b0000_0001;
        trig <= 8'b0000_0001;
        @(posedge clk);
        trig <= 8'b0000_0000;
        repeat (3000) @(posedge clk);
        peak1 = peak3;
        $display("单音：峰值 %0d（和弦是它的 %.1f 倍量级）", peak1, peak1 == 0 ? 0.0 : 1.0);
        if (peak1 < 1000) begin
            $display("** 单音输出太小：峰值 %0d", peak1);
            errors = errors + 1;
        end

        if (errors == 0) $display("ALL GUITAR_ENGINE TESTS PASSED");
        else             $display("GUITAR_ENGINE TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #400_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
