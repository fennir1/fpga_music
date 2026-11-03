`timescale 1ns/1ps
// ============================================================================
// song_control.v -- 脱机演奏的一个按钮：短按换曲，长按播放/暂停。
//
// 短按（按住不到 HOLD_CYCLES 就松开）：切到下一首，并从曲首重新开始；
// 长按（按住满 HOLD_CYCLES）：切换播放/暂停，松手时不再换曲。
//
// 长按在按满的那一刻就生效（与 test_mode_control 一致），不等松开；
// 松开时靠 latched 吃掉这次短按。上电默认 auto_play=AUTO_PLAY_AT_RESET。
//
// 输出：
//   song_sel[3:0]  当前曲目号，送到 sequencer_core / song_rom 的 song_sel
//   auto_play      1=自动演奏（sequencer_core 的 run 用 auto_play）
//   restart_pulse  换曲时为单拍脉冲，接 sequencer_core 的 restart
//
// 顶层接线（4 根线）：
//   song_control u_song (
//       .clk(sys_clk), .rst_n(audio_rst_n), .button_in(song_button_pin),
//       .song_sel(song_sel), .auto_play(auto_play), .restart_pulse(seq_restart)
//   );
//   按钮与其它键同极性：内部下拉、按下为高（PRESSED_LEVEL=1）。
// ============================================================================
module song_control #(
    parameter integer DEBOUNCE_CYCLES = 250000, // 5 ms @ 50 MHz
    parameter integer HOLD_CYCLES     = 75000000, // 1.5 s @ 50 MHz
    parameter         PRESSED_LEVEL   = 1'b1,
    parameter integer SONG_COUNT      = 6,     // 0-3 简单曲，4-5 复杂曲
    parameter         AUTO_PLAY_AT_RESET = 1'b0
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       button_in,
    output reg  [3:0] song_sel,
    output reg        auto_play,
    output reg        restart_pulse
);
    localparam integer COUNT_W = $clog2(HOLD_CYCLES + 1);
    localparam integer LAST_SONG = SONG_COUNT - 1;

    wire held, press_event, release_event;

    button_event #(
        .DEBOUNCE_CYCLES(DEBOUNCE_CYCLES),
        .PRESSED_LEVEL(PRESSED_LEVEL)
    ) u_button (
        .clk(clk), .rst_n(rst_n), .button_in(button_in),
        .held(held), .press_event(press_event), .release_event(release_event)
    );

    reg [COUNT_W-1:0] hold_count;
    reg               latched;      // 本次按住已经处理成长按

    wire hold_done = (hold_count == HOLD_CYCLES - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            song_sel      <= 4'd0;
            auto_play     <= AUTO_PLAY_AT_RESET;
            restart_pulse <= 1'b0;
            hold_count    <= {COUNT_W{1'b0}};
            latched       <= 1'b0;
        end else begin
            restart_pulse <= 1'b0;

            if (!held) begin
                hold_count <= {COUNT_W{1'b0}};
                // 松手：长按已经在按满时处理过，短按才换曲。
                // latched 只能在 release_event 那一拍清，不能提前清：
                // button_event 的 release_event 比 held 落下晚一拍。
                if (release_event) begin
                    if (!latched) begin
                        song_sel <= (song_sel >= LAST_SONG) ? 4'd0 : (song_sel + 4'd1);
                        restart_pulse <= 1'b1;
                    end
                    latched <= 1'b0;
                end
            end else if (!latched) begin
                if (!hold_done) begin
                    hold_count <= hold_count + 1'b1;
                end else begin
                    auto_play <= ~auto_play;
                    latched   <= 1'b1;
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (HOLD_CYCLES < 1 || DEBOUNCE_CYCLES < 1)
            $fatal(1, "HOLD_CYCLES/DEBOUNCE_CYCLES must be at least 1");
        if (SONG_COUNT < 1 || SONG_COUNT > 6)
            $fatal(1, "SONG_COUNT must be 1..6");
    end
`endif
endmodule
