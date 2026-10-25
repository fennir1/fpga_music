`timescale 1ns/1ps
// instrument_voice.v：六种音色的单声部实时音源，Verilog-2001。
// 依赖：sine_rom.v、timbre_presets.v、adsr_envelope.v（各只加入一份）。
//
// 【时钟和样本时序】
// clk是快速工作时钟，建议先用50MHz；sample_ce是同域单周期请求。
// 实际采样率固定48000Hz，与timbre_presets的时间系数一致。
// 每次请求用32个固定槽位轮流计算，接受请求后第209个clk沿输出结果。
// 两次被接受的请求至少间隔210个clk；不支持sample_ce连续每拍为1。
// 50MHz下计算延迟约4.18us，可在一个48kHz采样间隔内完成。
// 这只是周期预算，不代表50MHz布局布线时序已通过。
// sample_ce在busy=1时被丢弃，并置位overrun，直到复位清除。
// 每次接受请求都输出一个样本，包括静音，sample_valid只高一拍。
// 无新结果时sample_out保持，后级只能在sample_valid=1时接收。
// 后续poly模块须使用本模块的统一有效时序，不能沿用旧单拍时序假设。
//
// 【演奏控制】
// note_gate是真实按键状态，不能用voice_active代替。
// note_gate上升沿自动触发；note_trigger允许按住时重新触发。
// note_trigger必须是clk域脉冲；不用时接1'b0，不可悬空。
// 非采样周期的触发会锁存，多次触发合并一次；接受样本时若gate已为0，
// 过期触发被丢弃，与已有ADSR约定一致。
// 新音从零起音，重置相位/包络；抢占旧音可能有跳变，未做交叉淡化。
// timbre_sel在有效新音触发时锁存；切换按钮影响下次新音，不改旧尾音。
// freq_word和velocity在按住时逐样本读取，支持实时音高/力度变化；
// 松开后保留最近的音高、力度，避免上游清零参数而截断尾音。
// custom_brightness每次接受请求时锁存，整个样本的分音用同一亮度。
// 编号5下，按住琴键移动滑杆即可改变音色，不必重按琴键。
// 所有输入须已同步到clk；本模块不做ADC读取或跨时钟传递。
//
// 【六种音色】
// 0方波、1三角波沿用single_voice的波形公式，内部调用已有线性ADSR。
// 2木琴、3清脆钢琴、4管风琴、5灵活音色按配方合成；每个分音
// 有独立相位/自然衰减，另应用配方的起音和松键阻尼。
// 钢琴还包含LFSR伪随机琴槌噪声；其随机序列不等于Python试听序列。
// 木琴松键后继续自然衰减至2.25秒；其他乐器按配方保留松键尾音。
// 新音色不再额外套旧ADSR；本模块已乘velocity，后级不要重复乘。
// 总音量留给混音后的audio_gain，本模块不连接master_volume。
// voice_active表示声部仍有起音/持续音/尾音；分配器须尊重它。
// 无效音色编号6/7触发静音。高于0.45*Fs的分音被抑制，防止混叠回绕。
//
// 【定点运算】
// 包络状态用33位，2^32表示1；乘配方Q24系数后右移24。
// 有符号音频乘无符号增益前先补0；分音求和使用40位有符号数。
// 先宽位相加，再应用配方缩放及力度，最后饱和到16位，避免直接溢出。
// 旧方波/三角波的谐波仍未带限；高音区可能混叠。
// 复位为低有效异步复位，释放应由顶层可靠同步。
// 本文件不负责多声部混音、按钮、音量控制、DAC或整机时钟约束。
module instrument_voice (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_ce,
    input  wire               note_gate,
    input  wire               note_trigger,
    input  wire [31:0]        freq_word,
    input  wire [6:0]         velocity,
    input  wire [2:0]         timbre_sel,
    input  wire [6:0]         custom_brightness,
    output reg  signed [15:0] sample_out,
    output reg                sample_valid,
    output wire               voice_active,
    output wire               busy,
    output reg                overrun
);
    localparam [32:0] ONE = 33'h100000000;
    localparam [37:0] MAX_STEP = 38'd1932735283;
    localparam [4:0] IDLE=0, META=1, ATTACK=2, RELEASE=3,
        HATTACK=4, HDECAY=5, NLP=6, NSLOW=7, NLEVEL=8,
        NDECAY=9, NATTACK=10, BEGIN_SUM=11, PFREQ=12,
        PPHASE=13, PENV=14, PSINE=15, PLEVEL=16, PADD=17,
        APPLY_ATTACK=18, APPLY_RELEASE=19, ADD_NOISE=20,
        MIX_GAIN=21, VELOCITY=22, OUTPUT_SAMPLE=23;

    reg [4:0] state;
    reg gate_previous, trigger_pending;
    reg [2:0] selected_timbre, frame_timbre;
    reg frame_gate, frame_trigger;
    reg [31:0] held_freq, frame_freq, legacy_phase;
    reg [6:0] held_velocity, frame_velocity, frame_brightness;
    reg additive_active, released;
    reg [23:0] sample_age, release_count;
    reg [32:0] attack_remaining, release_gain;
    reg [32:0] hammer_attack_remaining, hammer_envelope;
    reg [31:0] phases [0:31];
    reg [32:0] partial_envelope [0:31];
    reg [4:0] partial_index;
    reg [31:0] partial_step;
    reg partial_enabled;
    reg signed [39:0] accumulator, term, hammer_sample;
    // 先寄存旧波形，隔开三角波力度乘法与后面的包络乘法。
    reg signed [15:0] legacy_sample_latched;
    reg [31:0] noise_lfsr;
    reg signed [31:0] noise_lp, noise_slow;

    wire trigger_now = note_trigger | (note_gate & ~gate_previous);
    wire trigger_available = trigger_now | trigger_pending;
    wire new_note = note_gate && trigger_available;
    wire [2:0] effective_timbre = new_note ? timbre_sel : selected_timbre;
    assign busy = (state != IDLE);
    wire accept_frame = sample_ce && !busy;

    wire preset_valid, use_legacy_wave, partial_valid;
    wire [5:0] partial_count;
    wire [20:0] ratio_q16;
    wire [15:0] level_q15, mix_gain_q15, hammer_level_q15;
    wire [24:0] decay_mul_q24, attack_mul_q24, release_mul_q24;
    wire [31:0] initial_phase;
    wire release_on_gate, hammer_enable;
    wire [23:0] natural_stop_samples, release_tail_samples;
    wire [24:0] hammer_attack_mul_q24, hammer_decay_mul_q24;
    wire [23:0] hammer_length_samples;
    timbre_presets u_presets (
        .timbre_sel(frame_timbre), .partial_index(partial_index),
        .custom_brightness(frame_brightness),
        .preset_valid(preset_valid), .use_legacy_wave(use_legacy_wave),
        .partial_count(partial_count), .partial_valid(partial_valid),
        .ratio_q16(ratio_q16), .level_q15(level_q15),
        .decay_mul_q24(decay_mul_q24), .initial_phase(initial_phase),
        .attack_mul_q24(attack_mul_q24), .release_mul_q24(release_mul_q24),
        .release_on_gate(release_on_gate),
        .natural_stop_samples(natural_stop_samples),
        .release_tail_samples(release_tail_samples), .mix_gain_q15(mix_gain_q15),
        .hammer_enable(hammer_enable), .hammer_level_q15(hammer_level_q15),
        .hammer_attack_mul_q24(hammer_attack_mul_q24),
        .hammer_decay_mul_q24(hammer_decay_mul_q24),
        .hammer_length_samples(hammer_length_samples)
    );

    wire [15:0] legacy_gain;
    wire legacy_active;
    adsr_envelope u_legacy_adsr (
        .clk(clk), .rst_n(rst_n), .sample_ce(accept_frame),
        .note_gate(note_gate && (effective_timbre < 3'd2)),
        .note_trigger(new_note && (effective_timbre < 3'd2)),
        .env_gain(legacy_gain), .voice_active(legacy_active),
        .env_valid(), .env_state()
    );
    assign voice_active = (selected_timbre < 3'd2) ?
                          legacy_active : additive_active;

    // 频率乘法独立成一拍，不能把超范围结果先截成32位再判断。
    wire [52:0] frequency_product = frame_freq * ratio_q16;
    wire [53:0] rounded_frequency = {1'b0,frequency_product} + 54'd32768;
    wire [37:0] scaled_frequency = rounded_frequency[53:16];

    wire [31:0] lookup_phase = frame_trigger ?
        initial_phase : phases[partial_index] + partial_step;
    wire signed [15:0] sine_sample;
    wire sine_valid;
    sine_rom u_sine (
        .clk(clk), .rst_n(rst_n),
        .sample_ce((state == PPHASE) && partial_enabled),
        .phase(lookup_phase), .sample_out(sine_sample), .sample_valid(sine_valid)
    );

    // 原方波、三角波公式；相位在请求被接受时推进一次。
    wire signed [15:0] legacy_amplitude = {1'b0,frame_velocity,8'd0};
    wire signed [15:0] square_sample =
        legacy_phase[31] ? -legacy_amplitude : legacy_amplitude;
    wire signed [16:0] half_ramp =
        $signed({1'b0,legacy_phase[30:15]}) - 17'sd32768;
    wire signed [16:0] triangle_raw = legacy_phase[31] ? -half_ramp : half_ramp;
    wire signed [7:0] positive_velocity = $signed({1'b0,frame_velocity});
    wire signed [24:0] triangle_product = triangle_raw * positive_velocity;
    wire signed [24:0] triangle_scaled = triangle_product >>> 7;
    wire signed [15:0] legacy_sample =
        frame_timbre[0] ? triangle_scaled[15:0] : square_sample;

    // 复用一组包络乘法器，每个状态只执行一次33x25位乘法。
    reg [32:0] env_a;
    reg [24:0] env_b;
    wire [57:0] env_product = env_a * env_b;
    always @* begin
        env_a=33'd0; env_b=25'd0;
        case (state)
            ATTACK: begin env_a=attack_remaining; env_b=attack_mul_q24; end
            RELEASE: begin env_a=release_gain; env_b=release_mul_q24; end
            HATTACK: begin env_a=hammer_attack_remaining; env_b=hammer_attack_mul_q24; end
            HDECAY: begin env_a=hammer_envelope; env_b=hammer_decay_mul_q24; end
            PENV: begin env_a=partial_envelope[partial_index]; env_b=decay_mul_q24; end
            default: begin end
        endcase
    end

    // 音频、噪声滤波和增益逐拍复用同一组有符号乘法逻辑。
    reg signed [39:0] signal_a;
    reg signed [33:0] signal_b;
    wire signed [73:0] signal_product = signal_a * signal_b;
    // 明确截取定点乘法结果，保留符号及所需整数位，避免隐式缩窄。
    wire signed [39:0] product_q7  = signal_product[46:7];
    wire signed [39:0] product_q15 = signal_product[54:15];
    wire signed [39:0] product_q16 = signal_product[55:16];
    wire signed [39:0] product_q31 = signal_product[70:31];
    wire signed [39:0] product_q32 = signal_product[71:32];
    wire signed [32:0] noise_lp_sum =
        $signed({noise_lp[31],noise_lp}) + $signed(signal_product[47:15]);
    wire signed [32:0] noise_slow_sum =
        $signed({noise_slow[31],noise_slow}) + $signed(signal_product[47:15]);
    wire signed [31:0] noise_white = {noise_lfsr[15:0],16'd0};
    always @* begin
        signal_a=40'sd0; signal_b=34'sd0;
        case (state)
            NLP: begin
                signal_a=$signed(noise_white)-$signed(noise_lp);
                signal_b=34'sd11469;
            end
            NSLOW: begin
                signal_a=$signed(noise_lp)-$signed(noise_slow);
                signal_b=34'sd1311;
            end
            NLEVEL: begin
                signal_a=$signed(noise_lp)-$signed(noise_slow);
                signal_b=$signed({1'b0,hammer_level_q15});
            end
            NDECAY: begin
                signal_a=term; signal_b=$signed({1'b0,hammer_envelope});
            end
            NATTACK: begin
                signal_a=term;
                signal_b=$signed({1'b0,(ONE-hammer_attack_remaining)});
            end
            PSINE: begin
                signal_a=$signed(sine_sample);
                signal_b=$signed({1'b0,partial_envelope[partial_index]});
            end
            PLEVEL: begin signal_a=term; signal_b=$signed({1'b0,level_q15}); end
            APPLY_ATTACK: begin
                if (frame_timbre < 3'd2) begin
                    signal_a=$signed(legacy_sample_latched);
                    signal_b=$signed({1'b0,legacy_gain});
                end else begin
                    signal_a=accumulator;
                    signal_b=$signed({1'b0,(ONE-attack_remaining)});
                end
            end
            APPLY_RELEASE: begin
                signal_a=term; signal_b=$signed({1'b0,release_gain});
            end
            MIX_GAIN: begin signal_a=term; signal_b=$signed({1'b0,mix_gain_q15}); end
            VELOCITY: begin
                signal_a=term; signal_b=$signed({1'b0,frame_velocity});
            end
            default: begin end
        endcase
    end

    integer reset_index;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state<=IDLE;
            sample_out<=16'sd0; sample_valid<=1'b0; overrun<=1'b0;
            gate_previous<=1'b0; trigger_pending<=1'b0;
            selected_timbre<=3'd0; frame_timbre<=3'd0;
            frame_gate<=1'b0; frame_trigger<=1'b0;
            held_freq<=32'd0; frame_freq<=32'd0; legacy_phase<=32'd0;
            held_velocity<=7'd0; frame_velocity<=7'd0; frame_brightness<=7'd0;
            additive_active<=1'b0; released<=1'b0;
            sample_age<=24'd0; release_count<=24'd0;
            attack_remaining<=ONE; release_gain<=ONE;
            hammer_attack_remaining<=ONE; hammer_envelope<=ONE;
            partial_index<=5'd0; partial_step<=32'd0; partial_enabled<=1'b0;
            accumulator<=40'sd0; term<=40'sd0; hammer_sample<=40'sd0;
            legacy_sample_latched<=16'sd0;
            noise_lfsr<=32'h1ACEB00C; noise_lp<=32'sd0; noise_slow<=32'sd0;
            for (reset_index=0; reset_index<32; reset_index=reset_index+1) begin
                phases[reset_index]<=32'd0;
                partial_envelope[reset_index]<=33'd0;
            end
        end else begin
            sample_valid<=1'b0;
            gate_previous<=note_gate;
            if (trigger_now) trigger_pending<=1'b1;
            if (sample_ce && busy) overrun<=1'b1;
            if (accept_frame) trigger_pending<=1'b0;

            case (state)
                IDLE: if (accept_frame) begin
                    // 一次锁存演奏参数，计算期间外部变化不影响本样本。
                    frame_gate<=note_gate;
                    frame_trigger<=new_note;
                    frame_timbre<=effective_timbre;
                    frame_freq<=note_gate ? freq_word : held_freq;
                    frame_velocity<=note_gate ? velocity : held_velocity;
                    frame_brightness<=custom_brightness;
                    if (note_gate) begin
                        held_freq<=freq_word;
                        held_velocity<=velocity;
                    end
                    if (new_note) selected_timbre<=timbre_sel;
                    if ((effective_timbre < 3'd2) && (note_gate || legacy_active))
                        legacy_phase<=new_note ? freq_word :
                            legacy_phase+(note_gate ? freq_word : held_freq);
                    else
                        legacy_phase<=32'd0;
                    state<=META;
                end
                META: begin
                    if (use_legacy_wave || !preset_valid) begin
                        additive_active<=1'b0;
                    end else if (frame_trigger) begin
                        additive_active<=1'b1;
                        sample_age<=24'd0;
                        released<=1'b0;
                        release_count<=24'd0;
                        noise_lfsr<=32'h1ACEB00C;
                        noise_lp<=32'sd0; noise_slow<=32'sd0;
                    end else if (additive_active) begin
                        if (sample_age != 24'hFFFFFF)
                            sample_age<=sample_age+1'b1;
                        if ((natural_stop_samples != 0) &&
                            (sample_age >= natural_stop_samples-24'd1))
                            additive_active<=1'b0;
                        if (release_on_gate && !frame_gate) begin
                            released<=1'b1;
                            if (release_count != 24'hFFFFFF)
                                release_count<=release_count+1'b1;
                            if ((release_tail_samples == 0) ||
                                (released && release_count >= release_tail_samples))
                                additive_active<=1'b0;
                        end
                    end
                    state<=ATTACK;
                end
                ATTACK: begin
                    if (frame_trigger) attack_remaining<=ONE;
                    else if (additive_active) attack_remaining<=env_product[56:24];
                    state<=RELEASE;
                end
                RELEASE: begin
                    if (frame_trigger) release_gain<=ONE;
                    else if (additive_active && release_on_gate && !frame_gate)
                        release_gain<=env_product[56:24];
                    state<=HATTACK;
                end
                HATTACK: begin
                    if (frame_trigger) hammer_attack_remaining<=ONE;
                    else if (additive_active && hammer_enable)
                        hammer_attack_remaining<=env_product[56:24];
                    state<=HDECAY;
                end
                HDECAY: begin
                    if (frame_trigger) hammer_envelope<=ONE;
                    else if (additive_active && hammer_enable)
                        hammer_envelope<=env_product[56:24];
                    state<=NLP;
                end
                NLP: begin
                    if (additive_active && hammer_enable &&
                        sample_age < hammer_length_samples) begin
                        noise_lp<=noise_lp_sum[31:0];
                        noise_lfsr<={noise_lfsr[30:0],
                            noise_lfsr[31]^noise_lfsr[21]^noise_lfsr[1]^noise_lfsr[0]};
                    end else noise_lp<=32'sd0;
                    state<=NSLOW;
                end
                NSLOW: begin
                    if (additive_active && hammer_enable &&
                        sample_age < hammer_length_samples)
                        noise_slow<=noise_slow_sum[31:0];
                    else noise_slow<=32'sd0;
                    state<=NLEVEL;
                end
                NLEVEL: begin term<=product_q31; state<=NDECAY; end
                NDECAY: begin term<=product_q32; state<=NATTACK; end
                NATTACK: begin term<=product_q32; state<=BEGIN_SUM; end
                BEGIN_SUM: begin
                    legacy_sample_latched<=legacy_sample;
                    hammer_sample<=(additive_active && hammer_enable &&
                        sample_age < hammer_length_samples) ? term : 40'sd0;
                    accumulator<=40'sd0;
                    partial_index<=5'd0;
                    state<=PFREQ;
                end
                PFREQ: begin
                    partial_step<=scaled_frequency[31:0];
                    partial_enabled<=additive_active && partial_valid &&
                        (scaled_frequency != 0) && (scaled_frequency < MAX_STEP);
                    state<=PPHASE;
                end
                PPHASE: begin
                    if (frame_trigger) phases[partial_index]<=initial_phase;
                    else if (partial_enabled) phases[partial_index]<=lookup_phase;
                    state<=PENV;
                end
                PENV: begin
                    if (frame_trigger) partial_envelope[partial_index]<=ONE;
                    else if (additive_active && partial_valid)
                        partial_envelope[partial_index]<=env_product[56:24];
                    state<=PSINE;
                end
                PSINE: begin
                    term<=partial_enabled ? product_q32 : 40'sd0;
                    state<=PLEVEL;
                end
                PLEVEL: begin term<=product_q15; state<=PADD; end
                PADD: begin
                    accumulator<=accumulator+term;
                    if (partial_index == 5'd31) state<=APPLY_ATTACK;
                    else begin
                        partial_index<=partial_index+1'b1;
                        state<=PFREQ;
                    end
                end
                APPLY_ATTACK: begin
                    if (frame_timbre < 3'd2) term<=product_q16;
                    else term<=additive_active ? product_q32 : 40'sd0;
                    state<=APPLY_RELEASE;
                end
                APPLY_RELEASE: begin
                    if (frame_timbre >= 3'd2) term<=product_q32;
                    state<=ADD_NOISE;
                end
                ADD_NOISE: begin
                    if (frame_timbre >= 3'd2) term<=term+hammer_sample;
                    state<=MIX_GAIN;
                end
                MIX_GAIN: begin term<=product_q15; state<=VELOCITY; end
                VELOCITY: begin
                    if (frame_timbre >= 3'd2) term<=product_q7;
                    state<=OUTPUT_SAMPLE;
                end
                OUTPUT_SAMPLE: begin
                    if (term > 40'sd32767) sample_out<=16'sd32767;
                    else if (term < -40'sd32768) sample_out<=-16'sd32768;
                    else sample_out<=term[15:0];
                    sample_valid<=1'b1;
                    state<=IDLE;
                end
                default: begin
                    state<=IDLE;
                    sample_out<=16'sd0;
                    overrun<=1'b1;
                end
            endcase
        end
    end
endmodule
