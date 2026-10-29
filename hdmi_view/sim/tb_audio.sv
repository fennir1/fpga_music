`timescale 1ns/1ps
module tb_audio;
 reg clk=0;always #10 clk=~clk;
 reg rst=0;wire req,bck,ws,din,pv,pc,sv,sc;wire signed[15:0]sp,pp;wire[1:0]stage;
 scope_demo_source #(.STAGE_SAMPLES(96)) source(clk,rst,req,sp,sv,sc,stage);
 pt8211_scope_tx tx(clk,rst,sp,sv,sc,req,bck,ws,din,pp,pv,pc);
 integer ticks=0,last_edge=0,edges=0,frames=0,bits=0,channels=0,clip_frames=0,nonzero=0;
 integer silent=0;reg last_bck=0;reg[15:0]word=0,expected_word=0;reg expected_clip;
 always@(posedge clk)begin
   #1;
   if(!rst)begin ticks=0;last_edge=0;edges=0;last_bck=0;end
   else begin
    ticks=ticks+1;
    if(pv)begin expected_word=pp;expected_clip=pc;frames=frames+1;
      if(pc)clip_frames=clip_frames+1;if(pp!=0)nonzero=nonzero+1;else silent=silent+1;
      if(pc&&pp!==16'h7fff&&pp!==16'h8000)$fatal(1,"clip tag does not match saturation");end
    if(bck!=last_bck)begin
      if(edges!=0&&(ticks-last_edge<16||ticks-last_edge>17))$fatal(1,"BCK half period");
      last_edge=ticks;edges=edges+1;
      if(bck)begin
       // Initial rising edge precedes the first falling-edge word setup.
       if(frames>0)begin
        if(ws!==(channels[0]))$fatal(1,"WS framing at %0d",channels);
        word={word[14:0],din};bits=bits+1;
        if(bits==16)begin
          if(word!==expected_word)$fatal(1,"PT8211 decode %h vs tap %h",word,expected_word);
          channels=channels+1;bits=0;
        end
       end
      end
    end
    last_bck=bck;
    if(ticks==3125&&edges!=192)$fatal(1,"rational average divider %0d",edges);
    if(channels==900)begin
     if(clip_frames==0||nonzero==0||silent==0)$fatal(1,"missing demo stages");
     $display("ALL AUDIO CHECKS PASSED: %0d stereo frames; clip=%0d; exact serial/tap PCM",frames,clip_frames);$finish;
    end
   end
 end
 initial begin repeat(5)@(negedge clk);rst=1;end
 initial begin #15000000;$fatal(1,"timeout");end
endmodule
