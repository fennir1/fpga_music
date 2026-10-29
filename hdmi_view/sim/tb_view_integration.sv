`timescale 1ns/1ps
// ============================================================================
// tb_view_integration.sv -- 集成点测试：声音进来，频谱出去，时序是 1024x600。
//
// 不解 TMDS。串行那一半（OSER10 / ELVDS）队友的 tb_phy 和 12 组验证已经覆盖，
// 而且 1024x600 的比特周期只有 0.39 ns，在这里逐位解码既慢又不增加信息。
// 这里查的是我们真正新接的那一段：
//
//   1. 光栅结构：每行正好 1024 个有效像素，HS 每行正好 20 拍，VS 正好 3 行；
//   2. 音频通路：静音时频谱贴底，喂 1 kHz 正弦后对应分组抬起来；
//   3. 再静音能回落，说明不是一次性的假象。
//
// 第 2 条是关键——它证明 sample_valid / sample_l / sample_r 真的接上了，
// 而不是接了个常量。
//
// 分组怎么算：fft_spectrum 是 1024 点，bin 宽 48000/1024 = 46.875 Hz。
//   1 kHz -> 1000/46.875 = 21.3，即第 21 个 bin。
//   upper_bin() 里 band13 = [19,23)、band14 = [23,27)，
//   所以 21.3 属于 band 13，不是 14。DS 主机前这里写错过一次。
//   频谱泄漏会溢到相邻 bin，band 14 也会有一点，但主力在 13。
// ============================================================================
module tb_view_integration;

    localparam integer H_ACTIVE   = 1024;
    localparam integer V_ACTIVE   = 600;
    localparam integer H_SYNC     = 20;
    localparam integer HTOTAL     = 1344;
    localparam integer V_SYNC     = 3;
    localparam integer TONE_GROUP = 13;

    localparam real    FS         = 48000.0;
    localparam real    TONE_HZ    = 1000.0;
    localparam integer PHASE_NS   = 50_000_000;      // 每段 50 ms ≈ 2.3 个 FFT 窗

    reg clk_in = 1'b0;
    always #10 clk_in = ~clk_in;                     // 50 MHz

    reg rst_n = 1'b0;

    wire d0p, d0n, d1p, d1n, d2p, d2n, ckp, ckn;

    // ---- 音频源：静音 <-> 1 kHz 正弦 ------------------------------------
    reg        sample_valid = 0;
    reg signed [15:0] sample_l = 0;
    reg signed [15:0] sample_r = 0;
    integer    snd_n = 0;
    real       phase = 0.0;
    reg        tone_on = 1'b0;

    always @(posedge clk_in) begin
        snd_n = snd_n + 1;
        if (snd_n >= 1042) begin                       // 50 MHz / 1042 ≈ 48 kHz
            snd_n  = 0;
            phase  = phase + 2.0 * 3.14159265 * TONE_HZ / FS;
            if (phase > 2.0 * 3.14159265) phase = phase - 2.0 * 3.14159265;
            // 左右幅度不同，XY 就不是一条 45 度直线
            sample_l     = tone_on ? $rtoi(12000.0 * $sin(phase)) : 16'sd0;
            sample_r     = tone_on ? $rtoi( 6000.0 * $sin(phase)) : 16'sd0;
            sample_valid = 1'b1;
        end else begin
            sample_valid = 1'b0;
        end
    end

    hdmi_view #(.SAMPLE_RATE_HZ(48000)) u_view (
        .sys_clk(clk_in), .sys_rst_n(rst_n),
        .sample_valid(sample_valid),
        .sample_l(sample_l), .sample_r(sample_r),
        .tmds_clk_p(ckp), .tmds_clk_n(ckn),
        .tmds_d_p({d2p, d1p, d0p}), .tmds_d_n({d2n, d1n, d0n})
    );

    // ---- 光栅统计 --------------------------------------------------------
    wire out_de = u_view.out_de;
    wire out_hs = u_view.out_hs;
    wire out_vs = u_view.out_vs;

    // 心跳：每帧打一行，方便看出仿真速度和进度
    integer frame_cnt = 0;
    always @(posedge u_view.pix_clk) if (u_view.frame_end) begin
        frame_cnt = frame_cnt + 1;
        $display("HEARTBEAT 帧 %0d  t=%0t ns  已仿真 %0.1f ms", frame_cnt, $time, $time / 1000000.0);
        $fflush;
    end

    integer de_pix = 0, de_lines = 0;
    integer run = 0, max_run = 0;
    reg     de_d = 0;

    // HS / VS 的脉冲宽度用游程统计，比数总拍数有意义得多：
    //   HS 每行高 20 拍，VS 每帧高 3 行 = 3*1344 拍。
    integer hs_run = 0, hs_lines = 0, hs_bad = 0;
    integer vs_run = 0, vs_frames = 0, vs_bad = 0;
    reg     hs_d = 0, vs_d = 0;

    always @(posedge u_view.pix_clk) begin
        if (out_de) begin
            de_pix = de_pix + 1;
            run    = run + 1;
            if (run > max_run) max_run = run;
            if (!de_d) de_lines = de_lines + 1;
        end else begin
            run = 0;
        end
        de_d = out_de;

        // 下降沿结算上一次高电平的长度
        if (out_hs) hs_run = hs_run + 1;
        else if (hs_d) begin
            if (hs_run != H_SYNC) hs_bad = hs_bad + 1;
            hs_run = 0;
        end
        if (out_hs && !hs_d) hs_lines = hs_lines + 1;
        hs_d = out_hs;

        if (out_vs) vs_run = vs_run + 1;
        else if (vs_d) begin
            if (vs_run != V_SYNC * HTOTAL) vs_bad = vs_bad + 1;
            vs_run = 0;
        end
        if (out_vs && !vs_d) vs_frames = vs_frames + 1;
        vs_d = out_vs;
    end

    // ---- 频谱高度 --------------------------------------------------------
    function integer group_height;
        input integer g;
        reg [255:0] h;
        begin
            h = u_view.u_display.fft_heights;
            group_height = h[g*8 +: 8];
        end
    endfunction

    function integer max_group;
        input dummy;
        integer gg, m;
        begin
            m = 0;
            for (gg = 0; gg < 32; gg = gg + 1)
                if (group_height(gg) > m) m = group_height(gg);
            max_group = m;
        end
    endfunction

    function integer argmax_group;
        input dummy;
        integer gg, m, a;
        begin
            m = 0; a = 0;
            for (gg = 0; gg < 32; gg = gg + 1)
                if (group_height(gg) > m) begin m = group_height(gg); a = gg; end
            argmax_group = a;
        end
    endfunction

    integer h_sil_max, h_sil_grp, h_sil_arg;
    integer h_tone_max, h_tone_grp, h_tone_arg;
    integer h_back_max, h_back_grp, h_back_arg;
    integer i;

    initial begin
        repeat (100) @(posedge clk_in);
        rst_n = 1'b1;
        #60_000;                                   // PLL 模型锁定约 50 us

        // ---- 第 1 段：静音 ------------------------------------------------
        for (i = 0; i < 5; i = i + 1) begin
            #(PHASE_NS/5);
            $display("TRACE 静音   t=%0.1f ms  第13组=%0d 第14组=%0d 最大=%0d@%0d",
                     $time/1000000.0, group_height(13), group_height(14),
                     max_group(0), argmax_group(0));
            $fflush;
        end
        h_sil_grp = group_height(TONE_GROUP);
        h_sil_max = max_group(0);
        h_sil_arg = argmax_group(0);

        // ---- 第 2 段：1 kHz 正弦 ------------------------------------------
        tone_on = 1'b1;
        for (i = 0; i < 5; i = i + 1) begin
            #(PHASE_NS/5);
            $display("TRACE 正弦   t=%0.1f ms  第13组=%0d 第14组=%0d 最大=%0d@%0d",
                     $time/1000000.0, group_height(13), group_height(14),
                     max_group(0), argmax_group(0));
            $fflush;
        end
        h_tone_grp = group_height(TONE_GROUP);
        h_tone_max = max_group(0);
        h_tone_arg = argmax_group(0);

        // ---- 第 3 段：再静音 ----------------------------------------------
        tone_on = 1'b0;
        for (i = 0; i < 5; i = i + 1) begin
            #(PHASE_NS/5);
            $display("TRACE 再静音 t=%0.1f ms  第13组=%0d 第14组=%0d 最大=%0d@%0d",
                     $time/1000000.0, group_height(13), group_height(14),
                     max_group(0), argmax_group(0));
            $fflush;
        end
        h_back_grp = group_height(TONE_GROUP);
        h_back_max = max_group(0);
        h_back_arg = argmax_group(0);

        $display("INFO 静音 ：第 %0d 组 %0d，最大 %0d@%0d", TONE_GROUP, h_sil_grp,  h_sil_max,  h_sil_arg);
        $display("INFO 正弦 ：第 %0d 组 %0d，最大 %0d@%0d", TONE_GROUP, h_tone_grp, h_tone_max, h_tone_arg);
        $display("INFO 再静音：第 %0d 组 %0d，最大 %0d@%0d", TONE_GROUP, h_back_grp, h_back_max, h_back_arg);

        // ---- 光栅 ----------------------------------------------------------
        $display("INFO 光栅：DE %0d 行 / %0d 像素，最长连续 DE = %0d，HS %0d 行 坏 %0d，VS %0d 帧 坏 %0d",
                 de_lines, de_pix, max_run, hs_lines, hs_bad, vs_frames, vs_bad);

        if (max_run != H_ACTIVE)
            $fatal(1, "每行有效像素 %0d，期望 %0d", max_run, H_ACTIVE);
        // 仿真在帧中间停，最后一帧是残的，所以只要求"完整帧数 × 600 不出错"。
        if (de_lines < (vs_frames - 1) * V_ACTIVE)
            $fatal(1, "有效行数 %0d 少于 %0d 帧应有的 %0d",
                   de_lines, vs_frames - 1, (vs_frames - 1) * V_ACTIVE);
        if (hs_bad != 0)
            $fatal(1, "有 %0d 行的 HS 宽度不是 %0d 拍", hs_bad, H_SYNC);
        if (vs_bad != 0)
            $fatal(1, "有 %0d 次的 VS 宽度不是 %0d 拍", vs_bad, V_SYNC * HTOTAL);
        if (vs_frames == 0)
            $fatal(1, "VS 从来没有拉高，帧结构不对");

        if (h_tone_grp <= h_sil_grp + 8)
            $fatal(1, "正弦没有把第 %0d 组抬起来：静音 %0d -> 正弦 %0d",
                   TONE_GROUP, h_sil_grp, h_tone_grp);
        if (h_back_grp >= h_tone_grp)
            $fatal(1, "重新静音后频谱没有回落：%0d -> %0d", h_tone_grp, h_back_grp);

        $display("PASS 光栅 1024x600，音频进得去、频谱出得来、静音能回落");
        $finish;
    end

endmodule
