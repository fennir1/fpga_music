`timescale 1ns/1ps
// ============================================================================
// slider_controls.v -- 三根滑杆 + 蓝牙参数 -> 三个演奏表情量
//
// 输入是已经采样并消抖好的 0..127 位置（ADC 前端不在本模块里）：
//   timbre_pos : 灵活音色亮度，直接映射 0..127 到 custom_brightness
//   bend_pos   : 弯音，中心 64 不弯，两端约 ±2 半音
//   wet_pos    : 效果器湿度，直接映射 0..127 到 fx_wet_position
//
// 蓝牙设置（BR/WD/PB）与实体滑杆"最后动的赢"：
//   - 蓝牙设置时锁存当前实体位置作为接管基准，src=1；
//   - 之后实体读数相对该固定基准累计偏移 >=4，连续 3 次确认后接管；
//   - 按键/编码器不经过本模块，由各自的控制器处理。
//
// 回读输出 br_setting/wd_setting/pb_setting 是"有效控制设定值"，
// 即仲裁和模式覆盖之后的目标值，不是音频平滑过程中的瞬时输出。
// ============================================================================
module slider_controls #(
    parameter integer CLK_HZ            = 50_000_000,
    parameter integer BEND_CENTER       = 64,
    parameter integer BEND_DEADZONE     = 2,
    parameter integer BEND_RANGE_Q15    = 4212,
    parameter integer SLEW_DIV          = 256,
    parameter integer BRIGHT_SLEW_DIV   = 4096,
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

    // ---- 蓝牙设置（单拍脉冲 + 值）----
    input  wire               bt_br_set,
    input  wire [6:0]         bt_br_val,
    input  wire               bt_wd_set,
    input  wire [6:0]         bt_wd_val,
    input  wire               bt_pb_set,
    input  wire [6:0]         bt_pb_val,

    // ---- 有效设定值与来源（0=实体 1=蓝牙 2=系统/模式）----
    output wire [6:0]         br_setting,
    output wire [6:0]         wd_setting,
    output wire [6:0]         pb_setting,
    output wire [1:0]         br_src,
    output wire [1:0]         wd_src,
    output wire [1:0]         pb_src,

    output reg  [6:0]         brightness,    // 0..127
    output reg  signed [15:0] bend_q15,      // -4014..+4014 左右
    output reg  [6:0]         fx_wet_position,
    output reg                fx_wet_valid,
    output reg                fx_wet_strobe  // 单周期脉冲，默认 200 Hz
);
    // ------------------------------------------------------------------
    // 仲裁状态
    // ------------------------------------------------------------------
    reg [6:0] br_setting_r, wd_setting_r, pb_setting_r;
    reg [1:0] br_src_r, wd_src_r, pb_src_r;
    reg [6:0] br_base, wd_base, pb_base;
    reg [1:0] br_take, wd_take, pb_take;

    wire [7:0] br_pos8  = {1'b0, timbre_pos};
    wire [7:0] br_base8 = {1'b0, br_base};
    wire [7:0] wd_pos8  = {1'b0, wet_pos};
    wire [7:0] wd_base8 = {1'b0, wd_base};
    wire [7:0] pb_pos8  = {1'b0, bend_pos};
    wire [7:0] pb_base8 = {1'b0, pb_base};

    wire br_moved = (br_pos8 >= br_base8 + 8'd4) || (br_pos8 + 8'd4 <= br_base8);
    wire wd_moved = (wd_pos8 >= wd_base8 + 8'd4) || (wd_pos8 + 8'd4 <= wd_base8);
    wire pb_moved = (pb_pos8 >= pb_base8 + 8'd4) || (pb_pos8 + 8'd4 <= pb_base8);

    // 有效设定值：测试模式覆盖湿干/弯音；亮度保持不动
    assign br_setting = br_setting_r;
    assign wd_setting = freeze ? 7'd0  : wd_setting_r;
    assign pb_setting = freeze ? 7'd64 : pb_setting_r;
    assign br_src     = br_src_r;
    assign wd_src     = freeze ? 2'd2 : wd_src_r;
    assign pb_src     = freeze ? 2'd2 : pb_src_r;

    // 目标值：蓝牙设置优先于当前实体读数
    wire [6:0] br_target_now = bt_br_set ? bt_br_val :
                               (br_src_r == 2'd1) ? br_setting_r : timbre_pos;
    wire [6:0] wd_target_now = bt_wd_set ? bt_wd_val :
                               (wd_src_r == 2'd1) ? wd_setting_r : wet_pos;
    wire [6:0] pb_pos_now    = bt_pb_set ? bt_pb_val :
                               (pb_src_r == 2'd1) ? pb_setting_r : bend_pos;

    // ------------------------------------------------------------------
    // 仲裁：最后动的赢
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            br_setting_r <= BRIGHTNESS_DEFAULT; br_src_r <= 2'd2;
            wd_setting_r <= WET_DEFAULT;        wd_src_r <= 2'd2;
            pb_setting_r <= BEND_CENTER[6:0];   pb_src_r <= 2'd2;
            br_base <= BRIGHTNESS_DEFAULT; wd_base <= WET_DEFAULT;
            pb_base <= BEND_CENTER[6:0];
            br_take <= 2'd0; wd_take <= 2'd0; pb_take <= 2'd0;
        end else begin
            // ---- 亮度 ----
            if (bt_br_set) begin
                br_setting_r <= bt_br_val; br_src_r <= 2'd1;
                br_base <= timbre_pos; br_take <= 2'd0;
            end else if (timbre_valid) begin
                if (br_src_r == 2'd1) begin
                    if (br_moved) begin
                        if (br_take == 2'd2) begin
                            br_src_r <= 2'd0; br_setting_r <= timbre_pos;
                            br_base <= timbre_pos; br_take <= 2'd0;
                        end else br_take <= br_take + 2'd1;
                    end else br_take <= 2'd0;
                end else begin
                    br_src_r <= 2'd0; br_setting_r <= timbre_pos;
                    br_base <= timbre_pos;
                end
            end

            // ---- 湿干 ----
            if (bt_wd_set) begin
                wd_setting_r <= bt_wd_val; wd_src_r <= 2'd1;
                wd_base <= wet_pos; wd_take <= 2'd0;
            end else if (wet_valid) begin
                if (wd_src_r == 2'd1) begin
                    if (wd_moved) begin
                        if (wd_take == 2'd2) begin
                            wd_src_r <= 2'd0; wd_setting_r <= wet_pos;
                            wd_base <= wet_pos; wd_take <= 2'd0;
                        end else wd_take <= wd_take + 2'd1;
                    end else wd_take <= 2'd0;
                end else begin
                    wd_src_r <= 2'd0; wd_setting_r <= wet_pos;
                    wd_base <= wet_pos;
                end
            end

            // ---- 弯音 ----
            if (bt_pb_set) begin
                pb_setting_r <= bt_pb_val; pb_src_r <= 2'd1;
                pb_base <= bend_pos; pb_take <= 2'd0;
            end else if (bend_valid) begin
                if (pb_src_r == 2'd1) begin
                    if (pb_moved) begin
                        if (pb_take == 2'd2) begin
                            pb_src_r <= 2'd0; pb_setting_r <= bend_pos;
                            pb_base <= bend_pos; pb_take <= 2'd0;
                        end else pb_take <= pb_take + 2'd1;
                    end else pb_take <= 2'd0;
                end else begin
                    pb_src_r <= 2'd0; pb_setting_r <= bend_pos;
                    pb_base <= bend_pos;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // 弯音：位置 -> 目标 Q15
    // ------------------------------------------------------------------
    localparam signed [8:0] DZ = BEND_DEADZONE[8:0];
    localparam signed [8:0] CENTER_CODE = BEND_CENTER[8:0];
    localparam signed [8:0] MAX_STEPS = 9'sd61;

    localparam integer COEFF_W = BEND_RANGE_Q15>0 ? $clog2(BEND_RANGE_Q15+1)+1 : 2;
    localparam integer SCALE_W = (9+COEFF_W)>16 ? 9+COEFF_W : 16;
    localparam signed [COEFF_W-1:0] RANGE_CODE = BEND_RANGE_Q15;
    wire signed [8:0] bend_raw = $signed({2'b00,pb_pos_now}) - CENTER_CODE;
    wire signed [8:0] bend_dz = (bend_raw>DZ) ? bend_raw-DZ :
                                (bend_raw < -DZ) ? bend_raw+DZ : 9'sd0;
    wire signed [8:0] bend_eff = (bend_dz>MAX_STEPS) ? MAX_STEPS :
                                 (bend_dz < -MAX_STEPS) ? -MAX_STEPS : bend_dz;
    wire signed [SCALE_W-1:0] bend_scale = bend_eff * RANGE_CODE;
    wire signed [SCALE_W-1:0] bend_quotient = bend_scale / 8'sd64;
    wire signed [15:0] bend_target = freeze ? 16'sd0 : $signed(bend_quotient[15:0]);

    reg signed [15:0] bend_hold;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)                       bend_hold <= 16'sd0;
        else if (freeze)                  bend_hold <= 16'sd0;
        else if (bend_valid || bt_pb_set) bend_hold <= bend_target;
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
        if (!rst_n)                          bright_target <= BRIGHTNESS_DEFAULT;
        else if (timbre_valid || bt_br_set)  bright_target <= br_target_now;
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
            end else if (wet_valid || bt_wd_set) begin
                fx_wet_position <= wd_target_now;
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
