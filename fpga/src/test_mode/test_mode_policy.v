`timescale 1ns/1ps
// ============================================================================
// test_mode_policy.v -- 测试模式下必须强制/关闭的信号，集中在一处。
//
// 测试模式的目标是让频谱上只看到测试音色的 32 个谱峰，所以所有会改变
// 音高、频率或叠加其他声源的演奏控制都必须在这里被关掉。
//
// 当前策略：
//   - 音色强制为 TEST_TIMBRE（默认 6，32 分音测试音色）；
//   - 效果器强制干声（fx_bypass）；
//   - 颤音关闭（vibrato_disable）；
//   - 滑杆冻结（freeze：弯音归零、湿度归零，亮度保持）；
//   - 八度移调归零（octave_disable：否则高八度会让高分音超过 0.45*Fs 被关掉）；
//   - 自动演奏/音序器不参与混音（autoplay_disable）。
//
// 没有 guitar_disable：整机的吉他引擎在 poly_instrument_engine 内部按
// timbre_sel==7 选择，音色被强制成 6 之后永远选不到，不必单独关。
//
// 新增会改变声音的功能时，先在这里加一个输出，再在 top.v 接上。
// 这样“测试模式下必须关掉什么”始终只有这一张表，不会散落在顶层各处。
// ============================================================================
module test_mode_policy #(
    parameter [2:0] TEST_TIMBRE = 3'd6
)(
    input  wire       test_mode,
    input  wire [2:0] timbre_sel_in,
    output wire [2:0] timbre_sel_out,
    output wire       fx_bypass,
    output wire       vibrato_disable,
    output wire       freeze,
    output wire       octave_disable,
    output wire       autoplay_disable,
    output wire       bell_disable
);
    assign timbre_sel_out   = test_mode ? TEST_TIMBRE : timbre_sel_in;
    assign fx_bypass        = test_mode;
    assign vibrato_disable  = test_mode;
    assign freeze           = test_mode;
    assign octave_disable   = test_mode;
    assign autoplay_disable = test_mode;
    // Bell is an independent source after vibrato; bypassing FX cannot mute it.
    assign bell_disable     = test_mode;
endmodule
