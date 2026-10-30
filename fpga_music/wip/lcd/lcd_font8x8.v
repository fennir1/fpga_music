`timescale 1ns/1ps
// ============================================================================
// lcd_font8x8.v -- 8x8 点阵字库，只放 LCD 状态屏用得到的 20 个字符
//
// 为什么要自己写：不想在工程里塞一整个 ASCII 字库，状态屏只需要
// 音符名（A~G）、升号 #、数字 0~9、减号 - 和空格。
//
// 字模组织：每个字符 64 位，一行 8 位，bit7 是最左边的像素。
//   glyph[63:56] = 第 0 行（最上面），glyph[7:0] = 第 7 行（最下面）
//
// 放大由上层做：同一个 8x8 字模，取行/列的时候少取几位就自动放大，
//   取 [3:1] -> 16x16，取 [4:2] -> 32x32，取 [5:3] -> 64x64
// ============================================================================
module lcd_font8x8 (
    input  wire [4:0] char,   // 字符编号，见下面 localparam
    input  wire [2:0] row,    // 第几行 0..7
    output wire [7:0] bits    // 这一行的 8 个点，bit7 在最左
);
    // 字符编号
    localparam [4:0] C_SPACE = 5'd0;
    localparam [4:0] C_A     = 5'd1;
    localparam [4:0] C_B     = 5'd2;
    localparam [4:0] C_C     = 5'd3;
    localparam [4:0] C_D     = 5'd4;
    localparam [4:0] C_E     = 5'd5;
    localparam [4:0] C_F     = 5'd6;
    localparam [4:0] C_G     = 5'd7;
    localparam [4:0] C_SHARP = 5'd8;   // '#'
    localparam [4:0] C_0     = 5'd9;   // '0'..'9' = 9..18
    localparam [4:0] C_MINUS = 5'd19;  // '-'

    reg [63:0] glyph;
    wire [63:0] shifted;
    wire [5:0]  sh;

    always @* case (char)
        C_SPACE: glyph = 64'h0000000000000000;
        C_A    : glyph = 64'h3844447C44444400;
        C_B    : glyph = 64'h7844447844447800;
        C_C    : glyph = 64'h3C44404040443C00;
        C_D    : glyph = 64'h7844444444447800;
        C_E    : glyph = 64'h7C40407840407C00;
        C_F    : glyph = 64'h7C40407840404000;
        C_G    : glyph = 64'h3C44404C44443C00;
        C_SHARP: glyph = 64'h14147F147F141400;
        5'd9   : glyph = 64'h38444C5464443800;  // 0
        5'd10  : glyph = 64'h1030101010107C00;  // 1
        5'd11  : glyph = 64'h3844040810207C00;  // 2
        5'd12  : glyph = 64'h3844043804443800;  // 3
        5'd13  : glyph = 64'h081828487C080800;  // 4
        5'd14  : glyph = 64'h7C40780404443800;  // 5
        5'd15  : glyph = 64'h1820407844443800;  // 6
        5'd16  : glyph = 64'h7C04081020202000;  // 7
        5'd17  : glyph = 64'h3844443844443800;  // 8
        5'd18  : glyph = 64'h3844443C04083000;  // 9
        C_MINUS: glyph = 64'h0000007C00000000;
        default: glyph = 64'h0000000000000000;
    endcase

    // 第 row 行在最上面那 8 位里，所以要右移 (7-row)*8 位
    assign sh      = {3'd7 - row, 3'b000};
    assign shifted = glyph >> sh;
    assign bits    = shifted[7:0];
endmodule
