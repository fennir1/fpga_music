`timescale 1ns/1ps
module tb_display;
 reg ac=0,pc=0,run_audio=1;always #5 if(run_audio)ac=~ac;always #6.5 pc=~pc;
 reg rst=0,req=0;wire signed[15:0]sample;wire valid,clip;wire[1:0]stage;
 scope_demo_source #(.STAGE_SAMPLES(4096)) source(ac,rst,req,sample,valid,clip,stage);
 wire xy_v;wire signed[15:0]xx,yy;
 pcm_delay32 delay(ac,rst,valid,sample,xy_v,xx,yy);
 reg[11:0]x=0,y=0;reg de=0,hs=0,vs=0,fe=0;wire[23:0]rgb;wire od,oh,ov;
 audio_visualizer scope(.audio_clk(ac),.audio_rst_n(rst),.sample_valid(valid),.sample(sample),.clip_in(clip),
   .xy_valid(xy_v),.x_sample(xx),.y_sample(yy),.pixel_clk(pc),.pixel_rst_n(rst),
   .x(x),.y(y),.de(de),.hs(hs),.vs(vs),.frame_end(fe),.test_source(1'b1),.delay_xy(1'b1),
   .rgb(rgb),.out_de(od),.out_hs(oh),.out_vs(ov));
 // Accelerated display test only. Production uses 100ms auto/stale, 10ms meter windows.
 defparam scope.capture.AUTO_SAMPLES=128;
 defparam scope.capture.METER_SAMPLES=16;
 defparam scope.link.STALE_CYCLES=1000000;
 defparam scope.xy_link.STALE_CYCLES=1000000;
 integer n,i,j,k,file,cyan_count,blue_count,xy_count;reg auto_frames=1;integer frame_timer=0;
 always@(negedge pc)if(auto_frames)begin
   frame_timer=frame_timer+1;fe=(frame_timer==800);if(frame_timer==800)frame_timer=0;
 end
 always@(posedge ac)if(rst)begin
   if(scope.wr_en&&scope.trace_valid&&scope.wr_addr[9]==scope.read_bank)$fatal(1,"wave bank ownership");
   if(scope.xy_wr_en&&scope.xy_trace_valid&&scope.xy_wr_addr[14]==scope.xy_read_bank)$fatal(1,"XY bank ownership");
 end
 task dump(input integer scene);begin
   auto_frames=0;@(negedge ac);run_audio=0;@(negedge pc);fe=1;@(negedge pc);fe=0;repeat(4)@(negedge pc);
   case(scene)
    0:file=$fopen("build/sim/silence.ppm","wb");1:file=$fopen("build/sim/tone.ppm","wb");
    2:file=$fopen("build/sim/dual.ppm","wb");3:file=$fopen("build/sim/clip.ppm","wb");
    4:file=$fopen("build/sim/stale.ppm","wb");
   endcase
   $fwrite(file,"P6\n1024 600\n255\n");cyan_count=0;blue_count=0;xy_count=0;
   if(!scope.trace_valid||!scope.fft_valid||!scope.xy_trace_valid)$fatal(1,"incomplete publication %d",scene);
   if(scene==0&&(scope.display_stats[15:0]!=0||scope.fft_heights!=0))$fatal(1,"nonzero silent level/FFT");
   if(scene==3&&!scope.display_stats[18])$fatal(1,"missing clip");
   for(j=0;j<600;j=j+1)begin
    for(i=0;i<1024;i=i+1)begin
     @(negedge pc);x=i;y=j;de=1;hs=i[0];vs=j[0];
     // Register stage 2 emits the previous input pixel. Flush by one extra pixel at row end.
     @(posedge pc);#1;
     if(i>0)begin
      if(!od||oh!==(i-1)%2||ov!==j[0])$fatal(1,"two-pixel RGB/control alignment");
      if(rgb===24'h00e5c4)cyan_count=cyan_count+1;
      if(rgb===24'h498eff)blue_count=blue_count+1;
      if(rgb===24'hffcc66&&i-1>=704&&i-1<960&&j>=288&&j<544)xy_count=xy_count+1;
      $fwrite(file,"%c%c%c",rgb[23:16],rgb[15:8],rgb[7:0]);
     end
    end
    @(negedge pc);x=1024;de=0;@(posedge pc);#1;
    if(!od||oh!==1'b1||ov!==j[0])$fatal(1,"last pixel flush");
    $fwrite(file,"%c%c%c",rgb[23:16],rgb[15:8],rgb[7:0]);
   end
   $fclose(file);
   if(scene<4&&cyan_count<800)$fatal(1,"missing waveform");
   if(scene>0&&scene<4&&(blue_count<100||xy_count<20))$fatal(1,"missing FFT or XY scene %0d: %0d %0d",scene,blue_count,xy_count);
   if(scene==0&&blue_count!=0)$fatal(1,"silent FFT bars");
   if(scene==4&&(blue_count!=0||cyan_count!=0||xy_count!=0))$fatal(1,"stale visuals still bright");
   @(negedge pc);de=0;auto_frames=1;run_audio=1;
   $display("RTL scene %0d: wave=%0d FFT=%0d XY=%0d peak=%0d clip=%b",scene,cyan_count,blue_count,xy_count,scope.display_stats[15:0],scope.display_stats[18]);
 end endtask
 initial begin
   repeat(4)@(negedge ac);rst=1;
   for(k=0;k<4;k=k+1)begin
     for(n=0;n<4096;n=n+1)begin
       @(negedge ac);req=1;@(negedge ac);req=0;repeat(158)@(negedge ac);
     end
     repeat(2000)@(negedge pc);dump(k);
   end
   repeat(1010000)@(negedge pc);if(scope.data_alive||scope.xy_alive)$fatal(1,"no stale detection");dump(4);
   $display("ALL DISPLAY CHECKS PASSED: wave/FFT/XY, asynchronous clocks, bank ownership, TWO-pixel alignment, 5 complete RTL frames");$finish;
 end
 initial begin #250000000;$fatal(1,"display timeout");end
endmodule
