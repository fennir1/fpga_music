`timescale 1ns/1ps
// distance_trigger 的自检测试：回差、静默期、坏数据、单周期脉冲。
module tb_distance_trigger;
    localparam integer CLK_HZ = 1_000_000;      // 仿真用 1 MHz，参数按比例缩小
    localparam integer REFRACTORY_US = 400;     // 400 个时钟

    reg clk = 0;
    reg rst_n = 0;
    reg measurement_done = 0;
    reg valid = 0;
    reg [15:0] distance_mm = 0;
    wire trigger;
    wire armed;
    integer errors = 0;

    distance_trigger #(
        .CLK_HZ(CLK_HZ),
        .TRIGGER_MM(16'd200),
        .REARM_MM(16'd250),
        .REFRACTORY_US(REFRACTORY_US)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .measurement_done(measurement_done),
        .valid(valid),
        .distance_mm(distance_mm),
        .trigger(trigger),
        .armed(armed)
    );

    always #500 clk = ~clk;   // 1 us 周期

    task measure(input [15:0] d, input v, input exp_trigger);
        begin
            @(negedge clk);
            distance_mm = d;
            valid = v;
            measurement_done = 1'b1;
            @(negedge clk);
            measurement_done = 1'b0;
            if (trigger !== exp_trigger) begin
                $display("FAIL: d=%0d valid=%0d expected trigger=%0d got %0d (armed=%0d)",
                         d, v, exp_trigger, trigger, armed);
                errors = errors + 1;
            end
            if (exp_trigger) begin
                @(negedge clk);
                if (trigger !== 1'b0) begin
                    $display("FAIL: trigger pulse longer than one cycle");
                    errors = errors + 1;
                end
            end
        end
    endtask

    task check_armed(input exp_armed);
        begin
            if (armed !== exp_armed) begin
                $display("FAIL: expected armed=%0d got %0d", exp_armed, armed);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (5) @(negedge clk);
        rst_n = 1;
        repeat (2) @(negedge clk);
        check_armed(1'b1);

        // 远距离不触发
        measure(16'd300, 1'b1, 1'b0);
        check_armed(1'b1);

        // 第一次近距离触发，之后 disarm
        measure(16'd180, 1'b1, 1'b1);
        check_armed(1'b0);

        // 静默期内连续近距离不再触发
        measure(16'd180, 1'b1, 1'b0);
        measure(16'd180, 1'b1, 1'b0);

        // 静默期内即使回到远处也不 re-arm
        measure(16'd260, 1'b1, 1'b0);
        check_armed(1'b0);

        // 等静默期结束（400 个 1 us 时钟）
        repeat (450) @(posedge clk);

        // 240 mm 在回差带内，不 re-arm
        measure(16'd240, 1'b1, 1'b0);
        check_armed(1'b0);

        // 260 mm 才 re-arm
        measure(16'd260, 1'b1, 1'b0);
        check_armed(1'b1);

        // re-arm 后近距离再次触发
        measure(16'd190, 1'b1, 1'b1);
        check_armed(1'b0);

        repeat (450) @(posedge clk);

        // 坏数据不触发、也不改变 armed
        measure(16'd100, 1'b0, 1'b0);
        check_armed(1'b0);

        // 坏数据之后正常远处数据可以 re-arm
        measure(16'd260, 1'b1, 1'b0);
        check_armed(1'b1);

        if (errors == 0)
            $display("PASS: distance_trigger");
        else
            $display("FAIL: distance_trigger (%0d errors)", errors);
        $finish;
    end
endmodule
