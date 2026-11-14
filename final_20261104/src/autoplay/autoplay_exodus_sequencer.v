`timescale 1ns/1ps
// Adapted from fennir1/fpga_music feat/poly-autoplay, commit 87a9812e.
// Five allocated voices; simultaneous onsets are committed in one batch.
module autoplay_exodus_sequencer (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,       // 48 kHz 单周期脉冲
    input  wire        run,             // 0=停表，已按下的音保持
    input  wire        restart,         // 单周期脉冲：回曲首并清音
    input  wire        loop_en,         // 曲终自动回曲首

    // ---- 与 sequencer_core 同形的 12 槽输出 ----
    output wire [11:0] seq_gate,
    output wire [11:0] seq_on,
    output wire [83:0] seq_notes,
    output wire [83:0] seq_vels,

    // ---- LED 音名可视化：在响的音的音名掩码（与槽号无关）----
    output reg  [11:0] guide_mask,
    output reg  [11:0] guide_on,
    output reg  [83:0] guide_vels,

    // ---- 走带状态 ----
    output reg  [15:0] tick_pos,
    output reg  [5:0]  beat_pos,
    output reg  [15:0] ticks_to_next,
    output reg  [3:0]  next_key0,       // 下一个音的音名（不是槽号）
    output reg  [3:0]  next_key1,
    output reg         song_end
);
    // ------------------------------------------------------------------
    // ROM 与头部信息
    // ------------------------------------------------------------------
    localparam integer KEY_SLOTS = 5;
    localparam [7:0] SONG_EVENTS = 8'd180;
    localparam [15:0] FRAMES_PER_TICK = 16'd625; // 48 kHz, 96 BPM, 48 ticks/beat.
    wire [35:0] rom_data;
    reg [7:0] rom_addr;
    autoplay_exodus_rom u_rom (.clk(clk), .addr(rom_addr), .data(rom_data));

    wire [15:0] w_start = {4'd0,rom_data[35:24]};
    wire [7:0] w_dur = {rom_data[23:17],1'b0};
    wire [6:0] w_note = rom_data[16:10];
    wire [2:0] w_slot = rom_data[6:4];
    wire [3:0] w_pc = rom_data[3:0];
    wire w_valid = rom_data[35:24] != 12'hfff;
    reg [6:0] w_vel;
    always @* begin
        case (rom_data[9:7])
            3'd0: w_vel = 7'd70;
            3'd1: w_vel = 7'd72;
            3'd2: w_vel = 7'd73;
            3'd3: w_vel = 7'd76;
            3'd4: w_vel = 7'd105;
            default: w_vel = 7'd0;
        endcase
    end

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
    reg [KEY_SLOTS-1:0] on_mask, onset;
    assign seq_gate = {7'd0,slot_act};
    assign seq_on = {7'd0,onset};
    assign seq_notes = {49'd0,slot_note};
    assign seq_vels = {49'd0,slot_vel};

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
                            (frac_next >= {1'b0, FRAMES_PER_TICK});

    integer i;
    reg [11:0] gm, guide_on_next;
    reg [83:0] guide_vels_next;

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
            on_mask <= 0; onset <= 0;
            guide_mask <= 12'd0;
            guide_on <= 12'd0;
            guide_vels <= 84'd0;
            ticks_to_next <= 16'd0;
            next_key0 <= 4'hF;
            next_key1 <= 4'hF;
            song_end <= 1'b0;
            next_start <= 16'd0; next_pc <= 4'h0; next_valid <= 1'b0;
        end else begin
            onset <= 0;
            guide_on <= 12'd0;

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

                        for (i = 0; i < KEY_SLOTS; i = i + 1) begin
                            if (slot_act[i] && (slot_end[i*16 +: 16] <= (tick_pos + 16'd1))) begin
                                nx_act[i] = 1'b0;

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

                    onset <= on_mask;

                    // 音名可视化：在响的音的 midi%12 掩码，和槽号无关
                    gm = 12'd0;
                    guide_on_next = 12'd0;
                    guide_vels_next = 84'd0;
                    for (i = 0; i < KEY_SLOTS; i = i + 1) begin
                        if (nx_act[i]) begin
                            gm[nx_pc[i*4 +: 4]] = 1'b1;
                            if (on_mask[i])
                                guide_on_next[nx_pc[i*4 +: 4]] = 1'b1;
                            if (nx_vel[i*7 +: 7] > guide_vels_next[nx_pc[i*4 +: 4]*7 +: 7])
                                guide_vels_next[nx_pc[i*4 +: 4]*7 +: 7] = nx_vel[i*7 +: 7];
                        end
                    end
                    guide_mask   <= gm;
                    guide_on <= guide_on_next;
                    guide_vels <= guide_vels_next;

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
                    if (!commit_restart && (ev_ptr >= SONG_EVENTS) && (nx_act == 0)) begin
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
endmodule

// Exodus score ROM. 36-bit words preserve the branch score exactly.
// Fields: start[11:0], duration/2[6:0], MIDI[6:0], velocity index[2:0],
// allocator slot[2:0], pitch class[3:0]. Start 0xfff marks padding.
module autoplay_exodus_rom (
    input wire clk, input wire [7:0] addr, output reg [35:0] data
);
    reg [35:0] words [0:255] /* synthesis syn_romstyle="block_rom" */;
    integer i;
    initial begin
        for (i = 0; i < 256; i = i + 1) words[i] = 36'hFFFFFFFFF;
        words[  0] = 36'h000309882;
        words[  1] = 36'h00030C892;
        words[  2] = 36'h000311629;
        words[  3] = 36'h000314639;
        words[  4] = 36'h030169902;
        words[  5] = 36'h03090FA12;
        words[  6] = 36'h030910625;
        words[  7] = 36'h030911639;
        words[  8] = 36'h030912A42;
        words[  9] = 36'h04816C902;
        words[ 10] = 36'h06016D505;
        words[ 11] = 36'h07816E509;
        words[ 12] = 36'h09016F902;
        words[ 13] = 36'h0A816E509;
        words[ 14] = 36'h0C016D405;
        words[ 15] = 36'h0C0311619;
        words[ 16] = 36'h0C0314629;
        words[ 17] = 36'h0D816C802;
        words[ 18] = 36'h0F016AD87;
        words[ 19] = 36'h0F0910E17;
        words[ 20] = 36'h0F0911E2B;
        words[ 21] = 36'h0F0912A32;
        words[ 22] = 36'h0F0913E47;
        words[ 23] = 36'h10816DC07;
        words[ 24] = 36'h12016EC0B;
        words[ 25] = 36'h13816F802;
        words[ 26] = 36'h150170C07;
        words[ 27] = 36'h16816F802;
        words[ 28] = 36'h18016EC0B;
        words[ 29] = 36'h18030FA12;
        words[ 30] = 36'h180312A22;
        words[ 31] = 36'h19816E409;
        words[ 32] = 36'h1B0169180;
        words[ 33] = 36'h1B0310615;
        words[ 34] = 36'h1B0311629;
        words[ 35] = 36'h1B0312230;
        words[ 36] = 36'h1B0313645;
        words[ 37] = 36'h1C816AC07;
        words[ 38] = 36'h1E016C000;
        words[ 39] = 36'h1E0310E17;
        words[ 40] = 36'h1E0313E27;
        words[ 41] = 36'h1F816AC07;
        words[ 42] = 36'h210169802;
        words[ 43] = 36'h210490214;
        words[ 44] = 36'h210490E27;
        words[ 45] = 36'h210492230;
        words[ 46] = 36'h210493244;
        words[ 47] = 36'h22816B409;
        words[ 48] = 36'h24016C000;
        words[ 49] = 36'h25816AC07;
        words[ 50] = 36'h25818F210;
        words[ 51] = 36'h258192220;
        words[ 52] = 36'h270169982;
        words[ 53] = 36'h27090FA12;
        words[ 54] = 36'h270910625;
        words[ 55] = 36'h270911639;
        words[ 56] = 36'h270912A42;
        words[ 57] = 36'h28816C802;
        words[ 58] = 36'h2A016D405;
        words[ 59] = 36'h2B816E409;
        words[ 60] = 36'h2D016F802;
        words[ 61] = 36'h2E816E409;
        words[ 62] = 36'h30016D405;
        words[ 63] = 36'h300311619;
        words[ 64] = 36'h300314629;
        words[ 65] = 36'h31816C802;
        words[ 66] = 36'h33016B589;
        words[ 67] = 36'h330912210;
        words[ 68] = 36'h330913224;
        words[ 69] = 36'h330913E37;
        words[ 70] = 36'h330915240;
        words[ 71] = 36'h34816E409;
        words[ 72] = 36'h36016F000;
        words[ 73] = 36'h378170004;
        words[ 74] = 36'h390171409;
        words[ 75] = 36'h3A8170004;
        words[ 76] = 36'h3C016F000;
        words[ 77] = 36'h3C0311E1B;
        words[ 78] = 36'h3C0314E2B;
        words[ 79] = 36'h3D816E409;
        words[ 80] = 36'h3F016A184;
        words[ 81] = 36'h3F0312210;
        words[ 82] = 36'h3F0313224;
        words[ 83] = 36'h3F0313E37;
        words[ 84] = 36'h3F0315240;
        words[ 85] = 36'h40816BC0B;
        words[ 86] = 36'h42016D405;
        words[ 87] = 36'h420312A12;
        words[ 88] = 36'h420315A22;
        words[ 89] = 36'h43816E409;
        words[ 90] = 36'h45016AC07;
        words[ 91] = 36'h450491E1B;
        words[ 92] = 36'h450492A22;
        words[ 93] = 36'h450493E37;
        words[ 94] = 36'h450494E4B;
        words[ 95] = 36'h46816C802;
        words[ 96] = 36'h48016DC07;
        words[ 97] = 36'h49816EC0B;
        words[ 98] = 36'h498190E17;
        words[ 99] = 36'h498193E27;
        words[100] = 36'h4B016B589;
        words[101] = 36'h4B0911619;
        words[102] = 36'h4B0912621;
        words[103] = 36'h4B0913234;
        words[104] = 36'h4B0914649;
        words[105] = 36'h4C816D004;
        words[106] = 36'h4E016E409;
        words[107] = 36'h4F816EC0B;
        words[108] = 36'h51016F401;
        words[109] = 36'h528170004;
        words[110] = 36'h54018E609;
        words[111] = 36'h55818EE0B;
        words[112] = 36'h57030F601;
        words[113] = 36'h5A0311609;
        words[114] = 36'h5A0314619;
        words[115] = 36'h5D0312200;
        words[116] = 36'h5D0315210;
        words[117] = 36'h600313204;
        words[118] = 36'h600316214;
        words[119] = 36'h630169902;
        words[120] = 36'h630492A12;
        words[121] = 36'h630493625;
        words[122] = 36'h630494639;
        words[123] = 36'h630495A42;
        words[124] = 36'h64816C902;
        words[125] = 36'h66016D505;
        words[126] = 36'h67816E509;
        words[127] = 36'h678191619;
        words[128] = 36'h678193224;
        words[129] = 36'h678194639;
        words[130] = 36'h69016F902;
        words[131] = 36'h690611619;
        words[132] = 36'h690613224;
        words[133] = 36'h690614639;
        words[134] = 36'h6A816E509;
        words[135] = 36'h6C016D405;
        words[136] = 36'h6D816C802;
        words[137] = 36'h6F0169982;
        words[138] = 36'h70816C802;
        words[139] = 36'h72016D405;
        words[140] = 36'h720312A12;
        words[141] = 36'h720313625;
        words[142] = 36'h720315A32;
        words[143] = 36'h73816E409;
        words[144] = 36'h75016F802;
        words[145] = 36'h750311619;
        words[146] = 36'h750312A22;
        words[147] = 36'h750314639;
        words[148] = 36'h76816E409;
        words[149] = 36'h78016D405;
        words[150] = 36'h780312A12;
        words[151] = 36'h780313625;
        words[152] = 36'h780315A32;
        words[153] = 36'h79816C802;
        words[154] = 36'h7B016B589;
        words[155] = 36'h7B0493214;
        words[156] = 36'h7B0494629;
        words[157] = 36'h7B0495230;
        words[158] = 36'h7B0496244;
        words[159] = 36'h7C816E409;
        words[160] = 36'h7E016F000;
        words[161] = 36'h7F8170004;
        words[162] = 36'h7F8191619;
        words[163] = 36'h7F8193224;
        words[164] = 36'h7F8194639;
        words[165] = 36'h810611609;
        words[166] = 36'h810171419;
        words[167] = 36'h810613224;
        words[168] = 36'h810614639;
        words[169] = 36'h828170014;
        words[170] = 36'h84016F010;
        words[171] = 36'h85816E419;
        words[172] = 36'h87016B589;
        words[173] = 36'h88816E409;
        words[174] = 36'h8A016F000;
        words[175] = 36'h8B8170004;
        words[176] = 36'h8D016AC07;
        words[177] = 36'h8D0310E17;
        words[178] = 36'h8D0313E27;
        words[179] = 36'h8E816DC07;
    end
    always @(posedge clk) data <= words[addr];
endmodule
