`timescale 1ns/1ps
// ============================================================================
// st7789_driver.v -- ST7789V2 (240x320) 驱动，4 线 SPI
//
// 由队友的 LCD 测试工程移植，状态机逻辑未改，只补了中文注释 + 重排版。
//
// 对外接口（全部同步于 clk）：
//   请求一次刷新：req_valid/req_ready 握手，给出闭区间窗口 [x0..x1] x [y0..y1]
//   送像素数据：  pixel_ready 为高时把当前像素放到 pixel_data 并置 pixel_valid；
//                 驱动用 pixel_x/pixel_y 告诉你现在要的是哪个点。
//   结束：        一帧（窗口）送完给 update_done 一拍脉冲。
//
// 用法要点：
//   1. 坐标是"闭区间"，x1/y1 都包含在内，所以 x1>WIDTH-1 会报 req_error。
//   2. req_valid 和 pixel_valid 要一直保持到对应的 ready 出现为止。
//   3. 一次只处理一个窗口，req_ready 只在 IDLE 状态为高。
//
// 资源占用：不需要显存，像素是边算边发，所以刷新整屏 240x320 大约 0.39 秒。
//
// 状态机流水（发一个字节 = SEND -> WAIT_BYTE -> 回到 return_state）：
//   RST  复位低电平保持 RESET_MS 毫秒
//   REL  释放复位后再等 RELEASE_MS 毫秒
//   INIT 按 ROM 表逐条发初始化命令
//   SLEEP 发完 SLPOUT 后等 120 ms
//   IDLE 等上层发窗口请求
//   WINDOW 发 0x2A(列范围) + 0x2B(行范围) + 0x2C(开始写像素)
//   FETCH 等上层给像素；拿到后先发高字节 -> LOW 再发低字节 -> NEXT 挪到下一个点
// ============================================================================
module st7789_driver #(
    parameter integer CLK_HZ        = 50000000,  // 系统时钟频率
    parameter integer SPI_HALF_CYCLES = 4,       // 半个 SCLK 周期 = 4 拍 -> 6.25 MHz
    parameter integer WIDTH         = 240,
    parameter integer HEIGHT        = 320,
    parameter [7:0]   MADCTL        = 8'h00,     // 扫描方向
    parameter integer RESET_MS      = 100,       // 复位拉低时长
    parameter integer RELEASE_MS    = 100,       // 释放复位后等待
    parameter integer SLEEP_MS      = 120        // SLPOUT 后等待
)(
    input  wire        clk,
    input  wire        rst_n,

    // ---- 窗口刷新请求 ----
    input  wire        req_valid,
    input  wire [15:0] x0, y0, x1, y1,          // 闭区间窗口
    output wire        req_ready,               // 只在 IDLE 为高
    output reg         req_error,               // 坐标越界，一拍脉冲，请求被丢弃

    // ---- 像素数据通道 ----
    input  wire        pixel_valid,
    input  wire [15:0] pixel_data,              // RGB565
    output wire        pixel_ready,             // 为高表示"现在就等这个点"
    output reg  [15:0] pixel_x, pixel_y,        // 当前需要的是哪个点

    // ---- 状态 ----
    output reg         init_done,               // 初始化完成，置位保持
    output reg         update_done,             // 一个窗口发完，一拍脉冲
    output wire        busy,                    // 非空闲

    // ---- 屏幕引脚 ----
    output wire        lcd_sclk,
    output wire        lcd_mosi,
    output wire        lcd_cs_n,
    output wire        lcd_dc,
    output reg         lcd_rst_n
);
    // 状态编码
    localparam RST       = 0,
               REL       = 1,
               INIT      = 2,
               SLEEP     = 3,
               IDLE      = 4,
               WINDOW    = 5,
               FETCH     = 6,
               LOW       = 7,
               NEXT      = 8,
               SEND      = 9,
               WAIT_BYTE = 10;

    // 1 毫秒对应多少个 clk（50 MHz -> 50000）
    localparam integer MS_CYCLES = (CLK_HZ/1000 > 0) ? CLK_HZ/1000 : 1;

    reg [3:0]  state, return_state;  // return_state：发完一个字节回到哪
    reg [31:0] delay_count;
    reg [6:0]  init_index;           // 初始化命令表下标 0..57
    reg [3:0]  win_index;            // 窗口命令下标 0..10
    reg [15:0] left, right, bottom, top;   // 锁存的窗口边界
    reg [15:0] pixel_latch;          // 先发的高字节锁存，供低字节重发
    reg [8:0]  tx_word;              // {DC, 字节}，交给 SPI 发送器

    wire [8:0] init_word;
    wire       tx_busy, tx_done;

    // 初始化命令表
    st7789_init_rom #(.MADCTL(MADCTL)) rom (
        .index(init_index), .word(init_word)
    );

    // SPI 字节发送器：SEND 状态时自动启动一字节
    lcd_spi_tx #(.HALF_CYCLES(SPI_HALF_CYCLES)) spi (
        .clk(clk), .rst_n(rst_n),
        .start(state == SEND),
        .dc_in(tx_word[8]),
        .data (tx_word[7:0]),
        .busy (tx_busy), .done(tx_done),
        .sclk (lcd_sclk), .mosi(lcd_mosi), .cs_n(lcd_cs_n), .dc(lcd_dc)
    );

    assign req_ready   = (state == IDLE);   // 只有空闲才收新请求
    assign pixel_ready = (state == FETCH);  // 只有取像素时才要数据
    assign busy        = (state != IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= RST;  return_state <= RST;
            delay_count <= 0;  init_index <= 0;  win_index <= 0;
            left <= 0;  right <= 0;  bottom <= 0;  top <= 0;
            pixel_latch <= 0;  tx_word <= 0;
            pixel_x <= 0;  pixel_y <= 0;
            lcd_rst_n <= 0;              // 上电先把复位脚拉住
            init_done <= 0;  update_done <= 0;  req_error <= 0;
        end else begin
            // 两个"事件"信号默认清零，只在对应状态拉一拍高
            update_done <= 1'b0;
            req_error   <= 1'b0;

            case (state)
                // ---- 复位时序 ----
                RST: begin
                    if (delay_count >= MS_CYCLES*RESET_MS-1) begin
                        delay_count <= 0;
                        lcd_rst_n   <= 1'b1;   // 释放复位
                        state       <= REL;
                    end else begin
                        delay_count <= delay_count + 1'b1;
                    end
                end

                // ---- 释放复位后等稳定 ----
                REL: begin
                    if (delay_count >= MS_CYCLES*RELEASE_MS-1) begin
                        delay_count <= 0;
                        state       <= INIT;
                    end else begin
                        delay_count <= delay_count + 1'b1;
                    end
                end

                // ---- 逐条发初始化命令 ----
                INIT: begin
                    tx_word <= init_word;
                    state   <= SEND;
                    if (init_index == 7'd0) begin
                        // 刚发完 SLPOUT(0x11)，要等 120 ms 芯片才醒
                        return_state <= SLEEP;
                        delay_count  <= 0;
                    end else if (init_index == 7'd57) begin
                        // 发完 DISPON(0x29)，初始化结束
                        return_state <= IDLE;
                    end else begin
                        return_state <= INIT;   // 接着发下一条
                    end
                    init_index <= init_index + 1'b1;
                end

                // ---- 退出睡眠等待 ----
                SLEEP: begin
                    if (delay_count >= MS_CYCLES*SLEEP_MS-1) begin
                        delay_count <= 0;
                        state       <= INIT;
                    end else begin
                        delay_count <= delay_count + 1'b1;
                    end
                end

                // ---- 空闲：等窗口刷新请求 ----
                IDLE: begin
                    init_done <= 1'b1;
                    if (req_valid) begin
                        if (x0 > x1 || y0 > y1 || x1 >= WIDTH || y1 >= HEIGHT) begin
                            req_error <= 1'b1;   // 坐标非法，丢弃
                        end else begin
                            left    <= x0;  right  <= x1;
                            top     <= y0;  bottom <= y1;
                            pixel_x <= x0;  pixel_y <= y0;
                            win_index <= 0;
                            state     <= WINDOW;
                        end
                    end
                end

                // ---- 发窗口命令：0x2A 列范围 / 0x2B 行范围 / 0x2C 开始写 ----
                WINDOW: begin
                    case (win_index)
                        0 :  tx_word <= 9'h02a;                    // CASET 列地址
                        1 :  tx_word <= {1'b1, left[15:8]};        //   XS 高字节
                        2 :  tx_word <= {1'b1, left[7:0]};         //   XS 低字节
                        3 :  tx_word <= {1'b1, right[15:8]};       //   XE 高字节
                        4 :  tx_word <= {1'b1, right[7:0]};        //   XE 低字节
                        5 :  tx_word <= 9'h02b;                    // RASET 行地址
                        6 :  tx_word <= {1'b1, top[15:8]};         //   YS 高字节
                        7 :  tx_word <= {1'b1, top[7:0]};          //   YS 低字节
                        8 :  tx_word <= {1'b1, bottom[15:8]};      //   YE 高字节
                        9 :  tx_word <= {1'b1, bottom[7:0]};       //   YE 低字节
                        default: tx_word <= 9'h02c;                // RAMWR 开始写像素
                    endcase
                    state        <= SEND;   // win_index==10 时也是先发完 0x2C
                    win_index    <= win_index + 1'b1;
                    return_state <= (win_index == 4'd10) ? FETCH : WINDOW;
                end

                // ---- 取一个像素，先发高字节 ----
                FETCH: begin
                    if (pixel_valid) begin
                        pixel_latch <= pixel_data;
                        tx_word     <= {1'b1, pixel_data[15:8]};  // RGB565 高字节
                        state       <= SEND;
                        return_state <= LOW;
                    end
                    // pixel_valid 没来就一直停在这里等
                end

                // ---- 发同一个像素的低字节 ----
                LOW: begin
                    tx_word     <= {1'b1, pixel_latch[7:0]};
                    state       <= SEND;
                    return_state <= NEXT;
                end

                // ---- 挪到下一个点 ----
                NEXT: begin
                    if (pixel_x == right) begin
                        if (pixel_y == bottom) begin
                            state       <= IDLE;      // 整个窗口发完
                            update_done <= 1'b1;
                        end else begin
                            pixel_x <= left;          // 换行，回到最左
                            pixel_y <= pixel_y + 1'b1;
                            state   <= FETCH;
                        end
                    end else begin
                        pixel_x <= pixel_x + 1'b1;
                        state   <= FETCH;
                    end
                end

                // ---- 启动一次字节发送，然后等它发完 ----
                SEND:      state <= WAIT_BYTE;
                WAIT_BYTE: if (tx_done) state <= return_state;

                default:   state <= RST;
            endcase
        end
    end
endmodule
