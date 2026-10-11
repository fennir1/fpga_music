`timescale 1ns/1ps
// 多声部方波引擎：复用原 single_voice_square，不包含按键分配和 DAC 发送。
// 所有控制输入均须已同步到 clk，并在 sample_ce 有效沿前稳定。
// VOICE_COUNT 支持 1/2/4/8/16/32；默认 4。
module poly_voice_square #(
    parameter integer VOICE_COUNT = 4
) (
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_ce,
    input  wire [VOICE_COUNT-1:0]        note_gate,
    input  wire [VOICE_COUNT*32-1:0]     freq_words,
    input  wire [VOICE_COUNT*7-1:0]      velocities,
    output wire signed [15:0]           sample_out,
    output wire                         sample_valid,
    output wire [VOICE_COUNT*16-1:0]    voice_samples_debug,
    output wire [VOICE_COUNT*32-1:0]    phases_debug
);
    function integer clog2;
        input integer value;
        integer v;
        begin
            v = value - 1;
            clog2 = 0;
            while (v > 0) begin
                v = v >> 1;
                clog2 = clog2 + 1;
            end
        end
    endfunction

    localparam integer LEVELS = clog2(VOICE_COUNT);
    localparam integer SUM_WIDTH = 16 + LEVELS;

    wire [VOICE_COUNT-1:0] voice_valid;
    // 二叉树根节点为 1，叶节点编号为 VOICE_COUNT .. 2*VOICE_COUNT-1。
    wire signed [SUM_WIDTH-1:0] tree_data [1:2*VOICE_COUNT-1];
    wire [LEVELS:0] valid_stage;

    genvar v;
    generate
        for (v = 0; v < VOICE_COUNT; v = v + 1) begin : g_voice
            wire signed [15:0] voice_sample;
            single_voice_square u_voice (
                .clk(clk),
                .rst_n(rst_n),
                .sample_ce(sample_ce),
                .note_gate(note_gate[v]),
                .freq_word(freq_words[v*32 +: 32]),
                .velocity(velocities[v*7 +: 7]),
                .sample_out(voice_sample),
                .sample_valid(voice_valid[v]),
                .phase_debug(phases_debug[v*32 +: 32])
            );
            assign voice_samples_debug[v*16 +: 16] = voice_sample;
            // 必须先符号扩展再相加，不能直接用 16 位结果累加。
            assign tree_data[VOICE_COUNT+v] =
                {{LEVELS{voice_sample[15]}}, voice_sample};
        end
    endgenerate

    assign valid_stage[0] = &voice_valid;

    genvar level, node;
    generate
        for (level = 0; level < LEVELS; level = level + 1) begin : g_level
            reg valid_reg;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    valid_reg <= 1'b0;
                else
                    valid_reg <= valid_stage[level];
            end
            assign valid_stage[level+1] = valid_reg;

            for (node = (VOICE_COUNT >> (level+1));
                 node < (VOICE_COUNT >> level); node = node + 1) begin : g_node
                reg signed [SUM_WIDTH-1:0] sum_reg;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)
                        sum_reg <= {SUM_WIDTH{1'b0}};
                    else if (valid_stage[level])
                        sum_reg <= tree_data[2*node] + tree_data[2*node+1];
                end
                assign tree_data[node] = sum_reg;
            end
        end
    endgenerate

    // 固定除以声部数，所有声部最大同相输出也不会溢出。
    // 1 个声部工作时也按总声部数缩放；不随活动声部数自动改变增益。
    assign sample_out = $signed(tree_data[1]) >>> LEVELS;
    assign sample_valid = valid_stage[LEVELS];
endmodule
