`timescale 1ns/1ps

module volume_control #(
    parameter [6:0] DEFAULT_VOLUME = 7'd96,
    parameter [6:0] VOLUME_STEP    = 7'd4  // 每转一格改变的音量
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       volume_up,   // 增大音量，单周期脉冲
    input  wire       volume_down, // 减小音量，单周期脉冲
    input wire ext_set,
    input wire [6:0] ext_value,
    output reg  [6:0] master_volume,
    output reg  [1:0] src          // 0=实体 1=蓝牙 2=系统默认
);

    // 扩展到8位，防止加法溢出。
    wire [7:0] increased_volume;
    assign increased_volume =
        {1'b0, master_volume} + {1'b0, VOLUME_STEP};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            master_volume <= DEFAULT_VOLUME;
            src           <= 2'd2;
        end else if (ext_set === 1'b1) begin
            master_volume <= ext_value;
            src           <= 2'd1;
        end else begin
            case ({volume_up, volume_down})
                2'b10: begin
                    src <= 2'd0;
                    if (increased_volume >= 8'd127)
                        master_volume <= 7'd127;
                    else
                        master_volume <= increased_volume[6:0];
                end

                2'b01: begin
                    src <= 2'd0;
                    if (master_volume <= VOLUME_STEP)
                        master_volume <= 7'd0;
                    else
                        master_volume <= master_volume - VOLUME_STEP;
                end

                // 无事件或两个事件同时出现时保持。
                default: master_volume <= master_volume;
            endcase
        end
    end

endmodule


