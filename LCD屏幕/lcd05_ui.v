`timescale 1ns/1ps
// Reusable LCD-only integration core. All inputs synchronous to clk.
module lcd05_ui #(parameter integer CLK_HZ=50000000,SPI_HALF_CYCLES=4)(
 input wire clk,rst_n,input wire [6:0] volume,effect_percent,
 input wire [11:0] keys,input wire [2:0] tone,input wire [3:0] octave,
 input wire [1:0] effect,input wire vibrato,input wire signed [5:0] bend,
 input wire auto_play,scene,scene_valid,input wire [5:0] poly,action,held,
 output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,lcd_rst_n,lcd_bl,
 output wire initialized,region_done,output wire [15:0] updates);
 wire [79:0] state_bus;
 lcd05_state #(.CLK_HZ(CLK_HZ)) state_adapter(.clk(clk),.rst_n(rst_n),
  .volume(volume),.effect_percent(effect_percent),.keys(keys),.tone(tone),.octave(octave),
  .effect(effect),.vibrato(vibrato),.bend(bend),.auto_play(auto_play),.scene(scene),
  .scene_valid(scene_valid),.poly(poly),.action(action),.held(held),.state_bus(state_bus));
 lcd03_panel #(.CLK_HZ(CLK_HZ),.SPI_HALF_CYCLES(SPI_HALF_CYCLES)) panel(
  .clk(clk),.rst_n(rst_n),.state_bus(state_bus),.lcd_sclk(lcd_sclk),.lcd_mosi(lcd_mosi),
  .lcd_cs_n(lcd_cs_n),.lcd_dc(lcd_dc),.lcd_rst_n(lcd_rst_n),.lcd_bl(lcd_bl),
  .initialized(initialized),.region_done(region_done),.updates(updates));
endmodule
