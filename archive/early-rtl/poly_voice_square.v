`timescale 1ns/1ps
// poly_voice_square.v：六音色多声部音源及混音，保留原文件名/模块名。
// 每声部实例化一份instrument_voice，默认4声部，独立音高、力度、触发和尾音。
// 依赖：instrument_voice.v、sine_rom.v、timbre_presets.v、adsr_envelope.v。
// 原single_voice.v不再是本模块的依赖；旧文件可先保留用于其他测试工程。
//
// 【时钟、请求和结果】
// clk必须是快速工作时钟，建议50MHz；不能直接用1.536MHz音频位时钟。
// 所有输入须已同步到clk；sample_ce是单周期请求，实际音频采样率为48kHz。
// 一次请求同时启动全部声部；任一声部忙时，整次请求被拒绝，避免部分启动。
// 209个clk后得到单声部结果，再经过log2(VOICE_COUNT)拍混音流水线。
// 默认4声部：总延迟211拍；1/2/4/8/16/32声部分别为209/210/211/212/213/214拍。
// 两次请求至少间隔210拍；计算下一帧时可以继续输出上一帧的混音结果。
// busy只表示单声部计算引擎忙，不包含后面的混音流水线。
// 因此busy=0不等于结果已输出；后级只按sample_valid接收sample_out。
// overrun是粘滞标志：忙时或失配状态下收到请求即置1，复位清除。
// alignment_error是粘滞失配标志：各声部busy或valid不同步时置1。
// 失配后停止启动新帧并屏蔽输出valid，需复位恢复，不拼接不同帧的样本。
// 不要把异步audio_drive.req直接连到sample_ce；顶层须处理跨域及音频缓冲。
//
// 【演奏接口】
// 第v个声部：note_gate[v]、note_trigger[v]、freq_words[v*32 +: 32]、
// velocities[v*7 +: 7]；v从0开始，低位字段对应第0声部。
// note_gate是真实按键状态；note_trigger是在gate不变时启动新音的脉冲。
// 不需显式重触发时，note_trigger必须接全0，不可悬空；gate上升沿也会触发。
// timbre_sel[2:0]是全局的新音默认音色，各声部在触发时分别锁存；
// 切换后旧音/尾音保留原音色，因此过渡期间可同时出现不同音色。
// custom_brightness[6:0]供灵活音色使用，每个样本锁存，可在按住时实时调节。
// voice_active[v]表示该声部仍有持续音或尾音；分配器不可只看note_gate释放。
// voice_active是当前活动状态，不是与最终混音样本对齐的历史状态。
// 本层不做12键到4声部的分配，也不读取按钮、编码器、电位器或ADC。
//
// 【混音规则】
// 先将每个16位有符号样本扩展到16+log2(VOICE_COUNT)位，再用寄存加法树求和，
// 最后算术右移log2(VOICE_COUNT)，即固定除以总声部数，向负无穷取整。
// 不按活动声部数自动放大，所有声部同相满幅也不会溢出。
// 松键后不在混音层强行屏蔽样本，由单声部音源完成尾音。
// instrument_voice已处理力度和包络，后级不要再无意重复乘。
// 总音量仍交给audio_gain，音量旋钮文件改名不会影响这里的音色接口。
//
// 【调试与版本迁移】
// voice_samples_debug按声部打包单音样本，voice_valid_debug对应这些单音样本；
// 它们早于最终混音结果，不能用最终sample_valid猜测单音层的有效时刻。
// voice_busy是各声部忙状态，busy是它们的或。
// 删除旧phases_debug端口：每个新音源有多个分音相位，不再有唯一旧相位。
// 旧top须删除.phases_debug(...)连接，新增下列端口，并将timbre_sel改为3位。
// VOICE_COUNT数学上支持1/2/4/8/16/32；资源、时序须按实际数量单独评估。
// 默认4声部是本版主要集成验证目标，不代表32声部一定能在当前板上放下。
// 这里的综合和周期预算不代替整机布局布线、时钟约束及上板验证。
//
// 顶层实例接口示意（VOICE_COUNT默认为4；所有信号均应使用实际连线）：
// poly_voice_square u_poly (
//     .clk(core_clk), .rst_n(core_rst_n), .sample_ce(sample_request),
//     .note_gate(note_gate), .note_trigger(note_trigger),
//     .freq_words(freq_words), .velocities(velocities),
//     .timbre_sel(timbre_sel), .custom_brightness(custom_brightness),
//     .sample_out(mixed_sample), .sample_valid(mixed_valid),
//     .voice_active(voice_active), .voice_busy(voice_busy),
//     .busy(synth_busy), .overrun(synth_overrun), .alignment_error(synth_error),
//     .voice_samples_debug(), .voice_valid_debug()
// );
module poly_voice_square #(
    parameter integer VOICE_COUNT = 4
) (
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_ce,
    input  wire [VOICE_COUNT-1:0]        note_gate,
    input  wire [VOICE_COUNT-1:0]        note_trigger,
    input  wire [VOICE_COUNT*32-1:0]     freq_words,
    input  wire [VOICE_COUNT*7-1:0]      velocities,
    input  wire [2:0]                   timbre_sel,
    input  wire [6:0]                   custom_brightness,
    output wire signed [15:0]           sample_out,
    output wire                         sample_valid,
    output wire [VOICE_COUNT-1:0]       voice_active,
    output wire [VOICE_COUNT-1:0]       voice_busy,
    output wire                         busy,
    output reg                          overrun,
    output reg                          alignment_error,
    output wire [VOICE_COUNT*16-1:0]    voice_samples_debug,
    output wire [VOICE_COUNT-1:0]       voice_valid_debug
);
    function integer clog2;
        input integer value;
        integer v;
        begin
            v=value-1;
            clog2=0;
            while (v>0) begin
                v=v>>1;
                clog2=clog2+1;
            end
        end
    endfunction

    localparam integer LEVELS=clog2(VOICE_COUNT);
    localparam integer SUM_WIDTH=16+LEVELS;

    wire [VOICE_COUNT-1:0] voice_valid;
    wire [VOICE_COUNT-1:0] voice_overrun;
    wire [LEVELS:0] valid_stage;
    // 多留一个不用的元素，兼容部分仿真器处理单元素线网数组的限制。
    wire signed [SUM_WIDTH-1:0] tree_data [1:2*VOICE_COUNT];
    wire launch_sample;

    assign busy=|voice_busy;
    assign launch_sample=sample_ce && !busy && !alignment_error;
    assign voice_valid_debug=voice_valid;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            overrun<=1'b0;
            alignment_error<=1'b0;
        end else begin
            if ((sample_ce && (busy || alignment_error)) || (|voice_overrun))
                overrun<=1'b1;
            if (((|voice_valid) && !(&voice_valid)) ||
                ((|voice_busy) && !(&voice_busy)))
                alignment_error<=1'b1;
        end
    end

    genvar v;
    generate
        for (v=0; v<VOICE_COUNT; v=v+1) begin : g_voice
            wire signed [15:0] voice_sample;
            instrument_voice u_voice (
                .clk(clk),
                .rst_n(rst_n),
                .sample_ce(launch_sample),
                .note_gate(note_gate[v]),
                .note_trigger(note_trigger[v]),
                .freq_word(freq_words[v*32 +: 32]),
                .velocity(velocities[v*7 +: 7]),
                .timbre_sel(timbre_sel),
                .custom_brightness(custom_brightness),
                .sample_out(voice_sample),
                .sample_valid(voice_valid[v]),
                .voice_active(voice_active[v]),
                .busy(voice_busy[v]),
                .overrun(voice_overrun[v])
            );
            assign voice_samples_debug[v*16 +: 16]=voice_sample;
            assign tree_data[VOICE_COUNT+v]=
                {{LEVELS{voice_sample[15]}},voice_sample};
        end
    endgenerate

    assign valid_stage[0]=(&voice_valid) && !alignment_error;

    genvar level,node;
    generate
        for (level=0; level<LEVELS; level=level+1) begin : g_level
            reg valid_reg;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) valid_reg<=1'b0;
                else valid_reg<=valid_stage[level];
            end
            assign valid_stage[level+1]=valid_reg;

            for (node=(VOICE_COUNT>>(level+1));
                 node<(VOICE_COUNT>>level); node=node+1) begin : g_node
                reg signed [SUM_WIDTH-1:0] sum_reg;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) sum_reg<={SUM_WIDTH{1'b0}};
                    else if (valid_stage[level])
                        sum_reg<=tree_data[2*node]+tree_data[2*node+1];
                end
                assign tree_data[node]=sum_reg;
            end
        end
    endgenerate

    assign sample_out=$signed(tree_data[1]) >>> LEVELS;
    assign sample_valid=valid_stage[LEVELS] && !alignment_error;
`ifndef SYNTHESIS
    initial begin
        if (!(VOICE_COUNT==1 || VOICE_COUNT==2 || VOICE_COUNT==4 ||
              VOICE_COUNT==8 || VOICE_COUNT==16 || VOICE_COUNT==32))
            $fatal(1,"VOICE_COUNT must be 1,2,4,8,16 or 32");
    end
`endif
endmodule
