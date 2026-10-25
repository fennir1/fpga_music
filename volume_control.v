`timescale 1ns/1ps
// volume_control.v：接收一次按压事件，循环切换并保存总音量。
// Verilog-2001。按钮识别和音量调整分工如下：
//   原始音量按钮 -> button_event.press_event -> volume_press
//   本模块的 master_volume -> audio_gain.master_volume
// 本模块不处理原始引脚、同步或消抖，也不直接修改音频样本。
//
// 【本版暂定的操作规则】
// 单按钮、短按一次切换一档：0 -> 32 -> 64 -> 96 -> 127 -> 0。
// 默认复位到96。档位为线性幅度数值，不是分贝或听感百分比。
// 对现有audio_gain而言，实际增益为master_volume/128：
//   0：静音；32：1/4；64：1/2；96：3/4；127：127/128。
// 若之后改成加减两个按钮或旋转编码器，需要相应调整控制逻辑。
//
// 【接口与时序】
// clk、rst_n应与前级button_event使用相同的时钟和复位。
// volume_press必须是该时钟域的单周期事件，不能接原始按钮或held。
// 在时钟上升沿检测到volume_press=1后，更新master_volume；否则保持。
// 若volume_press连续多周期为1，则每个周期都会切换一次；
// 长按不重复的行为由button_event保证。
// rst_n为低有效异步复位。DEFAULT_VOLUME只允许选择上述五个档位。
//
// 【后级连接】
// master_volume是持续有效的7位设置值，没有额外valid信号。
// 如果audio_gain与本模块同一时钟，可直接连接；在更新设置的同一沿，
// audio_gain仍采到旧设置，新设置从下一时钟沿开始可被采到。
// 如果属于不同时钟域，顶层必须增加保证7位数据一致的跨时钟传递；
// 不要直接连接，也不要仅对每一位分别加两级同步器。
// 本模块不做音量渐变；持续发声时突然切档可能有轻微咔哒声。
//
// 顶层连接示例（需另行把这些实例加入实际top）：
// wire volume_press;
// wire [6:0] master_volume;
// button_event u_volume_button (
//     .clk(clk), .rst_n(rst_n), .button_in(volume_button_pin),
//     .held(), .press_event(volume_press), .release_event()
// );
// volume_control u_volume_control (
//     .clk(clk), .rst_n(rst_n), .volume_press(volume_press),
//     .master_volume(master_volume)
// );
// 替换旧ui_control之前先完成顶层改接，不能让两个模块同时驱动同一信号。
module volume_control #(
    parameter [6:0] DEFAULT_VOLUME = 7'd96
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       volume_press,
    output reg  [6:0] master_volume
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            master_volume <= DEFAULT_VOLUME;
        end else if (volume_press) begin
            case (master_volume)
                7'd0:    master_volume <= 7'd32;
                7'd32:   master_volume <= 7'd64;
                7'd64:   master_volume <= 7'd96;
                7'd96:   master_volume <= 7'd127;
                7'd127:  master_volume <= 7'd0;
                // 意外状态遇到下一次按压时回到静音档。
                default: master_volume <= 7'd0;
            endcase
        end
        // 没有按压事件时，寄存器自然保持当前档位。
    end

`ifndef SYNTHESIS
    initial begin
        if (DEFAULT_VOLUME != 7'd0 && DEFAULT_VOLUME != 7'd32 &&
            DEFAULT_VOLUME != 7'd64 && DEFAULT_VOLUME != 7'd96 &&
            DEFAULT_VOLUME != 7'd127)
            $fatal(1, "DEFAULT_VOLUME must be 0, 32, 64, 96 or 127");
    end
`endif
endmodule
