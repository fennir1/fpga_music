`timescale 1ns/1ps
// ============================================================================
// performance_controls.v -- 三根滑杆 -> 三个演奏表情量。
//
// 输入是已经采样并消抖好的 0..127 位置（ADC 前端不在本模块里）：
//   timbre_pos : 灵活音色亮度，直接映射 0..127 到 custom_brightness
//   bend_pos   : 弯音，中心 64 不弯，两端约 ±2 半音
//   wet_pos    : 效果器湿度，直接映射 0..127 到 fx_wet_position
//
// 输出：
//   brightness       -> poly_instrument_engine.custom_brightness（只影响音色 5）
//   bend_q15         -> bend_freq_word.bend_q15（Q15 小数，+32768 = +100%）
//   fx_wet_position/valid/strobe -> audio_effects_v2（fx_wet_control 内部再平滑）
//
// 处理细节：
//   - 弯音和亮度都有斜率限制，避免滑杆跳变产生 zipper noise；
//   - 弯音中心有死区，轻碰中点不会跑音；
//   - 读数 invalid 时保持上一次的值，不会把声音拉回 0；
//   - freeze=1（测试模式）时弯音归零、湿度归零，亮度保持不动。
//
// 采样率假设：滑杆前端约 200 Hz 更新一次；本模块内部在 50 MHz 时钟下做
// 斜率平滑，因此对前端更新间隔不敏感。
// ============================================================================
module slider_controls #(
    parameter integer CLK_HZ            = 50_000_000,
    parameter integer BEND_CENTER       = 64,
    parameter integer BEND_DEADZONE     = 2,
    // 61 个有效档位 -> 4212*61>>6 = 4014，约 ±2 半音（2^(2/12)-1 = 0.1225）。
    parameter integer BEND_RANGE_Q15    = 4212,
    // 弯音每 SLEW_DIV 个时钟走 1 个 Q15 码；256 -> 满量程约 20 ms。
    parameter integer SLEW_DIV          = 256,
    // 亮度每 BRIGHT_SLEW_DIV 个时钟走 1 个码；4096 -> 满量程约 10 ms。
    parameter integer BRIGHT_SLEW_DIV   = 4096,
    // 湿度更新脉冲周期；默认 200 Hz。即使滑杆没接也会按这个周期输出，
    // 让效果器保持在 WET_DEFAULT，而不是复位后的 0（纯干声）。
    parameter integer STROBE_CYCLES     = CLK_HZ / 200,
    parameter [6:0]   BRIGHTNESS_DEFAULT = 7'd96,
    parameter [6:0]   WET_DEFAULT        = 7'd64
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire               freeze,        // 测试模式：弯音/湿度归零

    input  wire [6:0]         timbre_pos,    // 0..127
    input  wire               timbre_valid,
    input  wire [6:0]         bend_pos,      // 0..127，64 为中心
    input  wire               bend_valid,
    input  wire [6:0]         wet_pos,       // 0..127
    input  wire               wet_valid,

    output reg  [6:0]         brightness,    // 0..127
    output reg  signed [15:0] bend_q15,      // -4014..+4014 左右
    output reg  [6:0]         fx_wet_position,
    output reg                fx_wet_valid,
    output reg                fx_wet_strobe  // 单周期脉冲，默认 200 Hz
);
    // ------------------------------------------------------------------
    // 弯音：位置 -> 目标 Q15
    // ------------------------------------------------------------------
    localparam signed [8:0] DZ = BEND_DEADZONE[8:0];
    localparam signed [8:0] CENTER_CODE = BEND_CENTER[8:0];
    // 中心到端点去掉死区后是 61 档；两端都截到 +-61，保证正负弯音对称。
    localparam signed [8:0] MAX_STEPS = 9'sd61;

    // WIDTH_OPT_BEND: preserve signed /64 (round towards zero).
    localparam integer COEFF_W = BEND_RANGE_Q15>0 ? $clog2(BEND_RANGE_Q15+1)+1 : 2;
    localparam integer SCALE_W = (9+COEFF_W)>16 ? 9+COEFF_W : 16;
    localparam signed [COEFF_W-1:0] RANGE_CODE = BEND_RANGE_Q15;
    wire signed [8:0] bend_raw = $signed({2'b00,bend_pos}) - CENTER_CODE;
    wire signed [8:0] bend_dz = (bend_raw>DZ) ? bend_raw-DZ :
                                (bend_raw < -DZ) ? bend_raw+DZ : 9'sd0;
    wire signed [8:0] bend_eff = (bend_dz>MAX_STEPS) ? MAX_STEPS :
                                 (bend_dz < -MAX_STEPS) ? -MAX_STEPS : bend_dz;
    wire signed [SCALE_W-1:0] bend_scale = bend_eff * RANGE_CODE;
    wire signed [SCALE_W-1:0] bend_quotient = bend_scale / 8'sd64;
    wire signed [15:0] bend_target = freeze ? 16'sd0 : $signed(bend_quotient[15:0]);

    reg signed [15:0] bend_hold;     // 滑杆 invalid 时保持的目标
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)                       bend_hold <= 16'sd0;
        else if (freeze)                  bend_hold <= 16'sd0;
        else if (bend_valid)              bend_hold <= bend_target;
    end

    localparam integer BEND_COUNT_W=(SLEW_DIV>1) ? $clog2(SLEW_DIV) : 1;
    reg [BEND_COUNT_W-1:0] bend_slew_count;
    wire       bend_slew_tick = (bend_slew_count == SLEW_DIV - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bend_slew_count <= 0;
            bend_q15        <= 16'sd0;
        end else begin
            if (bend_slew_tick) begin
                bend_slew_count <= 0;
                if (bend_q15 < bend_hold)      bend_q15 <= bend_q15 + 16'sd1;
                else if (bend_q15 > bend_hold) bend_q15 <= bend_q15 - 16'sd1;
            end else begin
                bend_slew_count <= bend_slew_count + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------
    // 亮度：直接跟随，带斜率限制
    // ------------------------------------------------------------------
    reg [6:0] bright_target;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)          bright_target <= BRIGHTNESS_DEFAULT;
        else if (timbre_valid) bright_target <= timbre_pos;
    end

    localparam integer BRIGHT_COUNT_W=(BRIGHT_SLEW_DIV>1) ? $clog2(BRIGHT_SLEW_DIV) : 1;
    reg [BRIGHT_COUNT_W-1:0] bright_slew_count;
    wire       bright_slew_tick = (bright_slew_count == BRIGHT_SLEW_DIV - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bright_slew_count <= 0;
            brightness        <= BRIGHTNESS_DEFAULT;
        end else begin
            if (bright_slew_tick) begin
                bright_slew_count <= 0;
                if (brightness < bright_target)      brightness <= brightness + 7'd1;
                else if (brightness > bright_target) brightness <= brightness - 7'd1;
            end else begin
                bright_slew_count <= bright_slew_count + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------
    // 效果湿度：读数有效时更新，按固定周期给效果器发 strobe
    // ------------------------------------------------------------------
    localparam integer STROBE_COUNT_W=(STROBE_CYCLES>1) ? $clog2(STROBE_CYCLES) : 1;
    reg [STROBE_COUNT_W-1:0] stroke_count;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stroke_count    <= 0;
            fx_wet_position <= WET_DEFAULT;
            fx_wet_valid    <= 1'b1;
            fx_wet_strobe   <= 1'b0;
        end else begin
            fx_wet_strobe <= 1'b0;

            if (freeze) begin
                fx_wet_position <= 7'd0;
                fx_wet_valid    <= 1'b1;
            end else if (wet_valid) begin
                fx_wet_position <= wet_pos;
                fx_wet_valid    <= 1'b1;
            end

            if (stroke_count == STROBE_CYCLES - 1) begin
                stroke_count  <= 0;
                fx_wet_strobe <= 1'b1;
            end else begin
                stroke_count <= stroke_count + 1'b1;
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (BEND_CENTER<0 || BEND_CENTER>127 || BEND_DEADZONE<0 || BEND_DEADZONE>127)
            $fatal(1,"Bend center/deadzone outside 0..127");
        if ((61.0*BEND_RANGE_Q15/64.0)>32767.0) $fatal(1,"Bend target exceeds signed PCM16 control");
        if (BRIGHT_SLEW_DIV<1) $fatal(1,"BRIGHT_SLEW_DIV must be positive");
        if (BEND_RANGE_Q15 < 0) $fatal(1, "BEND_RANGE_Q15 must be non-negative");
        if (SLEW_DIV < 1)       $fatal(1, "SLEW_DIV must be at least 1");
        if (STROBE_CYCLES < 1)  $fatal(1, "STROBE_CYCLES must be at least 1");
    end
`endif
endmodule


