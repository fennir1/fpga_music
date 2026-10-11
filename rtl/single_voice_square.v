// 单音方波发生器：
// 1. 在sample_ce有效的时钟上升沿更新音频样本。
// 2. 相位累加freq_word，步长决定音高。
// 3. 相位最高位决定输出正幅度或负幅度。
// 4. velocity决定幅度；note_gate为0时输出静音并清零相位。
// 这个版本未包含ADSR、传感器读取、多声部混音和DAC发送。

//26-10-11备注：已通过高云综合，待验证：当前版本重新仿真、布局布线、时序及上板测试。

`timescale 1ns/1ps
// Learning prototype: one square-wave voice, synchronous control inputs.
// sample_ce must pulse once per audio sample (for example, 48000 times/sec).
module single_voice_square (
input wire clk,                   // 系统时钟
input wire rst_n,                 // 低有效复位：0复位，1正常工作
input wire sample_ce,             // 采样使能：为1的时钟上升沿更新一个样本
input wire note_gate,             // 发声开关：1发声，0静音
input wire [31:0] freq_word,       // 相位步长，决定音高
input wire [6:0] velocity,        // 力度：0～127，决定音量
output reg signed [15:0] sample_out, // 输出有符号16位音频样本
output reg sample_valid,          // 标记本次输出样本已更新
output wire [31:0] phase_debug    // 输出内部相位，方便观察
);
    reg [31:0] phase;//保存当前相位
    wire [31:0] next_phase = phase + freq_word;//计算下一次相位
    // velocity 0..127 -> amplitude 0..32512. No multiplier needed.
    wire signed [15:0] amplitude = {1'b0, velocity, 8'b0};
    assign phase_debug = phase;//把内部相位引出，便于观察

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= 32'd0;// 复位时清零相位
            sample_out <= 16'sd0;// 复位时输出静音
            sample_valid <= 1'b0;// 复位时标记样本无效
        end else begin
            sample_valid <= 1'b0;// 默认标记样本无效
            if (sample_ce) begin
                sample_valid <= 1'b1;//采样时刻到来更新输出
                if (!note_gate) begin
                    phase <= 32'd0;//关音时清零相位
                    sample_out <= 16'sd0;//关音时输出静音
                end else begin
                    phase <= next_phase;//保存累加后的新相位
                    if (next_phase[31])
                        sample_out <= -amplitude;
                    else
                        sample_out <= amplitude;
                        //相位最高位决定方波的正、负半周期
                end
            end
        end
    end
endmodule
