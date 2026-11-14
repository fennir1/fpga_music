`timescale 1ns/1ps
// audio_vibrato.v -- 混音后的音高颤音，复用工程中的 sine_rom.v。
// 依据 fennir1/fpga_music main 1221842b6ac31d94b33bcc8d5080b01df2455cc1。
// Verilog-2001；端口和参数名兼容此前的 audio_vibrato。
// 工程须加入一份 sine_rom.v，无须另外提供 .mem/.hex 文件。
//
// 算法：y[n] = x[n-D[n]]，D[n] = BASE_DELAY + DEPTH*sin(LFO_phase)。
// 正弦波是控制读延迟的低频信号，不直接与音频相乘，不是音量颤动。
// 所有混音声部及松键尾音一起受影响。后级可继续连接 audio_gain。
//
// 【控制与时钟】
// clk 接现有50MHz系统时钟；实际样本率由 sample_in_valid 决定。
// SAMPLE_RATE 必须等于音频实际采样率，不是 clk 的频率。
// vibrato_enable 接已同步、消抖的 held：1开启，0关闭。
// 关闭时冻结LFO相位，继续输出音频；保留固定延迟，避免读指针跳回。
// 再开启时从冻结相位继续；不重置音符、包络或音频缓存。
//
// 【波表复用】
// sine_rom 把32位相位映射到16位有符号正弦，取相位高10位查表。
// 此处实例化一份 sine_rom，分两拍查相邻相位点，再用低位相位插值。
// 这样低频LFO不会因1024点地址保持多份音频样本而产生明显台阶。
// 它复用的是模块定义；与 instrument_voice 中的ROM实例互不争用。
// 时序依赖当前仓库 sine_rom 的同步一拍输出接口。
//
// 【调节位置】
// VIBRATO_RATE_MILLIHZ：6000=6Hz，控制摆动速度。
// DEPTH_SAMPLES：延迟摆幅；48kHz、6Hz时，16约为±22音分，24约±33音分。
// 改速度也会改变实际音高摆幅。DEPTH不是音量或音分数值。
// BASE_DELAY_SAMPLES：中心延迟，必须大于DEPTH_SAMPLES。
// 默认16..48样本延迟，约0.33..1ms；初始关闭时为32样本，约0.667ms。
// 音频分数延迟为Q8线性插值，会对高频谐波有一定衰减。
//
// 【参数范围，修改前确认】
// SAMPLE_RATE: 8000..192000；VIBRATO_RATE_MILLIHZ: 1..20000。
// BUFFER_ADDR_BITS: 6..10；DEPTH_SAMPLES: 0..64。
// BASE_DELAY_SAMPLES > DEPTH_SAMPLES。
// BASE_DELAY_SAMPLES + DEPTH_SAMPLES + 1 < 2**BUFFER_ADDR_BITS。
// 本综合文件不使用 $fatal 等仿真系统任务。
//
// 【流接口】
// 每份输入样本只拉高一拍sample_in_valid；必须在sample_in_ready=1时输入。
// 接受样本的沿记为第0拍，第11拍输出；两次接受至少间隔12个clk。
// 50MHz下计算约0.22us，48kHz输入间隔约20.83us，有周期预算余量。
// 忙时收到有效输入会丢弃该样本，置位overrun；复位清除。
// 每个接受的样本都输出一次valid，包括历史不足时输出的零样本。
// 不清零整个RAM，通过有效历史计数避免读出未初始化数据。
// sample_ce/req仍由DAC发送模块直接请求音源，不经过本模块分频。
// 数据与sample_out_valid须一起接后级，不能沿用混音器的mixed_valid。
// 未进行功能仿真或Gowin综合/布局布线。
module audio_vibrato #(
    parameter integer SAMPLE_RATE = 48000,
    parameter integer VIBRATO_RATE_MILLIHZ = 6000, // 【颤音速度】6000=6Hz
    parameter integer DEPTH_SAMPLES = 16,        // 【颤音深度】延迟摆幅
    parameter integer BASE_DELAY_SAMPLES = 32,   // 【中心延迟】须大于深度
    parameter integer BUFFER_ADDR_BITS = 7       // 7 -> 128个16位样本
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire signed [15:0] sample_in,
    input  wire               sample_in_valid,
    input  wire               vibrato_enable,
    output wire               sample_in_ready,
    output reg  signed [15:0] sample_out,
    output reg                sample_out_valid,
    output reg                overrun
);
    localparam integer BUFFER_SIZE = 2**BUFFER_ADDR_BITS;
    localparam [BUFFER_ADDR_BITS:0] BUFFER_COUNT = BUFFER_SIZE;
    localparam [63:0] LFO_NUMERATOR = 64'd4294967296 * VIBRATO_RATE_MILLIHZ;
    localparam [63:0] LFO_DENOMINATOR = 64'd1000 * SAMPLE_RATE;
    localparam [63:0] LFO_STEP_WIDE =
        (LFO_NUMERATOR + LFO_DENOMINATOR/2) / LFO_DENOMINATOR;
    localparam [31:0] LFO_STEP = LFO_STEP_WIDE[31:0];
    localparam signed [15:0] DEPTH_Q8 = DEPTH_SAMPLES * 256;
    localparam signed [31:0] BASE_DELAY_Q8 = BASE_DELAY_SAMPLES * 256;

    localparam [3:0] S_IDLE=0, S_ROM_SECOND=1, S_ROM_DIFF=2,
                     S_LFO_MULT=3, S_LFO_SUM=4, S_DEPTH=5,
                     S_ADDRESS=6, S_READ0=7, S_READ1=8,
                     S_DIFF=9, S_INTERP=10, S_OUTPUT=11;
    reg [3:0] state;
    assign sample_in_ready = rst_n && (state == S_IDLE);
    wire accept_sample = sample_in_valid && sample_in_ready;

    // 相位只在接受一份音频样本时更新；关闭时保持相位和延迟。
    reg [31:0] lfo_phase;
    wire [31:0] next_phase = lfo_phase +
        (vibrato_enable ? LFO_STEP : 32'd0);
    wire [31:0] first_grid_phase = {next_phase[31:22],22'd0};
    reg [31:0] second_grid_phase;
    reg [15:0] lfo_fraction;

    wire lfo_rom_ce = accept_sample || (rst_n && state == S_ROM_SECOND);
    wire [31:0] lfo_rom_phase = accept_sample ?
                               first_grid_phase : second_grid_phase;
    wire signed [15:0] lfo_rom_sample;
    wire lfo_rom_valid;

    sine_rom u_lfo_sine (
        .clk(clk),
        .rst_n(rst_n),
        .sample_ce(lfo_rom_ce),
        .phase(lfo_rom_phase),
        .sample_out(lfo_rom_sample),
        .sample_valid(lfo_rom_valid)
    );

    reg signed [15:0] lfo_first, lfo_value;
    reg signed [16:0] lfo_difference;
    reg signed [33:0] lfo_product;
    wire signed [33:0] lfo_first_wide =
        $signed({{18{lfo_first[15]}},lfo_first});
    wire signed [33:0] lfo_interpolated =
        lfo_first_wide + (lfo_product >>> 16);
    reg signed [31:0] depth_product;
    wire signed [31:0] delay_q8 = BASE_DELAY_Q8 + (depth_product >>> 15);
    wire [BUFFER_ADDR_BITS-1:0] delay_integer =
        delay_q8[BUFFER_ADDR_BITS+7:8];
    wire [BUFFER_ADDR_BITS:0] needed_history = {1'b0,delay_integer} + 1'b1;

    reg signed [15:0] delay_memory [0:BUFFER_SIZE-1];
    reg signed [15:0] memory_q, newer_sample;
    reg [BUFFER_ADDR_BITS-1:0] write_pointer, current_pointer;
    reg [BUFFER_ADDR_BITS-1:0] newer_address, older_address;
    reg [BUFFER_ADDR_BITS:0] history_count, current_history;
    reg history_ok;
    reg [7:0] sample_fraction;
    reg signed [16:0] sample_difference;
    wire signed [16:0] fraction_positive = $signed({9'b0,sample_fraction});
    reg signed [33:0] sample_product;
    wire signed [34:0] newer_wide =
        $signed({{19{newer_sample[15]}},newer_sample});
    wire signed [34:0] product_wide =
        $signed({sample_product[33],sample_product});
    wire signed [34:0] interpolated_sample =
        newer_wide + (product_wide >>> 8);

    // 一个写端口、一个同步读端口；相邻历史样本分两拍读取。
    always @(posedge clk) begin
        if (rst_n) begin
            if (accept_sample) delay_memory[write_pointer] <= sample_in;
            if (state == S_READ0) memory_q <= delay_memory[newer_address];
            else if (state == S_READ1) memory_q <= delay_memory[older_address];
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
            lfo_phase <= 0; second_grid_phase <= 0; lfo_fraction <= 0;
            lfo_first <= 0; lfo_value <= 0;
            lfo_difference <= 0; lfo_product <= 0; depth_product <= 0;
            write_pointer <= 0; current_pointer <= 0;
            newer_address <= 0; older_address <= 0;
            history_count <= 0; current_history <= 0; history_ok <= 0;
            newer_sample <= 0; sample_fraction <= 0;
            sample_difference <= 0; sample_product <= 0;
            sample_out <= 0; sample_out_valid <= 0; overrun <= 0;
        end else begin
            sample_out_valid <= 0;
            if (sample_in_valid && !sample_in_ready) overrun <= 1;
            case (state)
                S_IDLE: begin
                    if (accept_sample) begin
                        current_pointer <= write_pointer;
                        current_history <= history_count;
                        write_pointer <= write_pointer + 1'b1;
                        if (history_count < BUFFER_COUNT)
                            history_count <= history_count + 1'b1;
                        // 此沿ROM接受第一个查询；下一沿接受相邻点查询。
                        lfo_phase <= next_phase;
                        second_grid_phase <= first_grid_phase + 32'h00400000;
                        lfo_fraction <= next_phase[21:6];
                        state <= S_ROM_SECOND;
                    end
                end
                S_ROM_SECOND: begin
                    if (lfo_rom_valid) begin
                        // ROM此时输出第一个查询结果，同时接受第二个查询。
                        lfo_first <= lfo_rom_sample;
                        state <= S_ROM_DIFF;
                    end
                end
                S_ROM_DIFF: begin
                    if (lfo_rom_valid) begin
                        // 此时ROM输出第二点，计算带符号的相邻幅度差。
                        lfo_difference <= $signed({lfo_rom_sample[15],lfo_rom_sample}) -
                                          $signed({lfo_first[15],lfo_first});
                        state <= S_LFO_MULT;
                    end
                end
                S_LFO_MULT: begin
                    lfo_product <= lfo_difference * $signed({1'b0,lfo_fraction});
                    state <= S_LFO_SUM;
                end
                S_LFO_SUM: begin
                    lfo_value <= $signed(lfo_interpolated[15:0]);
                    state <= S_DEPTH;
                end
                S_DEPTH: begin
                    depth_product <= lfo_value * DEPTH_Q8;
                    state <= S_ADDRESS;
                end
                S_ADDRESS: begin
                    newer_address <= current_pointer - delay_integer;
                    older_address <= current_pointer - delay_integer - 1'b1;
                    sample_fraction <= delay_q8[7:0];
                    history_ok <= current_history >= needed_history;
                    state <= S_READ0;
                end
                S_READ0: state <= S_READ1;
                S_READ1: begin
                    newer_sample <= memory_q;
                    state <= S_DIFF;
                end
                S_DIFF: begin
                    sample_difference <= $signed({memory_q[15],memory_q}) -
                                         $signed({newer_sample[15],newer_sample});
                    state <= S_INTERP;
                end
                S_INTERP: begin
                    sample_product <= sample_difference * fraction_positive;
                    state <= S_OUTPUT;
                end
                S_OUTPUT: begin
                    // 相邻样本的凸组合不会超出16位范围；不足1LSB向下取整。
                    if (history_ok) sample_out <= $signed(interpolated_sample[15:0]);
                    else sample_out <= 16'sd0;
                    sample_out_valid <= 1;
                    state <= S_IDLE;
                end
                default: begin
                    state <= S_IDLE;
                    overrun <= 1;
                end
            endcase
        end
    end
endmodule

