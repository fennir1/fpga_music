`timescale 1ns/1ps
// 多声部音色引擎：在队友原 poly_voice_square 基础上增加音色选择。
// 为方便替换原文件，保留文件名和模块名 poly_voice_square。
// 本次仅替换内部单音发生器、增加 timbre_sel；混音与有效标志流水线保持原逻辑。
//
// 【输入与输出】
// VOICE_COUNT 支持 1/2/4/8/16/32，默认4；各声部可分别设置音高、力度和发声状态。
// timbre_sel 为全局音色选择：0方波，1三角波；所有声部使用相同音色。
// 切换音色在下一个 sample_ce 有效沿被单音发生器采纳，不重置相位。
// 所有输入必须已同步到 clk，并在有效采样沿前稳定；本层不处理跨时钟传递。
// sample_ce 是采样使能，不是独立时钟；可接 audio_drive.req（须共用工作时钟）。
// 输出为16位有符号混音样本，用 sample_valid 通知后级接收新结果。
//
// 【数据排列】
// 第v个声部：note_gate[v]、freq_words[v*32 +: 32]、velocities[v*7 +: 7]。
// 调试输出同样按声部从低位到高位排列；它们来自单音层，早于最终混音输出。
//
// 【混音与延迟】
// 先符号扩展，再用带寄存器的二叉加法树求和，最后固定除以 VOICE_COUNT。
// 混音树有 log2(VOICE_COUNT) 级，每级增加一个 clk 周期，valid 同步延迟。
// 默认4声部：单音样本产生后，再经过2个 clk 周期得到对应混音样本。
// 连续 sample_ce 可连续产生样本；valid 连续为1表示每拍都有有效结果。
// 只有1个声部时无加法流水级，输出直接使用该单音发生器的样本与valid。
// 部分声部静音时仍除以总声部数，不根据活动声部数自动放大。
//
// 【工程对接】
// 工程需同时加入 single_voice.v；原 single_voice_square.v 不是本模块的依赖。
// 旧顶层实例化时新增 .timbre_sel(...)；暂未接按钮时可先固定接 1'b0。
// 本模块不包含声部分配、ADSR、按钮或传感器读取、跨时钟传递及DAC发送。
// 目前松手仍在采样沿直接静音；ADSR尾音由后续独立集成任务处理。
// 这里只检查功能与单模块综合，整机布局布线、时序约束和上板仍需后续验证。
module poly_voice_square #(
    parameter integer VOICE_COUNT = 4
) (
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_ce,
    input  wire [VOICE_COUNT-1:0]        note_gate,
    input  wire [VOICE_COUNT*32-1:0]     freq_words,
    input  wire [VOICE_COUNT*7-1:0]      velocities,
    input  wire                         timbre_sel,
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
    // 额外预留一个不参与运算的节点，避免部分仿真器处理单元素线网数组时报错。
    // 有效节点仍为1到2*VOICE_COUNT-1；综合时未使用节点会被移除。
    wire signed [SUM_WIDTH-1:0] tree_data [1:2*VOICE_COUNT];
    wire [LEVELS:0] valid_stage;

    genvar v;
    generate
        for (v = 0; v < VOICE_COUNT; v = v + 1) begin : g_voice
            wire signed [15:0] voice_sample;
            single_voice u_voice (
                .clk(clk),
                .rst_n(rst_n),
                .sample_ce(sample_ce),
                .note_gate(note_gate[v]),
                .freq_word(freq_words[v*32 +: 32]),
                .velocity(velocities[v*7 +: 7]),
                .timbre_sel(timbre_sel),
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

