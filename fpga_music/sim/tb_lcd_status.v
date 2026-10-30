`timescale 1ns/1ps
// ============================================================================
// tb_lcd_status.v -- LCD 状态屏仿真
//
// 干三件事：
//   1. 把 SPI 线上的字节抓下来，还原成 240x320 的 RGB565 像素
//   2. 检查一帧的像素个数对不对
//   3. 把帧存成 lcd_frame.ppm（可以用看图软件打开），同时在终端打一份
//      缩略的字符画，方便一眼看出布局有没有错
//
// 为了让仿真跑得动，CLK_HZ 和 SPI_HALF_CYCLES 都调到最小。
// 跑法（在 fpga_music/sim 目录下）：
//   iverilog -g2005 -o tb_lcd.vvp tb_lcd_status.v ../src/lcd/*.v
//   vvp tb_lcd.vvp
// ============================================================================
module tb_lcd_status;

    reg clk = 1'b0;
    always #5 clk = ~clk;          // 仿真时钟，周期 10ns

    reg        rst_n = 1'b0;
    reg [6:0]  note_id  = 7'd61;   // C#4：音级 1 -> C#，八度 4
    reg [11:0] pad_mask = 12'b0000_0101_0010;
    reg [6:0]  volume   = 7'd64;
    reg [2:0]  timbre   = 3'd1;
    reg [1:0]  fx_mode  = 2'd2;
    reg        ready    = 1'b1;
    reg        error    = 1'b0;

    wire lcd_sclk, lcd_mosi, lcd_cs_n, lcd_dc, lcd_rst_n, lcd_bl;
    wire init_done, frame_done;

    lcd_status #(
        .CLK_HZ(1000),           // 把毫秒计数压到 1 拍，不然仿真等太久
        .SPI_HALF_CYCLES(1),     // 半个 SCLK 周期 1 拍
        .GAP_CYCLES(10)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .note_id(note_id), .pad_mask(pad_mask),
        .volume(volume), .timbre(timbre), .fx_mode(fx_mode),
        .ready(ready), .error(error),
        .lcd_sclk(lcd_sclk), .lcd_mosi(lcd_mosi), .lcd_cs_n(lcd_cs_n),
        .lcd_dc(lcd_dc), .lcd_rst_n(lcd_rst_n), .lcd_bl(lcd_bl),
        .init_done(init_done), .frame_done(frame_done)
    );

    // ------------------------------------------------------------------
    // SPI 从机：在 SCLK 上升沿采样 MOSI，拼字节，再拼 RGB565 像素
    // ------------------------------------------------------------------
    localparam integer NPIX = 240*320;

    reg        sclk_d   = 1'b0;
    reg  [7:0] sh       = 8'd0;
    reg  [2:0] bitcnt   = 3'd0;
    reg        in_pixels= 1'b0;
    reg        have_hi  = 1'b0;
    reg  [7:0] hi_byte  = 8'd0;
    integer    pix_idx  = 0;
    reg [15:0] framebuf [0:NPIX-1];

    always @(posedge clk) begin
        sclk_d <= lcd_sclk;
        if (!lcd_cs_n && !sclk_d && lcd_sclk) begin
            sh = {sh[6:0], lcd_mosi};          // 高位先出
            if (bitcnt == 3'd7) begin
                bitcnt = 3'd0;
                // 收满一个字节
                if (lcd_dc) begin
                    if (in_pixels) begin
                        if (!have_hi) begin
                            hi_byte = sh;
                            have_hi = 1'b1;
                        end else begin
                            if (pix_idx < NPIX)
                                framebuf[pix_idx] = {hi_byte, sh};
                            pix_idx = pix_idx + 1;
                            have_hi = 1'b0;
                        end
                    end
                end else begin
                    // 命令字节：0x2C 之后才是像素数据
                    in_pixels = (sh == 8'h2C);
                    have_hi   = 1'b0;
                end
            end else begin
                bitcnt = bitcnt + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------
    // 帧计数
    // ------------------------------------------------------------------
    integer frames = 0;
    always @(posedge clk) if (frame_done) frames = frames + 1;

    // ------------------------------------------------------------------
    // 主流程
    // ------------------------------------------------------------------
    integer i, x, y, rx, gx, bx;
    integer fout;
    reg [7:0] r8, g8, b8;

    task dump_ppm;
        begin
            fout = $fopen("lcd_frame.ppm", "wb");
            $fwrite(fout, "P6\n%d %d\n255\n", 240, 320);
            for (i = 0; i < NPIX; i = i + 1) begin
                r8 = ((framebuf[i] >> 11) & 5'h1F) << 3;
                g8 = ((framebuf[i] >>  5) & 6'h3F) << 2;
                b8 = ( framebuf[i]        & 5'h1F) << 3;
                $fwrite(fout, "%c%c%c", r8, g8, b8);
            end
            $fclose(fout);
            $display("已写出 lcd_frame.ppm");
        end
    endtask

    // 每 8x8 个像素取一个点，用字符表示颜色，终端里看布局
    task dump_ascii;
        integer ax, ay;
        reg [15:0] c;
        begin
            for (ay = 0; ay < 320; ay = ay + 8) begin
                for (ax = 0; ax < 240; ax = ax + 8) begin
                    c = framebuf[ay*240 + ax];
                    if      (c == 16'hFFFF) $write("#");   // 白（音符）
                    else if (c == 16'h07E0) $write("G");   // 绿（按键/就绪）
                    else if (c == 16'h0320) $write(".");   // 暗绿（未点亮）
                    else if (c == 16'h001F) $write("B");   // 蓝
                    else if (c == 16'hFFE0) $write("Y");   // 黄
                    else if (c == 16'hF81F) $write("M");   // 品红
                    else if (c == 16'hF800) $write("R");   // 红
                    else                    $write(" ");
                end
                $write("\n");
            end
        end
    endtask

    initial begin
        $dumpfile("tb_lcd_status.vcd");
        $dumpvars(0, tb_lcd_status);

        repeat (20) @(posedge clk);
        rst_n = 1'b1;

        // 等第一帧刷完
        wait (frames == 1);
        $display("第一帧完成，收到 %0d 个像素（应为 %0d）", pix_idx, NPIX);
        if (pix_idx != NPIX) $display("*** 像素数量不对 ***");

        dump_ppm;
        dump_ascii;

        // 换一组参数，确认第二帧跟着变
        note_id  = 7'd55;              // G3
        pad_mask = 12'b1111_0000_1111;
        volume   = 7'd127;
        timbre   = 3'd2;
        fx_mode  = 2'd3;
        wait (frames == 2);
        $display("第二帧完成，累计像素 %0d", pix_idx);
        $finish;
    end

    // 保险丝：跑太久就停
    initial begin
        #200_000_000;
        $display("*** 仿真超时，frames=%0d pix_idx=%0d ***", frames, pix_idx);
        $finish;
    end

endmodule
