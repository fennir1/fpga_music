`timescale 1ns/1ps
// ambient_voice 自检测试 + 试听素材导出。
// 每个“采样”用 13 个时钟模拟一次 48 kHz 使能，时钟间隔本身不参与算法，
// 包络按采样数衰减，所以导出的 raw 按 48 kHz 播放就是设计时的音高和时长。
//
// 导出文件 ambient_bell.raw：16-bit 有符号、小端、单声道、48000 Hz。
// 用 sim/raw_to_wav.ps1 转成 wav 即可试听。
module tb_ambient_voice;
    reg clk = 0;
    reg rst_n = 0;
    reg sample_ce = 0;
    reg trigger = 0;
    wire signed [15:0] sample;
    wire active;
    integer errors = 0;
    integer fd;
    integer i;
    integer peak_first;
    integer peak_second;
    integer peak_neg;
    integer decayed_at_6s;
    integer first_trigger_sample;
    integer second_trigger_sample;

    localparam integer SAMPLES_BEFORE = 24000;   // 0.5 s 静音
    localparam integer SAMPLES_TOTAL  = 360000;  // 7.5 s
    localparam integer SECOND_AT      = 288000;  // 6.0 s 再敲一次

    ambient_voice dut (
        .clk(clk),
        .rst_n(rst_n),
        .sample_ce(sample_ce),
        .trigger(trigger),
        .sample(sample),
        .active(active)
    );

    always #10 clk = ~clk;   // 50 MHz

    // 一次 sample_ce + 等序列算完（9 拍）+ 留余量。
    task one_sample;
        begin
            @(negedge clk);
            sample_ce = 1'b1;
            @(negedge clk);
            sample_ce = 1'b0;
            repeat (11) @(negedge clk);
        end
    endtask

    task do_trigger;
        begin
            @(negedge clk);
            trigger = 1'b1;
            @(negedge clk);
            trigger = 1'b0;
        end
    endtask

    initial begin
        peak_first = 0;
        peak_second = 0;
        peak_neg = 0;
        decayed_at_6s = 0;
        first_trigger_sample = SAMPLES_BEFORE;
        second_trigger_sample = SECOND_AT;
        fd = $fopen("ambient_bell.raw", "wb");
        if (fd == 0) begin
            $display("FAIL: cannot open ambient_bell.raw");
            $finish;
        end

        repeat (5) @(negedge clk);
        rst_n = 1;
        repeat (3) @(negedge clk);

        for (i = 0; i < SAMPLES_TOTAL; i = i + 1) begin
            if (i == SAMPLES_BEFORE) do_trigger();
            if (i == SECOND_AT) do_trigger();

            one_sample();

            // 触发前的采样必须完全是 0
            if (i < SAMPLES_BEFORE) begin
                if (sample !== 16'sd0) begin
                    $display("FAIL: sample %0d before trigger = %0d", i, sample);
                    errors = errors + 1;
                end
            end

            if ((i >= SAMPLES_BEFORE) && (i < SAMPLES_BEFORE + 48000)) begin
                if (sample > peak_first) peak_first = sample;
            end
            if ((i >= SECOND_AT) && (i < SECOND_AT + 24000)) begin
                if (sample > peak_second) peak_second = sample;
            end
            if (sample < peak_neg) peak_neg = sample;
            if (i == SECOND_AT - 1) decayed_at_6s = sample;

            if (^sample === 1'bx) begin
                $display("FAIL: X on sample at %0d", i);
                errors = errors + 1;
            end

            $fwrite(fd, "%c%c", sample[7:0], sample[15:8]);
        end

        $fclose(fd);

        $display("peak_first=%0d peak_second=%0d peak_neg=%0d decayed_at_6s=%0d final=%0d",
                 peak_first, peak_second, peak_neg, decayed_at_6s, sample);

        if (peak_first < 3000) begin
            $display("FAIL: first strike too quiet");
            errors = errors + 1;
        end
        if (peak_first > 32000) begin
            $display("FAIL: first strike clipped");
            errors = errors + 1;
        end
        if (peak_second < 3000) begin
            $display("FAIL: retrigger did not sound");
            errors = errors + 1;
        end

        // 6 秒时第一个钟声已经衰减到很小（第二次触发前）
        if ((decayed_at_6s > 2000) || (decayed_at_6s < -2000)) begin
            $display("FAIL: first bell not decayed after 6 s");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("PASS: ambient_voice (raw written: ambient_bell.raw)");
        else
            $display("FAIL: ambient_voice (%0d errors)", errors);
        $finish;
    end
endmodule
