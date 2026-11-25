`timescale 1ns/1ps
// ============================================================================
// st7789_init_rom.v -- ST7789V2 初始化命令表（查表 ROM）
//
// 由队友的 LCD 测试工程移植，命令序列原样保留。这张表是从她用的 lcd_init.c
// 里逐条抄出来的，不是通用 ST7789 初始化码，换屏要重新对。
//
// 字格式：9 位
//   bit8 = DC：1 表示这是命令后面的"数据字节"，0 表示"命令字节"
//   bit7:0 = 实际发出的字节
// 例如 9'h011 = 命令 0x11 (SLPOUT 退出睡眠)
//      9'h1d0 = 数据 0xD0
//
// 驱动状态机按 index 从 0 数到 57 逐条发送：
//   index 0       -> 0x11 SLPOUT，发完要等 120 ms（退出睡眠时间）
//   index 1,2     -> 0x36 MADCTL + 一个参数 {1'b1,MADCTL}
//   index 3,4     -> 0x3A COLMOD + 参数 0x05（RGB565）
//   index 56      -> 0x21 INVON  开反显（这块屏颜色是反的）
//   index 57      -> 0x29 DISPON 开显示，发完初始化结束
// ============================================================================
module st7789_init_rom #(
    parameter [7:0] MADCTL = 8'h00      // 屏幕扫描方向，0x00 = 竖屏正向
)(
    input  wire [6:0] index,            // 0..57
    output reg  [8:0] word              // {DC, 数据字节}
);
    always @* case (index)
        7'd0 : word = 9'h011;                       // SLPOUT  退出睡眠
        7'd1 : word = 9'h036;                       // MADCTL  扫描方向命令
        7'd2 : word = {1'b1, MADCTL};               // MADCTL  参数
        7'd3 : word = 9'h03a;                       // COLMOD  像素格式命令
        7'd4 : word = 9'h105;                       // COLMOD  参数 0x05 = RGB565
        7'd5 : word = 9'h0b2;                       // PORCTRL 前后廊
        7'd6 : word = 9'h10c;
        7'd7 : word = 9'h10c;
        7'd8 : word = 9'h100;
        7'd9 : word = 9'h133;
        7'd10: word = 9'h133;
        7'd11: word = 9'h0b7;                       // GCTRL 电压
        7'd12: word = 9'h135;
        7'd13: word = 9'h0bb;                       // VCOMS
        7'd14: word = 9'h132;
        7'd15: word = 9'h0c2;                       // VDVVRHEN
        7'd16: word = 9'h101;
        7'd17: word = 9'h0c3;                       // VRHS
        7'd18: word = 9'h115;
        7'd19: word = 9'h0c4;                       // VRHDV
        7'd20: word = 9'h120;
        7'd21: word = 9'h0c6;                       // VCMOFSET
        7'd22: word = 9'h10f;
        7'd23: word = 9'h0d0;                       // PWCTRL1
        7'd24: word = 9'h1a4;
        7'd25: word = 9'h1a1;
        7'd26: word = 9'h0e0;                       // PVGAMCTRL 正极性伽马
        7'd27: word = 9'h1d0;
        7'd28: word = 9'h108;
        7'd29: word = 9'h10e;
        7'd30: word = 9'h109;
        7'd31: word = 9'h109;
        7'd32: word = 9'h105;
        7'd33: word = 9'h131;
        7'd34: word = 9'h133;
        7'd35: word = 9'h148;
        7'd36: word = 9'h117;
        7'd37: word = 9'h114;
        7'd38: word = 9'h115;
        7'd39: word = 9'h131;
        7'd40: word = 9'h134;
        7'd41: word = 9'h0e1;                       // NVGAMCTRL 负极性伽马
        7'd42: word = 9'h1d0;
        7'd43: word = 9'h108;
        7'd44: word = 9'h10e;
        7'd45: word = 9'h109;
        7'd46: word = 9'h109;
        7'd47: word = 9'h115;
        7'd48: word = 9'h131;
        7'd49: word = 9'h133;
        7'd50: word = 9'h148;
        7'd51: word = 9'h117;
        7'd52: word = 9'h114;
        7'd53: word = 9'h115;
        7'd54: word = 9'h131;
        7'd55: word = 9'h134;
        7'd56: word = 9'h021;                       // INVON   开反显
        7'd57: word = 9'h029;                       // DISPON  开显示
        default: word = 9'h000;
    endcase
endmodule
