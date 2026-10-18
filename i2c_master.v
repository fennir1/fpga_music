`timescale 1ns/1ps//仿真的时间单位和精度：单位为 1 ns，精度为 1 ps。
// ============================================================================
// i2c_master.v -- 适合 MPR121 入门使用的 I2C 寄存器读写主机（Verilog-2001）
//
// 【功能】写 1 字节；从指定寄存器开始连续读 1 或 2 字节。
// 默认外部系统时钟 50 MHz，I2C 目标频率 100 kHz。
// 实际 SCL 会因同步、状态切换和时钟延展略慢于目标频率。
//
// 【请求方法】
// 1. busy=0 时，设置 device_addr/register_addr/read_not_write/write_data/read_two。
// 2. 将 start 拉高一个 clk 周期。模块锁存参数，随后 busy=1。
// 3. 等待 done=1（仅一个 clk 周期）；同一时刻 busy=0。
// 4. done && !error 才表示操作成功，此时 read_data 才是有效读结果。
// busy=1 时的 start 被忽略。start 持续为 1 不会重复触发，下一次必须重新上升。
// 上层逻辑及所有请求输入必须属于 clk 时钟域。
//
// 【地址与字节顺序】
// device_addr 是 7 位地址：MPR121 ADDR 接地时填 7'h5A，而不是 8'hB4。
// 硬件自动补读写位。register_addr 是芯片内部 8 位寄存器编号。
// read_two=0：读 1 字节，放在 read_data[7:0]，高 8 位保持 0。
// read_two=1：首字节放低 8 位，次字节放高 8 位；用于 MPR121 0x00/0x01。
// 读 2 字节时从机必须支持寄存器地址自增，MPR121 支持此用法。
//
// 【学习时先看】端口 -> 开漏输出 -> stage（传到哪个字节）-> state（传到哪一步）。
// 发送格式：START -> 地址+W -> 寄存器 -> 数据 -> STOP。
// 读取格式：START -> 地址+W -> 寄存器 -> repeated START -> 地址+R
//           -> 数据（若还有字节则 ACK，最后一个字节 NACK）-> STOP。
//
// 【硬件约定】scl/sda 都只输出 0 或高阻 Z，外部必须有合适电压的上拉电阻。
// 必须把这两个 inout 端口接到顶层实际 I/O，不能把 Z 当作普通内部逻辑使用。
// 支持 SCL 时钟延展；单主机使用。不支持多主机仲裁或九脉冲总线恢复。
// 超时后释放两根线并报错；若线仍被外部拉低，上层应排查硬件后再重试。
// 不包含 MPR121 初始化、触摸判定、引脚约束或上板实测结果。
// ============================================================================
module i2c_master #(
    parameter integer CLK_HZ = 50_000_000,//输入的系统时钟是多少
    parameter integer I2C_HZ = 100_000,//希望产生多快的 I²C 通信节拍（100khz)
    parameter integer TIMEOUT_CYCLES = CLK_HZ / 100 // 默认单次等待超时 10 ms (单次等待超过多少个系统时钟周期，就报超时),当前500,000 个周期
) (
    input  wire        clk,
    input  wire        rst_n,             // 低有效异步复位
    input  wire        start,             // 空闲时的上升沿提交一条命令
    input  wire        read_not_write,    // 0=写，1=读
    input  wire [6:0]  device_addr,//找哪颗芯片；你接的 MPR121 使用 7'h5A
    input  wire [7:0]  register_addr,//访问这颗芯片内部哪个寄存器
    input  wire [7:0]  write_data,//写操作要发送的一个字节
    input  wire        read_two,          // 仅读操作使用：1=读两个字节

    //输入端口：怎样下命令

    output reg  [15:0] read_data,
    output reg         busy,//正在通信暂时不能接新命令
    output reg         done,
    output reg         error,            // 保持到下一次命令或复位
    output reg  [2:0]  error_code,
    inout  wire        scl,//通信时钟线 对应P16
    inout  wire        sda// 数据线 输出端口 对应R17
);


    // 向上取整，保证半周期不会因整数除法而缩短。
    localparam integer HALF_CYCLES = (CLK_HZ + 2*I2C_HZ - 1) / (2*I2C_HZ);
    localparam integer HOLD_CYCLES = 2; // SCL 下降后再等两拍才切换 SDA

    localparam [2:0] ERR_NONE = 3'd0,
                     ERR_ADDRESS_NACK = 3'd1,
                     ERR_REGISTER_NACK = 3'd2,
                     ERR_DATA_NACK = 3'd3,
                     ERR_SCL_TIMEOUT = 3'd4,
                     ERR_BUS_BUSY = 3'd5;

    // state：一个字节内部的位时序，以及 START/STOP 时序。
    localparam [4:0] ST_IDLE = 5'd0, ST_BUS_FREE = 5'd1,
        ST_START_HOLD = 5'd2, ST_BIT_HOLD = 5'd3,
        ST_BIT_SETUP = 5'd4, ST_BIT_LOW = 5'd5,
        ST_BIT_RISE = 5'd6, ST_BIT_HIGH = 5'd7, ST_BYTE_DONE = 5'd8,
        ST_RESTART_LOW = 5'd9, ST_RESTART_RISE = 5'd10,
        ST_RESTART_HIGH = 5'd11, ST_STOP_LOW = 5'd12,
        ST_STOP_RISE = 5'd13, ST_STOP_HIGH = 5'd14,
        ST_STOP_FREE = 5'd15, ST_ABORT = 5'd16;

    // stage：整个寄存器操作目前进行到哪个字节。
    localparam [2:0] SEND_DEVICE_W = 3'd0, SEND_REGISTER = 3'd1,
        SEND_WRITE_DATA = 3'd2, SEND_DEVICE_R = 3'd3,
        RECEIVE_FIRST = 3'd4, RECEIVE_SECOND = 3'd5;

    reg [4:0] state;
    reg [2:0] stage;
    reg [31:0] timer, wait_timer;
    reg [3:0] bit_index;        // 0..7 是数据位，8 是 ACK/NACK 位
    reg [7:0] tx_byte, rx_byte;
    reg rx_mode;               // 本字节 0=主机发送，1=主机接收
    reg nack_seen;             // 主机发送完字节后，从机是否没有应答
    reg send_read_ack;         // 主机读完本字节，是否还要继续读
    reg start_d;
    reg command_read, command_two;
    reg [6:0] saved_device;
    reg [7:0] saved_register, saved_write;

    // 开漏：low=1 主动拉低；low=0 释放，让上拉电阻把线拉高。
    reg scl_low, sda_low;
    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = sda_low ? 1'b0 : 1'bz;

    // 总线是外部信号，两级寄存器同步后再观察。
    // 若在高云工程中启用 CDC/综合属性，可进一步将这两级标为同步寄存器。
    reg scl_meta, scl_sync, sda_meta, sda_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scl_meta <= 1'b1; scl_sync <= 1'b1;
            sda_meta <= 1'b1; sda_sync <= 1'b1;
        end else begin
            scl_meta <= scl; scl_sync <= scl_meta;
            sda_meta <= sda; sda_sync <= sda_meta;
        end
    end

    // 所有控制都在 clk 上升沿执行，SCL 只是 I/O 信号，不作为内部逻辑时钟。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_IDLE; stage <= SEND_DEVICE_W;
            timer <= 0; wait_timer <= 0; bit_index <= 0;
            tx_byte <= 0; rx_byte <= 0; rx_mode <= 0;
            nack_seen <= 0; send_read_ack <= 0; start_d <= 0;
            command_read <= 0; command_two <= 0;
            saved_device <= 0; saved_register <= 0; saved_write <= 0;
            read_data <= 0; busy <= 0; done <= 0;
            error <= 0; error_code <= ERR_NONE;
            scl_low <= 0; sda_low <= 0;
        end else begin
            start_d <= start;
            done <= 1'b0; // done 是一个周期的脉冲
            case (state)
                ST_IDLE: begin
                    scl_low <= 0; sda_low <= 0; busy <= 0;
                    timer <= 0; wait_timer <= 0;
                    if (start && !start_d) begin
                        saved_device <= device_addr;
                        saved_register <= register_addr;
                        saved_write <= write_data;
                        command_read <= read_not_write;
                        command_two <= read_two;
                        tx_byte <= {device_addr, 1'b0}; // 先写寄存器指针
                        stage <= SEND_DEVICE_W; rx_mode <= 0;
                        bit_index <= 0; rx_byte <= 0; nack_seen <= 0;
                        send_read_ack <= 0; read_data <= 0;
                        busy <= 1; error <= 0; error_code <= ERR_NONE;
                        state <= ST_BUS_FREE;
                    end
                end

                ST_BUS_FREE: begin
                    // 两线持续为高一段时间后，才发 START。
                    if (scl_sync && sda_sync && timer == HALF_CYCLES-1) begin
                        sda_low <= 1; timer <= 0; wait_timer <= 0;
                        state <= ST_START_HOLD;
                    end else if (wait_timer == TIMEOUT_CYCLES-1) begin
                        error <= 1; error_code <= ERR_BUS_BUSY; state <= ST_ABORT;
                    end else begin
                        wait_timer <= wait_timer + 1'b1;
                        if (scl_sync && sda_sync) timer <= timer + 1'b1;
                        else timer <= 0;
                    end
                end

                ST_START_HOLD: begin
                    // SCL 高时 SDA 从高到低，随后保持，形成 START。
                    if (timer == HALF_CYCLES-1) begin
                        scl_low <= 1; timer <= 0; state <= ST_BIT_HOLD;
                    end else timer <= timer + 1'b1;
                end

                ST_BIT_HOLD: begin
                    // 先保持上一位，避免在 SCL 下降的同一拍就改变 SDA。
                    if (timer == HOLD_CYCLES-1) begin
                        timer <= 0; state <= ST_BIT_SETUP;
                    end else timer <= timer + 1'b1;
                end

                ST_BIT_SETUP: begin
                    if (bit_index < 8) begin
                        if (rx_mode) sda_low <= 0; // 接收时让从机驱动数据
                        else sda_low <= !tx_byte[7-bit_index]; // 先发最高位
                    end else begin
                        if (rx_mode) sda_low <= send_read_ack; // 继续读则拉低 ACK
                        else sda_low <= 0; // 发送后释放 SDA，等待从机 ACK
                    end
                    timer <= 0; state <= ST_BIT_LOW;
                end

                ST_BIT_LOW: begin
                    // SDA 在低电平期间设置好，再释放 SCL。
                    if (timer == HALF_CYCLES-1) begin
                        scl_low <= 0; timer <= 0; wait_timer <= 0;
                        state <= ST_BIT_RISE;
                    end else timer <= timer + 1'b1;
                end

                ST_BIT_RISE: begin
                    // 释放 SCL 不等于 SCL 已经为高：从机可能正在延展时钟。
                    if (scl_sync) begin
                        timer <= 0; wait_timer <= 0; state <= ST_BIT_HIGH;
                    end else if (wait_timer == TIMEOUT_CYCLES-1) begin
                        error <= 1; error_code <= ERR_SCL_TIMEOUT; state <= ST_ABORT;
                    end else wait_timer <= wait_timer + 1'b1;
                end

                ST_BIT_HIGH: begin
                    if (timer == HALF_CYCLES-1) begin
                        // 数据在 SCL 高期间稳定，结束高电平前取样。
                        if (bit_index < 8 && rx_mode)
                            rx_byte[7-bit_index] <= sda_sync;
                        if (bit_index == 8 && !rx_mode)
                            nack_seen <= sda_sync; // ACK=0，NACK=1
                        scl_low <= 1; timer <= 0;
                        if (bit_index == 8) state <= ST_BYTE_DONE;
                        else begin bit_index <= bit_index + 1'b1; state <= ST_BIT_HOLD; end
                    end else timer <= timer + 1'b1;
                end

                ST_BYTE_DONE: begin
                    bit_index <= 0; timer <= 0;
                    if (!rx_mode && nack_seen) begin
                        error <= 1;
                        case (stage)
                            SEND_REGISTER: error_code <= ERR_REGISTER_NACK;
                            SEND_WRITE_DATA: error_code <= ERR_DATA_NACK;
                            default: error_code <= ERR_ADDRESS_NACK;
                        endcase
                        state <= ST_STOP_LOW; // 无应答也先正常发 STOP
                    end else begin
                        case (stage)
                            SEND_DEVICE_W: begin
                                tx_byte <= saved_register; stage <= SEND_REGISTER;
                                state <= ST_BIT_HOLD;
                            end
                            SEND_REGISTER: begin
                                if (command_read) begin
                                    tx_byte <= {saved_device, 1'b1}; stage <= SEND_DEVICE_R;
                                    sda_low <= 0; state <= ST_RESTART_LOW;
                                end else begin
                                    tx_byte <= saved_write; stage <= SEND_WRITE_DATA;
                                    state <= ST_BIT_HOLD;
                                end
                            end
                            SEND_WRITE_DATA: state <= ST_STOP_LOW;
                            SEND_DEVICE_R: begin
                                rx_mode <= 1; rx_byte <= 0; stage <= RECEIVE_FIRST;
                                send_read_ack <= command_two; state <= ST_BIT_HOLD;
                            end
                            RECEIVE_FIRST: begin
                                read_data[7:0] <= rx_byte;
                                if (command_two) begin
                                    rx_byte <= 0; stage <= RECEIVE_SECOND;
                                    send_read_ack <= 0; state <= ST_BIT_HOLD;
                                end else state <= ST_STOP_LOW;
                            end
                            RECEIVE_SECOND: begin
                                read_data[15:8] <= rx_byte; state <= ST_STOP_LOW;
                            end
                            default: begin
                                error <= 1; error_code <= ERR_BUS_BUSY; state <= ST_ABORT;
                            end
                        endcase
                    end
                end

                ST_RESTART_LOW: begin
                    if (timer == HALF_CYCLES-1) begin
                        scl_low <= 0; timer <= 0; wait_timer <= 0;
                        state <= ST_RESTART_RISE;
                    end else timer <= timer + 1'b1;
                end
                ST_RESTART_RISE: begin
                    if (scl_sync) begin
                        timer <= 0; wait_timer <= 0; state <= ST_RESTART_HIGH;
                    end else if (wait_timer == TIMEOUT_CYCLES-1) begin
                        error <= 1; error_code <= ERR_SCL_TIMEOUT; state <= ST_ABORT;
                    end else wait_timer <= wait_timer + 1'b1;
                end
                ST_RESTART_HIGH: begin
                    if (timer == HALF_CYCLES-1) begin
                        sda_low <= 1; timer <= 0; state <= ST_START_HOLD;
                    end else timer <= timer + 1'b1;
                end

                ST_STOP_LOW: begin
                    // SCL 低时先把 SDA 拉低，为 STOP 做准备。
                    sda_low <= 1;
                    if (timer == HALF_CYCLES-1) begin
                        scl_low <= 0; timer <= 0; wait_timer <= 0; state <= ST_STOP_RISE;
                    end else timer <= timer + 1'b1;
                end
                ST_STOP_RISE: begin
                    if (scl_sync) begin
                        timer <= 0; wait_timer <= 0; state <= ST_STOP_HIGH;
                    end else if (wait_timer == TIMEOUT_CYCLES-1) begin
                        error <= 1; error_code <= ERR_SCL_TIMEOUT; state <= ST_ABORT;
                    end else wait_timer <= wait_timer + 1'b1;
                end
                ST_STOP_HIGH: begin
                    if (timer == HALF_CYCLES-1) begin
                        sda_low <= 0; timer <= 0; wait_timer <= 0; state <= ST_STOP_FREE;
                    end else timer <= timer + 1'b1;
                end
                ST_STOP_FREE: begin
                    // 确认 STOP 后两线已回到高，并留出总线空闲间隔。
                    if (scl_sync && sda_sync && timer == HALF_CYCLES-1) begin
                        busy <= 0; done <= 1; state <= ST_IDLE;
                    end else if (wait_timer == TIMEOUT_CYCLES-1) begin
                        error <= 1; error_code <= ERR_BUS_BUSY; state <= ST_ABORT;
                    end else begin
                        wait_timer <= wait_timer + 1'b1;
                        if (scl_sync && sda_sync) timer <= timer + 1'b1;
                        else timer <= 0;
                    end
                end
                ST_ABORT: begin
                    scl_low <= 0; sda_low <= 0;
                    busy <= 0; done <= 1; state <= ST_IDLE;
                end
                default: begin
                    error <= 1; error_code <= ERR_BUS_BUSY; state <= ST_ABORT;
                end
            endcase
        end
    end

    // 参数检查只在仿真时运行，不会生成硬件。
`ifndef SYNTHESIS
    initial begin
        if (CLK_HZ <= 0 || I2C_HZ <= 0 || I2C_HZ > 100_000 || HALF_CYCLES < 8)
            $fatal(1, "Use positive CLK_HZ and Standard-mode I2C_HZ <= 100000; HALF_CYCLES >= 8");
        if (TIMEOUT_CYCLES < 4*HALF_CYCLES)
            $fatal(1, "TIMEOUT_CYCLES must be at least four half-periods");
    end
`endif
endmodule
