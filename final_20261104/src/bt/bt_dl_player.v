`timescale 1ns/1ps
// ============================================================================
// bt_dl_player.v -- 下载槽音序器（可写 RAM + 多声部调度）
//
// 决赛工程原来只有 bt_song_writer，没有下载 RAM，也没有下载音序器；
// 本模块补上后半段，和 autoplay_player 里现有的内置曲播放器并列。
//
// 事件格式沿用 bt_song_writer / App 协议：
//   [35:20] 起始 tick   [19:12] 时长 tick   [11:5] 音高   [4:0] 力度
//   1 tick = 1/48 拍；每 tick 的采样数由 dl_fpt 给出（App 算好 60000/BPM）。
//
// 槽位规则：slot = pitch % 12，和下游 12 槽接口、App 的"同音名不可重叠"
// 校验一致。同一拍可以同时起多个不同音名的音（和弦），每个槽各自记结束
// tick，所以不会出现旧 sequencer_core 那种"单音覆盖导致挂音"的问题。
//
// 有效性：dl_valid=0 时事件数按 0 处理，音序器立刻曲终，绝不读半首歌。
// 新下载（SB）会先拉低 dl_valid，旧曲当场失效；只有 SE 数量对上才恢复。
//
// 走带：restart 单周期脉冲回曲首并清音；run=0 停表；loop_en=1 曲终循环。
// ============================================================================
module bt_dl_player #(
    parameter integer MAX_EVENTS = 256
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,

    input  wire        run,
    input  wire        restart,
    input  wire        loop_en,

    // ---- 下载写口（来自 bt_song_writer）----
    input  wire        wr_en,
    input  wire [7:0]  wr_addr,
    input  wire [35:0] wr_data,

    // ---- 下载头部（来自 bt_song_writer）----
    input  wire        dl_valid,
    input  wire [7:0]  dl_events,
    input  wire [15:0] dl_fpt,

    // ---- 与 sequencer_core 同形的 12 槽输出 ----
    output reg  [11:0] seq_gate,
    output reg  [11:0] seq_on,
    output reg  [11:0] seq_off,
    output wire [83:0] seq_notes,
    output wire [83:0] seq_vels,

    // ---- LED / 可视化：在响音名的掩码 ----
    output reg  [11:0] guide_mask,

    // ---- 走带状态 ----
    output reg  [15:0] tick_pos,
    output reg  [5:0]  beat_pos,
    output reg  [15:0] ticks_to_next,
    output reg  [3:0]  next_key0,
    output reg  [3:0]  next_key1,
    output reg  [15:0] active_count,
    output reg         song_end
);
    localparam [35:0] PAD_WORD = 36'hFFFFFFFFF;

    // ------------------------------------------------------------------
    // 下载槽 RAM：36 位 × MAX_EVENTS，写口来自蓝牙下载，读口给调度器
    // ------------------------------------------------------------------
    reg [35:0] mem [0:MAX_EVENTS-1];
    reg [35:0] mem_q;
    reg  [7:0] raddr;

    integer mi;
    initial begin
        for (mi = 0; mi < MAX_EVENTS; mi = mi + 1) mem[mi] = PAD_WORD;
    end

    always @(posedge clk) begin
        if (wr_en && wr_addr < MAX_EVENTS) mem[wr_addr] <= wr_data;
    end

    // 读也打一拍，和事件状态机的 S_WAIT 对齐
    always @(posedge clk) begin
        mem_q <= mem[raddr];
    end

    // ------------------------------------------------------------------
    // 事件字段
    // ------------------------------------------------------------------
    wire [15:0] w_start = mem_q[35:20];
    wire [7:0]  w_dur   = mem_q[19:12];
    wire [6:0]  w_note  = mem_q[11:5];
    wire [4:0]  w_vel   = mem_q[4:0];
    wire        w_valid = (w_start != 16'hFFFF);

    // pitch % 12：7 位除以常数 12，用比较-减法链，不推断除法器
    function [3:0] mod12;
        input [6:0] n;
        reg [6:0] t;
        integer k;
        begin
            t = n;
            for (k = 0; k < 11; k = k + 1)
                if (t >= 7'd12) t = t - 7'd12;
            mod12 = t[3:0];
        end
    endfunction

    wire [3:0] w_slot = mod12(w_note);

    // dl_valid=0 时整首按空曲处理；fpt 给安全值，避免 tick 永不前进
    wire [7:0]  events = dl_valid ? dl_events : 8'd0;
    wire [15:0] fpt    = (dl_valid && (dl_fpt != 16'd0)) ? dl_fpt : 16'd500;

    // ------------------------------------------------------------------
    // 每个槽位的在响状态
    // ------------------------------------------------------------------
    reg [83:0]  slot_note;   // 12 × 7
    reg [83:0]  slot_vel;    // 12 × 7
    reg [191:0] slot_end;    // 12 × 16
    reg [11:0]  slot_act;

    // 影子寄存器：一拍之内改完再整体写回
    reg [83:0]  nx_note;
    reg [83:0]  nx_vel;
    reg [191:0] nx_end;
    reg [11:0]  nx_act;
    reg [11:0]  on_mask, off_mask;

    // ------------------------------------------------------------------
    // 走带与状态机
    // ------------------------------------------------------------------
    reg [15:0] tick_frac;
    reg [15:0] target_tick;
    reg [15:0] commit_tick;
    reg [7:0]  ev_ptr;
    reg        restart_pend;
    reg        commit_restart;

    localparam [2:0] S_IDLE   = 3'd0,
                     S_ADDR   = 3'd1,
                     S_WAIT   = 3'd2,
                     S_DEC    = 3'd3,
                     S_COMMIT = 3'd4;
    reg [2:0] state;

    reg [15:0] next_start;
    reg [3:0]  next_pc;
    reg        next_valid;

    wire [16:0] frac_next = {1'b0, tick_frac} + 17'd1;
    wire        tick_roll = (state == S_IDLE) && sample_ce && run &&
                            !restart && !restart_pend &&
                            (frac_next >= {1'b0, fpt});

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
            ev_ptr <= 8'd0;
            restart_pend <= 1'b0;
            commit_restart <= 1'b0;
            raddr <= 8'd0;
            slot_note <= 84'd0; slot_vel <= 84'd0; slot_end <= 192'd0;
            slot_act <= 12'd0;
            nx_note <= 84'd0; nx_vel <= 84'd0; nx_end <= 192'd0;
            nx_act <= 12'd0; on_mask <= 12'd0; off_mask <= 12'd0;
            seq_gate <= 12'd0; seq_on <= 12'd0; seq_off <= 12'd0;
            guide_mask <= 12'd0;
            ticks_to_next <= 16'd0;
            next_key0 <= 4'hF; next_key1 <= 4'hF;
            active_count <= 16'd0;
            song_end <= 1'b0;
            next_start <= 16'd0; next_pc <= 4'h0; next_valid <= 1'b0;
        end else begin
            seq_on  <= 12'd0;
            seq_off <= 12'd0;

            if (restart) restart_pend <= 1'b1;

            case (state)
                // ------------------------------------------------------
                S_IDLE: begin
                    if (restart_pend) begin
                        restart_pend <= 1'b0;
                        commit_restart <= 1'b1;
                        commit_tick <= 16'd0;
                        target_tick <= 16'd0;
                        ev_ptr <= 8'd0;
                        tick_frac <= 16'd0;
                        song_end <= 1'b0;
                        next_valid <= 1'b0;
                        // 影子清零，之前在响的槽全部记一次收音
                        nx_note = 84'd0; nx_vel = 84'd0; nx_end = 192'd0;
                        nx_act = 12'd0;
                        off_mask = slot_act;
                        on_mask = 12'd0;
                        state <= S_ADDR;
                    end else if (tick_roll) begin
                        commit_restart <= 1'b0;
                        commit_tick <= tick_pos + 16'd1;
                        target_tick <= tick_pos + 16'd1;
                        tick_frac <= 16'd0;
                        nx_note = slot_note;
                        nx_vel  = slot_vel;
                        nx_end  = slot_end;
                        nx_act  = slot_act;
                        // 先收音：结束 tick 已到的槽拉低
                        off_mask = 12'd0;
                        for (i = 0; i < 12; i = i + 1) begin
                            if (slot_act[i] && (slot_end[i*16 +: 16] <= (tick_pos + 16'd1))) begin
                                nx_act[i] = 1'b0;
                                off_mask[i] = 1'b1;
                            end
                        end
                        on_mask = 12'd0;
                        state <= S_ADDR;
                    end else if (sample_ce && run) begin
                        tick_frac <= frac_next[15:0];
                    end
                end

                // ------------------------------------------------------
                S_ADDR: begin
                    raddr <= ev_ptr;
                    state <= S_WAIT;
                end

                S_WAIT: begin
                    state <= S_DEC;
                end

                // ------------------------------------------------------
                S_DEC: begin
                    if ((events != 8'd0) && (ev_ptr < events) &&
                        w_valid && (w_start == target_tick)) begin
                        // 本 tick 的事件：改影子，继续读下一个
                        for (i = 0; i < 12; i = i + 1) begin
                            if (i == w_slot) begin
                                nx_note[i*7 +: 7]  = w_note;
                                nx_vel[i*7 +: 7]   = {w_vel, 2'b00};
                                nx_end[i*16 +: 16] = target_tick + {8'd0, w_dur};
                                nx_act[i]          = 1'b1;
                            end
                        end
                        on_mask[w_slot] = 1'b1;
                        ev_ptr <= ev_ptr + 8'd1;
                        state  <= S_ADDR;
                    end else begin
                        // 起点还在后面，或表已读完
                        next_valid <= (events != 8'd0) && (ev_ptr < events) && w_valid;
                        next_start <= w_start;
                        next_pc    <= mod12(w_note);
                        state      <= S_COMMIT;
                    end
                end

                // ------------------------------------------------------
                S_COMMIT: begin
                    slot_note <= nx_note;
                    slot_vel  <= nx_vel;
                    slot_end  <= nx_end;
                    slot_act  <= nx_act;

                    seq_gate <= nx_act;
                    seq_on   <= on_mask;
                    seq_off  <= off_mask;

                    // slot 就是 pitch%12，所以在响槽掩码本身就是音名掩码，
                    // 不需要再对每个音高求一次模。
                    guide_mask <= nx_act;
                    cnt = 0;
                    for (i = 0; i < 12; i = i + 1)
                        if (nx_act[i]) cnt = cnt + 1;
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
                    if (!commit_restart && (ev_ptr >= events) && (nx_act == 12'd0)) begin
                        song_end <= 1'b1;
                        if (loop_en) restart_pend <= 1'b1;
                    end

                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // 每槽音高/力度固定切片输出
    // ------------------------------------------------------------------
    genvar k;
    generate
        for (k = 0; k < 12; k = k + 1) begin : g_slot
            assign seq_notes[k*7 +: 7] = slot_note[k*7 +: 7];
            assign seq_vels[k*7 +: 7]  = slot_vel[k*7 +: 7];
        end
    endgenerate

endmodule
