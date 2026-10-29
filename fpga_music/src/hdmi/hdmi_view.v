`timescale 1ns/1ps
// ============================================================================
// hdmi_view.v -- 仪器侧的 HDMI 显示封装。
//
// 内容是队友 HDM03（v03_spectrum_xy）显示链路里"能共用的那一半"：
//
//   hdmi_pll -> video_timing -> audio_visualizer -> dvi_tx_top
//
// 去掉的部分，以及为什么：
//   scope_demo_source  演示音源，我们用真实 PCM
//   pt8211_scope_tx    自检 DAC，我们的 top 已经有正式 DAC（同一组引脚）
//   pcm_delay32        演示用的延迟 XY，我们有真实左右声道
//   hdmi_report/uart   诊断 UART，我们的 top 已经占用 U46 那根线
//   status_rgb         状态灯，我们的 top 已经占用 J16
//
// 观察口位置按 INTEGRATION.md：效果器 + 音量之后、DAC 实际装载的那个字。
// 单声道频谱取 (L+R)>>1；先求 17 位和再右移，两个满量程同时到也不会溢出。
// XY 用真实左右声道，所以 delay_xy = 0，标签就是 STEREO XY。
//
// 复位遵循 INTEGRATION.md 的跨域要求：观察器的 audio 端和 pixel 端由同一个
// POR + PLL 锁定条件复位、各自同步释放。单独复位其中一端会破坏 toggle 握手。
// 显示侧复位由仪器自己的 POR 驱动，和音频链路的 audio_rst_n 无关——
// 触摸传感器出错时屏幕显示"无数据"，但不会反过来影响已经停掉的音频。
// ============================================================================
module hdmi_view #(
    parameter integer SAMPLE_RATE_HZ = 48000,
    parameter integer PIXEL_HZ       = 51250000
)(
    input  wire               sys_clk,
    input  wire               sys_rst_n,

    // 音频观察口，全部在 sys_clk 域，二补码 signed16，零点 0。
    input  wire               sample_valid,
    input  wire signed [15:0] sample_l,
    input  wire signed [15:0] sample_r,

    output wire               tmds_clk_p,
    output wire               tmds_clk_n,
    output wire [2:0]         tmds_d_p,
    output wire [2:0]         tmds_d_n
);

    // ------------------------------------------------------------------
    // 视频时钟：50/2*41 = 1025 MHz VCO，/20 = 51.25 MHz 像素，
    // /4 = 256.25 MHz 串行。和 HDM03 完全一致。
    // ------------------------------------------------------------------
    wire pix_clk, serial_clk, pll_lock;
    hdmi_pll u_video_pll (
        .clkin(sys_clk), .lock(pll_lock),
        .clkout0(pix_clk), .clkout1(serial_clk)
    );

    // PLL 锁定前一直复位；锁定后像素域四级同步释放。
    wire pix_async_n = sys_rst_n && pll_lock;

    reg [3:0] pix_release = 4'd0;
    always @(posedge pix_clk or negedge pix_async_n)
        if (!pix_async_n) pix_release <= 4'd0;
        else              pix_release <= {pix_release[2:0], 1'b1};
    wire pix_rst_n = &pix_release;

    // 观察器的音频端吃同一个 pix_async_n，但在 sys_clk 域同步释放。
    // 两端同源复位、各自释放，是 INTEGRATION.md 明确要求的。
    reg [3:0] observer_release = 4'd0;
    always @(posedge sys_clk or negedge pix_async_n)
        if (!pix_async_n) observer_release <= 4'd0;
        else              observer_release <= {observer_release[2:0], 1'b1};
    wire observer_rst_n = &observer_release;

    // ------------------------------------------------------------------
    // 视频时序：1024x600，H=1344 V=635，正极性 HS/VS，约 60.05 Hz。
    // ------------------------------------------------------------------
    wire [11:0] x, y;
    wire        de, hs, vs, frame_end;
    video_timing u_timing (
        .clk(pix_clk), .rst_n(pix_rst_n),
        .x(x), .y(y), .de(de), .hs(hs), .vs(vs), .frame_end(frame_end)
    );

    // ------------------------------------------------------------------
    // 音频观测口
    // ------------------------------------------------------------------
    wire signed [16:0] mono_sum    = sample_l + sample_r;  // 17 位，不溢出
    wire signed [15:0] sample_mono = mono_sum[16:1];

    // ------------------------------------------------------------------
    // 可视化：波形 / 频谱 / XY，输出 RGB 和 DE/HS/VS 统一延迟两个像素时钟
    // ------------------------------------------------------------------
    wire [23:0] rgb;
    wire        out_de, out_hs, out_vs;
    audio_visualizer #(
        .SAMPLE_RATE_HZ(SAMPLE_RATE_HZ),
        .PIXEL_HZ(PIXEL_HZ)
    ) u_display (
        .audio_clk(sys_clk), .audio_rst_n(observer_rst_n),
        .sample_valid(sample_valid), .sample(sample_mono), .clip_in(1'b0),
        .xy_valid(sample_valid), .x_sample(sample_l), .y_sample(sample_r),
        .pixel_clk(pix_clk), .pixel_rst_n(pix_rst_n),
        .x(x), .y(y), .de(de), .hs(hs), .vs(vs), .frame_end(frame_end),
        .test_source(1'b0), .delay_xy(1'b0),
        .rgb(rgb), .out_de(out_de), .out_hs(out_hs), .out_vs(out_vs)
    );

    // ------------------------------------------------------------------
    // TMDS 发送。注意必须用可视化返回的 out_de/out_hs/out_vs，
    // 不能用原始 de/hs/vs——那两个没有跟着 RGB 一起延迟。
    // ------------------------------------------------------------------
    dvi_tx_top u_tx (
        .pixel_clock(pix_clk), .ddr_bit_clock(serial_clk), .reset(!pix_rst_n),
        .den(out_de), .hsync(out_hs), .vsync(out_vs), .pixel_data(rgb),
        .tmds_clk({tmds_clk_p, tmds_clk_n}),
        .tmds_d0({tmds_d_p[0], tmds_d_n[0]}),
        .tmds_d1({tmds_d_p[1], tmds_d_n[1]}),
        .tmds_d2({tmds_d_p[2], tmds_d_n[2]})
    );

endmodule

