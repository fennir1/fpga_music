`timescale 1ns/1ps
// tb_velocity_bank.v -- 12 路力度捕获：峰值、默认值、取消、多键、pre-capture。
module tb_velocity_bank;
    localparam integer N = 12;

    reg clk = 0, rst_n = 0;
    reg [N-1:0]   gate_in = 0, on_in = 0;
    reg [N-1:0]   pvalid = 0, pupd = 0;
    reg [N*7-1:0] pval = 0;

    wire [N-1:0]   gate_out, on_out, busy, fallback;
    wire           event_valid;
    wire [N*7-1:0] vel;

    integer errors = 0;
    integer events = 0;
    integer pulse [0:N-1];
    integer i, j, ev0;

    always #10 clk = ~clk; // 50 MHz

    // 缩短捕获窗口到 8 拍，加快仿真；逻辑与默认参数一致。
    velocity_bank #(
        .KEYS(N), .CAPTURE_CYCLES(8), .PRE_CAPTURE_CYCLES(8),
        .DEFAULT_VELOCITY(7'd96), .MIN_VELOCITY(7'd1)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .key_gate_in(gate_in), .key_on_in(on_in),
        .pressure_value(pval), .pressure_valid(pvalid), .pressure_updated(pupd),
        .key_gate_out(gate_out), .key_on_out(on_out),
        .event_valid(event_valid), .key_velocities(vel),
        .capture_busy(busy), .fallback_used(fallback)
    );

    initial for (i = 0; i < N; i = i + 1) pulse[i] = 0;

    always @(posedge clk) begin
        if (event_valid === 1'b1) events = events + 1;
        for (j = 0; j < N; j = j + 1)
            if (on_out[j] === 1'b1) pulse[j] = pulse[j] + 1;
    end

    task do_reset;
        begin
            @(negedge clk);
            rst_n = 0; gate_in = 0; on_in = 0; pvalid = 0; pupd = 0; pval = 0;
            repeat (3) @(negedge clk);
            rst_n = 1;
            repeat (2) @(negedge clk);
        end
    endtask

    // 单键按下，可同时给一个压力样本。
    task press;
        input integer key;
        input [6:0] value;
        input with_pressure;
        begin
            @(negedge clk);
            gate_in[key] = 1'b1;
            on_in[key]   = 1'b1;
            if (with_pressure) begin
                pval[key*7 +: 7] = value;
                pvalid[key]      = 1'b1;
                pupd[key]        = 1'b1;
            end
            @(negedge clk);
            on_in[key] = 1'b0;
            pupd[key]  = 1'b0;
        end
    endtask

    task release_key;
        input integer key;
        begin
            @(negedge clk);
            gate_in[key] = 1'b0;
            @(negedge clk);
        end
    endtask

    task check_vel;
        input integer key;
        input [6:0] expect;
        input [8*28-1:0] name;
        begin
            if (vel[key*7 +: 7] !== expect) begin
                $display("FAIL %0s: key%0d vel=%0d exp=%0d", name, key,
                         vel[key*7 +: 7], expect);
                errors = errors + 1;
            end else begin
                $display("ok   %0s: key%0d vel=%0d", name, key, expect);
            end
        end
    endtask

    initial begin
        do_reset;

        // ------------------------------------------------------------
        // 1. 窗口内取峰值：40 起手，2 拍后补 80，提交应是 80。
        // ------------------------------------------------------------
        ev0 = events;
        press(0, 7'd40, 1'b1);
        @(negedge clk);
        pval[0 +: 7] = 7'd80; pupd[0] = 1'b1;
        @(negedge clk);
        pupd[0] = 1'b0;
        repeat (10) @(negedge clk);

        check_vel(0, 7'd80, "peak in window");
        if (gate_out[0] !== 1'b1) begin
            $display("FAIL peak: gate did not open"); errors = errors + 1;
        end
        if (pulse[0] !== 1) begin
            $display("FAIL peak: key_on pulses=%0d exp=1", pulse[0]); errors = errors + 1;
        end
        if (events !== ev0 + 1) begin
            $display("FAIL peak: events=%0d exp=%0d", events, ev0 + 1); errors = errors + 1;
        end

        // ------------------------------------------------------------
        // 2. 松键：门落，事件再加一次。
        // ------------------------------------------------------------
        release_key(0);
        repeat (2) @(negedge clk);
        if (gate_out[0] !== 1'b0) begin
            $display("FAIL release: gate still high"); errors = errors + 1;
        end
        if (events !== ev0 + 2) begin
            $display("FAIL release: events=%0d exp=%0d", events, ev0 + 2); errors = errors + 1;
        end
        pvalid[0] = 1'b0;

        // ------------------------------------------------------------
        // 3. 有效读到 0 压力：钳到最小力度 1，不是静音也不是默认值。
        // ------------------------------------------------------------
        do_reset;
        press(0, 7'd0, 1'b1);
        repeat (10) @(negedge clk);
        check_vel(0, 7'd1, "zero pressure clamps");
        release_key(0);
        pvalid[0] = 1'b0;

        // ------------------------------------------------------------
        // 4. 一个有效样本都没有：用默认 96 并置 fallback。
        // ------------------------------------------------------------
        do_reset;
        press(0, 7'd96, 1'b0);
        repeat (10) @(negedge clk);
        check_vel(0, 7'd96, "no sample default");
        if (fallback[0] !== 1'b1) begin
            $display("FAIL default: fallback not set"); errors = errors + 1;
        end else begin
            $display("ok   default: fallback set");
        end
        release_key(0);

        // ------------------------------------------------------------
        // 5. 窗口内松手：取消，不发门、不发事件。
        // ------------------------------------------------------------
        do_reset;
        ev0 = events;
        press(0, 7'd40, 1'b1);
        repeat (2) @(negedge clk);
        release_key(0);
        repeat (8) @(negedge clk);
        if (gate_out[0] !== 1'b0) begin
            $display("FAIL cancel: gate opened"); errors = errors + 1;
        end else if (events !== ev0) begin
            $display("FAIL cancel: events=%0d exp=%0d", events, ev0); errors = errors + 1;
        end else begin
            $display("ok   cancel: no gate, no event");
        end

        // ------------------------------------------------------------
        // 6. 两个键同一拍按下：各自锁存自己的力度，事件只发一次。
        // ------------------------------------------------------------
        do_reset;
        ev0 = events;
        @(negedge clk);
        gate_in[1] = 1'b1; on_in[1] = 1'b1;
        pval[1*7 +: 7] = 7'd50; pvalid[1] = 1'b1; pupd[1] = 1'b1;
        gate_in[2] = 1'b1; on_in[2] = 1'b1;
        pval[2*7 +: 7] = 7'd90; pvalid[2] = 1'b1; pupd[2] = 1'b1;
        @(negedge clk);
        on_in[1] = 1'b0; on_in[2] = 1'b0;
        pupd[1] = 1'b0; pupd[2] = 1'b0;
        repeat (10) @(negedge clk);

        check_vel(1, 7'd50, "chord key1");
        check_vel(2, 7'd90, "chord key2");
        if (gate_out[1] !== 1'b1 || gate_out[2] !== 1'b1) begin
            $display("FAIL chord: gate"); errors = errors + 1;
        end
        if (events !== ev0 + 1) begin
            $display("FAIL chord: events=%0d exp=%0d", events, ev0 + 1);
            errors = errors + 1;
        end

        // ------------------------------------------------------------
        // 7. pre-capture：按下前一拍刚采到 70，窗口内没有新样本，
        //    也应把 70 当近似值，而不是退回默认 96。
        // ------------------------------------------------------------
        do_reset;
        @(negedge clk);
        pval[0 +: 7] = 7'd70; pvalid[0] = 1'b1; pupd[0] = 1'b1;
        @(negedge clk);
        pupd[0] = 1'b0;
        @(negedge clk);
        gate_in[0] = 1'b1; on_in[0] = 1'b1;
        @(negedge clk);
        on_in[0] = 1'b0;
        repeat (10) @(negedge clk);
        check_vel(0, 7'd70, "pre-capture seed");

        if (errors == 0) $display("PASS: velocity_bank");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
