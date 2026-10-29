`timescale 1ns/1ps
// ============================================================================
// tb_pll_hdmi.v -- do the two shipped divider sets produce the clocks the
// rest of the design assumes?
//
// The vendor model computes the output period from the primitive parameters,
// so measuring the two outputs settles what IDIV/MDIV/ODIV mean far more
// reliably than reading the (stub) IP documentation.
//
// Two configurations are checked, the 640x480 default and the 800x600
// alternative.  For each: lock comes up, the serial clock is exactly 5 x the
// pixel clock, and the absolute frequencies are within 0.1 %.
//
// The VCO is checked as arithmetic rather than by simulation.  Gowin's PnR
// rejects a VCO outside 650..1300 MHz with a warning and the behavioural model
// does not care, so a divider set that only looks right in simulation would
// sail through here and fail on the device.  (The first version of this design
// used 50 MHz * 10 = 500 MHz and was caught exactly that way.)
// ============================================================================
module tb_pll_hdmi;

    localparam real VCO_MIN = 650.0;
    localparam real VCO_MAX = 1300.0;

    reg clk_in = 1'b0;
    always #10 clk_in = ~clk_in;                  // 50 MHz

    // ---- 640x480@60: 750 MHz VCO -> 25.000 / 125.000 MHz ----
    localparam integer A_IDIV = 1, A_MDIV = 15, A_ODIV_PIX = 30, A_ODIV_SER = 6;

    wire a_pix, a_ser, a_locked;

    pll_hdmi #(
        .IDIV(A_IDIV), .MDIV(A_MDIV),
        .ODIV_PIX(A_ODIV_PIX), .ODIV_SER(A_ODIV_SER)
    ) dut_a (
        .clk_in(clk_in), .clk_pix(a_pix), .clk_pix5x(a_ser), .locked(a_locked)
    );

    // ---- 800x600@60: 800 MHz VCO -> 40.000 / 200.000 MHz ----
    localparam integer B_IDIV = 1, B_MDIV = 16, B_ODIV_PIX = 20, B_ODIV_SER = 4;

    wire b_pix, b_ser, b_locked;

    pll_hdmi #(
        .IDIV(B_IDIV), .MDIV(B_MDIV),
        .ODIV_PIX(B_ODIV_PIX), .ODIV_SER(B_ODIV_SER)
    ) dut_b (
        .clk_in(clk_in), .clk_pix(b_pix), .clk_pix5x(b_ser), .locked(b_locked)
    );

    integer errors = 0;
    integer i;
    real    t0, t_pix, t_ser, f_pix, f_ser;

    task check;
        input [8*8-1:0]    name;
        input integer      idiv, mdiv;
        input real         want_pix, want_ser;
        input real         pix_period, ser_period;
        real               f_p, f_s, vco;
        begin
            vco  = 50.0 * mdiv / idiv;
            if (vco < VCO_MIN || vco > VCO_MAX) begin
                errors = errors + 1;
                $display("FAIL %0s: VCO %0.1f MHz outside 650..1300", name, vco);
            end
            f_p = 1000.0 / pix_period;
            f_s = 1000.0 / ser_period;
            $display("INFO %0s: VCO %0.1f MHz -> pixel %0.4f MHz, serial %0.4f MHz, ratio %0.6f",
                     name, vco, f_p, f_s, pix_period / ser_period);
            if (f_p > want_pix * 1.001 || f_p < want_pix * 0.999) begin
                errors = errors + 1;
                $display("FAIL %0s: pixel clock is not %0.3f MHz", name, want_pix);
            end
            if (f_s > want_ser * 1.001 || f_s < want_ser * 0.999) begin
                errors = errors + 1;
                $display("FAIL %0s: serial clock is not %0.3f MHz", name, want_ser);
            end
            if ((pix_period / ser_period) < 4.999 || (pix_period / ser_period) > 5.001) begin
                errors = errors + 1;
                $display("FAIL %0s: serial clock is not exactly 5 x pixel clock", name);
            end
        end
    endtask

    initial begin
        $dumpfile("tb_pll_hdmi.vcd");
        $dumpvars(0, tb_pll_hdmi);

        // Wait for both to lock, with a ceiling so a dead PLL fails instead of
        // hanging.
        fork : wait_lock
            begin
                // Level-sensitive, not @(posedge): the two PLLs lock in
                // whatever order they please.
                wait (a_locked);
                wait (b_locked);
                disable wait_lock;
            end
            begin
                #200000;
                $display("FAIL PLL never locked");
                $fatal(1, "PLL_HDMI FAILED");
            end
        join

        $display("INFO locked at %0t", $time);

        // Twenty periods each, to average out model rounding.  The clocks are
        // referenced directly: a task input would be a copy and never change.
        @(posedge a_pix);
        t0 = $realtime;
        for (i = 0; i < 20; i = i + 1)
            @(posedge a_pix);
        t_pix = ($realtime - t0) / 20.0;

        @(posedge a_ser);
        t0 = $realtime;
        for (i = 0; i < 20; i = i + 1)
            @(posedge a_ser);
        t_ser = ($realtime - t0) / 20.0;

        check("640x480", A_IDIV, A_MDIV, 25.0, 125.0, t_pix, t_ser);
        f_pix = t_pix;
        f_ser = t_ser;

        @(posedge b_pix);
        t0 = $realtime;
        for (i = 0; i < 20; i = i + 1)
            @(posedge b_pix);
        t_pix = ($realtime - t0) / 20.0;

        @(posedge b_ser);
        t0 = $realtime;
        for (i = 0; i < 20; i = i + 1)
            @(posedge b_ser);
        t_ser = ($realtime - t0) / 20.0;

        check("800x600", B_IDIV, B_MDIV, 40.0, 200.0, t_pix, t_ser);

        if (errors == 0) begin
            $display("PASS both divider sets: clocks exact, 5 x ratio, VCO in range");
            $display("ALL PLL_HDMI TESTS PASSED");
        end else
            $fatal(1, "PLL_HDMI FAILED");

        $finish;
    end

endmodule
