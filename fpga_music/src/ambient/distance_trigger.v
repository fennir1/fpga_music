`timescale 1ns/1ps
// distance_trigger.v：把一次有效的超声波测距结果变成钟声触发脉冲。
//
// 只做纯逻辑判断，不接引脚、不依赖传感器时序，所以可以在没有接线的情况下
// 先仿真、先集成。上层把 distance_process 的 sample_done / valid /
// filtered_mm 接进来即可。
//
// 【触发规则】
// - 上电后 armed=1。
// - 只有新的一次测量（measurement_done=1）才判断，valid=0 的坏数据直接忽略。
// - armed 时，距离 <= TRIGGER_MM 触发一次，随后 armed=0。
// - 触发后必须等距离 >= REARM_MM 且静默期结束才重新 armed；
//   200/250 mm 的差值就是回差，避免手停在阈值附近反复响。
// - 静默期 REFRACTORY_US 防止连续测量把钟声打成连击。
//
// trigger 是单时钟脉冲，ambient_voice 内部会锁存，所以不需要展宽。
module distance_trigger #(
    parameter integer CLK_HZ       = 50_000_000,
    parameter [15:0]  TRIGGER_MM   = 16'd200,
    parameter [15:0]  REARM_MM     = 16'd250,
    parameter integer REFRACTORY_US = 400_000   // 0.4 s
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        measurement_done, // 单周期脉冲
    input  wire        valid,            // 本次测量是否可信
    input  wire [15:0] distance_mm,      // 建议接 filtered_mm
    output reg         trigger,
    output reg         armed
);
    localparam integer REFRACTORY_CYCLES = (CLK_HZ / 1_000_000) * REFRACTORY_US;

    reg [31:0] holdoff;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            trigger <= 1'b0;
            armed   <= 1'b1;
            holdoff <= 32'd0;
        end else begin
            trigger <= 1'b0;
            if (holdoff != 32'd0)
                holdoff <= holdoff - 1'b1;

            if (measurement_done && valid) begin
                if (armed && (distance_mm <= TRIGGER_MM) && (holdoff == 32'd0)) begin
                    trigger <= 1'b1;
                    armed   <= 1'b0;
                    holdoff <= REFRACTORY_CYCLES;
                end else if (!armed && (distance_mm >= REARM_MM) && (holdoff == 32'd0)) begin
                    armed <= 1'b1;
                end
            end
        end
    end
endmodule
