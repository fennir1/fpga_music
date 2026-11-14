`timescale 1ns/1ps
// timbre_presets.v：音色配方表，只输出参数，不产生音频。
// Verilog-2001，纯组合逻辑；没有clk、rst_n或sample_valid。
// 本文件适用于每个分音以48000Hz更新一次的音源，所有时间系数按此生成。
// 后级若改采样率，必须重新换算系数，不能只改变音源时钟。
//
// 【输入】
// timbre_sel[2:0]：接timbre_control的音色编号（跨域前须可靠传递）。
// partial_index[4:0]：后续instrument_voice查询第几个分音，从0开始。
// custom_brightness[6:0]：灵活音色的数字亮度0..127，不是总音量。
// 本文件不采集滑动器、ADC，也不负责按钮。固定音色不受亮度输入影响。
//
// 【音色编号和分音】
// 0方波、1三角波：use_legacy_wave=1，partial_count=0，交由旧音源生成。
// 2木琴：4分音；3清脆版钢琴：31分音；4管风琴：6分音。
// 5灵活音色：8个整数谐波，亮度只改变第2到第8谐波的幅度。
// 6测试音色：32个等间隔分音（1.0x, 1.5x ... 16.5x），只在测试模式下被选中，
//   正常情况下timbre_control永远选不到6（0..5之后直接跳7）。频谱上是32根等间距谱峰。
// 7不是本表的音色：preset_valid=0，吉他由poly_instrument_engine内部按timbre_sel==7处理。
// partial_count为6位计数，可表示32；partial_index是5位地址0..31。
// partial_valid表示槽位已配置，不代表该分音此刻一定可听见。
// 超出partial_count的查询，partial_valid=0，分音参数全部归零。
//
// 【分音参数：全为无符号数】
// ratio_q16[20:0]：频率比，真实值=整数/65536；1倍为65536。
// level_q15[15:0]：分音相对幅度，真实值=整数/32768；1倍为32768。
// decay_mul_q24[24:0]：自然衰减乘数，真实值=整数/2^24。
// initial_phase[31:0]：触发时的初相位；按首个试听C4的随机种子固定。
// 相位初值固定，后续音符不会像Python试听一样重新随机化。
// 自然衰减状态从1开始，每个音频样本乘一次decay_mul_q24。
// 乘数16777216表示1，即无自然衰减；不是零，也不是“立即静音”。
//
// 【整音参数】
// attack_mul_q24：起音剩余量乘数；剩余量从1开始，起音增益=1-剩余量。
// release_mul_q24：松键后的阻尼乘数；松键前阻尼为1。
// release_on_gate：为1时启用松键阻尼；木琴为0，松键不截断自然尾音。
// natural_stop_samples：从触发起的最大自然时长；0表示不设此上限。
// release_tail_samples：松键后继续计算的样本数，到期应结束声部。
// mix_gain_q15：分音宽位求和后再乘的固定缩放系数，保留混音余量。
// 以上描述的是后续音源必须执行的约定；本模块不运行这些状态。
//
// 【钢琴敲击参数】
// hammer_enable、hammer_level_q15：启用标志及噪声相对幅度。
// hammer_attack_mul_q24、hammer_decay_mul_q24：噪声自己的起音、衰减。
// hammer_length_samples：从触发起的噪声持续时间，与松键无关。
// 后级还需产生伪随机噪声，并按试听约定做低通0.35/0.65，
// 再减去慢低通0.04/0.96；这些滤波常数由后续音源实现。
// 噪声不计入partial_count。31分音不等于31声部。
//
// 【配方来源与缩放】
// 木琴、管风琴和钢琴参数取自已试听的Python原型；钢琴包含
// 12主体分音、3个轻微失谐分音、16个短促高频分音及琴槌噪声。
// exp、sin等浮点运算已离线换成整数常量，本文件不做实数运算。
// mix_gain按量化后的分音幅度之和计算；钢琴还为噪声预留2倍幅度。
// 它不同于试听文件按整段RMS归一化的音量，因此响度不保证一致。
// 灵活音色的缩放固定按最大亮度预留，不保证调亮度时听感响度恒定。
// 总音量仍独立使用volume_control和audio_gain，不在这里修改。
//
// 【后续音源实现要点】
// 分音频率字=(基础freq_word * ratio_q16 + 32768) >> 16。
// 32位频率字乘21位比值须先保留53位，并为舍入加法留余量。
// 必须在截断回32位之前检查高频/溢出；沿用试听的0.45*Fs上限。
// 不可让过高分音回绕到低频。增益乘数须先补0再参与有符号乘法。
// 包络状态建议保留至少32位小数精度，正确截位/舍入并设置结束条件，
// 否则长衰减可能因整数精度不足而失真或停滞。
// 各分音算完后用足够宽的有符号数相加，再应用mix_gain与力度等。
// 查询输出随输入组合变化；调用方须在安全的样本边界锁存一致参数。
// 本表不决定切换音色时旧音符重触发还是等下次按键，交由音源处理。
// 现有单一ADSR不能代替这里的各分音自然衰减和起音/松键约定；
// 若外部还叠加ADSR或力度，需要明确目的，避免无意重复缩放。
// 参数验证/综合通过不代表这些音色已经接入整机或与试听完全相同。
module timbre_presets (
    input  wire [2:0]  timbre_sel,
    input  wire [4:0]  partial_index,
    input  wire [6:0]  custom_brightness,
    output reg         preset_valid,
    output reg         use_legacy_wave,
    output reg  [5:0]  partial_count,
    output reg         partial_valid,
    output reg  [20:0] ratio_q16,
    output reg  [15:0] level_q15,
    output reg  [24:0] decay_mul_q24,
    output reg  [31:0] initial_phase,
    output reg  [24:0] attack_mul_q24,
    output reg  [24:0] release_mul_q24,
    output reg         release_on_gate,
    output reg  [23:0] natural_stop_samples,
    output reg  [23:0] release_tail_samples,
    output reg  [15:0] mix_gain_q15,
    output reg         hammer_enable,
    output reg  [15:0] hammer_level_q15,
    output reg  [24:0] hammer_attack_mul_q24,
    output reg  [24:0] hammer_decay_mul_q24,
    output reg  [23:0] hammer_length_samples
);
    // 紧凑的分音记录：21位频率比、16位幅度、25位衰减、32位初相位。
    reg [93:0] partial_data;
    reg [23:0] brightness_product;

    function [93:0] xylophone_data;
        input [4:0] address;
        begin
            case (address)
                5'd0: xylophone_data = {21'd65536, 16'd32768, 25'd16776613, 32'h6C956CAC};
                5'd1: xylophone_data = {21'd196608, 16'd15729, 25'd16775160, 32'hC7C964A7};
                5'd2: xylophone_data = {21'd403046, 16'd6226, 25'd16773104, 32'h3222F896};
                5'd3: xylophone_data = {21'd661914, 16'd2458, 25'd16769451, 32'hB82B4992};
                default: xylophone_data = 94'd0;
            endcase
        end
    endfunction

    function [93:0] piano_data;
        input [4:0] address;
        begin
            case (address)
                5'd0: piano_data = {21'd65536, 16'd32768, 25'd16777086, 32'h6C956CAC};
                5'd1: piano_data = {21'd65561, 16'd11469, 25'd16777078, 32'hC7C964A7};
                5'd2: piano_data = {21'd131083, 16'd17039, 25'd16777056, 32'h3222F896};
                5'd3: piano_data = {21'd131132, 16'd5964, 25'd16777045, 32'hB82B4992};
                5'd4: piano_data = {21'd196651, 16'd11469, 25'd16777020, 32'hE10B934E};
                5'd5: piano_data = {21'd196725, 16'd4014, 25'd16777008, 32'h1272C9FA};
                5'd6: piano_data = {21'd262252, 16'd7537, 25'd16776981, 32'hE779346D};
                5'd7: piano_data = {21'd327896, 16'd5243, 25'd16776939, 32'h5D112F1E};
                5'd8: piano_data = {21'd393594, 16'd3604, 25'd16776894, 32'h24EEA119};
                5'd9: piano_data = {21'd459357, 16'd2621, 25'd16776846, 32'hB084007E};
                5'd10: piano_data = {21'd525195, 16'd1769, 25'd16776797, 32'h229449C2};
                5'd11: piano_data = {21'd591120, 16'd1212, 25'd16776746, 32'h56C9F28E};
                5'd12: piano_data = {21'd657142, 16'd852, 25'd16776693, 32'h63A95294};
                5'd13: piano_data = {21'd723271, 16'd557, 25'd16776638, 32'hC1F8CE42};
                5'd14: piano_data = {21'd789518, 16'd360, 25'd16776582, 32'hE894D02B};
                5'd15: piano_data = {21'd196651, 16'd12452, 25'd16771812, 32'h95296FD4};
                5'd16: piano_data = {21'd262252, 16'd11141, 25'd16770919, 32'h15394016};
                5'd17: piano_data = {21'd327896, 16'd9503, 25'd16770227, 32'hF464338F};
                5'd18: piano_data = {21'd393594, 16'd7864, 25'd16769674, 32'hFBD58AB3};
                5'd19: piano_data = {21'd459357, 16'd6554, 25'd16769222, 32'hEE1B719A};
                5'd20: piano_data = {21'd525195, 16'd5243, 25'd16768846, 32'h0B3CF753};
                5'd21: piano_data = {21'd591120, 16'd4260, 25'd16768528, 32'hA22279DD};
                5'd22: piano_data = {21'd657142, 16'd3277, 25'd16768256, 32'h0FBA42C3};
                5'd23: piano_data = {21'd723271, 16'd2621, 25'd16768020, 32'h08139028};
                5'd24: piano_data = {21'd789518, 16'd2130, 25'd16767814, 32'h6B0A4B6F};
                5'd25: piano_data = {21'd855895, 16'd1638, 25'd16767633, 32'hF62B54E7};
                5'd26: piano_data = {21'd922411, 16'd1311, 25'd16767471, 32'h7E2CE621};
                5'd27: piano_data = {21'd989077, 16'd1049, 25'd16767327, 32'h05145FB6};
                5'd28: piano_data = {21'd1055903, 16'd819, 25'd16767197, 32'h532B02E7};
                5'd29: piano_data = {21'd1122901, 16'd655, 25'd16767079, 32'h636ECDB1};
                5'd30: piano_data = {21'd1190080, 16'd492, 25'd16766972, 32'h7689ADC9};
                default: piano_data = 94'd0;
            endcase
        end
    endfunction

    function [93:0] organ_data;
        input [4:0] address;
        begin
            case (address)
                5'd0: organ_data = {21'd65536, 16'd32768, 25'd16777216, 32'h00000000};
                5'd1: organ_data = {21'd131072, 16'd18350, 25'd16777216, 32'h00000000};
                5'd2: organ_data = {21'd196608, 16'd7537, 25'd16777216, 32'h00000000};
                5'd3: organ_data = {21'd262144, 16'd9830, 25'd16777216, 32'h00000000};
                5'd4: organ_data = {21'd393216, 16'd3277, 25'd16777216, 32'h00000000};
                5'd5: organ_data = {21'd524288, 16'd2949, 25'd16777216, 32'h00000000};
                default: organ_data = 94'd0;
            endcase
        end
    endfunction

    function [93:0] custom_data;
        input [4:0] address;
        begin
            case (address)
                5'd0: custom_data = {21'd65536, 16'd32768, 25'd16777216, 32'h00000000};
                5'd1: custom_data = {21'd131072, 16'd19661, 25'd16777216, 32'h00000000};
                5'd2: custom_data = {21'd196608, 16'd13107, 25'd16777216, 32'h00000000};
                5'd3: custom_data = {21'd262144, 16'd9830, 25'd16777216, 32'h00000000};
                5'd4: custom_data = {21'd327680, 16'd7864, 25'd16777216, 32'h00000000};
                5'd5: custom_data = {21'd393216, 16'd6554, 25'd16777216, 32'h00000000};
                5'd6: custom_data = {21'd458752, 16'd5571, 25'd16777216, 32'h00000000};
                5'd7: custom_data = {21'd524288, 16'd4915, 25'd16777216, 32'h00000000};
                default: custom_data = 94'd0;
            endcase
        end
    endfunction

    // 测试音色：32个等间隔分音。频率比 1.0x, 1.5x, 2.0x ... 16.5x，
    // 最高 16.5x。以 C4(261.6 Hz) 计最高约 4.3 kHz，八度+1 后约 8.6 kHz，
    // 都在 0.45*Fs 以内；八度再往上会超，所以测试模式必须冻结八度（见 test_mode_policy）。
    // 每路幅度 512，32 路合计 16384，是 32768 的一半，留 6 dB 余量。
    // 衰减乘数 16777216 表示不衰减，谱峰幅度恒定，便于频谱仪读数。
    // 初相位按 1/32 圈递增，避免 32 路同相叠加成尖峰。
    function [93:0] test_data;
        input [4:0] address;
        begin
            test_data = {
                21'd65536 + {1'b0, address, 15'd0}, // 1.0x .. 16.5x
                16'd512,                            // 32 路总和 16384，留 6 dB 余量
                25'd16777216,                       // 无自然衰减
                {address, 27'd0}                    // 相位 0 .. 31/32 圈
            };
        end
    endfunction

    always @* begin
        preset_valid = 1'd0;
        use_legacy_wave = 1'd0;
        partial_count = 6'd0;
        partial_valid = 1'd0;
        ratio_q16 = 21'd0;
        level_q15 = 16'd0;
        decay_mul_q24 = 25'd0;
        initial_phase = 32'd0;
        attack_mul_q24 = 25'd0;
        release_mul_q24 = 25'd0;
        release_on_gate = 1'd0;
        natural_stop_samples = 24'd0;
        release_tail_samples = 24'd0;
        mix_gain_q15 = 16'd0;
        hammer_enable = 1'd0;
        hammer_level_q15 = 16'd0;
        hammer_attack_mul_q24 = 25'd0;
        hammer_decay_mul_q24 = 25'd0;
        hammer_length_samples = 24'd0;
        partial_data = 94'd0;
        brightness_product = 24'd0;

        case (timbre_sel)
            3'd0, 3'd1: begin
                preset_valid = 1'b1;
                use_legacy_wave = 1'b1;
                mix_gain_q15 = 16'd32768;
            end

            3'd2: begin
                preset_valid = 1'd1;
                use_legacy_wave = 1'd0;
                partial_count = 6'd4;
                attack_mul_q24 = 25'd16345949;
                release_mul_q24 = 25'd16777216;
                release_on_gate = 1'd0;
                natural_stop_samples = 24'd108000;
                release_tail_samples = 24'd0;
                mix_gain_q15 = 16'd18777;
                hammer_enable = 1'd0;
                hammer_level_q15 = 16'd0;
                hammer_attack_mul_q24 = 25'd0;
                hammer_decay_mul_q24 = 25'd0;
                hammer_length_samples = 24'd0;
                partial_data = xylophone_data(partial_index);
            end

            3'd3: begin
                preset_valid = 1'd1;
                use_legacy_wave = 1'd0;
                partial_count = 6'd31;
                attack_mul_q24 = 25'd16393315;
                release_mul_q24 = 25'd16773104;
                release_on_gate = 1'd1;
                natural_stop_samples = 24'd0;
                release_tail_samples = 24'd31200;
                mix_gain_q15 = 16'd5876;
                hammer_enable = 1'd1;
                hammer_level_q15 = 16'd2621;
                hammer_attack_mul_q24 = 25'd16018198;
                hammer_decay_mul_q24 = 25'd16707456;
                hammer_length_samples = 24'd1680;
                partial_data = piano_data(partial_index);
            end

            3'd4: begin
                preset_valid = 1'd1;
                use_legacy_wave = 1'd0;
                partial_count = 6'd6;
                attack_mul_q24 = 25'd16748114;
                release_mul_q24 = 25'd16767233;
                release_on_gate = 1'd1;
                natural_stop_samples = 24'd0;
                release_tail_samples = 24'd7680;
                mix_gain_q15 = 16'd14371;
                hammer_enable = 1'd0;
                hammer_level_q15 = 16'd0;
                hammer_attack_mul_q24 = 25'd0;
                hammer_decay_mul_q24 = 25'd0;
                hammer_length_samples = 24'd0;
                partial_data = organ_data(partial_index);
            end

            3'd5: begin
                preset_valid = 1'd1;
                use_legacy_wave = 1'd0;
                partial_count = 6'd8;
                attack_mul_q24 = 25'd16733582;
                release_mul_q24 = 25'd16770227;
                release_on_gate = 1'd1;
                natural_stop_samples = 24'd0;
                release_tail_samples = 24'd14400;
                mix_gain_q15 = 16'd10765;
                hammer_enable = 1'd0;
                hammer_level_q15 = 16'd0;
                hammer_attack_mul_q24 = 25'd0;
                hammer_decay_mul_q24 = 25'd0;
                hammer_length_samples = 24'd0;
                partial_data = custom_data(partial_index);

                // 基波保持不变；高次谐波乘brightness/128。
                if (partial_index != 5'd0) begin
                    brightness_product =
                        partial_data[72:57] * {1'b0, custom_brightness};
                    partial_data[72:57] = brightness_product >> 7;
                end
            end

            // 测试音色：32 分音，只由测试模式选中（timbre_control 不经过 6）。
            // 起音/释音系数与仓库版 test_mode 一致：起音约 10 ms，松键后 1 s 尾巴。
            // 不用 hammer（击弦），否则会额外产生与分音无关的瞬态，污染频谱。
            3'd6: begin
                preset_valid = 1'd1;
                use_legacy_wave = 1'd0;
                partial_count = 6'd32;
                attack_mul_q24 = 25'd16300000;
                release_mul_q24 = 25'd16700000;
                release_on_gate = 1'd1;
                natural_stop_samples = 24'd0;
                release_tail_samples = 24'd48000;
                mix_gain_q15 = 16'd32768;
                hammer_enable = 1'd0;
                hammer_level_q15 = 16'd0;
                hammer_attack_mul_q24 = 25'd0;
                hammer_decay_mul_q24 = 25'd0;
                hammer_length_samples = 24'd0;
                partial_data = test_data(partial_index);
            end

            default: begin end
        endcase

        partial_valid = preset_valid && !use_legacy_wave &&
                        ({1'b0, partial_index} < partial_count);

        {ratio_q16, level_q15, decay_mul_q24, initial_phase} = partial_data;
    end
endmodule
