`timescale 1ns/1ps
// 检查 hdmi_pll 在 Gowin 仿真原语下是否真的产生 51.25 / 256.25 MHz。
// 注意 PLL 模型有锁定时间（本机约 50 us），锁定前不出时钟，必须从锁定时刻开始计数。
module tb_view_pll;
    reg  clkin = 0;
    wire lock, clkout0, clkout1;
    integer n0 = 0, n1 = 0;
    time    t_lock = 0;
    reg     counting = 0;

    always #10 clkin = ~clkin;            // 50 MHz
    hdmi_pll dut(.clkin(clkin), .lock(lock), .clkout0(clkout0), .clkout1(clkout1));

    always @(posedge clkout0) if (counting) n0 = n0 + 1;
    always @(posedge clkout1) if (counting) n1 = n1 + 1;
    always @(posedge lock) begin counting <= 1'b1; t_lock <= $time; n0 = 0; n1 = 0; end

    real f0, f1, span_us;
    initial begin
        #200000;                           // 200 us，扣掉锁定时间
        span_us = ($time - t_lock) / 1000.0;
        f0 = n0 / span_us;
        f1 = n1 / span_us;
        $display("锁定于 %0t，之后 %0.1f us 内：clkout0=%0d (%0.3f MHz) clkout1=%0d (%0.3f MHz)",
                 t_lock, span_us, n0, f0, n1, f1);
        if (!lock)                        $fatal(1, "PLL 没有锁定");
        if (f0 < 51.0 || f0 > 51.5)       $fatal(1, "clkout0 频率不对，期望 51.25 MHz");
        if (f1 < 255.5 || f1 > 257.0)     $fatal(1, "clkout1 频率不对，期望 256.25 MHz");
        $display("PASS 视频时钟：51.25 MHz 像素 / 256.25 MHz 串行，比值 %0.3f", f1 / f0);
        $finish;
    end
endmodule
