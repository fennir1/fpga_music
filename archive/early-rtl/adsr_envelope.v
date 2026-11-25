`timescale 1ns / 1ps

// 独立、逐采样更新的线性 ADSR 包络，Verilog-2001。
// 每个声部各实例化一份；本模块只生成增益，不生成波形、不执行混音。
//
// ====================== 用户主要修改这里 ======================
module adsr_envelope #(
    parameter integer SAMPLE_RATE   = 48000, // 实际音频采样率，单位 Hz
    parameter integer ATTACK_MS     = 10,    // [A] 上升时间：0 -> MAX_LEVEL，毫秒
    parameter integer MAX_LEVEL     = 65535, // [峰值] 包络最大值，0..65535
    parameter integer DECAY_MS      = 100,   // [D] 下降时间：MAX_LEVEL -> SUSTAIN_LEVEL
    parameter integer SUSTAIN_LEVEL = 40000, // [S] 平稳/保持值，0..MAX_LEVEL
    parameter integer RELEASE_MS    = 150    // [R] 松开后的释放时间：当前值 -> 0
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,    // 采样使能；不是时钟。每个样本一个 clk 周期脉冲
    input  wire        note_gate,    // 1=按住；0=松开；必须已同步到 clk
    input  wire        note_trigger, // 新音重触发脉冲；不需要时接 1'b0
    output reg  [15:0] env_gain,     // 无符号增益；乘采样后除以 65536
    output wire        voice_active,// Release 未结束时仍为 1
    output reg         env_valid,   // env_gain 更新标志，与更新后的值同周期有效
    output reg  [2:0]  env_state    // 0静音、1上升、2下降、3保持、4释放
);
// =============================================================
// 参数约束：SAMPLE_RATE > 0；时间 >= 0；0 <= SUSTAIN_LEVEL <= MAX_LEVEL <= 65535。
// 各段样本数必须 <= 4294967295；参数是综合时常量，修改后需重新综合。
// 0ms 表示跳过相应阶段；Sustain 没有固定时间，由 note_gate 决定。
// 新触发采用“从零重新起音”。释放期间重触发也从零开始，可能产生幅度跳变。
// note_gate 上升沿自动触发；note_trigger 允许 gate 不变时启动另一个新音。
// trigger 在非采样周期先锁存；多个触发在一个采样间隔内合并为一次。
// 若采样处理时 gate 已经为 0，待处理触发被丢弃，不播放极短的过期按键事件。
//
// 时间定义：在一个 sample_ce 上接受触发/松开命令后，经过 N 个采样间隔
// 到达目标值。R 从松开时的实际 env_gain 开始，始终使用完整 RELEASE_MS。
// 使用“整数步长+余数累加”，避免长时间包络因步长取整为 0 而卡住。
//
// 接音频：已有波形如果已经包含 velocity，只再乘一次 env_gain，不要重复乘力度。
// signed 16bit 波形 × 正的 signed 17bit {1'b0,env_gain} -> signed 33bit 中间值，
// 再算术右移 16 位。若乘法寄存，sample_valid 需要同样延迟。
// env_gain 在采样边沿后更新；下游同一 always/同一边沿读取会读到上一个值。
// 可以明确使用旧包络，或在 env_valid 周期使用锁存的同一份波形完成乘法。
// 松开后振荡器仍须运行到 voice_active=0，不能继续用 note_gate 直接静音。

    localparam [2:0] IDLE=3'd0, ATTACK=3'd1, DECAY=3'd2,
                     SUSTAIN=3'd3, RELEASE=3'd4;
    localparam [15:0] PEAK = MAX_LEVEL;
    localparam [15:0] HOLD = SUSTAIN_LEVEL;

    // 向上取整为整数样本数；64 位常量计算防止 Hz * ms 的 32 位溢出。
    localparam [63:0] A_N64 = (64'd1*SAMPLE_RATE*ATTACK_MS  + 64'd999)/64'd1000;
    localparam [63:0] D_N64 = (64'd1*SAMPLE_RATE*DECAY_MS   + 64'd999)/64'd1000;
    localparam [63:0] R_N64 = (64'd1*SAMPLE_RATE*RELEASE_MS + 64'd999)/64'd1000;
    localparam [31:0] A_N = A_N64[31:0];
    localparam [31:0] D_N = D_N64[31:0];
    localparam [31:0] R_N = R_N64[31:0];
    // 0ms 段会被跳过，仍保护常量除法，避免生成除零表达式。
    localparam [31:0] A_DEN = (A_N == 0) ? 32'd1 : A_N;
    localparam [31:0] D_DEN = (D_N == 0) ? 32'd1 : D_N;
    localparam [31:0] R_DEN = (R_N == 0) ? 32'd1 : R_N;
    localparam [31:0] A_DISTANCE = MAX_LEVEL;
    localparam [31:0] D_DISTANCE = MAX_LEVEL-SUSTAIN_LEVEL;
    localparam [15:0] A_STEP = A_DISTANCE/A_DEN;
    localparam [31:0] A_REM  = A_DISTANCE%A_DEN;
    localparam [15:0] D_STEP = D_DISTANCE/D_DEN;
    localparam [31:0] D_REM  = D_DISTANCE%D_DEN;

    reg gate_previous, trigger_pending;
    wire trigger_now = note_trigger | (note_gate & ~gate_previous);

    // 每声部独立保存当前斜坡的状态。
    reg [31:0] samples_left, ramp_length, step_remainder;
    reg [31:0] remainder_acc;
    reg [15:0] step_integer;
    wire [32:0] remainder_sum = {1'b0,remainder_acc}+{1'b0,step_remainder};
    wire carry_step = remainder_sum >= {1'b0,ramp_length};
    wire [32:0] remainder_next = carry_step ?
        remainder_sum-{1'b0,ramp_length} : remainder_sum;
    wire [16:0] gain_step = {1'b0,step_integer}+
                            (carry_step ? 17'd1 : 17'd0);
    wire [16:0] gain_up = {1'b0,env_gain}+gain_step;
    wire [16:0] gain_down = {1'b0,env_gain}-gain_step;

    // 除数是综合时常量。只在进入 Release 时保存计算结果。
    // 这仍可能产生组合逻辑资源；后续可根据时序报告再优化。
    wire [31:0] release_distance = {16'd0,env_gain};
    wire [31:0] release_quotient = release_distance/R_DEN;
    wire [31:0] release_remainder = release_distance%R_DEN;

    assign voice_active = (env_state != IDLE);

    // 任务仅用于复用寄存器赋值，综合后不是软件函数或独立处理器。
    task enter_decay;
        begin
            remainder_acc <= 0;
            if (D_N == 0 || PEAK == HOLD) begin
                env_state <= SUSTAIN;
                env_gain <= HOLD;
                samples_left <= 0;
            end else begin
                env_state <= DECAY;
                env_gain <= PEAK;
                samples_left <= D_N;
                ramp_length <= D_N;
                step_integer <= D_STEP;
                step_remainder <= D_REM;
            end
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            env_gain <= 0;
            env_state <= IDLE;
            env_valid <= 0;
            gate_previous <= 0;
            trigger_pending <= 0;
            samples_left <= 0;
            ramp_length <= 1;
            remainder_acc <= 0;
            step_integer <= 0;
            step_remainder <= 0;
        end else begin
            gate_previous <= note_gate;
            env_valid <= 0;
            if (trigger_now)
                trigger_pending <= 1;

            if (sample_ce) begin
                env_valid <= 1;
                trigger_pending <= 0;

                // 优先处理仍有效的新音符：从零重触发。
                if (note_gate && (trigger_pending || trigger_now)) begin
                    remainder_acc <= 0;
                    if (A_N == 0 || PEAK == 0) begin
                        enter_decay;
                    end else begin
                        env_state <= ATTACK;
                        env_gain <= 0;
                        samples_left <= A_N;
                        ramp_length <= A_N;
                        step_integer <= A_STEP;
                        step_remainder <= A_REM;
                    end
                end else if (!note_gate && env_state != IDLE && env_state != RELEASE) begin
                    // 任意 A/D/S 阶段松开，都从当前增益进入释放。
                    remainder_acc <= 0;
                    if (R_N == 0 || env_gain == 0) begin
                        env_state <= IDLE;
                        env_gain <= 0;
                        samples_left <= 0;
                    end else begin
                        env_state <= RELEASE;
                        samples_left <= R_N;
                        ramp_length <= R_N;
                        step_integer <= release_quotient[15:0];
                        step_remainder <= release_remainder;
                    end
                end else begin
                    case (env_state)
                        IDLE: env_gain <= 0;
                        ATTACK: begin
                            if (samples_left <= 1) begin
                                // 恰好 N 次更新后到峰值，立即准备下一段。
                                enter_decay;
                            end else begin
                                samples_left <= samples_left-1'b1;
                                remainder_acc <= remainder_next[31:0];
                                env_gain <= (gain_up >= {1'b0,PEAK}) ? PEAK : gain_up[15:0];
                            end
                        end
                        DECAY: begin
                            if (samples_left <= 1) begin
                                env_gain <= HOLD;
                                env_state <= SUSTAIN;
                                samples_left <= 0;
                                remainder_acc <= 0;
                            end else begin
                                samples_left <= samples_left-1'b1;
                                remainder_acc <= remainder_next[31:0];
                                if ({1'b0,env_gain} <= {1'b0,HOLD}+gain_step)
                                    env_gain <= HOLD;
                                else
                                    env_gain <= gain_down[15:0];
                            end
                        end
                        SUSTAIN: env_gain <= HOLD;
                        RELEASE: begin
                            if (samples_left <= 1) begin
                                env_gain <= 0;
                                env_state <= IDLE;
                                samples_left <= 0;
                                remainder_acc <= 0;
                            end else begin
                                samples_left <= samples_left-1'b1;
                                remainder_acc <= remainder_next[31:0];
                                // 先比较再减，避免无符号数下溢。
                                env_gain <= ({1'b0,env_gain} <= gain_step) ?
                                            16'd0 : gain_down[15:0];
                            end
                        end
                        default: begin
                            env_state <= IDLE;
                            env_gain <= 0;
                        end
                    endcase
                end
            end
        end
    end
endmodule
