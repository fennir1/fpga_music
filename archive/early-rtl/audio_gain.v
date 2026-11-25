`timescale 1ns/1ps
// audio_gain.v：在混音后调节整台乐器的主音量。
// Verilog-2001；16位有符号音频输入、输出，增加一拍寄存器延迟。
//
// 接口连接：
// sample_in       <- poly_voice_square.sample_out
// sample_in_valid <- poly_voice_square.sample_valid
// master_volume   <- ui_control.master_volume（须先可靠传入音频时钟域）
// sample_out       -> audio_drive.idata
// sample_out_valid -> audio_drive.sample_valid
// 使用与混音器、audio_drive相同的音频工作时钟和复位。
// audio_drive.req仍直接驱动音源的sample_ce，不经过本模块。
//
// 计算：sample_out = floor(sample_in * master_volume / 128)。
// 音量0为静音，64为一半幅度，96为四分之三，127为原幅度的127/128。
// 此处采用线性幅度控制，数值不是分贝；最大值约99.2%，不额外放大。
// 算术右移向负无穷取整，负样本可能有不足1个量化单位的截断误差。
// 主音量与单音力度velocity、各声部ADSR是三个独立控制量。
//
// 在上升沿接受sample_in_valid=1的样本和当时的音量，沿后结果有效。
// 连续每拍输入均可接受；无有效输入时输出数据保持，valid清零。
// 改变音量不会主动产生新样本；新音量作用于下一份有效输入。
// master_volume须在采样沿前稳定；本模块不包含跨时钟握手或音量平滑。
// 控制域与音频域不同时，7位音量须成组可靠传递，不能只逐位同步。
// 直接大幅改变音量可能产生点击声，后续可按实测需要增加渐变。
module audio_gain (
    input  wire               clk,
    input  wire               rst_n,
    input  wire signed [15:0] sample_in,
    input  wire               sample_in_valid,
    input  wire        [6:0]  master_volume,
    output reg  signed [15:0] sample_out,
    output reg                sample_out_valid
);
    // 补0形成8位正数，避免127被解释为负数；乘积需要24位。
    wire signed [7:0] volume_positive;
    wire signed [23:0] product;
    wire signed [23:0] scaled_sample;
    assign volume_positive = $signed({1'b0, master_volume});
    assign product = sample_in * volume_positive;
    assign scaled_sample = product >>> 7;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sample_out       <= 16'sd0;
            sample_out_valid <= 1'b0;
        end else begin
            sample_out_valid <= sample_in_valid;
            if (sample_in_valid)
                // 增益小于1，结果在16位有符号范围内，无需饱和。
                sample_out <= scaled_sample[15:0];
        end
    end
endmodule
