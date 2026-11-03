`timescale 1ns/1ps
// LCD05 UI test bitstream: explicit demo source; no audio/ADC/HDMI output.
module lcd05_ui_top #(parameter integer CLK_HZ=50000000,SPI_HALF_CYCLES=4)(
 input wire sys_clk,output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,lcd_rst_n,lcd_bl,
 output wire uart_tx_out,rgb_out);
 reg [15:0] por=0;
 always @(posedge sys_clk)if(!(&por))por<=por+1'b1;
 wire rst_n=&por;wire clk=sys_clk;
 wire [6:0] volume,effect_percent;wire [11:0] keys;wire [2:0] tone;wire [3:0] octave;
 wire [1:0] effect;wire vibrato;wire signed [5:0] bend;
 wire auto_play,scene,scene_valid;wire [5:0] poly,action,held;
 lcd05_demo #(.CLK_HZ(CLK_HZ)) demo(.clk(clk),.rst_n(rst_n),
  .volume(volume),.effect_percent(effect_percent),.keys(keys),.tone(tone),.octave(octave),
  .effect(effect),.vibrato(vibrato),.bend(bend),.auto_play(auto_play),.scene(scene),
  .scene_valid(scene_valid),.poly(poly),.action(action),.held(held));
 wire initialized,region_done;wire [15:0] updates;
 lcd05_ui #(.CLK_HZ(CLK_HZ),.SPI_HALF_CYCLES(SPI_HALF_CYCLES)) ui(.clk(clk),.rst_n(rst_n),
  .volume(volume),.effect_percent(effect_percent),.keys(keys),.tone(tone),.octave(octave),
  .effect(effect),.vibrato(vibrato),.bend(bend),.auto_play(auto_play),.scene(scene),
  .scene_valid(scene_valid),.poly(poly),.action(action),.held(held),
  .lcd_sclk(lcd_sclk),.lcd_mosi(lcd_mosi),.lcd_cs_n(lcd_cs_n),.lcd_dc(lcd_dc),
  .lcd_rst_n(lcd_rst_n),.lcd_bl(lcd_bl),.initialized(initialized),
  .region_done(region_done),.updates(updates));
 lcd_report #(.CLK_HZ(CLK_HZ)) report(.clk(clk),.rst_n(rst_n),.locked(initialized),
  .frames_alive(lcd_bl),.frames(updates),.tx(uart_tx_out));
 status_rgb led(.clk(clk),.rst_n(rst_n),.grb(lcd_bl?24'h080000:24'h000800),.pin(rgb_out));
endmodule
