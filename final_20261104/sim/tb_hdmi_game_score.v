`timescale 1ns/1ps
module tb_score;
    reg clk=0, rst_n=0; always #5 clk=~clk;
    reg running=0; reg [7:0] index=0, count=0; reg [1:0] song=0;
    reg [6:0] tp=60; reg [15:0] ts=0; reg [7:0] td=48; reg [5:0] beat=0; reg [11:0] tk=1;
    wire v; wire [687:0] d;
    hdmi_game_score u(.clk(clk),.rst_n(rst_n),.game_running(running),.index(index),.count(count),
        .song(song),.target_pitch(tp),.target_start(ts),.target_duration(td),.beat(beat),
        .target_keys(tk),.state_valid(v),.state_data(d));
    integer k, bad=0;
    task chk(input c, input [8*60-1:0] w);
        begin if(c) $display("ok   %0s",w); else begin $display("FAIL %0s",w); bad=bad+1; end end
    endtask
    initial begin
        repeat(3) @(negedge clk); rst_n=1;
        // song 0: 12 notes, fpt 500
        song=0; count=12; #1;
        chk(d[644:641]===4'd0, "song_id 0");
        chk(d[660:645]===16'd120, "bpm 120 for song 0");
        chk(d[591:576]===16'h0FFF, "12 valid events");
        chk(d[687:672]===16'd0, "page_start 0");
        // event 0: start 48, dur 48, pitch 60
        chk(d[35:20]===16'd48, "ev0 start 48");
        chk(d[19:12]===8'd48, "ev0 dur 48");
        chk(d[11:5]===7'd60, "ev0 pitch 60");
        // event 11 (last): start 48+11*48 = 576, pitch 60 (index 11 -> 60)
        chk(d[11*36+35 -: 16]===16'd576, "ev11 start 576");
        chk(d[11*36+11 -: 7]===7'd60, "ev11 pitch 60");
        // song 1: 14 notes, fpt 600
        song=1; count=14; #1;
        chk(d[660:645]===16'd100, "bpm 100 for song 1");
        chk(d[591:576]===16'h3FFF, "14 valid events");
        // index 13 start = 48+13*48+48 = 720
        chk(d[13*36+35 -: 16]===16'd720, "ev13 start 720");
        // song 2: 8 notes
        song=2; count=8; #1;
        chk(d[591:576]===16'h00FF, "8 valid events");
        chk(d[0*36+35 -: 16]===16'd48, "rhythm ev0 start 48");
        chk(d[3*36+35 -: 16]===16'd192, "rhythm ev3 start 192");
        // cursor + target_valid
        running=1; index=5; #1;
        chk(d[595:592]===4'd5, "cursor follows index");
        chk(d[662]===1'b1, "target_valid when running and index<count");
        chk(d[661]===1'b1, "playing when running");
        index=8; #1;
        chk(d[662]===1'b0, "target_valid low after last note");
        running=0; #1;
        chk(d[661]===1'b0, "playing low when stopped");
        // custom song: only slot 0
        song=3; running=1; index=0; count=5; ts=16'd96; td=8'd24; tp=7'd64; #1;
        chk(d[591:576]===16'h0001, "custom song one event");
        chk(d[35:20]===16'd96, "custom ev0 start");
        chk(d[19:12]===8'd24, "custom ev0 dur");
        chk(d[11:5]===7'd64, "custom ev0 pitch");
        chk(d[662]===1'b1, "custom song target_valid uses hub count");
        chk(v===1'b1, "state_valid always high");
        if(bad==0) $display("PASS"); else $display("FAIL %0d", bad);
        $finish;
    end
endmodule
