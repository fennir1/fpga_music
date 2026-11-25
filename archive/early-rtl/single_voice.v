`timescale 1ns/1ps
// single_voice.v：支持方波、三角波的单声部发生器，使用 Verilog-2001。
//
// 【接口与采样约定】
// 1. 所有控制信号必须已同步到 clk；sample_ce 是采样使能，不是独立时钟。
// 2. 只在 sample_ce=1 的时钟上升沿推进相位、更新 sample_out。
// 3. 每次采样更新后 sample_valid=1，静音样本也有效。
//    如果连续几拍 sample_ce 都为1，sample_valid 也会连续为1，每拍都是新样本。
// 4. timbre_sel：0为方波，1为三角波；控制变化在下一个有效采样沿生效。
// 5. 音高公式：f = freq_word × 采样率 / 2^32，两种音色共用相位步长。
// 6. velocity 范围为0～127；两种音色的幅度都不超过 ±(velocity × 256)。
// 7. note_gate=0 时，在下一个有效采样沿静音并清零相位。
//    velocity=0 时输出静音；若 note_gate=1，相位仍继续运行。
// 8. rst_n 为低有效异步复位，清零相位、输出样本和样本有效标志。
//
// 【波形原理】
// 方波模式与原 single_voice_square 的逐样本输出完全一致。
// 三角波使用相位的高17位生成：一圈开始时为负峰值，1/4圈为0，
// 1/2圈为正峰值，3/4圈为0，再向负峰值变化并自然回绕。
// 两种波形都使用 next_phase 计算，因此采样时序一致。
// 切换音色或力度不会重置相位，但幅度可能跳变，产生可听见的杂音。
// 第一版尚未做音色交叉淡化或抗混叠滤波，高音区的谐波混叠需上板评估。
//
// 【后续对接说明】
// 本文件不包含 ADSR 包络、声部分配、按钮解码、跨时钟传递或 DAC 发送。
// 接入 ADSR 时，用 voice_active 驱动本模块的 note_gate，
// 让振荡器在松手后的释放阶段继续运行；实际按住状态另行送给包络模块。
// 本模块输出已包含力度缩放，之后只需再乘一次包络增益，避免重复乘力度。
// 工程中只添加一份本模块，不要在 rtl/rtl 中再放一份同名模块。
// 功能仿真、单模块综合通过，不代表布局布线、时序检查和上板验证已完成。
module single_voice (
    input  wire               clk,          // 模块工作时钟
    input  wire               rst_n,        // 低有效异步复位
    input  wire               sample_ce,    // 采样使能：为1时更新一个样本
    input  wire               note_gate,    // 发声使能：为0时在采样沿静音、清相位
    input  wire [31:0]        freq_word,    // 相位步长，决定音高
    input  wire [6:0]         velocity,     // 力度0～127，决定幅度
    input  wire               timbre_sel,   // 音色选择：0方波，1三角波
    output reg  signed [15:0] sample_out,   // 16位有符号音频样本
    output reg                sample_valid, // 本周期输出是否为新样本
    output wire [31:0]        phase_debug   // 当前相位，便于仿真观察
);
    reg [31:0] phase;
    // 32位加法溢出时自然回绕，相当于指针转完一圈，无需额外取模电路。
    wire [31:0] next_phase = phase + freq_word;
    assign phase_debug = phase;

    // 保留原方波计算：力度乘256得到幅度，按相位最高位选择正、负输出。
    // 拼接8个零即可乘256，这条方波路径不需要乘法器。
    wire signed [15:0] amplitude = {1'b0, velocity, 8'b0};
    wire signed [15:0] square_sample =
        next_phase[31] ? -amplitude : amplitude;

    // 每半个周期，next_phase[30:15] 都会从0递增到65535。
    // 先减32768，得到有符号斜坡；后半周期取反，拼成完整三角波。
    // 中间值必须用17位有符号数，才能同时容纳 -32768 和 +32768。
    wire signed [16:0] half_ramp =
        $signed({1'b0, next_phase[30:15]}) - 17'sd32768;
    wire signed [16:0] triangle_raw =
        next_phase[31] ? -half_ramp : half_ramp;

    // 在力度前补0并转成有符号数，保证它始终非负，且乘法按有符号规则执行。
    // 17位波形 × 8位力度，使用25位保存完整乘积。
    // 乘积绝对值不超过 32768×127=4161536。
    // 算术右移7位相当于除128，输出范围为 -32512～+32512，16位可安全容纳。
    // 负数有小数余量时向负无穷方向取整，量化误差小于一个音频样本最低位。
    wire signed [7:0] positive_velocity = $signed({1'b0, velocity});
    wire signed [24:0] triangle_product = triangle_raw * positive_velocity;
    wire signed [24:0] triangle_scaled = triangle_product >>> 7;
    wire signed [15:0] triangle_sample = triangle_scaled[15:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase        <= 32'd0;
            sample_out   <= 16'sd0;
            sample_valid <= 1'b0;
        end else begin
            sample_valid <= 1'b0;
            if (sample_ce) begin
                sample_valid <= 1'b1;
                if (!note_gate) begin
                    phase      <= 32'd0;
                    sample_out <= 16'sd0;
                end else begin
                    phase <= next_phase;
                    case (timbre_sel)
                        1'b0:    sample_out <= square_sample;
                        1'b1:    sample_out <= triangle_sample;
                        // 仿真中选择信号为X/Z时输出静音；实际使用时必须提供确定的0或1。
                        default: sample_out <= 16'sd0;
                    endcase
                end
            end
        end
    end
endmodule

