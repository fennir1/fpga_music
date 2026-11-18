// 功能：内置游戏曲库与独立下载副本，校验单音曲谱。
`timescale 1ns/1ps
// Song source: 0..5 derived built-ins, 6 independent writable game copy.
// Loader is NOT the old song RAM: mirror accepted SB/E/SE at integration.
// Supports 1..255 sequential, non-overlapping, nonzero-duration events.
// No writes during a game. Invalid/interrupted load never becomes playable.
module game_song_bank (
    input wire clk, rst_n, locked,
    input wire [3:0] song,
    input wire [7:0] index, read_index, display_index,
    output wire [35:0] display_event,
    output wire [15:0] next_start,
    input wire load_begin, load_write, load_commit,
    input wire [7:0] load_count, load_addr,
    input wire [15:0] load_fpt, load_start,
    input wire [7:0] load_duration,
    input wire [6:0] load_pitch,
    output wire [7:0] count,
    output wire [15:0] fpt, start_tick,
    output wire [7:0] duration,
    output wire [6:0] pitch, next_pitch,
    output wire next_valid, event_ready,
    output reg custom_valid, load_error
);
    // Consecutive notes always reside in different banks, so current and
    // preview read in parallel. During a download no game reads are needed.
    reg [30:0] even_mem [0:127] /* synthesis syn_ramstyle="block_ram" */;
    reg [30:0] odd_mem  [0:127] /* synthesis syn_ramstyle="block_ram" */;
    reg [30:0] even_word, odd_word;
    reg [7:0] fetched_index;
    reg fetched_custom;
    reg loading, bad;
    reg [7:0] expected, received;
    reg [15:0] custom_fpt;
    reg [16:0] previous_end;
    wire [7:0] rc;
    wire [15:0] rf;
    wire [8:0] builtin_base;
    wire [58:0] builtin_word;
    wire [35:0] builtin_display;
    reg [7:0] builtin_index_q;
    reg [3:0] builtin_song_q;
    practice_song_info info(.song(song),.base(builtin_base),.count(rc),.fpt(rf));
    practice_song_rom rom(.clk(clk),.addr(builtin_base+{1'b0,index}),
        .display_addr(builtin_base+{1'b0,display_index}),.data(builtin_word),
        .display_data(builtin_display));
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin builtin_index_q<=255;builtin_song_q<=15;end
        else begin builtin_index_q<=index;builtin_song_q<=song;end
    end
    // Extra read-only replica gives the display a port without stealing any
    // judge read cycles. Written only by the existing validated song loader.
    reg [30:0] display_mem[0:255] /* synthesis syn_ramstyle="block_ram" */;
    reg [30:0] custom_display;
    always @(posedge clk)begin
        if(write_event)display_mem[received]<=write_data;
        custom_display<=display_mem[display_index];
    end
    assign display_event=(song==6)?{custom_display,5'd25}:builtin_display;
    wire [7:0] next_index=index+8'd1;
    wire [7:0] read_next=read_index+8'd1;
    wire address_matches=fetched_index==index;
    // After an advance the old preview is already the new current note.
    wire preview_matches=({1'b0,fetched_index}+9'd1)=={1'b0,index};
    assign count=(song==6) ? (custom_valid ? expected : 0) : rc;
    assign fpt=(song==6) ? custom_fpt : rf;
    wire good_event = loading && received<expected && load_addr==received &&
        load_start!=0 && load_start<=16'd32767 && load_duration!=0 &&
        {1'b0,load_start}>=previous_end;
    wire write_event = rst_n && !locked && !load_begin && load_write && good_event;
    wire [30:0] write_data = {load_start,load_duration,load_pitch};
    wire even_write = write_event && !received[0];
    wire odd_write = write_event && received[0];
    wire [6:0] even_address = even_write ? received[7:1] :
        (read_index[0] ? read_next[7:1] : read_index[7:1]);
    wire [6:0] odd_address = odd_write ? received[7:1] : read_index[7:1];

    always @(posedge clk) begin
        if(even_write) even_mem[even_address]<=write_data;
        else even_word<=even_mem[even_address];
    end
    always @(posedge clk) begin
        if(odd_write) odd_mem[odd_address]<=write_data;
        else odd_word<=odd_mem[odd_address];
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin fetched_custom<=0; fetched_index<=0; end
        else begin
            fetched_custom<=(song==6) && custom_valid && !write_event;
            fetched_index<=read_index;
        end
    end
    assign event_ready=(song!=6 && builtin_index_q==index && builtin_song_q==song) ||
        (fetched_custom && custom_valid && address_matches && index<count);
    wire [30:0] word_now=event_ready ? (index[0] ? odd_word : even_word) : 31'd0;
    wire [30:0] word_next=index[0] ? even_word : odd_word;
    assign start_tick=(song==6) ? word_now[30:15] : builtin_word[35:20];
    assign duration=(song==6) ? word_now[14:7] : builtin_word[19:12];
    assign pitch=(song==6) ? word_now[6:0] : builtin_word[11:5];
    assign next_valid=(song!=6 || (event_ready && address_matches)) && (index<count && {1'b0,index}+9'd1<{1'b0,count});
    assign next_pitch=next_valid ? ((song==6) ? word_next[6:0] : builtin_word[58:52]) : 7'd0;
    assign next_start=(song==6)?word_next[30:15]:builtin_word[51:36];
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
                    if(!good_event) begin
                        bad<=1; load_error<=1; custom_valid<=0;
                    end else begin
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


