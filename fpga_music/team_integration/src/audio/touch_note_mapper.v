`timescale 1ns/1ps
/*
 * 初版暂定方案与后续联调记录（2026-10-18）
 * 以下是当前版本的设计约定，尚未作为整机上板验收结果。
 *
 * [暂定1：键位]
 * ELE0..11 对应 MIDI 60..71，即中央C起连续12个半音。
 * 待确认：实体面板是半音键盘，还是 Do/Re/Mi 等白键排列。
 * 改起始音可调 BASE_NOTE；改为非连续排列需要修改 g_key 的映射。
 *
 * [暂定2：力度]
 * 所有触点固定力度96，可调 FIXED_VELOCITY；尚不读取压力。
 * 后续确认压力传感器/ADC，以及压力用于起音力度还是持续音量。
 * 接入ADSR时与队友确认增益计算位置，避免重复乘力度。
 *
 * [约定3：采样与事件]
 * 只在 sensor_ready && !sensor_error && touch_valid 时接收触摸采样。
 * 按住状态持续保存；按下/松开事件只报告一拍；相同采样不重复起音。
 * event_valid 表示收到一批新结果，不等于一定有新的按下或松开。
 * 本层不额外消抖；误触、抖动需结合MPR121阈值、滤波和面板实测调整。
 *
 * [约定4：故障与复位]
 * 未就绪/报错时释放已有按键一次；恢复后的首份有效采样重新识别按下。
 * rst_n 拉低则直接清空，不发送松开事件；下游必须共用复位或可靠清音。
 * 本层不重试传感器，也不增加“长时间没有新采样”的独立计时器。
 * 当前 mpr121_ctrl 的故障是锁存的，需复位重启；本层不能自行使它恢复。
 *
 * [待与B组确认：接口]
 * 12路代表12个触点，不代表已有12个发声声部；声部分配由下游负责。
 * 声部不足时保留/替换哪个音，以及释放期间重触发规则，须另行确认。
 * 松开应启动ADSR释放；振荡器需按 voice_active 继续运行至包络结束。
 * 单拍事件和整批数据的跨时钟传递方案尚待系统集成确定。
 *
 * [上板/联调重点]
 * 逐个触点核对音符；长按不重复起音；松手不漏释放；和弦不丢触点；
 * 快速点按不漏事件；断开/报错后不留卡音；复位/恢复后行为符合约定。
 * 两次传感器采样之间已经完成的短触摸，本层无法事后恢复；需测量并
 * 调整传感器滤波和轮询周期。仿真通过不代表实际延迟和误触已经合格。
 */
// ============================================================================
// touch_note_mapper.v -- 把 MPR121 的 12 路触摸翻译为音符和按键事件。
// Verilog-2001；不包含 I2C、声部分配、ADSR、压力读取或音频输出。
//
// 连接（与 mpr121_ctrl 使用同一个 clk、同一份复位）：
//   touch_state  <- mpr121_ctrl.touch_state
//   touch_valid  <- mpr121_ctrl.touch_valid
//   sensor_ready <- mpr121_ctrl.ready
//   sensor_error <- mpr121_ctrl.error
//
// 默认 ELE0..11 -> MIDI 60..71（中央C起连续12个半音），力度固定96。
// BASE_NOTE 可在综合前修改，范围0..116；FIXED_VELOCITY 范围1..127。
// 这只是初版键位方案；如需 Do/Re/Mi 白键排列，可再改为独立键位表。
//
// 输出中第 n 位/第 n 个7位切片，始终对应 ELEn，支持同时按多个触点。
// note_gate[n]：按住状态，保持到下一次有效采样或传感器失效。
// note_on[n]  ：本次从松开变按下，持续一个 clk 周期。
// note_off[n] ：本次从按下变松开，持续一个 clk 周期。
// event_valid ：本周期输出是一批新结果；正常时每次 touch_valid 都产生，
//               即使触摸没变化。故障/未就绪时，仅在需要释放已有按键时产生。
// note_ids[n*7 +: 7]  ：该触点固定的音符编号。
// velocities[n*7 +: 7]：该触点固定的力度；未按下时也保留常量，须配合 gate 使用。
// 例：note_ids[6:0]=60，note_ids[13:7]=61，note_ids[83:77]=71。
//
// 行为：
// 1. 仅接收 ready=1、error=0 且 touch_valid=1 的采样。
// 2. 同一触点持续为1，不反复发 note_on；重复读到0也不反复发 note_off。
// 3. ready变0或error变1，不等touch_valid，立即在下一clk释放所有已有按键。
// 4. 恢复后，首份有效采样中仍按住的触点视为重新按下。
// 5. rst_n=0直接清空状态，不发note_off；下游须共用复位或有等效清音措施。
//
// 两个模块同沿使用非阻塞赋值：本模块在控制器给出touch_valid后的下一沿更新，
// 50MHz下增加一拍（20ns）逻辑延迟；这不是整机的触摸到声音延迟。
// event_valid、note_on、note_off 是系统clk下的单拍信号，不能直接接到另一个
// 时钟域或仅在sample_ce时检查。B组需用握手/FIFO等方式完整传递批次和数据。
// 此处12路是12个触点，实际只有4个声部时由下游voice_manager分配。
// 松开事件应启动ADSR Release；发声单元应按voice_active继续运行到释放结束。
// ============================================================================
module touch_note_mapper #(
    parameter integer BASE_NOTE = 60,
    parameter integer FIXED_VELOCITY = 96
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [11:0] touch_state,
    input  wire        touch_valid,
    input  wire        sensor_ready,
    input  wire        sensor_error,
    output reg  [11:0] note_gate,
    output reg  [11:0] note_on,
    output reg  [11:0] note_off,
    output reg         event_valid,
    output wire [83:0] note_ids,
    output wire [83:0] velocities
);
    // 每个触点的音符和力度采用固定映射，不需要运行时查表或额外时钟。
    genvar key_index;
    generate
        for (key_index = 0; key_index < 12; key_index = key_index + 1) begin : g_key
            localparam [6:0] KEY_NOTE = BASE_NOTE + key_index;
            localparam [6:0] KEY_VELOCITY = FIXED_VELOCITY;
            assign note_ids[key_index*7 +: 7] = KEY_NOTE;
            assign velocities[key_index*7 +: 7] = KEY_VELOCITY;
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            note_gate <= 12'b0;
            note_on <= 12'b0;
            note_off <= 12'b0;
            event_valid <= 1'b0;
        end else begin
            // 事件默认清零，只有处理新结果时才产生。
            note_on <= 12'b0;
            note_off <= 12'b0;
            event_valid <= 1'b0;
            if (!sensor_ready || sensor_error) begin
                // 优先级高于有效采样；失去传感器时防止按键卡住。
                note_off <= note_gate;
                event_valid <= |note_gate;
                note_gate <= 12'b0;
            end else if (touch_valid) begin
                note_on <= touch_state & ~note_gate;
                note_off <= note_gate & ~touch_state;
                note_gate <= touch_state;
                event_valid <= 1'b1;
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (BASE_NOTE < 0 || BASE_NOTE > 116)
            $fatal(1, "BASE_NOTE must be in 0..116");
        if (FIXED_VELOCITY < 1 || FIXED_VELOCITY > 127)
            $fatal(1, "FIXED_VELOCITY must be in 1..127");
    end
`endif
endmodule

