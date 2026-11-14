`timescale 1ns/1ps
// 功能：把跟弹游戏的状态打包成 HDMI 跟弹页要的 688 位快照。
//
// 位布局和 hdmi_guide_pack.v 完全一致，dual_view_render 不需要任何改动：
//   [687:672] page_start_tick   [662] target_valid  [661] playing
//   [660:645] bpm               [644:641] song_id   [640:635] beat_tick
//   [634:619] transport_tick    [618:616] dynamic   [615:612] target_octave
//   [611:608] octave            [607:596] target_keys
//   [595:592] cursor            [591:576] event_valid  [575:0] 16 x 36 位事件
//
// 曲谱来源：
//   内置曲 0..2 —— 16 个 game_song_rom 实例，索引是常量，综合时每个都退化成
//                  纯组合的常量表，不会真的例化 16 份 ROM。
//   自定义曲 3  —— 只能显示当前目标音，因为曲谱在 game_song_bank 的 RAM 里，
//                  没有第二读口。此时屏幕上只有一根音符，不是整首。
//
// 光标：dual_view_render 用 s[595:592]==j 且 s[662] 来把第 j 个音标绿，
// 所以 cursor 直接接游戏 index，弹对一个就绿一个，不用额外连线。
module hdmi_game_score (
    input  wire clk, rst_n,
    input  wire        game_running,
    input  wire [7:0]  index,
    input  wire [7:0]  count,
    input  wire [1:0]  song,
    input  wire [6:0]  target_pitch,
    input  wire [15:0] target_start,      // 自定义曲当前目标的起点 tick
    input  wire [7:0]  target_duration,   // 自定义曲当前目标的时值
    input  wire [5:0]  beat,
    input  wire [11:0] target_keys,
    output wire        state_valid,
    output wire [687:0] state_data
);
    localparam [15:0] PAGE_START = 16'd0;

    // 16 个常量索引的查表。game_song_rom 是 always @*，索引固定后综合会折叠。
    wire [7:0]  ev_count [0:15];
    wire [15:0] ev_fpt   [0:15];
    wire [15:0] ev_start [0:15];
    wire [7:0]  ev_dur   [0:15];
    wire [6:0]  ev_pitch [0:15];

    genvar gi;
    generate
        for (gi = 0; gi < 16; gi = gi + 1) begin : g_slot
            localparam [7:0] SLOT = gi;
            game_song_rom rom (
                .song(song), .index(SLOT),
                .count(ev_count[gi]), .fpt(ev_fpt[gi]),
                .start_tick(ev_start[gi]), .duration(ev_dur[gi]),
                .pitch(ev_pitch[gi])
            );
        end
    endgenerate

    // 16 份 count 相同，取第 0 份即可。
    wire [7:0] total = ev_count[0];

    reg [575:0] events;
    reg [15:0]  valid_mask;
    integer k;
    always @* begin
        events     = 576'd0;
        valid_mask = 16'd0;
        if (song == 2'd3) begin
            // 自定义曲：只有当前目标这一个音。
            events[35:0] = {target_start, target_duration, target_pitch, 5'd16};
            valid_mask[0] = 1'b1;
        end else begin
            for (k = 0; k < 16; k = k + 1) begin
                events[k*36 +: 36] = {ev_start[k], ev_dur[k], ev_pitch[k], 5'd16};
                if (k < total) valid_mask[k] = 1'b1;
            end
        end
    end

    // 光标：index 就是当前该弹的音；弹完最后一个后停在最后一格。
    wire [3:0] cursor = (index < 8'd16) ? index[3:0] : 4'd15;
    // 目标音存在时才点亮当前音和目标键。running 结束时 index==count，不再高亮。
    // 这里必须用 count（自定义曲时 = 下载的音数），不能用 total —— 自定义曲走的是
    // game_song_bank 的 RAM，game_song_rom 对它返回 count=0。
    wire target_valid = game_running && (index < count);

    // 内置曲只有两档速度：fpt=500 -> 120 BPM，fpt=600 -> 100 BPM。
    wire [15:0] bpm = (ev_fpt[0] >= 16'd550) ? 16'd100 : 16'd120;

    assign state_data = {
        PAGE_START,        // [687:672]
        1'b0,              // [671]
        8'd0,              // [670:663]
        target_valid,      // [662]
        game_running,      // [661] playing
        bpm,               // [660:645]
        {2'd0, song},      // [644:641] song_id -> 标题（字段是 4 位）
        beat,              // [640:635] 拍内位置，<8 时右上角小方块亮
        {8'd0, index},     // [634:619] transport_tick（渲染器不读，占位）
        3'd3,              // [618:616] mf
        4'd4,              // [615:612] target_octave
        4'd4,              // [611:608] octave
        target_keys,       // [607:596] 目标键
        cursor,            // [595:592]
        valid_mask,        // [591:576]
        events             // [575:0]
    };

    // 与 hdmi_twinkle_score 一致：一直提供快照，包括空闲和 HDMI 重新锁定之后。
    assign state_valid = rst_n;
endmodule
