`timescale 1ns/1ps
// tb_performance_controls.v -- 滑杆映射、死区、斜率、冻结、湿度保持。
module tb_performance_controls;
    reg clk = 0, rst_n = 0, freeze = 0;
    reg [6:0] timbre_pos = 96, bend_pos = 0, wet_pos = 64;
    reg timbre_valid = 0, bend_valid = 0, wet_valid = 0;
    wire [6:0] brightness;
    wire signed [15:0] bend_q15;
    wire [6:0] fx_wet_position;
    wire fx_wet_valid, fx_wet_strobe;

    integer errors = 0;
    integer strobes = 0;
    integer position, expected, previous;

    always #10 clk = ~clk; // 50 MHz

    // 缩短斜率/脉冲周期，加快仿真；逻辑与默认参数一致。
    slider_controls #(
        .SLEW_DIV(2),
        .BRIGHT_SLEW_DIV(2),
        .STROBE_CYCLES(16)
    ) dut (
        .clk(clk), .rst_n(rst_n), .freeze(freeze),
        .timbre_pos(timbre_pos), .timbre_valid(timbre_valid),
        .bend_pos(bend_pos), .bend_valid(bend_valid),
        .wet_pos(wet_pos), .wet_valid(wet_valid),
        .brightness(brightness), .bend_q15(bend_q15),
        .fx_wet_position(fx_wet_position), .fx_wet_valid(fx_wet_valid),
        .fx_wet_strobe(fx_wet_strobe)
    );

    always @(posedge clk) if (fx_wet_strobe) strobes = strobes + 1;

    task wait_cycles;
        input integer n;
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) @(negedge clk);
        end
    endtask

    task fail;
        input [8*40-1:0] name;
        begin
            $display("FAIL: %0s", name);
            errors = errors + 1;
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        // 复位默认值
        if (brightness !== 7'd96)      fail("reset brightness default");
        if (bend_q15 !== 16'sd0)       fail("reset bend zero");
        if (fx_wet_position !== 7'd64) fail("reset wet default 64");
        if (fx_wet_valid !== 1'b1)     fail("reset wet valid");

        // 低端归零
        bend_pos = 7'd0; bend_valid = 1;
        wait_cycles(10);
        if (bend_q15 !== 16'sd0) fail("endpoint zero");

        // 全行程：零区、单调上弯和另一端的最大值。
        previous = 0;
        for (position=0; position<128; position=position+1) begin
            bend_pos=position;
            wait_cycles(100);
            expected=(position<=4) ? 0 : ((position-4)*4014/123);
            if (bend_q15 !== expected || bend_q15 < previous || bend_q15 < 0)
                fail("upward sweep/endpoint deadzone");
            previous=bend_q15;
        end

        // 无效读数不能让正在上弯的音高跳变。
        bend_valid=0; bend_pos=0;
        wait_cycles(100);
        if (bend_q15 !== 16'sd4014) fail("invalid holds nonzero bend");
        bend_valid=1;

        // 满上弯 -> +4014
        bend_pos = 7'd127;
        wait_cycles(4014 * 2 + 50);
        if (bend_q15 !== 16'sd4014) begin
            $display("FAIL: +bend=%0d", bend_q15); errors = errors + 1;
        end else $display("ok   +bend = %0d", bend_q15);

        // 推回低端 -> 原音
        bend_pos = 7'd0;
        wait_cycles(4014 * 4 + 80);
        if (bend_q15 !== 16'sd0) begin
            $display("FAIL: endpoint bend=%0d", bend_q15); errors = errors + 1;
        end else $display("ok   endpoint returns to zero");

        // 端头容差：0..4 均为原音
        bend_pos = 7'd4;
        wait_cycles(4014 * 2 + 80);
        if (bend_q15 !== 16'sd0) begin
            $display("FAIL: deadzone bend=%0d", bend_q15); errors = errors + 1;
        end else $display("ok   deadzone");

        // invalid 保持
        bend_pos = 7'd0; bend_valid = 0;
        wait_cycles(400);
        if (bend_q15 !== 16'sd0) fail("invalid hold");

        // freeze：弯音归零，湿度归零
        bend_pos = 7'd127; bend_valid = 1; wet_pos = 7'd100; wet_valid = 1;
        wait_cycles(4014 * 2 + 80);
        bend_valid = 0;
        freeze = 1;
        wait_cycles(4014 * 2 + 80);
        if (bend_q15 !== 16'sd0) fail("freeze bend zero");
        if (fx_wet_position !== 7'd0) fail("freeze wet zero");
        freeze = 0;
        bend_valid = 1;

        // 湿度恢复 + 保持
        wet_pos = 7'd100;
        wait_cycles(40);
        if (fx_wet_position !== 7'd100) begin
            $display("FAIL: wet=%0d", fx_wet_position); errors = errors + 1;
        end else $display("ok   wet = 100");

        wet_valid = 0; wet_pos = 7'd20;
        wait_cycles(64);
        if (fx_wet_position !== 7'd100) fail("wet hold when invalid");

        // 亮度跟随
        timbre_pos = 7'd32; timbre_valid = 1;
        wait_cycles(96 * 2 + 40);
        if (brightness !== 7'd32) begin
            $display("FAIL: brightness=%0d", brightness); errors = errors + 1;
        end else $display("ok   brightness = 32");

        // strobe 周期：16 周期一次，64 周期应约 4 次
        strobes = 0;
        wait_cycles(64);
        if (strobes < 3 || strobes > 5) begin
            $display("FAIL: strobe count=%0d", strobes); errors = errors + 1;
        end else $display("ok   strobe count=%0d", strobes);

        if (errors == 0) $display("PASS: performance_controls (endpoint upward bend)");
        else             $fatal(1,"FAILED: %0d errors", errors);
        $finish;
    end
endmodule
