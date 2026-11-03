`timescale 1ns/1ps
// 8 弦拨弦引擎：把分配器的声部总线接到 8 根物理建模的弦上，混音后输出。
//
//   voice_gate/trigger/notes/velocities ──> 查表(note→N,frac) ──> ks_string ×8 ──> 饱和相加
//
// 和加法合成引擎是同一条总线（top.v 里在 audio_vibrato 之前二选一），所以触摸键、
// 音序器、力度全部照旧，只是"发声单元"换成了物理建模的弦。音色键选 7 时走这一路。
//
// 声部映射：第 i 根弦直接跟踪第 i 个声部（i < STRINGS）。分配器是轮转分配的，
// 所以拨弦模式下声部数要 ≤ STRINGS，多的声部会被忽略（文档里写明）。
//
// 音高→延迟长度的表只有一份，起音时串行查：每个起音占 2 个时钟，8 个同时按下
// 也只占 16 个时钟，而一个音频样本有 1041 个时钟，来得及。
//
// 混音窗口：sample_ce 之后 8 个时钟内各弦各出 1 个样本（弦的状态机在灌噪声时是
// 1 拍出样本、闭环时是 3 拍出样本），这里用一个加法器把窗口内的样本累加起来，
// 第 8 拍饱和输出，正好 48 kHz 一个样本。
module guitar_engine #(
    parameter integer STRINGS   = 8,
    parameter integer ADDR_W    = 10,
    parameter integer FRAC_BITS = 10,
    parameter integer MIX_SHIFT = 1          // 混音后再右移几位留余量
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  sample_ce,
    input  wire [STRINGS-1:0]    voice_gate,
    input  wire [STRINGS-1:0]    voice_trigger,
    input  wire [STRINGS*7-1:0]  voice_notes,
    input  wire [STRINGS*7-1:0]  voice_velocities,
    output reg  signed [15:0]    sample_out,
    output reg                   sample_valid,
    output wire [STRINGS-1:0]    string_active
);

    // ---------------------------------------------------------------- 音高查表
    reg  [6:0] look_note;
    wire [9:0] tbl_int;
    wire [9:0] tbl_frac;

    note_to_delay u_delay_table (
        .note_id(look_note),
        .delay_int(tbl_int),
        .delay_frac(tbl_frac)
    );

    // ---------------------------------------------------------------- 起音排队
    reg [STRINGS-1:0] pending;          // 等待查表的弦
    reg [6:0]         pend_note [0:STRINGS-1];
    reg [6:0]         pend_vel  [0:STRINGS-1];

    reg [STRINGS-1:0] start_bus;        // 单拍起音脉冲（一次只有一根弦）
    reg [STRINGS-1:0] off_bus;          // 单拍松键脉冲
    reg [$clog2(STRINGS)-1:0] cur;              // 正在起音的弦
    reg               busy;
    reg [6:0]         vel_cur;
    reg [STRINGS-1:0] gate_prev;

    // 优先级编码：取最低的置位（一次只服务一根弦）
    reg [$clog2(STRINGS)-1:0] idx_sel;
    reg       idx_ok;
    integer   p, j;
    always @(*) begin
        idx_sel = 3'd0;
        idx_ok  = 1'b0;
        for (p = STRINGS - 1; p >= 0; p = p - 1) begin
            if (pending[p]) begin
                idx_sel = p;
                idx_ok  = 1'b1;
            end
        end
    end

    // ---------------------------------------------------------------- 8 根弦
    wire signed [15:0] str_sample [0:STRINGS-1];
    wire               str_valid  [0:STRINGS-1];
    wire               str_active [0:STRINGS-1];

    genvar gi;
    generate
        for (gi = 0; gi < STRINGS; gi = gi + 1) begin : g_str
            ks_string #(
                .ADDR_W(ADDR_W), .FRAC_BITS(FRAC_BITS)
            ) u_str (
                .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
                .note_on(start_bus[gi]), .note_off(off_bus[gi]),
                .delay_int(tbl_int), .delay_frac(tbl_frac),
                .velocity(vel_cur),
                .sample_out(str_sample[gi]), .sample_valid(str_valid[gi]),
                .active(str_active[gi])
            );
            assign string_active[gi] = str_active[gi];
        end
    endgenerate

    // ---------------------------------------------------------------- 起音状态机
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending   <= {STRINGS{1'b0}};
            start_bus <= {STRINGS{1'b0}};
            off_bus   <= {STRINGS{1'b0}};
            look_note <= 7'd60;
            cur       <= 3'd0;
            busy      <= 1'b0;
            vel_cur   <= 7'd0;
            gate_prev <= {STRINGS{1'b0}};
        end else begin
            start_bus <= {STRINGS{1'b0}};
            // 松键：gate 由 1 变 0（单拍）
            off_bus   <= gate_prev & ~voice_gate;
            gate_prev <= voice_gate;

            // 起音请求
            for (j = 0; j < STRINGS; j = j + 1) begin
                if (voice_trigger[j]) begin
                    pend_note[j] <= voice_notes[j*7 +: 7];
                    pend_vel[j]  <= voice_velocities[j*7 +: 7];
                    pending[j]   <= 1'b1;
                end
            end

            if (!busy) begin
                if (idx_ok) begin
                    look_note <= pend_note[idx_sel];
                    vel_cur   <= pend_vel[idx_sel];
                    cur       <= idx_sel;
                    busy      <= 1'b1;      // 下一拍查表结果稳定，发起音
                end
            end else begin
                start_bus[cur] <= 1'b1;     // 单拍：这一拍 tbl_int/tbl_frac 对应该弦
                pending[cur]   <= 1'b0;
                busy           <= 1'b0;
            end
        end
    end

    // ---------------------------------------------------------------- 混音
    localparam integer MIX_LEVELS = $clog2(STRINGS);
    localparam integer WIN_LAST = 10 + MIX_LEVELS;

    reg [$clog2(WIN_LAST+2)-1:0] win;
    reg signed [21:0] acc;
    integer k;

    // Balanced registered tree: a 32-string serial adder chain cannot meet
    // 50 MHz. Zero leaves without a sample, so each string contributes once.
    wire signed [21:0] mix_tree [1:2*STRINGS];
    genvar leaf,level,node;
    generate
        for(leaf=0;leaf<STRINGS;leaf=leaf+1) begin:g_mix_leaf
            assign mix_tree[STRINGS+leaf]=str_valid[leaf] ?
                {{6{str_sample[leaf][15]}},str_sample[leaf]} : 22'sd0;
        end
        for(level=0;level<MIX_LEVELS;level=level+1) begin:g_mix_level
            for(node=(STRINGS>>(level+1));node<(STRINGS>>level);node=node+1) begin:g_mix_node
                reg signed [21:0] value;
                always @(posedge clk or negedge rst_n)
                    if(!rst_n)value<=0;
                    else value<=mix_tree[2*node]+mix_tree[2*node+1];
                assign mix_tree[node]=value;
            end
        end
    endgenerate
    wire signed [21:0] sum_now=mix_tree[1];

    wire signed [21:0] acc_shr = acc >>> MIX_SHIFT;
    wire signed [15:0] acc_sat =
        (acc_shr > 22'sd32767)  ? 16'sd32767  :
        (acc_shr < -22'sd32768) ? -16'sd32768 : acc_shr[15:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            win          <= 4'd0;
            acc          <= 22'sd0;
            sample_out   <= 16'sd0;
            sample_valid <= 1'b0;
        end else begin
            sample_valid <= 1'b0;
            if (sample_ce) begin
                acc <= sum_now;             // 窗口第 0 拍
                win <= 4'd0;
            end else if (win < WIN_LAST) begin
                acc <= acc + sum_now;
                win <= win + 4'd1;
            end else if (win == WIN_LAST) begin
                sample_out   <= acc_sat;    // 窗口结束，输出这一个样本
                sample_valid <= 1'b1;
                win          <= WIN_LAST + 1;        // 停在这里等下一个 sample_ce
            end
        end
    end
endmodule
