`timescale 1ns/1ps
// ============================================================================
// mpr121_ctrl.v -- MPR121 初始化、IRQ优先读取与低频轮询兜底（Verilog-2001）
// 依赖：同工程中添加前一个 i2c_master.v；本模块内部已实例化它。
// 默认：系统时钟 50 MHz，ADDR 接地 -> 7'h5A，I2C 目标 100 kHz。
//
// 流程：上电等待 -> Stop Mode -> 软复位 -> 检查 0x5D=0x24 -> 配置
//       -> 开启 12 电极 -> 回读 ECR -> 等待稳定 -> 循环读取 0x00/0x01。
// ready=1：初始化及首次状态读取均成功；恢复期间保持ready=0。
// touch_state[n]=1：ELEn 被触摸；同一时刻可有多个 1。
// touch_valid：每次成功读取后拉高一个 clk 周期，状态未变化也会拉高。
// touch_state 在两次读取之间保持，不能把它当成按下事件脉冲。
//
// NACK最多额外重试MAX_RETRIES次；间隔RETRY_CYCLES，不发布失败数据。
// 重试耗尽、总线故障、寄存器校验失败或过流：清ready和touch_state并报错。
// AUTO_RECOVER=1时，故障后等待RECOVERY_CYCLES再完整初始化；无人工复位要求。
// 下游应以ready && !error为可用条件。仅在首次成功状态读取后解除故障。
// 运行中NACK恢复后额外检查ECR，避免传感器掉电复位后仍停在Stop Mode。
// error_count、recovery_count及last_error_*为可选诊断输出，外部rst_n才清零。
// error_code：0=无错；1..5 沿用 i2c_master 的错误码；
//             6=复位值不符；7=ECR 回读不符；8=MPR121 过流标志。
// error_register：发生错误时正在访问的寄存器编号。
//
// 0x5D=0x20：CDT=0.5us、SFI=4 次、ESI=1ms；检测延迟不等于 1ms。
// POLL_CYCLES 是成功读取后的兜底等待；IRQ无需等此计时到期。
// 初始阈值 12/6、CDC=16uA 供上板调试起步；需按电极、接线和噪声调整。
// irq_n：接顶层mpr_irq_n，低有效，内部两级同步；外部需要上拉。
// 初始稳定后强制读取一次。运行时IRQ低电平或待处理下降沿优先读取。
// 忙期间的下降沿会保留；总线空闲后处理。持续低电平会重复读，避免
// 仅检测下降沿导致漏掉未清除的中断；IRQ卡低会持续占用I2C事务。
// 默认100ms兜底读取；它不是正常触摸等待时间。USE_IRQ=0可退回轮询。
// 读取0x00/0x01处理IRQ，不主动驱动或写IRQ引脚。
// 不测压力，不输出音符或音频。
// SCL/SDA 接顶层物理引脚并使用合适的上拉；初始化期间手指离开电极。
// 寄存器依据：NXP MPR121 Rev.4 (02/2013), sections 5.1..5.13。
// https://www.nxp.com/docs/en/data-sheet/MPR121.pdf
// 基线滤波起始值参考 Adafruit MPR121 驱动的公开配置值。
// ============================================================================
module mpr121_ctrl #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer I2C_HZ = 100_000,
    parameter [6:0] DEVICE_ADDR = 7'h5A,
    parameter [7:0] TOUCH_THRESHOLD = 8'd12,
    parameter [7:0] RELEASE_THRESHOLD = 8'd6,
    parameter integer POWERUP_CYCLES = CLK_HZ / 20,    // 50 ms
    parameter integer RESET_WAIT_CYCLES = CLK_HZ / 1000, // 1 ms
    parameter integer SETTLE_CYCLES = CLK_HZ / 50,     // 20 ms
    parameter integer POLL_CYCLES = CLK_HZ / 10,       // 100 ms fallback
    parameter integer USE_IRQ = 1,
    parameter integer I2C_TIMEOUT_CYCLES = CLK_HZ / 100,
    parameter integer MAX_RETRIES = 2, // 1 initial attempt + 2 retries
    parameter integer RETRY_CYCLES = CLK_HZ / 1000, // 1 ms
    parameter integer AUTO_RECOVER = 1,
    parameter integer RECOVERY_CYCLES = CLK_HZ / 10 // 100 ms before reinitializing
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        irq_n, // asynchronous active-low MPR121 IRQ
    inout  wire        scl,
    inout  wire        sda,
    output reg  [11:0] touch_state,
    output reg         touch_valid,
    output reg         ready,
    output reg         error,
    output reg  [3:0]  error_code,
    output reg  [7:0]  error_register,
    output reg  [15:0] error_count,
    output reg  [15:0] recovery_count,
    output reg  [3:0]  last_error_code,
    output reg  [7:0]  last_error_register
);
    localparam [2:0] ST_DELAY = 3'd0, ST_ISSUE = 3'd1,
                     ST_WAIT = 3'd2, ST_FAULT = 3'd3, ST_MONITOR = 3'd4,
                     ST_RETRY = 3'd5;
    localparam [5:0] STEP_STOP = 6'd0, STEP_RESET = 6'd1, STEP_CHECK = 6'd2,
                     STEP_ENABLE = 6'd41, STEP_VERIFY = 6'd42,
                     STEP_POLL = 6'd43, STEP_HEALTH = 6'd44;

    reg [2:0] state;
    reg [5:0] step;
    reg [31:0] timer, delay_cycles;
    reg i2c_start;
    reg command_read, command_two;
    reg [7:0] command_register, command_data;
    wire [15:0] i2c_read_data;
    wire i2c_busy, i2c_done, i2c_error;
    wire [2:0] i2c_error_code;
    reg [7:0] retry_count;
    reg needs_health_check;
    wire check_failed = (step==STEP_CHECK && i2c_read_data[7:0]!=8'h24);
    wire verify_failed = ((step==STEP_VERIFY || step==STEP_HEALTH)
                          && i2c_read_data[7:0]!=8'h8C);
    wire overcurrent = (step==STEP_POLL && i2c_read_data[15]);
    wire transaction_failed = i2c_error || check_failed || verify_failed || overcurrent;
    wire [3:0] transaction_error_code = i2c_error ? {1'b0,i2c_error_code} :
        check_failed ? 4'd6 : verify_failed ? 4'd7 : 4'd8;
    wire retryable_nack = i2c_error && i2c_error_code>=3'd1 && i2c_error_code<=3'd3;


    reg irq_meta, irq_sync, irq_previous;
    reg irq_pending;
    wire irq_fall = irq_previous && !irq_sync;
    wire irq_request = (USE_IRQ != 0) && (!irq_sync || irq_pending);
    // Clear pending at the start of a status read, never at its completion:
    // a new interrupt during that read must survive for the next transaction.
    wire status_read_launch = (state == ST_ISSUE) &&
                              (step == STEP_POLL) && !i2c_busy;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            irq_meta<=1'b1; irq_sync<=1'b1; irq_previous<=1'b1;
            irq_pending<=1'b0;
        end else begin
            irq_meta<=irq_n;
            irq_sync<=irq_meta;
            irq_previous<=irq_sync;
            if (status_read_launch) irq_pending<=1'b0;
            if ((USE_IRQ != 0) && irq_fall) irq_pending<=1'b1;
        end
    end

    i2c_master #(
        .CLK_HZ(CLK_HZ), .I2C_HZ(I2C_HZ),
        .TIMEOUT_CYCLES(I2C_TIMEOUT_CYCLES)
    ) u_i2c (
        .clk(clk), .rst_n(rst_n), .start(i2c_start),
        .read_not_write(command_read), .device_addr(DEVICE_ADDR),
        .register_addr(command_register), .write_data(command_data),
        .read_two(command_two), .read_data(i2c_read_data),
        .busy(i2c_busy), .done(i2c_done), .error(i2c_error),
        .error_code(i2c_error_code), .scl(scl), .sda(sda)
    );

    // 命令表：step 决定“读写哪个寄存器”，位传输交给 u_i2c。
    // 每条命令完成前 step 保持不变，地址和数据也随之保持。
    always @(*) begin
        command_read = 1'b0;
        command_two = 1'b0;
        command_register = 8'h00;
        command_data = 8'h00;
        if (step >= 6'd14 && step <= 6'd37) begin
            // 24 次写操作：ELE0..11 各一个触摸阈值和一个释放阈值。
            command_register = 8'h41 + {2'b00, step} - 8'd14;
            command_data = step[0] ? RELEASE_THRESHOLD : TOUCH_THRESHOLD;
        end else begin
            case (step)
                STEP_STOP: begin command_register = 8'h5E; command_data = 8'h00; end
                STEP_RESET: begin command_register = 8'h80; command_data = 8'h63; end
                STEP_CHECK: begin command_register = 8'h5D; command_read = 1'b1; end
                6'd3:  begin command_register = 8'h2B; command_data = 8'h01; end // MHD rising
                6'd4:  begin command_register = 8'h2C; command_data = 8'h01; end // NHD rising
                6'd5:  begin command_register = 8'h2D; command_data = 8'h0E; end // NCL rising
                6'd6:  begin command_register = 8'h2E; command_data = 8'h00; end // FDL rising
                6'd7:  begin command_register = 8'h2F; command_data = 8'h01; end // MHD falling
                6'd8:  begin command_register = 8'h30; command_data = 8'h05; end // NHD falling
                6'd9:  begin command_register = 8'h31; command_data = 8'h01; end // NCL falling
                6'd10: begin command_register = 8'h32; command_data = 8'h00; end // FDL falling
                6'd11: begin command_register = 8'h33; command_data = 8'h00; end // NHD touched
                6'd12: begin command_register = 8'h34; command_data = 8'h00; end // NCL touched
                6'd13: begin command_register = 8'h35; command_data = 8'h00; end // FDL touched
                6'd38: begin command_register = 8'h5B; command_data = 8'h00; end // 无额外消抖
                6'd39: begin command_register = 8'h5C; command_data = 8'h10; end // CDC=16uA
                6'd40: begin command_register = 8'h5D; command_data = 8'h20; end // ESI=1ms
                STEP_ENABLE: begin command_register = 8'h5E; command_data = 8'h8C; end
                // ECR=8C：基线跟踪和初始装载，启用 ELE0..11，不启用接近检测。
                STEP_VERIFY: begin command_register = 8'h5E; command_read = 1'b1; end
                STEP_HEALTH: begin command_register = 8'h5E; command_read = 1'b1; end
                STEP_POLL: begin
                    command_register = 8'h00;
                    command_read = 1'b1; command_two = 1'b1;
                end
                default: begin end
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_DELAY; step <= STEP_STOP;
            timer <= 0; delay_cycles <= POWERUP_CYCLES;
            i2c_start <= 0;
            touch_state <= 0; touch_valid <= 0; ready <= 0;
            error <= 0; error_code <= 0; error_register <= 0;
            error_count<=0; recovery_count<=0;
            last_error_code<=0; last_error_register<=0;
            retry_count<=0; needs_health_check<=0;
        end else begin
            i2c_start <= 1'b0;
            touch_valid <= 1'b0;
            case (state)
                ST_DELAY: begin
                    if (timer == delay_cycles - 1'b1) begin
                        timer <= 0;
                        state <= ST_ISSUE;
                    end else timer <= timer + 1'b1;
                end
                ST_ISSUE: begin
                    if (!i2c_busy) begin
                        i2c_start <= 1'b1; // 一个系统时钟周期的请求脉冲
                        state <= ST_WAIT;
                    end
                end
                ST_WAIT: begin
                    if (i2c_done) begin
                        // Failed transactions never produce touch_valid.
                        if (transaction_failed) begin
                            if (error_count!=16'hffff) error_count<=error_count+1'b1;
                            last_error_code<=transaction_error_code;
                            last_error_register<=command_register;
                            timer<=0;
                            if (step==STEP_POLL && i2c_error) needs_health_check<=1;
                            if (retryable_nack && retry_count<MAX_RETRIES) begin
                                retry_count<=retry_count+1'b1;
                                state<=ST_RETRY;
                            end else begin
                                ready<=0; touch_state<=0; error<=1;
                                error_code<=transaction_error_code;
                                error_register<=command_register;
                                retry_count<=0;
                                state<=ST_FAULT;
                            end
                        end else begin
                            retry_count<=0;
                            case (step)
                                STEP_RESET: begin
                                    step <= STEP_CHECK;
                                    timer <= 0; delay_cycles <= RESET_WAIT_CYCLES;
                                    state <= ST_DELAY;
                                end
                                STEP_VERIFY: begin
                                    step <= STEP_POLL;
                                    timer <= 0; delay_cycles <= SETTLE_CYCLES;
                                    state <= ST_DELAY;
                                end
                                STEP_POLL: begin
                                    if (needs_health_check) begin
                                        // A brownout may ACK again while ECR has reset to 0.
                                        // Check run mode, then read a fresh status before publishing.
                                        step<=STEP_HEALTH;
                                        state<=ST_ISSUE;
                                    end else begin
                                        touch_state<=i2c_read_data[11:0];
                                        touch_valid<=1'b1;
                                        ready<=1; error<=0;
                                        error_code<=0; error_register<=0;
                                        timer<=0;
                                        state<=ST_MONITOR;
                                    end
                                end
                                STEP_HEALTH: begin
                                    needs_health_check<=0;
                                    step<=STEP_POLL;
                                    state<=ST_ISSUE;
                                end
                                default: begin
                                    step <= step + 1'b1;
                                    state <= ST_ISSUE;
                                end
                            endcase
                        end
                    end
                end
                ST_MONITOR: begin
                    // Check IRQ every idle clock; do not interrupt an in-flight transaction.
                    if (irq_request || timer >= POLL_CYCLES-1) begin
                        timer <= 0;
                        state <= ST_ISSUE;
                    end else timer <= timer + 1'b1;
                end
                ST_FAULT: begin
                    // Keep error asserted until a complete initialization and status read succeed.
                    if (AUTO_RECOVER!=0 && !i2c_busy) begin
                        if (timer>=RECOVERY_CYCLES-1) begin
                            timer<=0; retry_count<=0; needs_health_check<=0;
                            step<=STEP_STOP;
                            if (recovery_count!=16'hffff) recovery_count<=recovery_count+1'b1;
                            state<=ST_ISSUE;
                        end else timer<=timer+1'b1;
                    end
                end
                ST_RETRY: begin
                    if (timer>=RETRY_CYCLES-1 && !i2c_busy) begin
                        timer<=0; state<=ST_ISSUE;
                    end else if (timer<RETRY_CYCLES-1) timer<=timer+1'b1;
                end
                default: begin
                    ready <= 0; touch_state <= 0; error <= 1;
                    error_code <= 4'd7; error_register <= command_register;
                    timer<=0; retry_count<=0;
                    if (error_count!=16'hffff) error_count<=error_count+1'b1;
                    last_error_code<=4'd7; last_error_register<=command_register;
                    state <= ST_FAULT;
                end
            endcase
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (POWERUP_CYCLES < 1 || RESET_WAIT_CYCLES < 1 ||
            SETTLE_CYCLES < 1 || POLL_CYCLES < 1 || RETRY_CYCLES<1 || RECOVERY_CYCLES<1)
            $fatal(1, "All delay parameters must be at least one clk cycle");
        if (MAX_RETRIES<0 || MAX_RETRIES>255)
            $fatal(1,"MAX_RETRIES must be 0..255");
        if (RELEASE_THRESHOLD == 0 || TOUCH_THRESHOLD <= RELEASE_THRESHOLD)
            $fatal(1, "Use TOUCH_THRESHOLD > RELEASE_THRESHOLD > 0");
    end
`endif
endmodule


