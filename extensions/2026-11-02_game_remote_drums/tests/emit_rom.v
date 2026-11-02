// Test utility: export every built-in ROM event, compare against songs/*.song.
module emit_rom;
    reg [1:0] song;reg [7:0] idx;
    wire [7:0] count,dur;wire [15:0] fpt,start;wire [6:0] pitch;
    game_song_rom rom(song,idx,count,fpt,start,dur,pitch);
    integer s,i;
    initial begin
        for(s=0;s<3;s=s+1) begin
            song=s;idx=0;#1;
            for(i=0;i<count;i=i+1) begin idx=i;#1;$display("%0d,%0d,%0d,%0d,%0d,%0d",s,i,start,dur,pitch,fpt);end
        end
        $finish;
    end
endmodule
