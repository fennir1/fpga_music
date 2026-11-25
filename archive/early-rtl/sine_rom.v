`timescale 1ns/1ps
// sine_rom.v：把32位相位转换为16位有符号正弦样本。
// Verilog-2001。表格常量直接写在本文件中，不需要额外的.hex/.mem文件。
//
// 【接口】
// clk：模块时钟，与调用它的音源保持一致。
// rst_n：低有效异步复位，清零sample_out和sample_valid。
// sample_ce：查表使能，是clk域内的信号，不是另一个时钟。
// phase[31:0]：无符号相位，一整圈对应0到2^32-1。
// sample_out：16位有符号正弦值，范围-32767到+32767。
// sample_valid：当前输出是否对应这一时钟沿接收的新查询。
//
// 【相位与音高】
// 本模块只查表，不累加相位，也不接freq_word或音色编号。
// phase=32'h00000000 -> 0
// phase=32'h40000000 -> +32767（1/4圈）
// phase=32'h80000000 -> 0（1/2圈）
// phase=32'hC0000000 -> -32767（3/4圈）
// 未来由instrument_voice中的相位累加器推进相位，决定音高：
// f = freq_word * Fs / 2^32，Fs是该分音每秒实际推进相位的次数。
// 若Fs=48000，不能把每拍查表都误当成一次音频采样；clk可以更快。
// 对齐旧single_voice的推进习惯时，传入本次要输出的next_phase。
// 输出幅度为满幅参考；力度、分音权重、ADSR和总音量在后级处理。
// 混合多个分音时须留足位宽并缩放，不能直接用16位相加而溢出。
//
// 【表格精度与对称性】
// 使用phase[31:22]，一整圈分为1024个等间隔位置。
// phase[21:0]不参与查表；这里只截断相位，不做插值。
// 只保存第一象限257个数，其他象限通过地址镜像、符号取反得到。
// LUT[k] = round(32767 * sin(pi*k/512))，k=0..256。
// 表格采用四舍五入的整数常量；不含可综合的real或sin运算。
// 表值相对其离散位置理想值的误差不超过0.5个样本单位；
// 任意32位相位还会有地址截断误差，不能把总误差说成只有0.5。
// 这是实时合成所用的周期波形表，不是录制的乐器音频片段。
//
// 【时序】
// 某上升沿到来前准备好phase，并令sample_ce=1；
// 该上升沿之后sample_out与sample_valid一起更新。
// 可连续每拍接收查询；连续sample_ce=1时，sample_valid也连续为1。
// sample_ce=0时sample_out保持上一次结果，sample_valid变成0。
// 同时钟的后级在下一上升沿采到这一结果，须对齐其他分音、
// 权重、包络及valid；本模块不会自动对齐其他音源。
// 复位优先于查询。复位释放应由顶层保证可靠同步。
//
// 【实现边界】
// case表用于描述只读查表逻辑，具体映射为LUT或块存储器由综合器决定；
// 不保证一定占用某种存储资源。需要整机布局布线再检查实际时序。
// 本模块不处理按钮、跨时钟传递、音符触发、ADSR或DAC发送。
// timbre_control的3位编号由后续音源解释，不直接连接到本模块。
// 任意频率的分音仍需在后续音源中限制在奈奎斯特频率之下。
module sine_rom (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_ce,
    input  wire [31:0]        phase,
    output reg  signed [15:0] sample_out,
    output reg                sample_valid
);
    wire [8:0] quarter_offset;
    wire [8:0] rom_address;
    wire [15:0] magnitude;
    wire signed [15:0] positive_sample;
    wire signed [15:0] signed_sample;

    // bit30在第2、4象限为1，需要反向读取第一象限的幅度表。
    // 地址用9位，才能表示峰值端点256。
    assign quarter_offset = {1'b0, phase[29:22]};
    assign rom_address = phase[30] ?
                         (9'd256 - quarter_offset) : quarter_offset;
    assign magnitude = quarter_lookup(rom_address);
    assign positive_sample = $signed(magnitude);
    // bit31为1表示处于负半周；幅度不超过32767，取反不会溢出。
    assign signed_sample = phase[31] ? -positive_sample : positive_sample;

    function [15:0] quarter_lookup;
        input [8:0] address;
        begin
            case (address)
                9'd0: quarter_lookup = 16'd0;
                9'd1: quarter_lookup = 16'd201;
                9'd2: quarter_lookup = 16'd402;
                9'd3: quarter_lookup = 16'd603;
                9'd4: quarter_lookup = 16'd804;
                9'd5: quarter_lookup = 16'd1005;
                9'd6: quarter_lookup = 16'd1206;
                9'd7: quarter_lookup = 16'd1407;
                9'd8: quarter_lookup = 16'd1608;
                9'd9: quarter_lookup = 16'd1809;
                9'd10: quarter_lookup = 16'd2009;
                9'd11: quarter_lookup = 16'd2210;
                9'd12: quarter_lookup = 16'd2410;
                9'd13: quarter_lookup = 16'd2611;
                9'd14: quarter_lookup = 16'd2811;
                9'd15: quarter_lookup = 16'd3012;
                9'd16: quarter_lookup = 16'd3212;
                9'd17: quarter_lookup = 16'd3412;
                9'd18: quarter_lookup = 16'd3612;
                9'd19: quarter_lookup = 16'd3811;
                9'd20: quarter_lookup = 16'd4011;
                9'd21: quarter_lookup = 16'd4210;
                9'd22: quarter_lookup = 16'd4410;
                9'd23: quarter_lookup = 16'd4609;
                9'd24: quarter_lookup = 16'd4808;
                9'd25: quarter_lookup = 16'd5007;
                9'd26: quarter_lookup = 16'd5205;
                9'd27: quarter_lookup = 16'd5404;
                9'd28: quarter_lookup = 16'd5602;
                9'd29: quarter_lookup = 16'd5800;
                9'd30: quarter_lookup = 16'd5998;
                9'd31: quarter_lookup = 16'd6195;
                9'd32: quarter_lookup = 16'd6393;
                9'd33: quarter_lookup = 16'd6590;
                9'd34: quarter_lookup = 16'd6786;
                9'd35: quarter_lookup = 16'd6983;
                9'd36: quarter_lookup = 16'd7179;
                9'd37: quarter_lookup = 16'd7375;
                9'd38: quarter_lookup = 16'd7571;
                9'd39: quarter_lookup = 16'd7767;
                9'd40: quarter_lookup = 16'd7962;
                9'd41: quarter_lookup = 16'd8157;
                9'd42: quarter_lookup = 16'd8351;
                9'd43: quarter_lookup = 16'd8545;
                9'd44: quarter_lookup = 16'd8739;
                9'd45: quarter_lookup = 16'd8933;
                9'd46: quarter_lookup = 16'd9126;
                9'd47: quarter_lookup = 16'd9319;
                9'd48: quarter_lookup = 16'd9512;
                9'd49: quarter_lookup = 16'd9704;
                9'd50: quarter_lookup = 16'd9896;
                9'd51: quarter_lookup = 16'd10087;
                9'd52: quarter_lookup = 16'd10278;
                9'd53: quarter_lookup = 16'd10469;
                9'd54: quarter_lookup = 16'd10659;
                9'd55: quarter_lookup = 16'd10849;
                9'd56: quarter_lookup = 16'd11039;
                9'd57: quarter_lookup = 16'd11228;
                9'd58: quarter_lookup = 16'd11417;
                9'd59: quarter_lookup = 16'd11605;
                9'd60: quarter_lookup = 16'd11793;
                9'd61: quarter_lookup = 16'd11980;
                9'd62: quarter_lookup = 16'd12167;
                9'd63: quarter_lookup = 16'd12353;
                9'd64: quarter_lookup = 16'd12539;
                9'd65: quarter_lookup = 16'd12725;
                9'd66: quarter_lookup = 16'd12910;
                9'd67: quarter_lookup = 16'd13094;
                9'd68: quarter_lookup = 16'd13279;
                9'd69: quarter_lookup = 16'd13462;
                9'd70: quarter_lookup = 16'd13645;
                9'd71: quarter_lookup = 16'd13828;
                9'd72: quarter_lookup = 16'd14010;
                9'd73: quarter_lookup = 16'd14191;
                9'd74: quarter_lookup = 16'd14372;
                9'd75: quarter_lookup = 16'd14553;
                9'd76: quarter_lookup = 16'd14732;
                9'd77: quarter_lookup = 16'd14912;
                9'd78: quarter_lookup = 16'd15090;
                9'd79: quarter_lookup = 16'd15269;
                9'd80: quarter_lookup = 16'd15446;
                9'd81: quarter_lookup = 16'd15623;
                9'd82: quarter_lookup = 16'd15800;
                9'd83: quarter_lookup = 16'd15976;
                9'd84: quarter_lookup = 16'd16151;
                9'd85: quarter_lookup = 16'd16325;
                9'd86: quarter_lookup = 16'd16499;
                9'd87: quarter_lookup = 16'd16673;
                9'd88: quarter_lookup = 16'd16846;
                9'd89: quarter_lookup = 16'd17018;
                9'd90: quarter_lookup = 16'd17189;
                9'd91: quarter_lookup = 16'd17360;
                9'd92: quarter_lookup = 16'd17530;
                9'd93: quarter_lookup = 16'd17700;
                9'd94: quarter_lookup = 16'd17869;
                9'd95: quarter_lookup = 16'd18037;
                9'd96: quarter_lookup = 16'd18204;
                9'd97: quarter_lookup = 16'd18371;
                9'd98: quarter_lookup = 16'd18537;
                9'd99: quarter_lookup = 16'd18703;
                9'd100: quarter_lookup = 16'd18868;
                9'd101: quarter_lookup = 16'd19032;
                9'd102: quarter_lookup = 16'd19195;
                9'd103: quarter_lookup = 16'd19357;
                9'd104: quarter_lookup = 16'd19519;
                9'd105: quarter_lookup = 16'd19680;
                9'd106: quarter_lookup = 16'd19841;
                9'd107: quarter_lookup = 16'd20000;
                9'd108: quarter_lookup = 16'd20159;
                9'd109: quarter_lookup = 16'd20317;
                9'd110: quarter_lookup = 16'd20475;
                9'd111: quarter_lookup = 16'd20631;
                9'd112: quarter_lookup = 16'd20787;
                9'd113: quarter_lookup = 16'd20942;
                9'd114: quarter_lookup = 16'd21096;
                9'd115: quarter_lookup = 16'd21250;
                9'd116: quarter_lookup = 16'd21403;
                9'd117: quarter_lookup = 16'd21554;
                9'd118: quarter_lookup = 16'd21705;
                9'd119: quarter_lookup = 16'd21856;
                9'd120: quarter_lookup = 16'd22005;
                9'd121: quarter_lookup = 16'd22154;
                9'd122: quarter_lookup = 16'd22301;
                9'd123: quarter_lookup = 16'd22448;
                9'd124: quarter_lookup = 16'd22594;
                9'd125: quarter_lookup = 16'd22739;
                9'd126: quarter_lookup = 16'd22884;
                9'd127: quarter_lookup = 16'd23027;
                9'd128: quarter_lookup = 16'd23170;
                9'd129: quarter_lookup = 16'd23311;
                9'd130: quarter_lookup = 16'd23452;
                9'd131: quarter_lookup = 16'd23592;
                9'd132: quarter_lookup = 16'd23731;
                9'd133: quarter_lookup = 16'd23870;
                9'd134: quarter_lookup = 16'd24007;
                9'd135: quarter_lookup = 16'd24143;
                9'd136: quarter_lookup = 16'd24279;
                9'd137: quarter_lookup = 16'd24413;
                9'd138: quarter_lookup = 16'd24547;
                9'd139: quarter_lookup = 16'd24680;
                9'd140: quarter_lookup = 16'd24811;
                9'd141: quarter_lookup = 16'd24942;
                9'd142: quarter_lookup = 16'd25072;
                9'd143: quarter_lookup = 16'd25201;
                9'd144: quarter_lookup = 16'd25329;
                9'd145: quarter_lookup = 16'd25456;
                9'd146: quarter_lookup = 16'd25582;
                9'd147: quarter_lookup = 16'd25708;
                9'd148: quarter_lookup = 16'd25832;
                9'd149: quarter_lookup = 16'd25955;
                9'd150: quarter_lookup = 16'd26077;
                9'd151: quarter_lookup = 16'd26198;
                9'd152: quarter_lookup = 16'd26319;
                9'd153: quarter_lookup = 16'd26438;
                9'd154: quarter_lookup = 16'd26556;
                9'd155: quarter_lookup = 16'd26674;
                9'd156: quarter_lookup = 16'd26790;
                9'd157: quarter_lookup = 16'd26905;
                9'd158: quarter_lookup = 16'd27019;
                9'd159: quarter_lookup = 16'd27133;
                9'd160: quarter_lookup = 16'd27245;
                9'd161: quarter_lookup = 16'd27356;
                9'd162: quarter_lookup = 16'd27466;
                9'd163: quarter_lookup = 16'd27575;
                9'd164: quarter_lookup = 16'd27683;
                9'd165: quarter_lookup = 16'd27790;
                9'd166: quarter_lookup = 16'd27896;
                9'd167: quarter_lookup = 16'd28001;
                9'd168: quarter_lookup = 16'd28105;
                9'd169: quarter_lookup = 16'd28208;
                9'd170: quarter_lookup = 16'd28310;
                9'd171: quarter_lookup = 16'd28411;
                9'd172: quarter_lookup = 16'd28510;
                9'd173: quarter_lookup = 16'd28609;
                9'd174: quarter_lookup = 16'd28706;
                9'd175: quarter_lookup = 16'd28803;
                9'd176: quarter_lookup = 16'd28898;
                9'd177: quarter_lookup = 16'd28992;
                9'd178: quarter_lookup = 16'd29085;
                9'd179: quarter_lookup = 16'd29177;
                9'd180: quarter_lookup = 16'd29268;
                9'd181: quarter_lookup = 16'd29358;
                9'd182: quarter_lookup = 16'd29447;
                9'd183: quarter_lookup = 16'd29534;
                9'd184: quarter_lookup = 16'd29621;
                9'd185: quarter_lookup = 16'd29706;
                9'd186: quarter_lookup = 16'd29791;
                9'd187: quarter_lookup = 16'd29874;
                9'd188: quarter_lookup = 16'd29956;
                9'd189: quarter_lookup = 16'd30037;
                9'd190: quarter_lookup = 16'd30117;
                9'd191: quarter_lookup = 16'd30195;
                9'd192: quarter_lookup = 16'd30273;
                9'd193: quarter_lookup = 16'd30349;
                9'd194: quarter_lookup = 16'd30424;
                9'd195: quarter_lookup = 16'd30498;
                9'd196: quarter_lookup = 16'd30571;
                9'd197: quarter_lookup = 16'd30643;
                9'd198: quarter_lookup = 16'd30714;
                9'd199: quarter_lookup = 16'd30783;
                9'd200: quarter_lookup = 16'd30852;
                9'd201: quarter_lookup = 16'd30919;
                9'd202: quarter_lookup = 16'd30985;
                9'd203: quarter_lookup = 16'd31050;
                9'd204: quarter_lookup = 16'd31113;
                9'd205: quarter_lookup = 16'd31176;
                9'd206: quarter_lookup = 16'd31237;
                9'd207: quarter_lookup = 16'd31297;
                9'd208: quarter_lookup = 16'd31356;
                9'd209: quarter_lookup = 16'd31414;
                9'd210: quarter_lookup = 16'd31470;
                9'd211: quarter_lookup = 16'd31526;
                9'd212: quarter_lookup = 16'd31580;
                9'd213: quarter_lookup = 16'd31633;
                9'd214: quarter_lookup = 16'd31685;
                9'd215: quarter_lookup = 16'd31736;
                9'd216: quarter_lookup = 16'd31785;
                9'd217: quarter_lookup = 16'd31833;
                9'd218: quarter_lookup = 16'd31880;
                9'd219: quarter_lookup = 16'd31926;
                9'd220: quarter_lookup = 16'd31971;
                9'd221: quarter_lookup = 16'd32014;
                9'd222: quarter_lookup = 16'd32057;
                9'd223: quarter_lookup = 16'd32098;
                9'd224: quarter_lookup = 16'd32137;
                9'd225: quarter_lookup = 16'd32176;
                9'd226: quarter_lookup = 16'd32213;
                9'd227: quarter_lookup = 16'd32250;
                9'd228: quarter_lookup = 16'd32285;
                9'd229: quarter_lookup = 16'd32318;
                9'd230: quarter_lookup = 16'd32351;
                9'd231: quarter_lookup = 16'd32382;
                9'd232: quarter_lookup = 16'd32412;
                9'd233: quarter_lookup = 16'd32441;
                9'd234: quarter_lookup = 16'd32469;
                9'd235: quarter_lookup = 16'd32495;
                9'd236: quarter_lookup = 16'd32521;
                9'd237: quarter_lookup = 16'd32545;
                9'd238: quarter_lookup = 16'd32567;
                9'd239: quarter_lookup = 16'd32589;
                9'd240: quarter_lookup = 16'd32609;
                9'd241: quarter_lookup = 16'd32628;
                9'd242: quarter_lookup = 16'd32646;
                9'd243: quarter_lookup = 16'd32663;
                9'd244: quarter_lookup = 16'd32678;
                9'd245: quarter_lookup = 16'd32692;
                9'd246: quarter_lookup = 16'd32705;
                9'd247: quarter_lookup = 16'd32717;
                9'd248: quarter_lookup = 16'd32728;
                9'd249: quarter_lookup = 16'd32737;
                9'd250: quarter_lookup = 16'd32745;
                9'd251: quarter_lookup = 16'd32752;
                9'd252: quarter_lookup = 16'd32757;
                9'd253: quarter_lookup = 16'd32761;
                9'd254: quarter_lookup = 16'd32765;
                9'd255: quarter_lookup = 16'd32766;
                9'd256: quarter_lookup = 16'd32767;
                default: quarter_lookup = 16'd0;
            endcase
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sample_out   <= 16'sd0;
            sample_valid <= 1'b0;
        end else begin
            sample_valid <= sample_ce;
            if (sample_ce)
                sample_out <= signed_sample;
        end
    end
endmodule
