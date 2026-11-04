`timescale 1ns/1ps
// test_mode_policy 自检：测试模式下所有强制信号必须同时生效，
// 退出后全部恢复为原始输入/低电平。
module tb_test_mode_policy;
    reg test_mode = 1'b0;
    reg [2:0] timbre_sel_in = 3'd3;

    wire [2:0] timbre_sel_out;
    wire fx_bypass;
    wire vibrato_disable;
    wire freeze;
    wire octave_disable;
    wire autoplay_disable;
    wire guitar_disable;

    integer errors = 0;

    test_mode_policy #(
        .TEST_TIMBRE(3'd6)
    ) dut (
        .test_mode(test_mode),
        .timbre_sel_in(timbre_sel_in),
        .timbre_sel_out(timbre_sel_out),
        .fx_bypass(fx_bypass),
        .vibrato_disable(vibrato_disable),
        .freeze(freeze),
        .octave_disable(octave_disable),
        .autoplay_disable(autoplay_disable),
        .guitar_disable(guitar_disable)
    );

    task check_idle;
        input [8*32-1:0] label;
        begin
            #1;
            if (timbre_sel_out !== timbre_sel_in || fx_bypass !== 1'b0 ||
                vibrato_disable !== 1'b0 || freeze !== 1'b0 ||
                octave_disable !== 1'b0 || autoplay_disable !== 1'b0 ||
                guitar_disable !== 1'b0) begin
                $display("FAIL %0s: timbre=%0d fx=%b vib=%b freeze=%b oct=%b auto=%b guitar=%b",
                    label, timbre_sel_out, fx_bypass, vibrato_disable,
                    freeze, octave_disable, autoplay_disable, guitar_disable);
                errors = errors + 1;
            end
        end
    endtask

    task check_test;
        input [8*32-1:0] label;
        begin
            #1;
            if (timbre_sel_out !== 3'd6 || fx_bypass !== 1'b1 ||
                vibrato_disable !== 1'b1 || freeze !== 1'b1 ||
                octave_disable !== 1'b1 || autoplay_disable !== 1'b1 ||
                guitar_disable !== 1'b1) begin
                $display("FAIL %0s: timbre=%0d fx=%b vib=%b freeze=%b oct=%b auto=%b guitar=%b",
                    label, timbre_sel_out, fx_bypass, vibrato_disable,
                    freeze, octave_disable, autoplay_disable, guitar_disable);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        check_idle("idle timbre 3");

        timbre_sel_in = 3'd7;
        check_idle("idle timbre 7");

        test_mode = 1'b1;
        check_test("test mode on");

        timbre_sel_in = 3'd2;
        check_test("test mode ignores input");

        test_mode = 1'b0;
        check_idle("restore timbre 2");

        if (errors == 0) $display("PASS: test mode policy");
        else             $display("FAILED with %0d error(s)", errors);
        $finish;
    end
endmodule
