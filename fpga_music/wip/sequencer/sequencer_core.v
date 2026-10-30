`timescale 1ns/1ps
// ============================================================================
// sequencer_core.v -- 音符事件音序器（脱机自动演奏 / LED 指引的走带部分）
//
// 它只读 song_rom 里的事件表，输出和 touch_note_mapper 完全同形的 12 槽接口，
// 所以能直接在 mapper 与 allocator 之间合并，不碰声部分配和合成引擎。
//
// 时间基准：
//   1 tick = 1/48 拍；每 tick 的采样数由 song_info.frames_per_tick 给出
//   （120 BPM、48 kHz 时是 500 个采样）。本模块只做计数和比较，没有乘法。
//
// 输出约定（第 n 位 / 第 n 个 7 位切片恒对应第 n 个触摸键）：
//   seq_gate[n]  该键此刻应当发声（保持到音符结束）
//   seq_on[n]    本周期起音，单周期脉冲；同一键连续两个音也会给脉冲
//   seq_off[n]   本周期收音，单周期脉冲
//   seq_notes    该键当前音高（MIDI）
//   seq_vels     该键当前力度（7 位，低两位恒 0）
//
// 音高是绝对 MIDI（0..127），不限于 BASE_NOTE..BASE_NOTE+11。
// note_map 把它拆成两样东西：
//   slot   = note % 12           12 键接口的槽号，LED 指引按槽号点灯
//   octave = floor(note/12) - 5  相对 C4 的档位，给 LCD/人手换挡提示
// 同一音名跨八度共用同一个 slot，这是刻意的：灯只表示音名，八度交给 LCD。
//
// 走带控制：
//   run=0       暂停，tick 停住，已按下的音保持（松手由 restart/stop 负责）
//   restart=1   回到曲首并清空所有槽（单周期脉冲）
//   loop_en=1   曲终自动回到曲首
//
// 设计约束（来自 music_voice_allocator.v 的吞吐约定）：
//   事件只在 tick 边界产生，最密 1 tick 一个；tick 至少 400 个采样（200 BPM），
//   远大于 allocator 一批的最坏耗时，所以不提供背压。
// ============================================================================
module sequencer_core #(
    // 八度档位的参考音；槽位固定是 note%12，和 BASE_NOTE 无关。
    parameter integer BASE_NOTE = 60,
    // 1 = 曲库接到蓝牙下载槽（song_sel==8 时读一片可写 RAM）
    // 0 = 只读内置 ROM，和加蓝牙之前完全一样
    // 默认 0，所以原来那些 testbench 不用改也能编译运行。
    parameter integer USE_BT_RAM = 0
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,      // 48 kHz 单周期脉冲
    input  wire [3:0]  song_sel,
    input  wire        run,
    input  wire        restart,
    input  wire        loop_en,

    // ---- 下载槽写口（USE_BT_RAM=0 时不接，留着悬空即可）----
    input  wire        dl_wr_en,
    input  wire [7:0]  dl_wr_addr,
    input  wire [35:0] dl_wr_data,
    input  wire        dl_valid,
    input  wire [7:0]  dl_events,
    input  wire [15:0] dl_fpt,
    input  wire [15:0] dl_length,

    output reg  [11:0] seq_gate,
    output wire [11:0] seq_on,
    output wire [11:0] seq_off,
    output wire [83:0] seq_notes,
    output wire [83:0] seq_vels,

    output reg  [15:0] tick_pos,
    output reg  [5:0]  beat_pos,       // 拍内 tick 位置 0..47，给 LED 指引打拍用
    output reg  [15:0] ticks_to_next,
    output reg  [3:0]  next_key0,
    output reg  [3:0]  next_key1,
    output reg  [6:0]  next_note0,
    output reg  [6:0]  next_note1,
    output reg  signed [4:0] next_octave0,   // 下一个音的八度档位，给 LCD
    output reg  signed [4:0] next_octave1,
    output reg  [6:0]  cur_note,             // 正在响的绝对音高
    output reg  signed [4:0] cur_octave,     // 正在响的八度档位，给 LCD
    output reg         note_active,
    output reg         song_end
);
    localparam [35:0] PAD_WORD = 36'hFFFFFFFFF;

    // ------------------------------------------------------------------
    // 曲目 ROM 与头部信息
    // ------------------------------------------------------------------
    wire [35:0] rom_data;
    reg  [7:0]  rom_addr;
    reg  [7:0]  fetch_ptr;
    wire [7:0]  song_events;
    wire [15:0] frames_per_tick;

    // 两个分支只有实例不同：默认用只读 ROM，接了蓝牙就换成带写口的替身。
    // 替身对外端口和原来完全一致，上层其它代码一行都不用改。
    generate
    if (USE_BT_RAM) begin : g_bt_rom
        bt_song_ram #(.MAX_EVENTS(256)) u_rom (
            .clk(clk), .song_sel(song_sel), .addr(rom_addr), .data(rom_data),
            .wr_en(dl_wr_en), .wr_addr(dl_wr_addr), .wr_data(dl_wr_data)
        );

        bt_song_info u_info (
            .song_sel(song_sel), .events(song_events),
            .frames_per_tick(frames_per_tick), .length_ticks(),
            .dl_valid(dl_valid), .dl_events(dl_events),
            .dl_fpt(dl_fpt), .dl_length(dl_length)
        );
    end else begin : g_plain_rom
        song_rom u_rom (
            .clk(clk), .song_sel(song_sel), .addr(rom_addr), .data(rom_data)
        );

        song_info u_info (
            .song_sel(song_sel), .events(song_events),
            .frames_per_tick(frames_per_tick), .length_ticks()
        );
    end
    endgenerate

    // ------------------------------------------------------------------
    // 预取：始终持有"当前、下一个、再下一个"三个事件
    //   地址在 A 拍写入，BSRAM 在 A+1 拍读出，A+2 拍才能采到，
    //   所以每读一个事件要多等一拍。
    // ------------------------------------------------------------------
    reg [35:0] ev0, ev1, ev2;
    reg [2:0]  rd_step;
    reg        fetch_dirty;
    reg        refresh_done;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_step <= 3'd0; rom_addr <= 8'd0; refresh_done <= 1'b0;
            ev0 <= PAD_WORD; ev1 <= PAD_WORD; ev2 <= PAD_WORD;
        end else begin
            refresh_done <= 1'b0;
            case (rd_step)
                3'd0: if (fetch_dirty && !refresh_done) begin
                          rom_addr <= fetch_ptr; rd_step <= 3'd1;
                      end
                3'd1: rd_step <= 3'd2;
                3'd2: begin ev0 <= rom_data; rom_addr <= fetch_ptr + 8'd1; rd_step <= 3'd3; end
                3'd3: rd_step <= 3'd4;
                3'd4: begin ev1 <= rom_data; rom_addr <= fetch_ptr + 8'd2; rd_step <= 3'd5; end
                3'd5: rd_step <= 3'd6;
                3'd6: begin ev2 <= rom_data; rd_step <= 3'd7; end
                default: begin refresh_done <= 1'b1; rd_step <= 3'd0; end
            endcase
        end
    end

    wire [15:0] ev0_start = ev0[35:20];
    wire [7:0]  ev0_dur   = ev0[19:12];
    wire [6:0]  ev0_note  = ev0[11:5];
    wire [4:0]  ev0_vel   = ev0[4:0];
    wire [15:0] ev1_start = ev1[35:20];
    wire [6:0]  ev1_note  = ev1[11:5];

    // ------------------------------------------------------------------
    // 绝对音高 -> 音名槽位 / 八度档位
    // ------------------------------------------------------------------
    wire [3:0]        slot0, slot1;
    wire signed [4:0] oct0, oct1;

    note_map #(.BASE_NOTE(BASE_NOTE)) u_map0 (
        .note(ev0_note), .slot(slot0), .octave(oct0)
    );
    note_map #(.BASE_NOTE(BASE_NOTE)) u_map1 (
        .note(ev1_note), .slot(slot1), .octave(oct1)
    );

    // 填充字的起始 tick 是 0xFFFF；真实事件不会用到（总长限制在 0xFFFF 内）。
    wire ev0_valid = (ev0_start != 16'hFFFF);
    wire ev1_valid = (ev1_start != 16'hFFFF);

    always @* begin
        next_key0    = (ev0_valid && !song_end) ? slot0 : 4'hF;
        next_key1    = (ev1_valid && !song_end) ? slot1 : 4'hF;
        next_note0   = ev0_valid ? ev0_note : 7'd0;
        next_note1   = ev1_valid ? ev1_note : 7'd0;
        next_octave0 = ev0_valid ? oct0 : 5'sd0;
        next_octave1 = ev1_valid ? oct1 : 5'sd0;
        ticks_to_next = (!song_end && (ev0_start > tick_pos)) ?
                        (ev0_start - tick_pos) : 16'd0;
    end

    // ------------------------------------------------------------------
    // 走带与音符调度
    // ------------------------------------------------------------------
    reg [15:0] tick_frac;
    reg        note_on_pulse, note_off_pulse;
    reg [3:0]  on_key, off_key;
    reg [6:0]  on_note;
    reg [4:0]  on_vel;
    reg [3:0]  active_key;
    reg [15:0] active_end;

    wire [16:0] frac_next = {1'b0, tick_frac} + 17'd1;
    wire        tick_roll = sample_ce && run && (frac_next >= {1'b0, frames_per_tick});
    wire [15:0] new_tick  = tick_pos + 16'd1;
    wire        advance   = !song_end && (ev0_start == new_tick);
    wire        note_release   = note_active && (new_tick >= active_end);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tick_pos <= 16'd0; tick_frac <= 16'd0; fetch_ptr <= 8'd0;
            beat_pos <= 6'd0;
            fetch_dirty <= 1'b1; song_end <= 1'b0; note_active <= 1'b0;
            active_key <= 4'd0; active_end <= 16'd0;
            note_on_pulse <= 1'b0; note_off_pulse <= 1'b0;
            on_key <= 4'd0; off_key <= 4'd0; on_note <= 7'd0; on_vel <= 5'd0;
            cur_note <= 7'd0; cur_octave <= 5'sd0;
            seq_gate <= 12'd0;
        end else begin
            note_on_pulse  <= 1'b0;
            note_off_pulse <= 1'b0;

            if (restart) begin
                tick_pos <= 16'd0; tick_frac <= 16'd0; fetch_ptr <= 8'd0;
                beat_pos <= 6'd0;
                fetch_dirty <= 1'b1; song_end <= 1'b0; note_active <= 1'b0;
                cur_note <= 7'd0; cur_octave <= 5'sd0;
                seq_gate <= 12'd0;
            end else if (tick_roll) begin
                tick_frac <= 16'd0;
                tick_pos  <= new_tick;
                beat_pos  <= (beat_pos == 6'd47) ? 6'd0 : (beat_pos + 6'd1);

                // 收音优先：同一拍上先关旧音，再开新音（同键会保留 gate 但给脉冲）
                if (note_release) begin
                    seq_gate[active_key] <= 1'b0;
                    note_off_pulse <= 1'b1;
                    off_key <= active_key;
                    note_active <= 1'b0;
                end

                if (advance) begin
                    seq_gate[slot0] <= 1'b1;
                    note_on_pulse <= 1'b1;
                    on_key  <= slot0;
                    on_note <= ev0_note;
                    on_vel  <= ev0_vel;
                    cur_note   <= ev0_note;
                    cur_octave <= oct0;
                    note_active <= 1'b1;
                    active_key  <= slot0;
                    active_end  <= new_tick + {8'd0, ev0_dur};
                    fetch_ptr   <= fetch_ptr + 8'd1;
                    fetch_dirty <= 1'b1;
                end else if (refresh_done) begin
                    fetch_dirty <= 1'b0;
                end

                // 曲终：最后一个事件已消费、也没有在响的音
                if (!advance && !note_release && !note_active &&
                    (fetch_ptr >= song_events)) begin
                    song_end <= 1'b1;
                end

                // 循环
                if (song_end && loop_en) begin
                    tick_pos <= 16'd0; fetch_ptr <= 8'd0; fetch_dirty <= 1'b1;
                    song_end <= 1'b0; seq_gate <= 12'd0;
                end
            end else if (sample_ce && run) begin
                tick_frac <= frac_next[15:0];
            end
        end
    end

    // 起音/收音脉冲是一拍多选一，组合译码比逐槽写寄存器省资源。
    // 脉冲再晚一拍输出：seq_notes 由下面的固定切片块在 note_on_pulse 那一拍
    // 之后的一个时钟沿才写进去，如果脉冲和它同拍输出，下游在同一个上升沿
    // 采样会拿到上一个音的音高（先起音、后换音高）。打一拍后两者对齐。
    reg        on_evt_d, off_evt_d;
    reg [3:0]  on_key_d, off_key_d;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            on_evt_d <= 1'b0; off_evt_d <= 1'b0;
            on_key_d <= 4'd0; off_key_d <= 4'd0;
        end else begin
            on_evt_d  <= note_on_pulse;
            off_evt_d <= note_off_pulse;
            on_key_d  <= on_key;
            off_key_d <= off_key;
        end
    end

    assign seq_on  = on_evt_d  ? (12'b1 << on_key_d)  : 12'b0;
    assign seq_off = off_evt_d ? (12'b1 << off_key_d) : 12'b0;

    // 12 槽的音高/力度，固定切片写，和 allocator 的写法保持一致
    genvar k;
    generate
        for (k = 0; k < 12; k = k + 1) begin : g_slot
            reg [6:0] note_r;
            reg [6:0] vel_r;
            assign seq_notes[k*7 +: 7] = note_r;
            assign seq_vels[k*7 +: 7]  = vel_r;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    note_r <= 7'd0; vel_r <= 7'd0;
                end else if (restart) begin
                    note_r <= 7'd0; vel_r <= 7'd0;
                end else if (note_on_pulse && (on_key == k)) begin
                    note_r <= on_note;
                    vel_r  <= {on_vel, 2'b00};
                end
            end
        end
    endgenerate
endmodule
