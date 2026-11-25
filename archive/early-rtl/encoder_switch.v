`timescale 1ns/1ps
// KY-040 integrated shaft switch only; not an external button test.
module encoder_switch #(parameter integer DEBOUNCE_CYCLES=250000)(
    input wire clk, rst_n, pin_n,
    output wire held,
    output reg press, release_pulse,
    output reg [15:0] press_count, release_count
);
    wire level, ready;
    reg previous;
    input_filter #(.STABLE_CYCLES(DEBOUNCE_CYCLES)) filter(
        .clk(clk), .rst_n(rst_n), .pin(pin_n), .stable(level), .ready(ready));
    assign held = ready && !level;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            previous<=0; press<=0; release_pulse<=0; press_count<=0; release_count<=0;
        end else begin
            previous<=held; press<=0; release_pulse<=0;
            if (held && !previous) begin press<=1; press_count<=press_count+1'b1; end
            if (!held && previous) begin release_pulse<=1; release_count<=release_count+1'b1; end
        end
    end
endmodule
