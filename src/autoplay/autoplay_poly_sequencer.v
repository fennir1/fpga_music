`timescale 1ns/1ps
// One scheduler: six built-in ROM scores plus the synchronous downloaded score port.
// A tick's releases and simultaneous onsets are committed as ONE batch.
// Slots are allocated offline; guide outputs are indexed by pitch class.
module autoplay_poly_sequencer (
    input wire clk, rst_n, sample_ce,
    input wire [3:0] song_sel,
    input wire run, restart, loop_en,
    input wire download_valid,
    input wire [7:0] download_events,
    input wire [15:0] download_fpt, download_length,
    output wire [7:0] download_addr,
    input wire [35:0] download_word,
    output reg [11:0] seq_gate, seq_on, seq_off,
    output wire [83:0] seq_notes, seq_vels,
    output reg [11:0] guide_mask, guide_on,
    output reg [83:0] guide_velocities,
    output reg [15:0] tick_pos,
    output reg [5:0] beat_pos,
    output reg [15:0] ticks_to_next,
    output reg [3:0] next_key0, next_key1, active_count,
    output reg song_end, frame_valid,
    output wire busy,
    output reg overrun
);
    wire [9:0] info_base;
    wire [7:0] info_events;
    wire [15:0] info_fpt, info_length, info_finish;
    autoplay_poly_song_info info(
        .song_sel(song_sel), .base_addr(info_base), .events(info_events),
        .frames_per_tick(info_fpt), .length_ticks(info_length), .finish_tick(info_finish)
    );
    reg use_download;
    wire select_download=(song_sel==4'd6 && download_valid===1'b1);
    reg [9:0] base_addr;
    reg [7:0] song_events;
    reg [15:0] frames_per_tick, finish_tick;
    reg [7:0] event_ptr, read_index;
    wire [9:0] rom_addr=base_addr+{2'b00,read_index};
    wire [47:0] rom_data;
    autoplay_poly_song_rom score(.clk(clk),.addr(rom_addr),.data(rom_data));
    assign download_addr=read_index;
    wire [15:0] word_start=use_download?download_word[35:20]:rom_data[47:32];
    wire [7:0] word_duration=use_download?download_word[19:12]:rom_data[31:24];
    wire [6:0] word_note=use_download?download_word[11:5]:rom_data[23:17];
    wire [6:0] word_velocity=use_download?{download_word[4:0],2'b00}:rom_data[16:10];

    reg [83:0] slot_notes, slot_vels;
    reg [47:0] slot_pc;
    reg [191:0] slot_ends;
    reg [11:0] slot_gate;
    reg [83:0] work_notes, work_vels;
    reg [47:0] work_pc;
    reg [191:0] work_ends;
    reg [11:0] work_gate, on_mask, off_mask;
    // Downloaded events carry pitches, not fixed hardware slot IDs.
    // Reuse released slots so chords/overlap can be replayed from App note records.
    function [3:0] pitch_class;
        input [6:0] note; reg [3:0] high_mod; reg [4:0] sum;
        begin
            case(note[6:4])
                0,3,6:high_mod=0;1,4,7:high_mod=4;default:high_mod=8;
            endcase
            sum={1'b0,note[3:0]}+{1'b0,high_mod};
            if(sum>=5'd12)sum=sum-5'd12;
            pitch_class=sum[3:0];
        end
    endfunction
    integer free_i;
    reg [3:0] free_slot;
    always @* begin
        free_slot=4'd15;
        for(free_i=11;free_i>=0;free_i=free_i-1)
            if(!work_gate[free_i])free_slot=free_i[3:0];
    end
    wire [3:0] word_slot=use_download?free_slot:rom_data[9:6];
    wire [3:0] word_pc=use_download?pitch_class(word_note):rom_data[5:2];
    reg [15:0] tick_frac, job_tick;
    reg job_restart;
    reg next_valid;
    reg [15:0] next_start;
    reg [3:0] next_pc0, next_pc1;
    localparam [3:0] IDLE=0, ADDR=1, WAIT_ROM=2, DECODE=3,
        LOOK_ADDR=4, LOOK_WAIT=5, LOOK_DECODE=6, COMMIT=7, LOOP_RESTART=8;
    reg [3:0] state;
    assign busy=(state!=IDLE);
    assign seq_notes=slot_notes;
    assign seq_vels=slot_vels;
    integer i;
    reg [11:0] gm, go;
    reg [83:0] gv;
    reg [3:0] count_active;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            use_download<=0;state<=IDLE; base_addr<=0; song_events<=0;
            frames_per_tick<=500; finish_tick<=0; event_ptr<=0; read_index<=0;
            slot_notes<=0;slot_vels<=0;slot_pc<=0;slot_ends<=0;slot_gate<=0;
            work_notes<=0;work_vels<=0;work_pc<=0;work_ends<=0;work_gate<=0;
            on_mask<=0;off_mask<=0;tick_frac<=0;job_tick<=0;job_restart<=0;
            next_valid<=0;next_start<=0;next_pc0<=15;next_pc1<=15;
            seq_gate<=0;seq_on<=0;seq_off<=0;guide_mask<=0;guide_on<=0;
            guide_velocities<=0;tick_pos<=0;beat_pos<=0;ticks_to_next<=0;
            next_key0<=15;next_key1<=15;active_count<=0;song_end<=0;
            frame_valid<=0;overrun<=0;
        end else begin
            seq_on<=0;seq_off<=0;guide_on<=0;frame_valid<=0;
            if(sample_ce && run && busy && !restart && !job_restart) overrun<=1'b1;

            // Highest priority: abort an old song even while its ROM job is busy.
            // No delayed commit from the previous song may reach the allocator.
            if(restart || state==LOOP_RESTART) begin
                use_download<=select_download;
                base_addr<=info_base; song_events<=select_download?download_events:info_events;
                frames_per_tick<=select_download?download_fpt:info_fpt;
                finish_tick<=select_download?download_length:info_finish;
                event_ptr<=0; read_index<=0; tick_frac<=0;
                job_tick<=0;job_restart<=1;
                slot_notes<=0;slot_vels<=0;slot_pc<=0;slot_ends<=0;slot_gate<=0;
                work_notes<=0;work_vels<=0;work_pc<=0;work_ends<=0;work_gate<=0;
                on_mask<=0;off_mask<=slot_gate;
                seq_gate<=0;seq_off<=slot_gate;guide_mask<=0;guide_velocities<=0;
                tick_pos<=0;beat_pos<=0;ticks_to_next<=0;
                next_valid<=0;next_start<=0;next_pc0<=15;next_pc1<=15;
                next_key0<=15;next_key1<=15;active_count<=0;song_end<=0;
                state<=ADDR;
            end else case(state)
                IDLE: if(sample_ce && run && !song_end) begin
                    if(tick_frac==frames_per_tick-1'b1) begin
                        tick_frac<=0;job_tick<=tick_pos+1'b1;job_restart<=0;
                        work_notes<=slot_notes;work_vels<=slot_vels;
                        work_pc<=slot_pc;work_ends<=slot_ends;work_gate<=slot_gate;
                        on_mask<=0;off_mask<=0;
                        for(i=0;i<12;i=i+1) begin
                            if(slot_gate[i] && slot_ends[i*16+:16]<=tick_pos+16'd1) begin
                                work_gate[i]<=0;off_mask[i]<=1;
                            end
                        end
                        read_index<=event_ptr;state<=ADDR;
                    end else tick_frac<=tick_frac+1'b1;
                end
                ADDR: state<=WAIT_ROM;
                WAIT_ROM: state<=DECODE;
                DECODE: begin
                    if(event_ptr>=song_events) begin
                        next_valid<=0;next_pc0<=15;next_pc1<=15;state<=COMMIT;
                    end else if(word_start==job_tick) begin
                        // Data and gate/on become visible together at COMMIT.
                        for(i=0;i<12;i=i+1) if(word_slot<12 && word_slot==i[3:0]) begin
                            work_notes[i*7+:7]<=word_note;
                            work_vels[i*7+:7]<=word_velocity;
                            work_pc[i*4+:4]<=word_pc;
                            work_ends[i*16+:16]<=job_tick+{8'd0,word_duration};
                            work_gate[i]<=1;
                        end
                        if(word_slot<12)on_mask[word_slot]<=1;
                        else overrun<=1; // Defensive: download validation already limits overlap to 12.
                        event_ptr<=event_ptr+1'b1;read_index<=event_ptr+1'b1;
                        state<=ADDR;
                    end else begin
                        next_valid<=1;next_start<=word_start;next_pc0<=word_pc;
                        next_pc1<=15;
                        if({1'b0,event_ptr}+9'd1 < {1'b0,song_events}) begin
                            read_index<=event_ptr+1'b1;state<=LOOK_ADDR;
                        end else state<=COMMIT;
                    end
                end
                LOOK_ADDR: state<=LOOK_WAIT;
                LOOK_WAIT: state<=LOOK_DECODE;
                LOOK_DECODE: begin next_pc1<=word_pc;state<=COMMIT;end
                COMMIT: begin
                    slot_notes<=work_notes;slot_vels<=work_vels;
                    slot_pc<=work_pc;slot_ends<=work_ends;slot_gate<=work_gate;
                    seq_gate<=work_gate;seq_on<=on_mask;seq_off<=off_mask;
                    tick_pos<=job_tick;
                    beat_pos<=job_restart ? 6'd0 : (beat_pos==47 ? 6'd0 : beat_pos+1'b1);
                    gm=0;go=0;gv=0;count_active=0;
                    for(i=0;i<12;i=i+1) begin
                        if(work_gate[i]) begin
                            gm[work_pc[i*4+:4]]=1;
                            count_active=count_active+1'b1;
                            // Same pitch class across octaves: show strongest velocity.
                            if(work_vels[i*7+:7]>gv[work_pc[i*4+:4]*7+:7])
                                gv[work_pc[i*4+:4]*7+:7]=work_vels[i*7+:7];
                        end
                        if(on_mask[i]) go[work_pc[i*4+:4]]=1;
                    end
                    guide_mask<=gm;guide_on<=go;guide_velocities<=gv;
                    active_count<=count_active;frame_valid<=1;
                    ticks_to_next<=next_valid && next_start>job_tick ? next_start-job_tick : 16'd0;
                    next_key0<=next_valid ? next_pc0 : 4'hf;
                    next_key1<=next_valid ? next_pc1 : 4'hf;
                    state<=IDLE;
                    if(event_ptr>=song_events && work_gate==0 && job_tick>=finish_tick) begin
                        song_end<=1;
                        if(loop_en) state<=LOOP_RESTART;
                    end
                end
                default: begin state<=IDLE;overrun<=1;end
            endcase
        end
    end
endmodule
