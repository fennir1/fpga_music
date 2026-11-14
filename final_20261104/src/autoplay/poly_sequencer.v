`timescale 1ns/1ps
// ============================================================================
// poly_sequencer.v -- 多声部音符事件音序器（复杂曲自动演奏）
//
// 和 sequencer_core.v 的区别只有一个：那边同一时刻只跟踪一个在响的音
// （active_key / active_end），这边每个槽位各有一份"在响到哪个 tick"，
// 所以和弦、跨八度同音名、同音高重叠都能正确调度。
//
// 槽位从哪来
// ----------
// 槽位不是 note%12 算出来的，也不是板上动态分配的，而是生成器
// tools/polyjson2rom.py 离线算好写进 ROM 的 [9:6] 字段。
// 生成器按起始 tick 顺序贪心挑选"已经空出来的最小槽号"，因此：
//   - 同一时刻发声的音一定在不同槽位；
//   - C3 和 C5 能同时响（旧音序器里它们抢同一个槽）；
//   - RTL 端不需要任何查找/仲裁，只看 ROM 里的 slot 字段。
// 12 个槽位对应下游 note_merge/allocator 的 12 个输入位置，
// 两首曲子实测最多 5 个同时按住，余量充足。
//
// 一批一拍
// --------
// music_voice_allocator 只有一个待处理事件槽，两次 event_valid 之间必须
// 隔开一整批的处理时间（32 声部最坏 8.84 us）。所以本模块不把同 tick 的
// 多个事件逐个发出去，而是：
//   1. 到 tick 边界先把当前槽位状态拷进影子寄存器；
//   2. 逐个从 ROM 读出 start_tick == 目标 tick 的事件，改进影子；
//   3. 全部读完，在一个时钟沿把影子整体写回，同时打一拍 seq_on。
// 下游 note_merge 看到的就是"一拍之内 gate 和 on 一起变"，只产生一个批次。
// 同一 tick 的事件数不设上限：S_DEC 会一直读到起点变化为止，
// 实测两首最多 5 个（见生成文件头注释）。真正卡住的是 12 个槽位，
// 那个在生成器里离线检查。
//
// 时间基准
// --------
// 1 tick = 1/48 拍，每 tick 的采样数由 poly_song_info.frames_per_tick 给出
// （120 BPM / 96 BPM 分别是 500 / 625）。模块只做计数和比较，没有乘法。
// 事件表从 tick 0 开始，restart 那一拍会专门跑一遍 tick 0 的事件，
// 不会像旧播放器那样只检查 new_tick==1 而漏掉首批。
//
// 输出约定与 sequencer_core 完全同形（12 槽、每槽 7 位音高/力度），
// 所以能直接接到 note_merge 上，不碰声部分配和合成引擎。
// ============================================================================
module poly_sequencer #(
    parameter integer KEY_SLOTS  = 12,
    parameter integer SONG_SLOTS = 2
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,       // 48 kHz 单周期脉冲
    input  wire [1:0]  song_sel,        // 0..SONG_SLOTS-1
    input  wire        run,             // 0=停表，已按下的音保持
    input  wire        restart,         // 单周期脉冲：回曲首并清音
    input  wire        loop_en,         // 曲终自动回曲首

    // ---- 与 sequencer_core 同形的 12 槽输出 ----
    output reg  [11:0] seq_gate,
    output reg  [11:0] seq_on,
    output reg  [11:0] seq_off,
    output wire [83:0] seq_notes,
    output wire [83:0] seq_vels,

    // ---- LED 音名可视化：在响的音的音名掩码（与槽号无关）----
    output reg  [11:0] guide_mask,

    // ---- 走带状态 ----
    output reg  [15:0] tick_pos,
    output reg  [5:0]  beat_pos,
    output reg  [15:0] ticks_to_next,
    output reg  [3:0]  next_key0,       // 下一个音的音名（不是槽号）
    output reg  [3:0]  next_key1,
    output reg  [15:0] active_count,
    output reg         song_end
);
    // ------------------------------------------------------------------
    // ROM 与头部信息
    // ------------------------------------------------------------------
    wire [47:0] rom_data;
    reg  [7:0]  rom_addr;
    wire [7:0]  song_events;
    wire [15:0] frames_per_tick;
    wire [15:0] song_length;

    poly_song_rom u_rom (
        .clk(clk), .song_sel(song_sel), .addr(rom_addr), .data(rom_data)
    );
    poly_song_info u_info (
        .song_sel(song_sel), .events(song_events),
        .frames_per_tick(frames_per_tick), .length_ticks(song_length)
    );

    // 事件字拆字段
    wire [15:0] w_start = rom_data[47:32];
    wire [7:0]  w_dur   = rom_data[31:24];
    wire [6:0]  w_note  = rom_data[23:17];
    wire [6:0]  w_vel   = rom_data[16:10];
    wire [3:0]  w_slot  = rom_data[9:6];
    wire [3:0]  w_pc    = rom_data[5:2];
    wire        w_valid = (w_start != 16'hFFFF);

    // ------------------------------------------------------------------
    // 每个槽位自己的"在响到哪个 tick"
    // ------------------------------------------------------------------
    reg [KEY_SLOTS*7-1:0]  slot_note;
    reg [KEY_SLOTS*7-1:0]  slot_vel;
    reg [KEY_SLOTS*4-1:0]  slot_pc;
    reg [KEY_SLOTS*16-1:0] slot_end;
    reg [KEY_SLOTS-1:0]    slot_act;

    // 影子寄存器：一拍之内改完再整体写回。
    // 这些是"临时量"，全部用阻塞赋值，避免和状态寄存器混用两种赋值方式。
    reg [KEY_SLOTS*7-1:0]  nx_note;
    reg [KEY_SLOTS*7-1:0]  nx_vel;
    reg [KEY_SLOTS*4-1:0]  nx_pc;
    reg [KEY_SLOTS*16-1:0] nx_end;
    reg [KEY_SLOTS-1:0]    nx_act;
    reg [KEY_SLOTS-1:0]    on_mask, off_mask;

    // ------------------------------------------------------------------
    // 走带
    // ------------------------------------------------------------------
    reg [15:0] tick_frac;
    reg [15:0] target_tick;
    reg [7:0]  ev_ptr;
    reg        restart_pend;

    // ------------------------------------------------------------------
    // 提交状态机
    //   S_IDLE  -> 等 tick 边界 / restart
    //   S_ADDR  -> 把 ev_ptr 送上 ROM 地址
    //   S_WAIT  -> 等 BSRAM 一拍
    //   S_DEC   -> 判断这个事件是不是本 tick 的
    //   S_COMMIT-> 整体写回，打 on/off 脉冲
    // ------------------------------------------------------------------
    localparam [2:0] S_IDLE   = 3'd0,
                     S_ADDR   = 3'd1,
                     S_WAIT   = 3'd2,
                     S_DEC    = 3'd3,
                     S_COMMIT = 3'd4;

    reg [2:0]  state;
    reg [15:0] commit_tick;
    reg        commit_restart;

    // 本拍已读过、但起点还在后面的那个事件，留给"下一个音"提示用
    reg [15:0] next_start;
    reg [3:0]  next_pc;
    reg        next_valid;

    // 状态机只有在 S_IDLE 才允许推进走带，保证一拍之内不会来第二次 roll。
    // restart / restart_pend 期间也一律不推进：选曲命令和走带是同时到状态机的，
    // 不挡住的话会先按上一首的残留计数提交一拍，白读一次 ROM。
    wire [16:0] frac_next = {1'b0, tick_frac} + 17'd1;
    wire        tick_roll = (state == S_IDLE) && sample_ce && run &&
                            !restart && !restart_pend &&
                            (frac_next >= {1'b0, frames_per_tick});

    integer i;
    integer cnt;
    reg [11:0] gm;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
            tick_pos <= 16'd0;
            tick_frac <= 16'd0;
            beat_pos <= 6'd0;
            target_tick <= 16'd0;
            commit_tick <= 16'd0;
            commit_restart <= 1'b0;
            ev_ptr <= 8'd0;
            restart_pend <= 1'b0;
            rom_addr <= 8'd0;
            slot_note <= 0; slot_vel <= 0; slot_pc <= 0;
            slot_end <= 0; slot_act <= 0;
            nx_note <= 0; nx_vel <= 0; nx_pc <= 0; nx_end <= 0; nx_act <= 0;
            on_mask <= 0; off_mask <= 0;
            seq_gate <= 12'd0;
            seq_on <= 12'd0;
            seq_off <= 12'd0;
            guide_mask <= 12'd0;
            ticks_to_next <= 16'd0;
            next_key0 <= 4'hF;
            next_key1 <= 4'hF;
            active_count <= 16'd0;
            song_end <= 1'b0;
            next_start <= 16'd0; next_pc <= 4'h0; next_valid <= 1'b0;
        end else begin
            seq_on  <= 12'd0;
            seq_off <= 12'd0;

            // restart 是单周期脉冲，状态机忙的时候先记下来
            if (restart) restart_pend <= 1'b1;

            case (state)
                // ------------------------------------------------------
                S_IDLE: begin
                    if (restart_pend) begin
                        restart_pend   <= 1'b0;
                        commit_restart <= 1'b1;
                        commit_tick    <= 16'd0;
                        target_tick    <= 16'd0;
                        ev_ptr         <= 8'd0;
                        tick_frac      <= 16'd0;
                        song_end       <= 1'b0;
                        next_valid     <= 1'b0;
                        // 影子清零；之前在响的槽位全部记一次收音
                        nx_note = 0; nx_vel = 0; nx_pc = 0; nx_end = 0; nx_act = 0;
                        off_mask = slot_act;
                        on_mask  = 0;
                        state <= S_ADDR;
                    end else if (tick_roll) begin
                        commit_restart <= 1'b0;
                        commit_tick    <= tick_pos + 16'd1;
                        target_tick    <= tick_pos + 16'd1;
                        tick_frac      <= 16'd0;
                        nx_note = slot_note;
                        nx_vel  = slot_vel;
                        nx_pc   = slot_pc;
                        nx_end  = slot_end;
                        nx_act  = slot_act;
                        // 先收音：结束 tick 已经到的槽位拉低
                        off_mask = 0;
                        for (i = 0; i < KEY_SLOTS; i = i + 1) begin
                            if (slot_act[i] && (slot_end[i*16 +: 16] <= (tick_pos + 16'd1))) begin
                                nx_act[i] = 1'b0;
                                off_mask[i] = 1'b1;
                            end
                        end
                        on_mask = 0;
                        state <= S_ADDR;
                    end else if (sample_ce && run) begin
                        tick_frac <= frac_next[15:0];
                    end
                end

                // ------------------------------------------------------
                S_ADDR: begin
                    rom_addr <= ev_ptr;
                    state <= S_WAIT;
                end

                S_WAIT: begin
                    state <= S_DEC;
                end

                // ------------------------------------------------------
                S_DEC: begin
                    if (w_valid && (w_start == target_tick)) begin
                        // 本 tick 的事件：改进影子，继续读下一个
                        for (i = 0; i < KEY_SLOTS; i = i + 1) begin
                            if (i == w_slot) begin
                                nx_note[i*7 +: 7]  = w_note;
                                nx_vel[i*7 +: 7]   = w_vel;
                                nx_pc[i*4 +: 4]    = w_pc;
                                nx_end[i*16 +: 16] = target_tick + {8'd0, w_dur};
                                nx_act[i]          = 1'b1;
                            end
                        end
                        on_mask[w_slot] = 1'b1;
                        ev_ptr <= ev_ptr + 8'd1;
                        state  <= S_ADDR;
                    end else begin
                        // 起点还在后面（或表已读完）：记下来做"下一个音"提示
                        next_valid <= w_valid;
                        next_start <= w_start;
                        next_pc    <= w_pc;
                        state      <= S_COMMIT;
                    end
                end

                // ------------------------------------------------------
                S_COMMIT: begin
                    slot_note <= nx_note;
                    slot_vel  <= nx_vel;
                    slot_pc   <= nx_pc;
                    slot_end  <= nx_end;
                    slot_act  <= nx_act;

                    seq_gate <= nx_act;
                    seq_on   <= on_mask;
                    seq_off  <= off_mask;

                    // 音名可视化：在响的音的 midi%12 掩码，和槽号无关
                    gm = 12'd0;
                    cnt = 0;
                    for (i = 0; i < KEY_SLOTS; i = i + 1) begin
                        if (nx_act[i]) begin
                            gm[nx_pc[i*4 +: 4]] = 1'b1;
                            cnt = cnt + 1;
                        end
                    end
                    guide_mask   <= gm;
                    active_count <= cnt[15:0];

                    if (commit_restart) begin
                        tick_pos <= 16'd0;
                        beat_pos <= 6'd0;
                    end else begin
                        tick_pos <= commit_tick;
                        beat_pos <= (beat_pos == 6'd47) ? 6'd0 : (beat_pos + 6'd1);
                    end

                    ticks_to_next <= (next_valid && (next_start > commit_tick)) ?
                                     (next_start - commit_tick) : 16'd0;
                    next_key0 <= next_valid ? next_pc : 4'hF;
                    next_key1 <= 4'hF;

                    // 曲终：事件读完且没有在响的音
                    if (!commit_restart && (ev_ptr >= song_events) && (nx_act == 0)) begin
                        song_end <= 1'b1;
                        // 循环：下一拍从曲首重来
                        if (loop_en) restart_pend <= 1'b1;
                    end

                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // 每槽音高/力度固定切片输出（和 sequencer_core 的写法一致）
    // ------------------------------------------------------------------
    genvar k;
    generate
        for (k = 0; k < KEY_SLOTS; k = k + 1) begin : g_slot
            assign seq_notes[k*7 +: 7] = slot_note[k*7 +: 7];
            assign seq_vels[k*7 +: 7]  = slot_vel[k*7 +: 7];
        end
    endgenerate

`ifndef SYNTHESIS
    initial begin
        if (KEY_SLOTS != 12)
            $fatal(1, "poly_sequencer: KEY_SLOTS 必须是 12（下游 12 槽接口）");
        if (SONG_SLOTS < 1)
            $fatal(1, "poly_sequencer: SONG_SLOTS 至少为 1");
    end
`endif
endmodule
