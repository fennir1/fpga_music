`timescale 1ns/1ps
// latency_probe 单元测试：1 MHz 时钟（1 周期 = 1 us），超时 200 周期。
// 用 run.ps1 跑：iverilog + vvp。
module latency_probe_tb;
    localparam integer CLK_HZ = 1000000;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg [11:0] touch_on = 12'd0;
    reg [11:0] capture_on = 12'd0;
    reg voice_alloc = 1'b0;
    reg synth_valid = 1'b0;
    reg dac_valid = 1'b0;

    wire [19:0] lat_capture, lat_alloc, lat_synth, lat_fx, lat_total;
    wire [19:0] lat_min, lat_max;
    wire [31:0] lat_sum;
    wire [15:0] lat_count;
    wire lat_valid;

    latency_probe #(.CLK_HZ(CLK_HZ), .TIMEOUT_US(200)) dut (
        .clk(clk), .rst_n(rst_n),
        .touch_on(touch_on), .capture_on(capture_on),
        .voice_alloc(voice_alloc), .synth_valid(synth_valid), .dac_valid(dac_valid),
        .lat_capture(lat_capture), .lat_alloc(lat_alloc), .lat_synth(lat_synth),
        .lat_fx(lat_fx), .lat_total(lat_total),
        .lat_min(lat_min), .lat_max(lat_max),
        .lat_sum(lat_sum), .lat_count(lat_count), .lat_valid(lat_valid)
    );

    always #500 clk = ~clk;   // 1 us 周期

    integer errors = 0;

    task step;
        begin @(negedge clk); #1; end
    endtask

    task clear_inputs;
        begin
            touch_on = 12'd0; capture_on = 12'd0;
            voice_alloc = 1'b0; synth_valid = 1'b0; dac_valid = 1'b0;
        end
    endtask

    task check20;
        input [8*32-1:0] name;
        input [19:0] got;
        input [19:0] want;
        begin
            if (got !== want) begin
                $display("FAIL %0s: got %0d want %0d", name, got, want);
                errors = errors + 1;
            end else begin
                $display("ok   %0s = %0d", name, got);
            end
        end
    endtask

    // 一次完整事件：touch -> 100 拍 -> capture -> 5 拍 -> alloc -> 15 拍 -> synth
    // -> 5 拍 -> dac
    task full_event;
        begin
            clear_inputs();
            touch_on = 12'h001; step();
            clear_inputs(); repeat (99) step();
            capture_on = 12'h001; step();
            clear_inputs(); repeat (4) step();
            voice_alloc = 1'b1; step();
            clear_inputs(); repeat (14) step();
            synth_valid = 1'b1; step();
            clear_inputs(); repeat (4) step();
            dac_valid = 1'b1; step();
            clear_inputs();
        end
    endtask

    initial begin
        rst_n = 1'b0;
        repeat (3) step();
        rst_n = 1'b1;
        step();

        // ---- 1. 正常事件 -------------------------------------------------
        full_event();
        step();
        $display("-- case 1: 完整事件 --");
        check20("capture", lat_capture, 20'd100);
        check20("alloc",   lat_alloc,   20'd5);
        check20("synth",   lat_synth,   20'd15);
        check20("fx",      lat_fx,      20'd5);
        check20("total",   lat_total,   20'd125);
        check20("min",     lat_min,     20'd125);
        check20("max",     lat_max,     20'd125);
        if (lat_count !== 16'd1) begin
            $display("FAIL count: got %0d want 1", lat_count); errors = errors + 1;
        end
        if (lat_sum !== 32'd125) begin
            $display("FAIL sum: got %0d want 125", lat_sum); errors = errors + 1;
        end

        // ---- 2. 同拍 alloc/synth/dac -------------------------------------
        clear_inputs();
        touch_on = 12'h001; step();
        clear_inputs(); repeat (9) step();
        capture_on = 12'h001; step();
        clear_inputs(); repeat (4) step();
        voice_alloc = 1'b1; synth_valid = 1'b1; step();
        clear_inputs(); step();
        dac_valid = 1'b1; step();
        clear_inputs(); step();
        $display("-- case 2: alloc/synth 同拍 --");
        check20("capture", lat_capture, 20'd10);
        check20("alloc",   lat_alloc,   20'd5);
        check20("synth",   lat_synth,   20'd0);
        check20("fx",      lat_fx,      20'd2);
        check20("total",   lat_total,   20'd17);

        // ---- 3. 捕获窗口被绕过（无 capture 直接 alloc）--------------------
        clear_inputs();
        touch_on = 12'h002; step();
        clear_inputs(); repeat (2) step();
        voice_alloc = 1'b1; step();
        clear_inputs(); step();
        synth_valid = 1'b1; step();
        clear_inputs(); step();
        dac_valid = 1'b1; step();
        clear_inputs(); step();
        $display("-- case 3: 无捕获窗口 --");
        check20("capture", lat_capture, 20'd0);
        check20("alloc",   lat_alloc,   20'd3);
        check20("total",   lat_total,   20'd7);

        // ---- 4. 超时丢弃 --------------------------------------------------
        clear_inputs();
        touch_on = 12'h004; step();
        clear_inputs(); repeat (250) step();
        $display("-- case 4: 超时 --");
        if (lat_count !== 16'd3) begin
            $display("FAIL count after timeout: got %0d want 3", lat_count);
            errors = errors + 1;
        end else $display("ok   count = 3 (超时事件未计入)");
        check20("max", lat_max, 20'd125);
        check20("min", lat_min, 20'd7);

        // 超时之后再按一次，仍然能测到
        full_event(); step();
        $display("-- case 5: 超时后恢复 --");
        if (lat_count !== 16'd4) begin
            $display("FAIL count: got %0d want 4", lat_count); errors = errors + 1;
        end else $display("ok   count = 4");

        if (errors == 0) $display("PASS");
        else $display("FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
