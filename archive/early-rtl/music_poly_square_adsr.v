`timescale 1ns/1ps

// Existing single_voice_square applies velocity once; apply only ADSR here.
// Raw sample and envelope both update at sample_ce; multiply on the next clk.
// Pipeline: raw+envelope -> weighted sample -> registered binary summation tree.
module music_poly_square_adsr #(
    parameter integer VOICE_COUNT=4, SAMPLE_RATE=48000,
    parameter integer ATTACK_MS=10, MAX_LEVEL=65535, DECAY_MS=100,
    parameter integer SUSTAIN_LEVEL=40000, RELEASE_MS=150
)(
    input wire clk, rst_n, sample_ce,
    input wire [VOICE_COUNT-1:0] note_gate, note_trigger,
    input wire [VOICE_COUNT*7-1:0] note_ids, velocities,
    output wire [VOICE_COUNT-1:0] voice_active,
    output wire signed [15:0] sample_out,
    output wire sample_valid
);
    localparam integer LEVELS = $clog2(VOICE_COUNT);
    localparam integer SUM_WIDTH = 16+LEVELS;
    wire signed [SUM_WIDTH-1:0] tree [1:2*VOICE_COUNT-1];
    wire [VOICE_COUNT-1:0] weighted_valid;
    wire [LEVELS:0] valid_stage;
    genvar i, level, node;
    generate
        for (i=0; i<VOICE_COUNT; i=i+1) begin : g_voice
            wire [31:0] freq_word;
            wire signed [15:0] raw_sample;
            wire raw_valid, env_valid;
            wire [15:0] env_gain;
            wire [2:0] env_state_unused;
            wire [31:0] phase_unused;
            reg signed [15:0] shaped_sample;
            reg shaped_valid;
            wire signed [16:0] signed_raw = $signed({raw_sample[15],raw_sample});
            wire signed [16:0] signed_gain = $signed({1'b0,env_gain});
            wire signed [32:0] product =
                signed_raw * signed_gain;
            wire signed [32:0] scaled_product = product >>> 16;
            note_to_freq_word u_lut (
                .note_id(note_ids[i*7 +: 7]), .freq_word(freq_word)
            );
            adsr_envelope #(
                .SAMPLE_RATE(SAMPLE_RATE), .ATTACK_MS(ATTACK_MS),
                .MAX_LEVEL(MAX_LEVEL), .DECAY_MS(DECAY_MS),
                .SUSTAIN_LEVEL(SUSTAIN_LEVEL), .RELEASE_MS(RELEASE_MS)
            ) u_env (
                .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
                .note_gate(note_gate[i]), .note_trigger(note_trigger[i]),
                .env_gain(env_gain), .voice_active(voice_active[i]),
                .env_valid(env_valid), .env_state(env_state_unused)
            );
            single_voice_square u_osc (
                .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
                .note_gate(note_gate[i] | voice_active[i]),
                .freq_word(freq_word), .velocity(velocities[i*7 +: 7]),
                .sample_out(raw_sample), .sample_valid(raw_valid), .phase_debug(phase_unused)
            );
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin shaped_sample<=0; shaped_valid<=0; end
                else begin
                    shaped_valid <= raw_valid && env_valid;
                    if (raw_valid && env_valid)
                        shaped_sample <= $signed(scaled_product[15:0]);
                end
            end
            assign weighted_valid[i] = shaped_valid;
            assign tree[VOICE_COUNT+i] = $signed({{LEVELS{shaped_sample[15]}},shaped_sample});
        end
        for (level=0; level<LEVELS; level=level+1) begin : g_level
            reg stage_valid;
            always @(posedge clk or negedge rst_n)
                if (!rst_n) stage_valid<=0;
                else stage_valid<=valid_stage[level];
            assign valid_stage[level+1] = stage_valid;
            for (node=(VOICE_COUNT>>(level+1)); node<(VOICE_COUNT>>level); node=node+1) begin : g_sum
                reg signed [SUM_WIDTH-1:0] sum;
                always @(posedge clk or negedge rst_n)
                    if (!rst_n) sum<=0;
                    else if (valid_stage[level]) sum<=tree[2*node]+tree[2*node+1];
                assign tree[node] = sum;
            end
        end
    endgenerate
    assign valid_stage[0] = &weighted_valid;
    // Fixed divide by total voice count. One held key is quieter than full scale.
    wire signed [SUM_WIDTH-1:0] normalized_mix = $signed(tree[1]) >>> LEVELS;
    assign sample_out = $signed(normalized_mix[15:0]);
    assign sample_valid = valid_stage[LEVELS];
endmodule
