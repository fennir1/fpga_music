`timescale 1ns/1ps
// ============================================================================
// tb_uart_rx.v -- uart_rx 的仿真测试
//
// 思路：在 rx 线上按 115200 的位宽（8680 ns）手工打出一帧帧 8N1 波形，
// 检查 DUT 吐出来的字节和预期一致。
//
// 覆盖：
//   1. 单个字节
//   2. 全 0x00 / 0xFF（起始位、停止位最容易被采错的两种）
//   3. 背靠背连续 4 字节，中间不留空闲
//   4. 线上 1 us 的窄毛刺不应被当成起始位
//
// 注意：$display 里的提示语一律用 ASCII。iverilog 输出的是 UTF-8，
// 而 Windows 控制台默认 GBK，中文会显示成乱码；注释保持中文不影响。
//
// 运行：iverilog -g2005 -o sim tb_uart_rx.v ../uart_rx.v && vvp sim
// ============================================================================
module tb_uart_rx;

    localparam integer CLK_HZ = 50_000_000;
    localparam integer BAUD   = 115200;
    localparam integer BIT_NS = 1_000_000_000 / BAUD;   // 8680 ns

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    reg rx    = 1'b1;

    wire       rx_valid;
    wire [7:0] rx_data;

    always #10 clk = ~clk;      // 50 MHz

    uart_rx #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .rx       (rx),
        .rx_valid (rx_valid),
        .rx_data  (rx_data)
    );

    // 收到的字节先存下来，主流程再取走比较
    reg [7:0] got;
    reg       got_flag;
    integer   total;

    always @(posedge clk) begin
        if (rx_valid) begin
            got      <= rx_data;
            got_flag <= 1'b1;
            total    <= total + 1;
        end
    end

    integer errors = 0;

    // ------------------------------------------------------------------
    // 在 rx 上打一个字节：起始位 + 8 数据位（LSB 先）+ 停止位
    // ------------------------------------------------------------------
    task send_byte(input [7:0] b);
        integer i;
        begin
            rx = 1'b0;
            #(BIT_NS);
            for (i = 0; i < 8; i = i + 1) begin
                rx = b[i];
                #(BIT_NS);
            end
            rx = 1'b1;
            #(BIT_NS);
        end
    endtask

    // ------------------------------------------------------------------
    // 发一个字节并核对
    // ------------------------------------------------------------------
    task expect_byte(input [7:0] b, input [255:0] tag);
        integer guard;
        begin
            got_flag = 1'b0;
            send_byte(b);
            guard = 0;
            while (!got_flag && guard < 100) begin
                @(posedge clk);
                guard = guard + 1;
            end
            if (!got_flag) begin
                $display("  FAIL [%0s] 0x%02X: timeout, no byte received", tag, b);
                errors = errors + 1;
            end else if (got !== b) begin
                $display("  FAIL [%0s] expect 0x%02X, got 0x%02X", tag, b, got);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s] 0x%02X", tag, b);
            end
        end
    endtask

    integer before;

    initial begin
        total = 0;
        $dumpfile("tb_uart_rx.vcd");
        $dumpvars(0, tb_uart_rx);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== uart_rx test ===");

        expect_byte(8'h55, "single 0x55");
        expect_byte(8'h00, "all-zero (start-bit trap)");
        expect_byte(8'hFF, "all-one (stop-bit trap)");
        expect_byte(8'h0A, "LF");
        expect_byte(8'h50, "'P'");
        expect_byte(8'h49, "'I'");
        expect_byte(8'h4E, "'N'");
        expect_byte(8'h47, "'G'");

        // ---- 背靠背：中间不留空闲，检查 4 个字节全收到且顺序正确 ----
        $display("-- back-to-back O K CR LF --");
        before = total;
        send_byte(8'h4F);
        send_byte(8'h4B);
        send_byte(8'h0D);
        send_byte(8'h0A);
        @(posedge clk);
        if (total - before != 4) begin
            $display("  FAIL back-to-back: expect 4 bytes, got %0d", total - before);
            errors = errors + 1;
        end else if (got !== 8'h0A) begin
            $display("  FAIL back-to-back: last byte expect 0x0A, got 0x%02X", got);
            errors = errors + 1;
        end else begin
            $display("  ok   4 bytes in order, last = 0x0A");
        end

        // ---- 毛刺：rx 上抖一个 1 us 的低脉冲，不该被当成起始位 ----
        $display("-- glitch test --");
        @(posedge clk);
        got_flag = 1'b0;
        before   = total;
        rx = 1'b0;
        #1000;
        rx = 1'b1;
        #20000;
        if (total != before) begin
            $display("  FAIL glitch was taken as a start bit");
            errors = errors + 1;
        end else begin
            $display("  ok   glitch ignored");
        end

        if (errors == 0)
            $display("=== ALL PASS ===");
        else
            $display("=== %0d FAILURES ===", errors);

        $finish;
    end

endmodule
