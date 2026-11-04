`timescale 1ns/1ps
// Instrument status adapter for the upstream music_lcd05_ui.
module music_lcd_status #(
    parameter integer CLK_HZ = 50000000,
    parameter integer SPI_HALF_CYCLES = 4,
    parameter integer VOICE_COUNT = 32,
    parameter integer BASE_NOTE = 60
) (
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire [6:0]               master_volume,
    input  wire [6:0]               fx_wet_position,
    input  wire                     fx_wet_valid,
    input  wire                     fx_wet_strobe,
    input  wire [11:0]              key_gate,
    input  wire [2:0]               timbre_sel,
    input  wire signed [7:0]        octave_offset,
    input  wire [1:0]               effect_mode,
    input  wire                     vibrato_held,
    input  wire signed [15:0]       bend_q15,
    input  wire [VOICE_COUNT-1:0]   voice_active,
    input  wire                     auto_play,
    input  wire                     hdmi_scene,
    input  wire                     hdmi_scene_valid,
    output wire                     lcd_sclk,
    output wire                     lcd_mosi,
    output wire                     lcd_cs_n,
    output wire                     lcd_dc,
    output wire                     lcd_rst_n,
    output wire                     lcd_bl,
    output wire                     initialized,
    output wire                     region_done,
    output wire [15:0]              updates
);
    localparam integer POLY_LEVELS = $clog2(VOICE_COUNT);
    localparam integer POLY_LEAVES = 1 << POLY_LEVELS;
    localparam signed [8:0] BASE_OCTAVE = BASE_NOTE / 12 - 1;

    reg [6:0] volume_q, wet_q;
    reg [11:0] keys_q;
    reg [2:0] tone_q;
    reg signed [7:0] octave_offset_q;
    reg [1:0] effect_q;
    reg vibrato_q;
    reg signed [15:0] bend_q;
    reg [VOICE_COUNT-1:0] active_q;
    reg auto_q, scene_q, scene_valid_q;

    // Sample the audio/control registers before LCD-specific arithmetic.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            volume_q <= 0;
            wet_q <= 0;
            keys_q <= 0;
            tone_q <= 0;
            octave_offset_q <= 0;
            effect_q <= 0;
            vibrato_q <= 0;
            bend_q <= 0;
            active_q <= 0;
            auto_q <= 0;
            scene_q <= 0;
            scene_valid_q <= 0;
        end else begin
            volume_q <= master_volume;
            if (fx_wet_valid && fx_wet_strobe)
                wet_q <= fx_wet_position;
            keys_q <= key_gate;
            tone_q <= timbre_sel;
            octave_offset_q <= octave_offset;
            effect_q <= effect_mode;
            vibrato_q <= vibrato_held;
            bend_q <= bend_q15;
            active_q <= voice_active;
            auto_q <= auto_play;
            scene_q <= hdmi_scene;
            scene_valid_q <= hdmi_scene_valid;
        end
    end

    // For p = 100*x and 0 <= x <= 127, (p + (p >> 7) + 1) >> 7
    // equals floor(100*x/127). Split the scaling over two clocks.
    reg [13:0] volume_product, wet_product;
    reg [6:0] volume_percent, wet_percent;
    wire [13:0] volume_corrected = volume_product + (volume_product >> 7) + 14'd1;
    wire [13:0] wet_corrected = wet_product + (wet_product >> 7) + 14'd1;
    wire signed [8:0] octave_value = BASE_OCTAVE + $signed(octave_offset_q);
    reg [3:0] octave_digit;
    reg signed [5:0] bend_semitones;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            volume_product <= 0;
            wet_product <= 0;
            volume_percent <= 0;
            wet_percent <= 0;
            octave_digit <= 4'hf;
            bend_semitones <= 0;
        end else begin
            volume_product <= volume_q * 7'd100;
            wet_product <= wet_q * 7'd100;
            volume_percent <= volume_corrected[13:7];
            wet_percent <= wet_corrected[13:7];
            if (octave_value < 0 || octave_value > 9)
                octave_digit <= 4'hf;
            else
                octave_digit <= octave_value[3:0];

            // Round the default approximately +/-2 semitone range.
            // Thresholds are based on ratio = 1 + bend_q15 / 32768.
            if (bend_q >= 16'sd2966)
                bend_semitones <= 6'sd2;
            else if (bend_q >= 16'sd961)
                bend_semitones <= 6'sd1;
            else if (bend_q <= -16'sd2720)
                bend_semitones <= -6'sd2;
            else if (bend_q <= -16'sd933)
                bend_semitones <= -6'sd1;
            else
                bend_semitones <= 6'sd0;
        end
    end

    wire [5:0] poly_tree [1:2*POLY_LEAVES];
    genvar leaf, level, node;
    generate
        for (leaf = 0; leaf < POLY_LEAVES; leaf = leaf + 1) begin : g_leaf
            if (leaf < VOICE_COUNT)
                assign poly_tree[POLY_LEAVES + leaf] = {5'd0, active_q[leaf]};
            else
                assign poly_tree[POLY_LEAVES + leaf] = 6'd0;
        end
        for (level = 0; level < POLY_LEVELS; level = level + 1) begin : g_level
            for (node = (POLY_LEAVES >> (level + 1)); node < (POLY_LEAVES >> level);
                 node = node + 1) begin : g_node
                reg [5:0] count_q;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n)
                        count_q <= 0;
                    else
                        count_q <= poly_tree[2*node] + poly_tree[2*node + 1];
                end
                assign poly_tree[node] = count_q;
            end
        end
    endgenerate

    // One action pulse when the displayed control value changes.
    reg [2:0] inputs_ready;
    reg [6:0] prev_volume, prev_wet;
    reg [2:0] prev_tone;
    reg [3:0] prev_octave;
    reg [1:0] prev_effect;
    reg prev_vibrato;
    reg signed [5:0] prev_bend;
    reg [5:0] action;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inputs_ready <= 0;
            prev_volume <= 0;
            prev_wet <= 0;
            prev_tone <= 0;
            prev_octave <= 4'hf;
            prev_effect <= 0;
            prev_vibrato <= 0;
            prev_bend <= 0;
            action <= 0;
        end else begin
            inputs_ready <= {inputs_ready[1:0], 1'b1};
            prev_volume <= volume_percent;
            prev_wet <= wet_percent;
            prev_tone <= tone_q;
            prev_octave <= octave_digit;
            prev_effect <= effect_q;
            prev_vibrato <= vibrato_q;
            prev_bend <= bend_semitones;
            action <= inputs_ready[2] ? {
                bend_semitones != prev_bend,
                vibrato_q != prev_vibrato,
                (effect_q != prev_effect) || (wet_percent != prev_wet),
                octave_digit != prev_octave,
                tone_q != prev_tone,
                volume_percent != prev_volume
            } : 6'b0;
        end
    end

    music_lcd05_ui #(.CLK_HZ(CLK_HZ), .SPI_HALF_CYCLES(SPI_HALF_CYCLES)) u_ui (
        .clk(clk), .rst_n(rst_n),
        .volume(volume_percent), .effect_percent(wet_percent),
        .keys(keys_q), .tone(tone_q), .octave(octave_digit),
        .effect(effect_q), .vibrato(vibrato_q), .bend(bend_semitones),
        .auto_play(auto_q), .scene(scene_q), .scene_valid(scene_valid_q),
        .poly(poly_tree[1]), .action(action), .held({1'b0, vibrato_q, 4'b0}),
        .lcd_sclk(lcd_sclk), .lcd_mosi(lcd_mosi), .lcd_cs_n(lcd_cs_n),
        .lcd_dc(lcd_dc), .lcd_rst_n(lcd_rst_n), .lcd_bl(lcd_bl),
        .initialized(initialized), .region_done(region_done), .updates(updates)
    );
endmodule

`timescale 1ns/1ps
// Reusable LCD-only integration core. All inputs synchronous to clk.
module music_lcd05_ui #(parameter integer CLK_HZ=50000000,SPI_HALF_CYCLES=4)(
 input wire clk,rst_n,input wire [6:0] volume,effect_percent,
 input wire [11:0] keys,input wire [2:0] tone,input wire [3:0] octave,
 input wire [1:0] effect,input wire vibrato,input wire signed [5:0] bend,
 input wire auto_play,scene,scene_valid,input wire [5:0] poly,action,held,
 output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,lcd_rst_n,lcd_bl,
 output wire initialized,region_done,output wire [15:0] updates);
 wire [79:0] state_bus;
 music_lcd05_state #(.CLK_HZ(CLK_HZ)) state_adapter(.clk(clk),.rst_n(rst_n),
  .volume(volume),.effect_percent(effect_percent),.keys(keys),.tone(tone),.octave(octave),
  .effect(effect),.vibrato(vibrato),.bend(bend),.auto_play(auto_play),.scene(scene),
  .scene_valid(scene_valid),.poly(poly),.action(action),.held(held),.state_bus(state_bus));
 music_lcd_panel #(.CLK_HZ(CLK_HZ),.SPI_HALF_CYCLES(SPI_HALF_CYCLES)) panel(
  .clk(clk),.rst_n(rst_n),.state_bus(state_bus),.lcd_sclk(lcd_sclk),.lcd_mosi(lcd_mosi),
  .lcd_cs_n(lcd_cs_n),.lcd_dc(lcd_dc),.lcd_rst_n(lcd_rst_n),.lcd_bl(lcd_bl),
  .initialized(initialized),.region_done(region_done),.updates(updates));
endmodule

`timescale 1ns/1ps
// Same-clock actual applied parameters. action/held: volume,tone,octave,FX,vibrato,bend.
// Slider producer must filter noise; pulse action only for accepted control responses.
module music_lcd05_state #(parameter integer CLK_HZ=50000000,HOLD_CYCLES=CLK_HZ/5*4)(
 input wire clk,rst_n,input wire [6:0] volume,effect_percent,
 input wire [11:0] keys,input wire [2:0] tone,input wire [3:0] octave,
 input wire [1:0] effect,input wire vibrato,input wire signed [5:0] bend,
 input wire auto_play,scene,scene_valid,input wire [5:0] poly,action,held,
 output reg [79:0] state_bus);
 reg [31:0] hold_count[0:5];integer i;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)for(i=0;i<6;i=i+1)hold_count[i]<=0;
  else for(i=0;i<6;i=i+1)
   if(action[i] || held[i])hold_count[i]<=HOLD_CYCLES;
   else if(hold_count[i]!=0)hold_count[i]<=hold_count[i]-1'b1;
 end
 always @*begin
  state_bus=0;
  state_bus[24:18]=(volume>100)?7'd100:volume;
  state_bus[36:25]=keys;state_bus[39:37]=tone;
  state_bus[47:40]=(octave<=9)?8'd48+octave:8'h2d;
  state_bus[49:48]=effect;state_bus[56:50]=(effect_percent>100)?7'd100:effect_percent;
  state_bus[57]=vibrato;state_bus[58]=scene;state_bus[59]=scene_valid;state_bus[65:60]=poly;
  state_bus[70]=(hold_count[0]!=0);state_bus[66]=(hold_count[1]!=0);
  state_bus[67]=(hold_count[2]!=0);state_bus[68]=(hold_count[3]!=0);
  state_bus[69]=(hold_count[4]!=0);state_bus[71]=(hold_count[5]!=0);
  // Display saturates signed semitones to -9..+9. No claim about engine range.
  state_bus[77:72]=(bend>9)?6'sd9:((bend< -9)?-6'sd9:bend);
  state_bus[78]=auto_play;
 end
endmodule
