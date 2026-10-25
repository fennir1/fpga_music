`timescale 1ns/1ps
// Tang Mega 138K / 31002: external S/V/G button -> onboard RGB LED.
// S connects to PMOD0_IO7/T18. No UART or I2C is used.
module button_test_top #(
    parameter PRESSED_LEVEL = 1'b0,
    parameter integer POR_CYCLES = 1024,
    parameter integer DEBOUNCE_CYCLES = 500000, // 10 ms at 50 MHz
    parameter integer BLINK_CYCLES = 25000000,
    parameter integer RGB_GAP_CYCLES = 15000
)(
    input wire sys_clk,
    input wire button_s,
    output reg rgb_out = 1'b0
);
    reg [15:0] por_count = 0;
    wire rst_n = por_count >= POR_CYCLES;
    always @(posedge sys_clk)
        if (por_count < POR_CYCLES) por_count <= por_count + 1'b1;

    reg key_meta = 1'b1, key_sync = 1'b1;
    always @(posedge sys_clk) begin
        key_meta <= button_s;
        key_sync <= key_meta;
    end
    reg debounced_level;
    reg [19:0] debounce_count;
    always @(posedge sys_clk or negedge rst_n) begin
        if (!rst_n) begin
            debounce_count <= 0;
            debounced_level <= !PRESSED_LEVEL;
        end else if (key_sync == debounced_level) debounce_count <= 0;
        else if (debounce_count == DEBOUNCE_CYCLES-1) begin
            debounced_level <= key_sync;
            debounce_count <= 0;
        end else debounce_count <= debounce_count + 1'b1;
    end

    reg [31:0] blink_count;
    reg blink;
    wire pressed = debounced_level == PRESSED_LEVEL;
    reg [23:0] color;
    always @* begin
        // WS2812 color byte order is G,R,B. Limit brightness to 8/255.
        if (pressed) color = 24'h000800; // pressed: steady red
        else color = blink ? 24'h080000 : 24'h000000; // released: green blink
    end

    reg [23:0] frame;
    reg [4:0] bit_index;
    reg [15:0] phase_count;
    reg active;
    always @(posedge sys_clk or negedge rst_n) begin
        if (!rst_n) begin
            blink_count <= 0; blink <= 0;
            frame <= 0; bit_index <= 23;
            phase_count <= 0; active <= 0; rgb_out <= 0;
        end else begin
            if (blink_count == BLINK_CYCLES-1) begin
                blink_count <= 0; blink <= !blink;
            end else blink_count <= blink_count + 1'b1;
            // 300 us low latch, then a complete 24-bit frame (~30 us).
            if (!active) begin
                rgb_out <= 0;
                if (phase_count == RGB_GAP_CYCLES-1) begin
                    phase_count <= 0; bit_index <= 23;
                    frame <= color; active <= 1;
                end else phase_count <= phase_count + 1'b1;
            end else begin
                rgb_out <= phase_count < (frame[bit_index] ? 35 : 18);
                if (phase_count == 62) begin
                    phase_count <= 0;
                    if (bit_index == 0) active <= 0;
                    else bit_index <= bit_index - 1'b1;
                end else phase_count <= phase_count + 1'b1;
            end
        end
    end
endmodule
