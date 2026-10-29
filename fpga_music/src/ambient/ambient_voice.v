`timescale 1ns/1ps
// ambient_voice.v：单声部氛围钟声，收到 trigger 响一次。
//
// 设计约束：
// - 不使用任何预录 PCM。全部是实时模态合成（7 个正弦分音 + 一次噪声击弦）。
// - 不占用 music_voice_allocator 的音符，也不参与按键力度/颤音；
//   顶层把它加在颤音之后、效果器之前，钟声就不会跟着弯音/颤音走。
// - 7 个分音共用同一个 sine_rom 查表口，每个 sample_ce 用 9 个时钟
//   依次算完，而不是复制 7 份正弦表。sample_ce 周期必须 >= 12 个 clk。
//
// 【分音表】f0 = 98 Hz（G2），教堂钟/寺钟常用的模态比：
//   0.50 hum, 1.00 prime, 1.19 tierce, 1.50 quint,
//   2.00 nominal, 2.51 superquint, 3.01 octave nominal
// 幅度和衰减时间按听感配，不是某一件乐器的采样。
//
// 【包络】每个分音一个 32 位指数包络：
//   env <= env - (env >> shift)
// 时间常数 = 2^shift 个采样。shift 越大尾音越长。
// 32 位精度保证尾音能衰减到听不见，不会像 16 位那样卡在某个最小步长。
//
// 【时序】sample_ce 到来时锁存新的相位并启动序列；9 拍后 sample 更新。
// SAMPLE_HZ 只用于和顶层核对；INC0..INC6 是按 48000 预计算的常量，
// 改采样率必须同时重算这 7 个增量。
// 顶层在 sample_ce 之后几百个时钟才等到 vibrato_valid，所以这点延迟
// 不影响混音对齐，也不会破坏“按键到出声 <= 10 ms”的要求（钟声是环境音，
// 不参与该指标的测量）。
module ambient_voice #(
    parameter integer SAMPLE_HZ = 48000,
    parameter [15:0]  GAIN_Q15  = 16'd8192    // 0.25，钟声相对主音色的音量
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_ce,      // 48 kHz 单周期使能
    input  wire               trigger,        // 单周期脉冲，内部锁存
    output reg  signed [15:0] sample,
    output wire               active
);
    // 相位增量 = round(f * 2^32 / 48000)，f = 98 Hz * 模态比。
    localparam [31:0] INC0 = 32'd4384446;   // 49.00 Hz, 0.50
    localparam [31:0] INC1 = 32'd8768892;   // 98.00 Hz, 1.00
    localparam [31:0] INC2 = 32'd10434981;  // 116.62 Hz, 1.19
    localparam [31:0] INC3 = 32'd13153337;  // 147.00 Hz, 1.50
    localparam [31:0] INC4 = 32'd17537783;  // 196.00 Hz, 2.00
    localparam [31:0] INC5 = 32'd22009918;  // 245.98 Hz, 2.51
    localparam [31:0] INC6 = 32'd26394364;  // 294.98 Hz, 3.01

    // 包络初值 = 幅度 * 2^32，高位 env[31:16] 就是 0..65535 的幅度系数。
    localparam [31:0] ENV0 = 32'd1717986918; // 0.40 hum
    localparam [31:0] ENV1 = 32'd2362232013; // 0.55 prime
    localparam [31:0] ENV2 = 32'd1288490189; // 0.30 tierce
    localparam [31:0] ENV3 = 32'd944892805;  // 0.22 quint
    localparam [31:0] ENV4 = 32'd1503238554; // 0.35 nominal
    localparam [31:0] ENV5 = 32'd644245094;  // 0.15 superquint
    localparam [31:0] ENV6 = 32'd429496730;  // 0.10 octave nominal
    localparam [31:0] ENV_NOISE = 32'd515396076; // 0.12 击弦噪声

    reg [31:0] phase0, phase1, phase2, phase3, phase4, phase5, phase6;
    reg [31:0] env0, env1, env2, env3, env4, env5, env6;
    reg [31:0] noise_env;
    reg [31:0] noise_lfsr;

    reg        pending;
    reg        seq_busy;
    reg [3:0]  seq;
    reg signed [23:0] acc;

    // 7 选 1 的相位，送同一个正弦表。
    reg [31:0] lut_phase;
    always @(*) begin
        case (seq)
            4'd0: lut_phase = phase0;
            4'd1: lut_phase = phase1;
            4'd2: lut_phase = phase2;
            4'd3: lut_phase = phase3;
            4'd4: lut_phase = phase4;
            4'd5: lut_phase = phase5;
            4'd6: lut_phase = phase6;
            default: lut_phase = 32'd0;
        endcase
    end

    wire lut_ce = seq_busy && (seq <= 4'd6);
    wire signed [15:0] sine_sample;
    sine_rom u_sine (
        .clk(clk),
        .rst_n(rst_n),
        .sample_ce(lut_ce),
        .phase(lut_phase),
        .sample_out(sine_sample),
        .sample_valid()
    );

    // 当前这一拍对应的分音包络高位。seq=1 对应分音 0，…，seq=7 对应分音 6。
    reg [15:0] env_sel;
    always @(*) begin
        case (seq)
            4'd1: env_sel = env0[31:16];
            4'd2: env_sel = env1[31:16];
            4'd3: env_sel = env2[31:16];
            4'd4: env_sel = env3[31:16];
            4'd5: env_sel = env4[31:16];
            4'd6: env_sel = env5[31:16];
            4'd7: env_sel = env6[31:16];
            default: env_sel = 16'd0;
        endcase
    end

    wire signed [32:0] term =
        ($signed(sine_sample) * $signed({1'b0, env_sel})) >>> 16;

    // 击弦噪声：一小段白噪声，快速衰减，给钟声一个“敲击”的起音。
    wire signed [15:0] noise_sample = $signed(noise_lfsr[15:0]);
    wire signed [32:0] noise_term =
        ($signed(noise_sample) * $signed({1'b0, noise_env[31:16]})) >>> 16;

    wire signed [32:0] total  = $signed(acc) + noise_term;
    wire signed [48:0] scaled = total * $signed(GAIN_Q15);
    wire signed [33:0] shaped = scaled >>> 15;

    assign active = |{env0[31:16], env1[31:16], env2[31:16], env3[31:16],
                      env4[31:16], env5[31:16], env6[31:16], noise_env[31:16]};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase0 <= 32'd0; phase1 <= 32'd0; phase2 <= 32'd0; phase3 <= 32'd0;
            phase4 <= 32'd0; phase5 <= 32'd0; phase6 <= 32'd0;
            env0 <= 32'd0; env1 <= 32'd0; env2 <= 32'd0; env3 <= 32'd0;
            env4 <= 32'd0; env5 <= 32'd0; env6 <= 32'd0;
            noise_env <= 32'd0;
            noise_lfsr <= 32'h1ACEB00C;
            pending <= 1'b0;
            seq_busy <= 1'b0;
            seq <= 4'd0;
            acc <= 24'sd0;
            sample <= 16'sd0;
        end else begin
            if (trigger)
                pending <= 1'b1;

            if (sample_ce) begin
                acc <= 24'sd0;
                seq <= 4'd0;
                seq_busy <= 1'b1;
                if (pending) begin
                    pending <= 1'b0;
                    phase0 <= 32'd0; phase1 <= 32'd0; phase2 <= 32'd0; phase3 <= 32'd0;
                    phase4 <= 32'd0; phase5 <= 32'd0; phase6 <= 32'd0;
                    env0 <= ENV0; env1 <= ENV1; env2 <= ENV2; env3 <= ENV3;
                    env4 <= ENV4; env5 <= ENV5; env6 <= ENV6;
                    noise_env <= ENV_NOISE;
                    noise_lfsr <= 32'h1ACEB00C;
                end else begin
                    phase0 <= phase0 + INC0;
                    phase1 <= phase1 + INC1;
                    phase2 <= phase2 + INC2;
                    phase3 <= phase3 + INC3;
                    phase4 <= phase4 + INC4;
                    phase5 <= phase5 + INC5;
                    phase6 <= phase6 + INC6;
                end
            end else if (seq_busy) begin
                seq <= seq + 1'b1;
                case (seq)
                    4'd1: acc <= acc + term;
                    4'd2: acc <= acc + term;
                    4'd3: acc <= acc + term;
                    4'd4: acc <= acc + term;
                    4'd5: acc <= acc + term;
                    4'd6: acc <= acc + term;
                    4'd7: acc <= acc + term;
                    4'd8: begin
                        if (shaped > 34'sd32767)
                            sample <= 16'sd32767;
                        else if (shaped < -34'sd32768)
                            sample <= -16'sd32768;
                        else
                            sample <= shaped[15:0];

                        // 指数衰减。shift 就是时间常数 2^shift 个采样。
                        env0 <= env0 - (env0 >> 16);
                        env1 <= env1 - (env1 >> 15);
                        env2 <= env2 - (env2 >> 14);
                        env3 <= env3 - (env3 >> 14);
                        env4 <= env4 - (env4 >> 14);
                        env5 <= env5 - (env5 >> 13);
                        env6 <= env6 - (env6 >> 13);
                        noise_env <= noise_env - (noise_env >> 11);
                        noise_lfsr <= {noise_lfsr[30:0],
                            noise_lfsr[31] ^ noise_lfsr[21] ^
                            noise_lfsr[1] ^ noise_lfsr[0]};
                        seq_busy <= 1'b0;
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
