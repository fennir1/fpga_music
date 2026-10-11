// PT8211 双声道16位驱动
// 左右声道发送同一个混音样本。
//
// 接线：
// req          -> poly_voice_square 的 sample_ce
// idata        <- poly_voice_square 的混音输出
// sample_valid <- poly_voice_square 的 sample_valid
//
// 驱动、发生器、混音器必须共用 clk_1p536m。
// 实际时钟为1.536 MHz时，每32拍一帧，采样率为48 kHz。
// 每帧开始请求下一帧的样本，混音须在下一帧开始前完成。
// 第一帧静音；没有新结果时保持上次结果。

module audio_drive (
    input  wire        clk_1p536m,
    input  wire        rst_n,

    input  wire [15:0] idata,
    input  wire        sample_valid,
    output reg         req,

    output wire        HP_BCK,
    output reg         HP_WS,
    output reg         HP_DIN
);

    reg [4:0]  b_cnt;
    reg [15:0] ready_sample;
    reg [15:0] frame_sample;

    // 与输入时钟同频率，反相后：
    // 数据在BCK下降沿更新，DAC在BCK上升沿采样。
    assign HP_BCK = ~clk_1p536m;

    always @(posedge clk_1p536m or negedge rst_n) begin
        if (!rst_n) begin
            b_cnt        <= 5'd0;
            ready_sample <= 16'd0;
            frame_sample <= 16'd0;
            req          <= 1'b0;
            HP_WS        <= 1'b0;
            HP_DIN       <= 1'b0;
        end else begin
            b_cnt <= b_cnt + 5'd1;

            // 每帧请求一次，持续一个时钟周期。
            // 混音器在下一个上升沿看到req=1。
            req <= (b_cnt == 5'd0);

            // 收到有效混音结果后保存。
            if (sample_valid)
                ready_sample <= idata;

            // PT8211：WS低=右声道，WS高=左声道。
            // 0～15：右声道；16～31：左声道。
            HP_WS <= b_cnt[4];

            if (b_cnt == 5'd0) begin
                // 一帧开始时锁存样本，整帧保持不变。
                // 同拍收到有效结果时，直接使用该结果。
                if (sample_valid) begin
                    frame_sample <= idata;
                    HP_DIN       <= idata[15];
                end else begin
                    frame_sample <= ready_sample;
                    HP_DIN       <= ready_sample[15];
                end
            end else begin
                // 两个声道均按bit15到bit0发送同一份数据。
                HP_DIN <= frame_sample[4'd15 - b_cnt[3:0]];
            end
        end
    end

endmodule