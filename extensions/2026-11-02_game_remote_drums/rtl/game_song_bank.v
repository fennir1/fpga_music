// 功能：内置游戏曲库与独立下载副本，校验单音曲谱。
`timescale 1ns/1ps
// Song source: 0..2 built-in ROM, 3 independent writable game copy.
// Loader is NOT the old song RAM: mirror accepted SB/E/SE at integration.
// Supports 1..255 sequential, non-overlapping, nonzero-duration events.
// No writes during a game. Invalid/interrupted load never becomes playable.
module game_song_bank (
    input wire clk, rst_n, locked,
    input wire [1:0] song,
    input wire [7:0] index,
    input wire load_begin, load_write, load_commit,
    input wire [7:0] load_count, load_addr,
    input wire [15:0] load_fpt, load_start,
    input wire [7:0] load_duration,
    input wire [6:0] load_pitch,
    output wire [7:0] count,
    output wire [15:0] fpt, start_tick,
    output wire [7:0] duration,
    output wire [6:0] pitch, next_pitch,
    output wire next_valid,
    output reg custom_valid, load_error
);
    reg [30:0] mem [0:254]; // {start[15:0],duration[7:0],pitch[6:0]}
    reg loading, bad;
    reg [7:0] expected, received;
    reg [15:0] custom_fpt;
    reg [16:0] previous_end;
    wire [7:0] rc, rd, nc, nd;
    wire [15:0] rf, rs, nf, ns;
    wire [6:0] rp, np;
    wire [7:0] next_index=index+8'd1;
    game_song_rom a(song,index,rc,rf,rs,rd,rp);
    game_song_rom b(song,next_index,nc,nf,ns,nd,np);
    assign count=(song==3) ? (custom_valid ? expected : 0) : rc;
    assign fpt=(song==3) ? custom_fpt : rf;
    wire [30:0] word_now=(index<255) ? mem[index] : 31'd0;
    wire [30:0] word_next=(next_index<255) ? mem[next_index] : 31'd0;
    assign start_tick=(song==3) ? word_now[30:15] : rs;
    assign duration=(song==3) ? word_now[14:7] : rd;
    assign pitch=(song==3) ? word_now[6:0] : rp;
    assign next_valid=(index<count && {1'b0,index}+9'd1<{1'b0,count});
    assign next_pitch=next_valid ? ((song==3) ? word_next[6:0] : np) : 7'd0;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            loading<=0; bad<=0; expected<=0; received<=0;
            custom_fpt<=500; previous_end<=0; custom_valid<=0; load_error<=0;
        end else begin
            if(load_begin || load_write || load_commit) begin
                if(locked) load_error<=1;
                else if(load_begin) begin
                    custom_valid<=0; received<=0; previous_end<=0;
                    expected<=load_count; custom_fpt<=load_fpt;
                    bad<=(load_count==0 || load_fpt==0 || load_fpt>32767);
                    loading<=1; load_error<=(load_count==0 || load_fpt==0 || load_fpt>32767);
                end else if(load_write) begin
                    if(!loading || received>=expected || load_addr!=received ||
                       load_start==0 || load_start>32767 || load_duration==0 ||
                       {1'b0,load_start}<previous_end) begin
                        bad<=1; load_error<=1; custom_valid<=0;
                    end else begin
                        mem[received]<={load_start,load_duration,load_pitch};
                        previous_end<={1'b0,load_start}+load_duration;
                        received<=received+1'b1;
                    end
                end else if(load_commit) begin
                    custom_valid<=loading && !bad && received==expected;
                    load_error<=!loading || bad || received!=expected;
                    loading<=0;
                end
            end
        end
    end
endmodule

