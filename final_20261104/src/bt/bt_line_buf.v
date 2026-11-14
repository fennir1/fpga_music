`timescale 1ns/1ps
// ============================================================================
// bt_line_buf.v -- 把字节流攒成一行
//
// 协议规定所有消息都是「一行一条、以 \n 结尾」的纯 ASCII 文本，所以先把
// 字节攒成完整的一行，再交给解析器。这样解析器不用一边收一边猜，
// 一行哪怕分十几个时钟才收完，也不会被拆开处理。
//
// 规则（对应协议 2.2 行格式）：
//   \n (0x0A)  一行结束，拉一拍 line_valid
//   \r (0x0D)  直接丢弃，不占缓冲
//   其它字节   写进缓冲区，最多 MAX_LEN 个
//   超长       本行作废，置 overrun，直到下一个 \n 才复位
//   空行       line_len == 0，照样拉 line_valid，由上层忽略
//
// 读地址在上升沿采样，解析器下一拍取数。
//
// 注意 overrun 的时序：行内累积的超长标志在 \n 那拍锁存进 line_overrun，
// 与 line_valid 同拍呈现给上层。不能直接用累积值，否则上层读到的
// 是"清零后的下一行状态"。
// ============================================================================
// 命名注意：缓冲区不能叫 buf —— buf 是 Verilog 的门级原语（buf/not/and...），
// 当标识符用会让 iverilog 在数组声明处报 "syntax error"，连错三行。
module bt_line_buf #(
    parameter integer MAX_LEN = 64
)(
    input  wire       clk,
    input  wire       rst_n,

    // 字节输入（来自 uart_rx）
    input  wire [7:0] byte_data,
    input  wire       byte_valid,

    // 整行读出（给 bt_cmd_parse 用）
    input  wire [5:0] rd_addr,
    output reg  [7:0] rd_data,

    // 一行结束
    output reg        line_valid,   // 单拍脉冲
    output reg  [6:0] line_len,     // 本行有效字节数
    output reg        overrun       // 本行超长，内容不可信
);

    reg [7:0] line_mem [0:MAX_LEN-1] /* synthesis syn_ramstyle="block_ram" */;
    reg [6:0] wr_ptr;
    reg       cur_overrun;          // 行内累积

    wire write_byte = rst_n && byte_valid && byte_data!=8'h0A &&
                      byte_data!=8'h0D && wr_ptr<MAX_LEN;
    always @(posedge clk)
        if(write_byte) line_mem[wr_ptr[5:0]]<=byte_data;
    always @(posedge clk)
        rd_data<=line_mem[rd_addr];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr     <= 7'd0;
            cur_overrun<= 1'b0;
            line_valid <= 1'b0;
            line_len   <= 7'd0;
            overrun    <= 1'b0;
        end else begin
            line_valid <= 1'b0;            // 默认拉低

            if (byte_valid) begin
                if (byte_data == 8'h0A) begin
                    // ---- 行结束：把本行快照交给上层 ----
                    line_valid   <= 1'b1;
                    line_len     <= wr_ptr;
                    overrun      <= cur_overrun;
                    wr_ptr       <= 7'd0;
                    cur_overrun  <= 1'b0;
                end else if (byte_data != 8'h0D) begin
                    // ---- 普通字节 ----（\r 被静默丢弃，不占缓冲）
                    if (wr_ptr < MAX_LEN) begin
                        wr_ptr      <= wr_ptr + 7'd1;
                    end else begin
                        cur_overrun <= 1'b1;   // 超长，本行作废
                    end
                end
            end
        end
    end

endmodule
