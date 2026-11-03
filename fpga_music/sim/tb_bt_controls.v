`timescale 1ns/1ps
module tb_bt_controls;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,set=0,up=0,down=0,next=0,bypass=0,force_dry=0;
 reg[6:0] value=0;wire[6:0] volume;
 wire[2:0] timbre;
 wire signed[7:0] octave;
 wire[1:0] mode,requested;
 volume_control vol(.clk(clk),.rst_n(rst_n),.volume_up(up),.volume_down(down),.ext_set(set),.ext_value(value),.master_volume(volume));
 timbre_control tim(.clk(clk),.rst_n(rst_n),.timbre_press(next),.ext_set(set),.ext_value(value[2:0]),.timbre_sel(timbre));
 octave_control oct(.clk(clk),.rst_n(rst_n),.up_event(up),.down_event(down),.ext_set(set),.ext_value(value[3:0]),
  .note_ids_in({12{7'd60}}),.note_ids_out(),.octave_offset(octave),.octave_changed(),.at_min(),.at_max(),.note_valid(),.range_error());
 effect_control_v2 fx(.clk(clk),.rst_n(rst_n),.next_event(next),.bypass_toggle(bypass),.sample_en(1'b1),
  .wet_gain_q8(9'd0),.effect_ready(1'b1),.ext_set(set),.ext_value(value[1:0]),.force_bypass(force_dry),
  .requested_mode(requested),.effect_mode(mode),.mode_changed(),.wet_mute(),.switching());
 task tick;begin @(negedge clk);end endtask
 initial begin
  repeat(3)tick;rst_n=1;tick;value=1;set=1;up=1;next=1;tick;set=0;up=0;next=0;tick;
  if(volume!=1 || timbre!=1 || octave!=1 || mode!=1)$fatal(1,"Bluetooth must win simultaneous local event");
  up=1;next=1;tick;up=0;next=0;repeat(2)tick;
  if(volume!=5 || timbre!=2 || octave!=2 || mode!=2)$fatal(1,"local controls must continue from phone state");
  force_dry=1;repeat(2)tick;if(mode!=0)$fatal(1,"forced dry");
  value=3;set=1;tick;set=0;tick;if(mode!=0 || requested!=3)$fatal(1,"remember FX selection during test");
  force_dry=0;repeat(2)tick;if(mode!=3)$fatal(1,"restore selected FX after test");
  $display("ALL PASS: Bluetooth/local control arbitration and test-mode FX restore");$finish;
 end
endmodule
