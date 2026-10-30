`timescale 1ns/1ps
// ============================================================================
// lcd_status.v -- 240x320 状态屏，显示"当前在弹什么"和几个实时参数
//
// 设计取舍：不做显存（frankly 240x320x16 = 1.2 Mbit，太大且没必要）。
//   屏幕内容全部由"像素坐标 + 一份锁存的参数快照"当场算出来，
//   驱动要哪个点就给哪个点的颜色。代价是整屏重画一次约 0.39 秒，
//   对状态显示来说够用；以后要做局部刷新再说。
//
// 画面分区（y 从上往下）：
//   y  40..103   大号音符名，64x64，比如 C (56..119) + # (120..183)
//   y 120..151   八度数字，32x32，居中偏右
//   y 200..247   12 个触摸键指示格，按下的格子变绿
//   y 256..263   音量条
//   y 266..273   音色条
//   y 276..283   效果器条
//   y 288..319   状态条：绿=就绪，蓝=初始化中，红=传感器故障
//
// 刷新方式：初始化完成后就跑一个死循环——请求整屏 -> 逐点送 -> 完成 ->
//   空一小段时间 -> 再来一遍。参数在"请求被接受"的那一拍整体锁存，
//   所以一屏里不会出现新旧参数混着显示的撕裂感。
// ============================================================================
module lcd_status #(
    parameter integer CLK_HZ          = 50000000,
    parameter integer SPI_HALF_CYCLES = 4,
    parameter integer GAP_CYCLES      = 1000     // 两帧之间空几拍（10us @50MHz）
)(
    input  wire        clk,
    input  wire        rst_n,

    // ---- 要显示的东西 ----
    input  wire [6:0]  note_id,      // 当前音符 MIDI 编号 0..127
    input  wire [11:0] pad_mask,     // 12 个触摸键，按下为 1
    input  wire [6:0]  volume,       // 音量 0..127
    input  wire [2:0]  timbre,       // 音色 0..2
    input  wire [1:0]  fx_mode,      // 效果器 0..3
    input  wire        ready,        // 传感器初始化完成
    input  wire        error,        // 传感器故障

    // ---- 屏幕引脚 ----
    output wire        lcd_sclk,
    output wire        lcd_mosi,
    output wire        lcd_cs_n,
    output wire        lcd_dc,
    output wire        lcd_rst_n,
    output wire        lcd_bl,       // 背光：初始化完成后才点亮
    output wire        init_done,    // 屏幕初始化完成
    output wire        frame_done    // 每刷完一屏给一拍高脉冲
);

    // ------------------------------------------------------------------
    // 颜色（RGB565，这块屏开了反显，但颜色值照常给就行）
    // ------------------------------------------------------------------
    localparam [15:0] C_BG   = 16'h0000;  // 背景黑
    localparam [15:0] C_NOTE = 16'hFFFF;  // 音符白
    localparam [15:0] C_TRACK= 16'h1082;  // 暗色底：没点亮的格子 / 条形没走到的地方
    localparam [15:0] C_KEY  = 16'h07E0;  // 按键按下绿
    localparam [15:0] C_VOL  = 16'h001F;  // 音量条蓝
    localparam [15:0] C_TMB  = 16'hFFE0;  // 音色条黄
    localparam [15:0] C_FX   = 16'hF81F;  // 效果器条品红
    localparam [15:0] C_OK   = 16'h07E0;  // 状态条：就绪
    localparam [15:0] C_INIT = 16'h001F;  // 状态条：初始化中
    localparam [15:0] C_ERR  = 16'hF800;  // 状态条：故障

    localparam integer W = 240;
    localparam integer H = 320;

    // 刷屏状态机的状态（提前声明，后面的连续赋值要用）
    localparam F_IDLE = 2'd0,
               F_REQ  = 2'd1,
               F_PIX  = 2'd2,
               F_GAP  = 2'd3;

    reg  [1:0]  fstate;
    reg  [15:0] rgb;
    wire        pixel_valid = (fstate == F_PIX);
    wire [15:0] pixel_data  = rgb;

    // ------------------------------------------------------------------
    // 驱动例化
    // ------------------------------------------------------------------
    wire        req_valid, req_ready, req_error;
    wire [15:0] win_x0, win_y0, win_x1, win_y1;
    wire        pixel_ready;                  // pixel_valid / pixel_data 在上面声明
    wire [15:0] pixel_x, pixel_y;
    wire        drv_init_done, drv_update_done, drv_busy;

    st7789_driver #(
        .CLK_HZ(CLK_HZ), .SPI_HALF_CYCLES(SPI_HALF_CYCLES),
        .WIDTH(W), .HEIGHT(H), .MADCTL(8'h00)
    ) u_drv (
        .clk(clk), .rst_n(rst_n),
        .req_valid(req_valid), .x0(win_x0), .y0(win_y0),
        .x1(win_x1), .y1(win_y1),
        .req_ready(req_ready), .req_error(req_error),
        .pixel_valid(pixel_valid), .pixel_data(pixel_data),
        .pixel_ready(pixel_ready),
        .pixel_x(pixel_x), .pixel_y(pixel_y),
        .init_done(drv_init_done), .update_done(drv_update_done),
        .busy(drv_busy),
        .lcd_sclk(lcd_sclk), .lcd_mosi(lcd_mosi), .lcd_cs_n(lcd_cs_n),
        .lcd_dc(lcd_dc), .lcd_rst_n(lcd_rst_n)
    );

    // 整屏窗口，一直不变
    assign win_x0 = 16'd0;
    assign win_y0 = 16'd0;
    assign win_x1 = 16'd239;
    assign win_y1 = 16'd319;

    assign init_done = drv_init_done;
    assign lcd_bl    = drv_init_done;

    // ------------------------------------------------------------------
    // 要显示的数据快照：每帧开始时锁存一份，保证一屏内容一致
    // ------------------------------------------------------------------
    reg [6:0]  note_s;
    reg [11:0] pad_s;
    reg [6:0]  vol_s;
    reg [2:0]  tmb_s;
    reg [1:0]  fx_s;
    reg        ready_s, err_s;

    // ------------------------------------------------------------------
    // MIDI 编号 -> 音名 / 升号 / 八度
    // 需要算 note/12 和 note%12。这里不用除法器：
    //   floor(n/12) = floor(floor(n/4)/3)，而 floor(x/3) = (x*11)>>5 在 x<=31 里是精确的
    // ------------------------------------------------------------------
    wire [4:0] n_div4  = note_s[6:2];                                   // floor(n/4)
    wire [8:0] n_x11   = ({4'b0,n_div4} << 3) + ({4'b0,n_div4} << 1)
                       +  {4'b0,n_div4};                                // x*11
    wire [3:0] n_octq  = n_x11[8:5];                                    // floor(n/12)
    wire [7:0] n_oct12 = {1'b0,n_octq,3'b000} + {2'b00,n_octq,2'b00};   // 12*q
    wire [7:0] n_pc8   = {1'b0,note_s} - n_oct12;
    wire [3:0] n_pc    = n_pc8[3:0];                                    // 音级 0..11

    // 音级 -> 音名字符编号（C=3, D=4, E=5, F=6, G=7, A=1, B=2）
    reg [4:0] letter_char;
    reg       sharp_flag;
    always @* begin
        case (n_pc)
            4'd0 : begin letter_char = 5'd3; sharp_flag = 1'b0; end  // C
            4'd1 : begin letter_char = 5'd3; sharp_flag = 1'b1; end  // C#
            4'd2 : begin letter_char = 5'd4; sharp_flag = 1'b0; end  // D
            4'd3 : begin letter_char = 5'd4; sharp_flag = 1'b1; end  // D#
            4'd4 : begin letter_char = 5'd5; sharp_flag = 1'b0; end  // E
            4'd5 : begin letter_char = 5'd6; sharp_flag = 1'b0; end  // F
            4'd6 : begin letter_char = 5'd6; sharp_flag = 1'b1; end  // F#
            4'd7 : begin letter_char = 5'd7; sharp_flag = 1'b0; end  // G
            4'd8 : begin letter_char = 5'd7; sharp_flag = 1'b1; end  // G#
            4'd9 : begin letter_char = 5'd1; sharp_flag = 1'b0; end  // A
            4'd10: begin letter_char = 5'd1; sharp_flag = 1'b1; end  // A#
            default: begin letter_char = 5'd2; sharp_flag = 1'b0; end // B
        endcase
    end

    // 八度：MIDI 里 60 = C4，所以 octave = q - 1。
    // q 为 0 时（音符 0..11）会得到 -1，这里直接显示 0 凑合。
    wire [3:0] oct_digit = (n_octq == 4'd0) ? 4'd0 : (n_octq - 4'd1);
    wire [4:0] octave_char = 5'd9 + {1'b0, oct_digit};   // 数字 0..9 -> 字符 9..18
    wire [4:0] sharp_char  = sharp_flag ? 5'd8 : 5'd0;   // '#' 或空格

    // ------------------------------------------------------------------
    // 条形长度（都从 x=24 起，满格 192 = 12 个格子宽）
    // ------------------------------------------------------------------
    wire [9:0] vol_w = (vol_s * 3) >> 1;              // 0..127 -> 0..190
    // 音色只有 0..2 三档，先夹住防止上层给越界值把宽度算溢出
    wire [2:0] tmb_c = (tmb_s > 3'd2) ? 3'd2 : tmb_s;
    wire [9:0] tmb_w = ({7'b0,tmb_c} + 10'd1) * 10'd64;  // 64 / 128 / 192
    wire [9:0] fx_w  = ({7'b0,fx_s}  + 10'd1) * 10'd48;  // 48/96/144/192

    // 12 个触摸键格子：从 x=24 起，每格 16 宽
    wire       pad_in   = (pixel_x >= 16'd24) && (pixel_x < 16'd216);
    wire [3:0] pad_idx  = (pixel_x - 16'd24) >> 4;
    wire [3:0] pad_sel  = pad_in ? pad_idx : 4'd0;       // 防止越界读 pad_s
    wire       pad_hit  = pad_in && pad_s[pad_sel];

    // 格子里再往里收 2 个像素，让 12 个格子之间有黑缝，看得出是分开的方块
    wire [3:0] pad_col  = (pixel_x - 16'd24) & 4'hF;     // 格子内横向 0..15
    wire       pad_body = pad_in && (pad_col >= 4'd2) && (pad_col < 4'd14)
                       && (pixel_y >= 16'd204) && (pixel_y < 16'd244);

    // 条形区域：x 从 24 起，宽 192
    wire       bar_in   = (pixel_x >= 16'd24) && (pixel_x < 16'd216);
    wire [9:0] bar_off  = pixel_x - 16'd24;

    // ------------------------------------------------------------------
    // 像素落在哪个区、要用字库的哪个字符的哪一位
    // ------------------------------------------------------------------
    localparam R_BG   = 3'd0;
    localparam R_NOTE = 3'd1;
    localparam R_OCT  = 3'd2;
    localparam R_PAD  = 3'd3;
    localparam R_BAR  = 3'd4;
    localparam R_STA  = 3'd5;

    reg [2:0] region;
    reg [4:0] fchar;   // 字库字符编号
    reg [2:0] frow;    // 字符里的第几行
    reg [2:0] fbit;    // 这一行里的第几位（已经按放大倍数折过）

    always @* begin
        region = R_BG;
        fchar  = 5'd0;
        frow   = 3'd0;
        fbit   = 3'd0;

        if (pixel_y >= 16'd288) begin
            // 底部状态条
            region = R_STA;
        end else if (pixel_y >= 16'd256 && pixel_y < 16'd288) begin
            // 三个参数条
            region = R_BAR;
        end else if (pixel_y >= 16'd200 && pixel_y < 16'd248) begin
            // 12 个触摸键
            region = R_PAD;
        end else if (pixel_y >= 16'd120 && pixel_y < 16'd152) begin
            // 八度数字：32x32，左上角 (104,120)，放大 4 倍
            if (pixel_x >= 16'd104 && pixel_x < 16'd136) begin
                region = R_OCT;
                fchar  = octave_char;
                frow   = (pixel_y - 16'd120) >> 2;
                fbit   = 3'd7 - ((pixel_x - 16'd104) >> 2);
            end
        end else if (pixel_y >= 16'd40 && pixel_y < 16'd104) begin
            // 大音符名：64x64，放大 8 倍
            if (pixel_x >= 16'd56 && pixel_x < 16'd120) begin
                region = R_NOTE;
                fchar  = letter_char;
                frow   = (pixel_y - 16'd40) >> 3;
                fbit   = 3'd7 - ((pixel_x - 16'd56) >> 3);
            end else if (pixel_x >= 16'd120 && pixel_x < 16'd184) begin
                region = R_NOTE;
                fchar  = sharp_char;
                frow   = (pixel_y - 16'd40) >> 3;
                fbit   = 3'd7 - ((pixel_x - 16'd120) >> 3);
            end
        end
    end

    // 字库
    wire [7:0] fb_bits;
    lcd_font8x8 u_font (
        .char(fchar), .row(frow), .bits(fb_bits)
    );

    // ------------------------------------------------------------------
    // 上色：这个点应该是什么颜色（rgb 在上面声明过）
    // ------------------------------------------------------------------
    always @* begin
        rgb = C_BG;
        case (region)
            R_STA: rgb = err_s ? C_ERR : (ready_s ? C_OK : C_INIT);

            R_PAD: rgb = pad_body ? (pad_hit ? C_KEY : C_TRACK) : C_BG;

            R_BAR: begin
                if (bar_in) begin
                    if (pixel_y >= 16'd256 && pixel_y < 16'd264)
                        rgb = (bar_off < vol_w) ? C_VOL : C_TRACK;
                    else if (pixel_y >= 16'd266 && pixel_y < 16'd274)
                        rgb = (bar_off < tmb_w) ? C_TMB : C_TRACK;
                    else if (pixel_y >= 16'd276 && pixel_y < 16'd284)
                        rgb = (bar_off < fx_w)  ? C_FX  : C_TRACK;
                    else
                        rgb = C_BG;       // 条与条之间的缝
                end
            end

            R_NOTE, R_OCT: rgb = fb_bits[fbit] ? C_NOTE : C_BG;

            default: rgb = C_BG;
        endcase
    end

    // ------------------------------------------------------------------
    // 刷屏状态机
    //   F_IDLE 等屏幕初始化完成
    //   F_REQ  发整屏窗口请求，被接受的那一拍锁存数据快照
    //   F_PIX  一直保持 pixel_valid，驱动要一个点就给一个点
    //   F_GAP  空一会儿再刷下一帧
    // ------------------------------------------------------------------
    reg        req_valid_r;
    reg [15:0] gap_cnt;
    reg        frame_done_r;

    assign req_valid  = req_valid_r;
    assign frame_done = frame_done_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fstate       <= F_IDLE;
            req_valid_r  <= 1'b0;
            gap_cnt      <= 16'd0;
            frame_done_r <= 1'b0;
            note_s <= 7'd0;  pad_s <= 12'd0;
            vol_s  <= 7'd0;  tmb_s <= 3'd0;  fx_s <= 2'd0;
            ready_s <= 1'b0; err_s <= 1'b0;
        end else begin
            frame_done_r <= 1'b0;

            case (fstate)
                F_IDLE: begin
                    if (drv_init_done) begin
                        req_valid_r <= 1'b1;
                        fstate      <= F_REQ;
                    end
                end

                F_REQ: begin
                    if (req_ready) begin
                        // 驱动在这一拍锁存窗口，我们同时锁存要显示的数据
                        note_s      <= note_id;
                        pad_s       <= pad_mask;
                        vol_s       <= volume;
                        tmb_s       <= timbre;
                        fx_s        <= fx_mode;
                        ready_s     <= ready;
                        err_s       <= error;
                        req_valid_r <= 1'b0;
                        fstate      <= F_PIX;
                    end
                end

                F_PIX: begin
                    if (drv_update_done) begin
                        frame_done_r <= 1'b1;
                        gap_cnt      <= 16'd0;
                        fstate       <= F_GAP;
                    end
                end

                F_GAP: begin
                    if (gap_cnt >= GAP_CYCLES) begin
                        req_valid_r <= 1'b1;
                        fstate      <= F_REQ;
                    end else begin
                        gap_cnt <= gap_cnt + 1'b1;
                    end
                end

                default: fstate <= F_IDLE;
            endcase
        end
    end

endmodule
