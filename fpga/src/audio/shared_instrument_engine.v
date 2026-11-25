`timescale 1ns/1ps
// Shared six-timbre engine, Verilog-2001; 1/2/4 independent voice contexts.
// Reduced-width engine: Q28 envelope state, Q16 audio gains, Q19 noise.
// Independent registered frequency, envelope and audio multiplier lanes; trim shares audio.
// Phase+partial envelope contexts use a synchronous 61-bit block-RAM array.
// Small voice metadata and per-voice legacy ADSRs remain separate registers.
// Includes the previously delivered per-timbre Q15 attenuation constants.
// v4: all shared-engine timbres use envelope -> mix -> velocity -> trim.
// Registered frequency, envelope and audio multiplier operands are retained.
// Reuse existing partial-loop states: seven clocks per partial are unchanged.
// Two additional states per voice separate noise multiplication from accumulation.
// Fixed group compute latency: 247 * VOICES_PER_ENGINE clocks after acceptance.
// External ports, pitch arithmetic and scheduling are unchanged. Small quantization error is expected.
// Inputs for ALL slots are captured together at accepted sample_ce.
// Live gate edges/triggers are captured even while computing other slots.
// A trigger after the frame snapshot applies to the next frame, not the current one.
// Busy requests are dropped, overrun sticks until reset. No input backpressure.
// All slots execute 32 partials even when silent: fixed worst-case group latency.
// Outputs voice_samples and sample_valid form one complete frame; no partial-frame valid.
// Use only with the supplied synchronous sine_rom.v (same one-read-edge interface).
module shared_instrument_engine #(parameter integer VOICES_PER_ENGINE=4) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_ce,
    input  wire [VOICES_PER_ENGINE-1:0] note_gate,
    input  wire [VOICES_PER_ENGINE-1:0] note_trigger,
    input  wire [VOICES_PER_ENGINE*32-1:0] freq_words,
    input  wire [VOICES_PER_ENGINE*7-1:0] velocities,
    input  wire [2:0]         timbre_sel,
    input  wire [6:0]         custom_brightness,
    output reg  signed [15:0] sample_out,
    output reg                sample_valid,
    output wire [VOICES_PER_ENGINE-1:0] voice_active,
    output reg [VOICES_PER_ENGINE*16-1:0] voice_samples,
    output wire               busy,
    output reg                overrun
);
    localparam [28:0] ONE = 29'h10000000; // unsigned Q28 unity
    // Q28 protects slow piano tails; Q16 is only used for instantaneous audio gain.
    function [16:0] audio_gain;
        input [28:0] envelope;
        reg [29:0] rounded;
        begin
            rounded = {1'b0,envelope} + 30'd2048;
            audio_gain = rounded[28:12];
        end
    endfunction
    localparam [37:0] MAX_STEP = 38'd1932735283;
    localparam [4:0] IDLE=0, META=1, ATTACK=2, RELEASE=3,
        HATTACK=4, HDECAY=5, NLP=6, NSLOW=7, NLEVEL=8,
        NDECAY=9, NATTACK=10, BEGIN_SUM=11, PFREQ=12,
        PPHASE=13, PENV=14, PSINE=15, PLEVEL=16, PADD=17,
        APPLY_ATTACK=18, APPLY_RELEASE=19, ADD_NOISE=20,
        MIX_GAIN=21, VELOCITY=22, OUTPUT_SAMPLE=23, START_VOICE=24, PFETCH=25,
        TRIM_LOAD=26, TRIM_MULT=27, TRIM_ADD=28, NLP_SUM=29, NSLOW_SUM=30;

    reg [4:0] state;
    reg [2:0] selected_timbre [0:VOICES_PER_ENGINE-1];
    reg [31:0] held_freq [0:VOICES_PER_ENGINE-1];
    reg [31:0] legacy_phase [0:VOICES_PER_ENGINE-1];
    reg [6:0] held_velocity [0:VOICES_PER_ENGINE-1];
    reg  additive_active [0:VOICES_PER_ENGINE-1];
    reg  released [0:VOICES_PER_ENGINE-1];
    reg [23:0] sample_age [0:VOICES_PER_ENGINE-1];
    reg [23:0] release_count [0:VOICES_PER_ENGINE-1];
    reg [28:0] attack_remaining [0:VOICES_PER_ENGINE-1];
    reg [28:0] release_gain [0:VOICES_PER_ENGINE-1];
    reg [28:0] hammer_attack_remaining [0:VOICES_PER_ENGINE-1];
    reg [28:0] hammer_envelope [0:VOICES_PER_ENGINE-1];
    reg [31:0] noise_lfsr [0:VOICES_PER_ENGINE-1];
    reg signed [19:0] noise_lp [0:VOICES_PER_ENGINE-1];
    reg signed [19:0] noise_slow [0:VOICES_PER_ENGINE-1];

    reg [VOICES_PER_ENGINE-1:0] gate_previous, trigger_pending;
    reg [VOICES_PER_ENGINE-1:0] snap_gate, snap_trigger;
    reg [VOICES_PER_ENGINE*32-1:0] snap_freq;
    reg [VOICES_PER_ENGINE*7-1:0] snap_velocity;
    reg [2:0] snap_timbre;
    reg [6:0] snap_brightness;
    reg [1:0] slot;
    reg [2:0] frame_timbre;
    reg frame_gate, frame_trigger;
    reg [31:0] frame_freq;
    reg [6:0] frame_velocity, frame_brightness;

    reg [4:0] partial_index;
    localparam integer PART_ADDR_W = 5 + ((VOICES_PER_ENGINE==4) ? 2 : (VOICES_PER_ENGINE==2) ? 1 : 0);
    // No reset on RAM. A note trigger initializes all 32 slots before use.
    reg [60:0] partial_ram [0:VOICES_PER_ENGINE*32-1] /* synthesis syn_ramstyle="block_ram" */;
    reg [60:0] partial_q;
    reg [28:0] partial_env_current;
    wire [6:0] full_partial_address = {slot, partial_index};
    wire [PART_ADDR_W-1:0] partial_address = full_partial_address[PART_ADDR_W-1:0];
    localparam [1:0] LAST_SLOT = (VOICES_PER_ENGINE==4) ? 2'd3 : (VOICES_PER_ENGINE==2) ? 2'd1 : 2'd0;
    wire [31:0] phase_previous = partial_q[60:29];
    wire [28:0] envelope_previous = partial_q[28:0];
    reg [31:0] partial_step;
    reg partial_enabled;
    // Current preset sum + hammer bound is 182761 (<2^18): 19 signed bits suffice.
    // Recheck verification/check_ranges.py when changing the preset amplitude table.
    reg signed [18:0] accumulator, term, hammer_sample;
    // Unscaled square/triangle: signed 17 bits preserve both -32768 and +32768.
    // Velocity is applied once, at the common VELOCITY stage after mix gain.
    reg signed [16:0] legacy_wave_latched;

    wire [VOICES_PER_ENGINE-1:0] trigger_now = note_trigger | (note_gate & ~gate_previous);
    wire new_note = snap_gate[slot] && snap_trigger[slot];
    wire [2:0] effective_timbre = new_note ? snap_timbre : selected_timbre[slot];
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

    wire [VOICES_PER_ENGINE*16-1:0] legacy_gains;
    wire [VOICES_PER_ENGINE-1:0] legacy_actives;
    wire [15:0] legacy_gain = legacy_gains[slot*16 +: 16];
    wire legacy_active = legacy_actives[slot];
    genvar ad;
    generate for (ad=0; ad<VOICES_PER_ENGINE; ad=ad+1) begin : g_adsr
        wire legacy_selected = (snap_trigger[ad] ? snap_timbre : selected_timbre[ad]) < 3'd2;
        adsr_envelope u_legacy_adsr (
            .clk(clk), .rst_n(rst_n),
            .sample_ce((state==START_VOICE) && (slot==ad)),
            .note_gate(snap_gate[ad] && legacy_selected),
            .note_trigger((state==START_VOICE) && (slot==ad) && snap_trigger[ad] && legacy_selected),
            .env_gain(legacy_gains[ad*16 +: 16]), .voice_active(legacy_actives[ad]),
            .env_valid(), .env_state()
        );
        assign voice_active[ad] = (selected_timbre[ad] < 3'd2) ? legacy_actives[ad] : additive_active[ad];
    end endgenerate

    // 频率乘法独立成一拍，不能把超范围结果先截成32位再判断。
    reg [31:0] frequency_a;
    reg [20:0] frequency_b;
    wire [52:0] frequency_product = frequency_a * frequency_b;
    // The preset decode and slot selection end at these input registers.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            frequency_a <= 32'd0;
            frequency_b <= 21'd0;
        end else if (state == PFETCH) begin
            frequency_a <= frame_freq;
            frequency_b <= ratio_q16;
        end
    end
    wire [53:0] rounded_frequency = {1'b0,frequency_product} + 54'd32768;
    wire [37:0] scaled_frequency = rounded_frequency[53:16];

    wire [31:0] lookup_phase = frame_trigger ?
        initial_phase : phase_previous + partial_step;
    wire signed [15:0] sine_sample;
    wire sine_valid;
    sine_rom u_sine (
        .clk(clk), .rst_n(rst_n),
        .sample_ce((state == PPHASE) && partial_enabled),
        .phase(lookup_phase), .sample_out(sine_sample), .sample_valid(sine_valid)
    );

    // Unit-amplitude basic waves. Keep 17 bits until after envelope processing:
    // triangle_raw can be +32768, which must not wrap to -32768 at 16 bits.
    // The 32768 peak keeps the old scale: 32768 * velocity / 128 = 256*velocity.
    wire signed [16:0] square_raw =
        legacy_phase[slot][31] ? -17'sd32768 : 17'sd32768;
    wire signed [16:0] half_ramp =
        $signed({1'b0,legacy_phase[slot][30:15]}) - 17'sd32768;
    wire signed [16:0] triangle_raw = legacy_phase[slot][31] ? -half_ramp : half_ramp;
    wire signed [16:0] legacy_wave_raw = frame_timbre[0] ? triangle_raw : square_raw;

    // Q28 state x unchanged Q24 decay coefficient; never quantize decay coefficients to Q16.
    reg [28:0] env_a;
    reg [24:0] env_b;
    wire [53:0] env_product = env_a * env_b;
    // Prepare each independent envelope operation on its preceding edge.
    // PPHASE is available for envelope operands while the sine ROM is queried.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            env_a <= 29'd0;
            env_b <= 25'd0;
        end else begin
            case (state)
                META: begin env_a<=attack_remaining[slot]; env_b<=attack_mul_q24; end
                ATTACK: begin env_a<=release_gain[slot]; env_b<=release_mul_q24; end
                RELEASE: begin env_a<=hammer_attack_remaining[slot]; env_b<=hammer_attack_mul_q24; end
                HATTACK: begin env_a<=hammer_envelope[slot]; env_b<=hammer_decay_mul_q24; end
                PPHASE: begin env_a<=envelope_previous; env_b<=decay_mul_q24; end
                default: begin end
            endcase
        end
    end

    // One signed 21x18 multiplier: Q19 noise differences need 21 bits;
    // positive unity in Q16 needs 17 magnitude bits plus a sign bit.
    reg signed [20:0] signal_a;
    reg signed [17:0] signal_b;
    wire signed [38:0] signal_product = signal_a * signal_b;
    wire signed [18:0] product_q7  = signal_product[25:7];
    wire signed [18:0] product_q15 = signal_product[33:15];
    wire signed [18:0] product_q16 = signal_product[34:16];
    wire signed [18:0] product_q19 = signal_product[37:19];
    reg signed [20:0] noise_delta;
    wire signed [20:0] noise_lp_sum =
        $signed({noise_lp[slot][19],noise_lp[slot]}) + noise_delta;
    wire signed [20:0] noise_slow_sum =
        $signed({noise_slow[slot][19],noise_slow[slot]}) + noise_delta;
    wire signed [19:0] noise_white = {noise_lfsr[slot][15:0],4'd0};
    wire noise_enabled = additive_active[slot] && hammer_enable &&
                         (sample_age[slot] < hammer_length_samples);
    wire signed [19:0] noise_lp_next = noise_enabled ? noise_lp_sum[19:0] : 20'sd0;
    wire signed [19:0] noise_slow_next = noise_enabled ? noise_slow_sum[19:0] : 20'sd0;
    wire [28:0] partial_env_next = frame_trigger ? ONE : env_product[52:24];
    // Each generator supplies an unscaled wave and its own envelope coefficient.
    // Basic-wave ADSR already contains release; its second envelope stage is unity.
    // A zero additive envelope silences inactive/invalid presets before the shared chain.
    wire [16:0] voice_envelope_gain = (frame_timbre < 3'd2) ? {1'b0,legacy_gain} :
        (additive_active[slot] ? audio_gain(ONE-attack_remaining[slot]) : 17'd0);
    wire [16:0] voice_release_gain = (frame_timbre < 3'd2) ? 17'd65536 :
        audio_gain(release_gain[slot]);
    wire signed [18:0] enveloped_sample = product_q16;
    // hammer_sample is zero for presets without hammer noise, including basic waves.
    wire signed [18:0] noise_added = term + hammer_sample;

    // Audio multiplier inputs are registers, not a combinational state/slot mux.
    // Forward dependent products directly into the next operation's input reg.
    // This is one multiplication per cycle, never two cascaded multipliers.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            signal_a <= 21'sd0;
            signal_b <= 18'sd0;
        end else begin
            case (state)
                HDECAY: begin
                    signal_a <= $signed(noise_white) - $signed(noise_lp[slot]);
                    signal_b <= 18'sd11469;
                end
                NLP_SUM: begin
                    // Use the just-computed Q19 low-pass state.
                    signal_a <= $signed(noise_lp_next) - $signed(noise_slow[slot]);
                    signal_b <= 18'sd1311;
                end
                NSLOW_SUM: begin
                    signal_a <= $signed(noise_lp[slot]) - $signed(noise_slow_next);
                    signal_b <= $signed({2'b0,hammer_level_q15});
                end
                NLEVEL: begin
                    signal_a <= $signed({{2{product_q19[18]}},product_q19});
                    signal_b <= $signed({1'b0,audio_gain(hammer_envelope[slot])});
                end
                NDECAY: begin
                    signal_a <= $signed({{2{product_q16[18]}},product_q16});
                    signal_b <= $signed({1'b0,audio_gain(ONE-hammer_attack_remaining[slot])});
                end
                PENV: begin
                    // Sine data is already registered by the PPHASE edge.
                    // Bypass partial_env_current's same-edge NBA, using its next value.
                    signal_a <= $signed({{5{sine_sample[15]}},sine_sample});
                    signal_b <= $signed({1'b0,audio_gain(partial_env_next)});
                end
                PSINE: begin
                    signal_a <= partial_enabled ? $signed({{2{product_q16[18]}},product_q16}) : 21'sd0;
                    signal_b <= $signed({2'b0,level_q15});
                end
                PADD: if (partial_index == 5'd31) begin
                    // Select only the waveform; all timbres then use the same gain stages.
                    if (frame_timbre < 3'd2)
                        signal_a <= $signed({{4{legacy_wave_latched[16]}},legacy_wave_latched});
                    else
                        signal_a <= $signed({{2{accumulator[18]}},accumulator}) +
                                    $signed({{2{term[18]}},term});
                    signal_b <= $signed({1'b0,voice_envelope_gain});
                end
                APPLY_ATTACK: begin
                    signal_a <= $signed({{2{enveloped_sample[18]}},enveloped_sample});
                    signal_b <= $signed({1'b0,voice_release_gain});
                end
                ADD_NOISE: begin
                    signal_a <= $signed({{2{noise_added[18]}},noise_added});
                    signal_b <= $signed({2'b0,mix_gain_q15});
                end
                MIX_GAIN: begin
                    signal_a <= $signed({{2{product_q15[18]}},product_q15});
                    signal_b <= $signed({11'd0,frame_velocity});
                end
                TRIM_LOAD: begin
                    signal_a <= $signed({{2{term[18]}},term});
                    signal_b <= $signed({timbre_trim[16],timbre_trim});
                end
                default: begin end
            endcase
        end
    end

    // Per-timbre attenuation, Q15. Reference: full envelope, brightness=96.
    // Analytic RMS estimate; does not cancel natural decay or guarantee equal loudness.
    // 每声部独立补偿，Q15格式：32768表示1倍。
    // 参考条件：C4、力度96、亮度96、起音后前200ms。
    // 以原来RMS最大的灵活音色为基准，其余音色只提高。
    reg signed [16:0] timbre_trim;

    always @* begin
        case (frame_timbre)
            3'd0: timbre_trim = 17'sd8296;   // 方波
            3'd1: timbre_trim = 17'sd14377;  // 三角波
            3'd2: timbre_trim = 17'sd16302;  // 木琴
            3'd3: timbre_trim = 17'sd47805;  // 钢琴
            3'd4: timbre_trim = 17'sd16545;  // 管风琴
            3'd5: timbre_trim = 17'sd22093;  // 灵活音色：基准不变
            3'd6: timbre_trim = 17'sd32768; // unity trim for 32-partial test
            default: timbre_trim = 17'sd0;
        endcase
    end
    // Trim also uses the common lane: 19-bit voice x signed 17-bit Q15 trim.
    // Retain both output registers to preserve the external latency.
    reg signed [35:0] trim_product;
    reg signed [35:0] trimmed_product;
    wire signed [35:0] trimmed_sample = trimmed_product >>> 15;

    // One synchronous read and one synchronous write port; no bulk reset.
    // PFETCH(read RAM + latch frequency) -> PFREQ(frequency product)
    // -> PPHASE(query sine + latch envelope) -> PENV(write RAM + latch audio)
    // -> PSINE(envelope product + latch level operands) -> PLEVEL -> PADD.
    // Sine data appears after PPHASE and is captured at PENV. No extra partial state.
    always @(posedge clk) begin
        if (rst_n && state==PFETCH)
            partial_q <= partial_ram[partial_address];
        if (rst_n && state==PENV && (frame_trigger || (additive_active[slot] && partial_valid)))
            partial_ram[partial_address] <= {
                frame_trigger ? initial_phase : (partial_enabled ? lookup_phase : phase_previous),
                frame_trigger ? ONE : env_product[52:24]
            };
    end

    integer reset_index;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            trim_product<=0; trimmed_product<=0;
            state<=IDLE;
            sample_out<=16'sd0; sample_valid<=1'b0; overrun<=1'b0;
            gate_previous<={VOICES_PER_ENGINE{1'b0}};
            trigger_pending<={VOICES_PER_ENGINE{1'b0}};
             frame_timbre<=3'd0;
            frame_gate<=1'b0; frame_trigger<=1'b0;
             frame_freq<=32'd0;
             frame_velocity<=7'd0; frame_brightness<=7'd0;

            partial_env_current<=29'd0;
            partial_index<=5'd0; partial_step<=32'd0; partial_enabled<=1'b0;
            accumulator<=19'sd0; term<=19'sd0; hammer_sample<=19'sd0;
            legacy_wave_latched<=17'sd0;
            noise_delta<=21'sd0;

            slot<=0; snap_gate<=0; snap_trigger<=0; snap_freq<=0;
            snap_velocity<=0; snap_timbre<=0; snap_brightness<=0; voice_samples<=0;
            for (reset_index=0; reset_index<VOICES_PER_ENGINE; reset_index=reset_index+1) begin
                selected_timbre[reset_index]<=3'd0;
                held_freq[reset_index]<=32'd0;
                legacy_phase[reset_index]<=32'd0;
                held_velocity[reset_index]<=7'd0;
                additive_active[reset_index]<=1'b0;
                released[reset_index]<=1'b0;
                sample_age[reset_index]<=24'd0;
                release_count[reset_index]<=24'd0;
                attack_remaining[reset_index]<=ONE;
                release_gain[reset_index]<=ONE;
                hammer_attack_remaining[reset_index]<=ONE;
                hammer_envelope[reset_index]<=ONE;
                noise_lfsr[reset_index]<=32'h1ACEB00C;
                noise_lp[reset_index]<=20'sd0;
                noise_slow[reset_index]<=20'sd0;
            end
        end else begin
            sample_valid<=1'b0;
            gate_previous<=note_gate;
            trigger_pending <= trigger_pending | trigger_now;
            if (sample_ce && busy) overrun<=1'b1;
            if (accept_frame) begin
                snap_gate <= note_gate;
                snap_trigger <= (trigger_pending | trigger_now) & note_gate;
                snap_freq <= freq_words; snap_velocity <= velocities;
                snap_timbre <= timbre_sel; snap_brightness <= custom_brightness;
                trigger_pending <= 0;
            end

            case (state)
                IDLE: if (accept_frame) begin
                    slot<=0; state<=START_VOICE;
                end
                START_VOICE: begin
                    // 一次锁存演奏参数，计算期间外部变化不影响本样本。
                    frame_gate<=snap_gate[slot];
                    frame_trigger<=new_note;
                    frame_timbre<=effective_timbre;
                    frame_freq<=snap_gate[slot] ? snap_freq[slot*32 +: 32] : held_freq[slot];
                    frame_velocity<=snap_gate[slot] ? snap_velocity[slot*7 +: 7] : held_velocity[slot];
                    frame_brightness<=snap_brightness;
                    if (snap_gate[slot]) begin
                        held_freq[slot]<=snap_freq[slot*32 +: 32];
                        held_velocity[slot]<=snap_velocity[slot*7 +: 7];
                    end
                    if (new_note) selected_timbre[slot]<=snap_timbre;
                    if ((effective_timbre < 3'd2) && (snap_gate[slot] || legacy_active))
                        legacy_phase[slot]<=new_note ? snap_freq[slot*32 +: 32] :
                            legacy_phase[slot]+(snap_gate[slot] ? snap_freq[slot*32 +: 32] : held_freq[slot]);
                    else
                        legacy_phase[slot]<=32'd0;
                    state<=META;
                end
                META: begin
                    if (use_legacy_wave || !preset_valid) begin
                        additive_active[slot]<=1'b0;
                    end else if (frame_trigger) begin
                        additive_active[slot]<=1'b1;
                        sample_age[slot]<=24'd0;
                        released[slot]<=1'b0;
                        release_count[slot]<=24'd0;
                        noise_lfsr[slot]<=32'h1ACEB00C;
                        noise_lp[slot]<=20'sd0; noise_slow[slot]<=20'sd0;
                    end else if (additive_active[slot]) begin
                        if (sample_age[slot] != 24'hFFFFFF)
                            sample_age[slot]<=sample_age[slot]+1'b1;
                        if ((natural_stop_samples != 0) &&
                            (sample_age[slot] >= natural_stop_samples-24'd1))
                            additive_active[slot]<=1'b0;
                        if (release_on_gate && !frame_gate) begin
                            released[slot]<=1'b1;
                            if (release_count[slot] != 24'hFFFFFF)
                                release_count[slot]<=release_count[slot]+1'b1;
                            if ((release_tail_samples == 0) ||
                                (released[slot] && release_count[slot] >= release_tail_samples))
                                additive_active[slot]<=1'b0;
                        end
                    end
                    state<=ATTACK;
                end
                ATTACK: begin
                    if (frame_trigger) attack_remaining[slot]<=ONE;
                    else if (additive_active[slot]) attack_remaining[slot]<=env_product[52:24];
                    state<=RELEASE;
                end
                RELEASE: begin
                    if (frame_trigger) release_gain[slot]<=ONE;
                    else if (additive_active[slot] && release_on_gate && !frame_gate)
                        release_gain[slot]<=env_product[52:24];
                    state<=HATTACK;
                end
                HATTACK: begin
                    if (frame_trigger) hammer_attack_remaining[slot]<=ONE;
                    else if (additive_active[slot] && hammer_enable)
                        hammer_attack_remaining[slot]<=env_product[52:24];
                    state<=HDECAY;
                end
                HDECAY: begin
                    if (frame_trigger) hammer_envelope[slot]<=ONE;
                    else if (additive_active[slot] && hammer_enable)
                        hammer_envelope[slot]<=env_product[52:24];
                    state<=NLP;
                end
                NLP: begin
                    noise_delta <= $signed(signal_product[35:15]);
                    state <= NLP_SUM;
                end
                NLP_SUM: begin
                    noise_lp[slot] <= noise_lp_next;
                    if (noise_enabled)
                        noise_lfsr[slot]<={noise_lfsr[slot][30:0],
                            noise_lfsr[slot][31]^noise_lfsr[slot][21]^noise_lfsr[slot][1]^noise_lfsr[slot][0]};
                    state <= NSLOW;
                end
                NSLOW: begin
                    noise_delta <= $signed(signal_product[35:15]);
                    state <= NSLOW_SUM;
                end
                NSLOW_SUM: begin
                    noise_slow[slot] <= noise_slow_next;
                    state <= NLEVEL;
                end
                NLEVEL: begin term<=product_q19; state<=NDECAY; end
                NDECAY: begin term<=product_q16; state<=NATTACK; end
                NATTACK: begin term<=product_q16; state<=BEGIN_SUM; end
                BEGIN_SUM: begin
                    legacy_wave_latched<=legacy_wave_raw;
                    hammer_sample<=(additive_active[slot] && hammer_enable &&
                        sample_age[slot] < hammer_length_samples) ? term : 19'sd0;
                    accumulator<=19'sd0;
                    partial_index<=5'd0;
                    state<=PFETCH;
                end
                PFETCH: state<=PFREQ;
                PFREQ: begin
                    partial_step<=scaled_frequency[31:0];
                    partial_enabled<=additive_active[slot] && partial_valid &&
                        (scaled_frequency != 0) && (scaled_frequency < MAX_STEP);
                    state<=PPHASE;
                end
                PPHASE: state<=PENV;
                PENV: begin
                    partial_env_current <= partial_env_next;
                    state<=PSINE;
                end
                PSINE: begin
                    term<=partial_enabled ? product_q16 : 19'sd0;
                    state<=PLEVEL;
                end
                PLEVEL: begin term<=product_q15; state<=PADD; end
                PADD: begin
                    accumulator<=accumulator+term;
                    if (partial_index == 5'd31) state<=APPLY_ATTACK;
                    else begin
                        partial_index<=partial_index+1'b1;
                        state<=PFETCH;
                    end
                end
                APPLY_ATTACK: begin
                    term <= enveloped_sample;
                    state<=APPLY_RELEASE;
                end
                APPLY_RELEASE: begin
                    term<=product_q16;
                    state<=ADD_NOISE;
                end
                ADD_NOISE: begin
                    term<=noise_added;
                    state<=MIX_GAIN;
                end
                MIX_GAIN: begin term<=product_q15; state<=VELOCITY; end
                VELOCITY: begin
                    term<=product_q7; // One common velocity application for every timbre.
                    state<=TRIM_LOAD;
                end
                TRIM_LOAD: begin
                    state<=TRIM_MULT;
                end
                TRIM_MULT: begin
                    trim_product<=signal_product[35:0];
                    state<=TRIM_ADD;
                end
                TRIM_ADD: begin
                    trimmed_product <= trim_product;
                    state<=OUTPUT_SAMPLE;
                end
                OUTPUT_SAMPLE: begin
                    sample_out <= (trimmed_sample > 36'sd32767) ? 16'sd32767 :
                        (trimmed_sample < -36'sd32768) ? -16'sd32768 : trimmed_sample[15:0];
                    if (trimmed_sample > 36'sd32767) voice_samples[slot*16 +: 16]<=16'sd32767;
                    else if (trimmed_sample < -36'sd32768) voice_samples[slot*16 +: 16]<=-16'sd32768;
                    else voice_samples[slot*16 +: 16]<=trimmed_sample[15:0];
                    if (slot == LAST_SLOT) begin
                        sample_valid<=1'b1;
                        state<=IDLE;
                    end else begin
                        slot<=slot+1'b1;
                        state<=START_VOICE;
                    end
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


