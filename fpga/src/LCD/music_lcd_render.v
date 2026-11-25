`timescale 1ns/1ps
// Portrait LCD05, 240x320. One pixel per clk, six registered stages.
module music_lcd_render(
    input wire clk,
    input wire [15:0] x, y,
    input wire [79:0] s,
    output reg [15:0] rgb
);
    localparam [15:0] BG=16'h0862, FG=16'he75d, MUTED=16'h7c51, KEY=16'h8dd5,
        TRACK=16'h2145, VOL=16'hccd5, FX=16'hcd71, BLUE=16'hb63b, SEL=16'h1946;

    // 1. Bounded coordinate arithmetic and parallel key-cell comparisons.
    wire [7:0] px = x[7:0];
    wire [8:0] py = y[8:0];
    wire [11:0] key_cell;
    genvar k;
    generate
        for (k=0; k<12; k=k+1) begin : g_cell
            localparam [7:0] LEFT=12+18*k, RIGHT=LEFT+15;
            assign key_cell[k] = (px >= LEFT) && (px < RIGHT);
        end
    endgenerate

    // Return the character index and in-character column of a 12-pixel cell.
    function [6:0] footer_cell;
        input [7:0] pos;
        input [7:0] left;
        integer i;
        reg [7:0] start_col;
        begin
            footer_cell = 7'd0;
            for (i=0; i<5; i=i+1) begin
                start_col = left + 12*i;
                if (pos >= start_col && pos < start_col + 8'd12)
                    footer_cell = {i[2:0], pos[3:0] - start_col[3:0]};
            end
        end
    endfunction

    reg [7:0] x1;
    reg [8:0] y1;
    reg [79:0] s1;
    reg [11:0] key_cell1;
    reg [12:0] bar_x1, volume_end1, wet_end1;
    reg [6:0] foot_left1, foot_right1;
    reg [3:0] volume_tens1, wet_tens1, voices_tens1;
    always @(posedge clk) begin
        x1 <= px;
        y1 <= py;
        s1 <= s;
        key_cell1 <= key_cell;
        // (x-24)*100 < percent*192 is equivalent to x*25 < 600+percent*48.
        bar_x1 <= px * 5'd25;
        volume_end1 <= 13'd600 + s[24:18] * 6'd48;
        wet_end1 <= 13'd600 + s[56:50] * 6'd48;
        foot_left1 <= footer_cell(px, 8'd50);
        foot_right1 <= footer_cell(px, 8'd126);
        volume_tens1 <= s[24:18] / 7'd10;
        wet_tens1 <= s[56:50] / 7'd10;
        voices_tens1 <= s[65:60] / 6'd10;
    end

    function [7:0] pct;
        input [6:0] value;
        input [3:0] tens;
        input [1:0] index;
        reg [6:0] units;
        reg [3:0] tens_digit;
        begin
            units = value - tens * 7'd10;
            tens_digit = (tens >= 10) ? tens - 4'd10 : tens;
            case (index)
                2'd0: pct = (value == 100) ? "1" : " ";
                2'd1: pct = (value >= 10) ? 8'd48 + {4'd0,tens_digit} : " ";
                2'd2: pct = 8'd48 + {4'd0,units[3:0]};
                default: pct = "%";
            endcase
        end
    endfunction

    function [71:0] tone_name;
        input [2:0] n;
        begin
            case (n)
                0: tone_name="Square";
                1: tone_name="Triangle";
                2: tone_name="Xylophone";
                3: tone_name="Piano";
                4: tone_name="Organ";
                5: tone_name="Custom";
                7: tone_name="Guitar";
                default: tone_name="Unknown";
            endcase
        end
    endfunction

    function [3:0] tone_len;
        input [2:0] n;
        begin
            case (n)
                0: tone_len=6;
                1: tone_len=8;
                2: tone_len=9;
                3,4: tone_len=5;
                5,7: tone_len=6;
                default: tone_len=7;
            endcase
        end
    endfunction

    // 2. LCD05 layout, background colors, and short text descriptors.
    reg [7:0] code, start_x;
    reg [8:0] start_y;
    reg [3:0] row, col, len;
    reg direct_on, large_text;
    reg [15:0] base, ink;
    reg [87:0] str;
    wire [7:0] vol_x = x1 - 8'd184, wet_x = x1 - 8'd186;
    wire [7:0] voice_x = x1 - 8'd194, hdmi_x = x1 - 8'd14;
    wire [5:0] bend_magnitude = s1[77] ? (~s1[77:72] + 6'd1) : s1[77:72];
    wire [5:0] voices_units = s1[65:60] - voices_tens1 * 6'd10;
    wire highlighted =
        (s1[70] && y1>=68 && y1<=104) || (s1[66] && y1>=144 && y1<=169) ||
        (s1[67] && y1>=170 && y1<=194) || (s1[68] && y1>=195 && y1<=235) ||
        (s1[69] && y1>=236 && y1<=260) || (s1[71] && y1>=261 && y1<=283);

    always @* begin
        code=32; row=0; col=0; direct_on=0; base=BG; ink=FG;
        str=0; len=0; start_x=0; start_y=0; large_text=0;
        if (y1>=8 && y1<24) begin
            str=s1[78]?"AUTO":"MANUAL"; len=s1[78]?4:6;
            start_x=s1[78]?186:170; start_y=8; ink=MUTED;
        end
        if (y1>=32 && y1<64) begin
            str="play me!"; len=8; start_x=56; start_y=32; large_text=1;
        end
        if (y1>=115 && y1<=135 && (|key_cell1))
            base=(|(key_cell1 & s1[36:25]))?KEY:TRACK;
        if (y1==290 && x1>=12 && x1<228) base=TRACK;
        if (x1>=10 && x1<230 && highlighted) begin
            base=(x1<=11)?BLUE:SEL; ink=BLUE;
        end
        if (y1>=74 && y1<90) begin
            if (x1<150) begin
                str="VOLUME"; len=6; start_x=24; start_y=74;
                if (!s1[70]) ink=MUTED;
            end else if (x1>=184 && x1<216) begin
                code=pct(s1[24:18],volume_tens1,vol_x[4:3]); direct_on=1;
                row=y1-9'd74; col={1'b0,vol_x[2:0]};
                if (!s1[70]) ink=MUTED;
            end
        end
        if (y1>=93 && y1<=100 && x1>=24 && x1<216)
            base=(bar_x1<volume_end1)?VOL:TRACK;
        if (y1>=149 && y1<165) begin
            start_y=149;
            if (x1<112) begin
                str="Tone:"; len=5; start_x=22;
                if (!s1[66]) ink=MUTED;
            end else begin
                str={16'd0,tone_name(s1[39:37])}; len=tone_len(s1[39:37]);
                start_x=8'd218-{1'b0,len,3'b0};
            end
        end
        if (y1>=175 && y1<191) begin
            start_y=175;
            if (x1<112) begin
                str="Octave:"; len=7; start_x=22;
                if (!s1[67]) ink=MUTED;
            end else begin
                str={80'd0,s1[47:40]}; len=1; start_x=210;
            end
        end
        if (y1>=201 && y1<217) begin
            start_y=201;
            if (x1<92) begin
                str="Effect:"; len=7; start_x=22;
                if (!s1[68]) ink=MUTED;
            end else begin
                case (s1[49:48])
                    0: begin str="Bypass"; len=6; end
                    1: begin str="Delay"; len=5; end
                    2: begin str="Reverb"; len=6; end
                    3: begin str="Chorus"; len=6; end
                endcase
                start_x=130;
                if (x1>=186 && x1<218) begin
                    code=pct(s1[56:50],wet_tens1,wet_x[4:3]); direct_on=1;
                    row=y1-9'd201; col={1'b0,wet_x[2:0]};
                end
            end
        end
        if (y1>=224 && y1<=231 && x1>=24 && x1<216)
            base=(bar_x1<wet_end1)?FX:TRACK;
        if (y1>=241 && y1<257) begin
            start_y=241;
            if (x1<116) begin
                str="Expression:"; len=11; start_x=22;
                if (!s1[69]) ink=MUTED;
            end else begin
                str=s1[57]?"Vibrato On":"Vibrato Off";
                len=s1[57]?10:11; start_x=s1[57]?138:130;
            end
        end
        if (y1>=265 && y1<281) begin
            start_y=265; len=10; start_x=138;
            str={8'd0,40'h42656e6420,(s1[77]?8'h2d:8'h2b),(8'd48+{2'd0,bend_magnitude}),24'h207374};
        end
        if (y1>=294 && y1<310) begin
            ink=MUTED;
            if (x1>=14 && x1<46) begin
                case (hdmi_x[4:3])
                    0: code="H";
                    1: code="D";
                    2: code="M";
                    3: code="I";
                endcase
                col={1'b0,hdmi_x[2:0]}; direct_on=1;
            end
            if (x1>=50 && x1<110) begin
                col=foot_left1[3:0]; direct_on=1;
                if (!s1[59]) case (foot_left1[6:4])
                    0:code=140; 1:code=141; 2:code=142; default:code=32;
                endcase
                else if (s1[58]) case (foot_left1[6:4])
                    0:code=132; 1:code=133; 2:code=134; 3:code=130; default:code=131;
                endcase
                else case (foot_left1[6:4])
                    0:code=128; 1:code=129; 2:code=130; 3:code=131; default:code=32;
                endcase
            end
            if (x1>=126 && x1<186) begin
                code=8'd135+{5'd0,foot_right1[6:4]}; col=foot_right1[3:0]; direct_on=1;
            end
            if (x1>=194 && x1<210) begin
                code=8'd48+((x1<202)?{4'd0,voices_tens1}:{2'd0,voices_units});
                col={1'b0,voice_x[2:0]}; direct_on=1;
            end
            row=y1-9'd294;
        end
    end

    reg [7:0] x2, start_x2, direct_code2;
    reg [8:0] y2, start_y2;
    reg [3:0] row2, col2, len2;
    reg direct_on2, large_text2;
    reg [15:0] base2, ink2;
    reg [87:0] str2;
    always @(posedge clk) begin
        x2<=x1; y2<=y1; start_x2<=start_x; start_y2<=start_y;
        row2<=row; col2<=col; len2<=len; large_text2<=large_text;
        direct_code2<=code; direct_on2<=direct_on;
        base2<=base; ink2<=ink; str2<=str;
    end

    // 3. Map the pixel to a character and row within the selected label.
    wire [7:0] dx = x2-start_x2;
    wire [8:0] dy = y2-start_y2;
    wire [7:0] text_width = large_text2 ? {len2,4'b0} : {1'b0,len2,3'b0};
    wire string_on = len2!=0 && x2>=start_x2 && dx<text_width &&
                     y2>=start_y2 && dy<(large_text2?9'd32:9'd16);
    reg [3:0] byte_index3, row3, col3;
    reg string_on3, on3;
    reg [87:0] str3;
    reg [7:0] direct_code3;
    reg [15:0] base3, ink3;
    always @(posedge clk) begin
        byte_index3<=len2-4'd1-(large_text2?dx[7:4]:dx[6:3]);
        row3<=string_on?(large_text2?dy[4:1]:dy[3:0]):row2;
        col3<=string_on?(large_text2?{1'b0,dx[3:1]}:{1'b0,dx[2:0]}):col2;
        string_on3<=string_on; on3<=string_on||direct_on2;
        str3<=str2; direct_code3<=direct_code2; base3<=base2; ink3<=ink2;
    end

    // 4. Select one byte, separated from layout and coordinate arithmetic.
    reg [7:0] text_byte;
    always @* begin
        case (byte_index3)
            0: text_byte=str3[0 +: 8];
            1: text_byte=str3[8 +: 8];
            2: text_byte=str3[16 +: 8];
            3: text_byte=str3[24 +: 8];
            4: text_byte=str3[32 +: 8];
            5: text_byte=str3[40 +: 8];
            6: text_byte=str3[48 +: 8];
            7: text_byte=str3[56 +: 8];
            8: text_byte=str3[64 +: 8];
            9: text_byte=str3[72 +: 8];
            10: text_byte=str3[80 +: 8];
            default: text_byte=8'd32;
        endcase
    end
    reg [7:0] code4;
    reg [3:0] row4, col4;
    reg on4;
    reg [15:0] base4, ink4;
    always @(posedge clk) begin
        code4<=string_on3?text_byte:direct_code3;
        row4<=row3; col4<=col3; on4<=on3; base4<=base3; ink4<=ink3;
    end

    // 5 and 6. Read the font row, then select the pixel and register RGB565.
    wire [11:0] bits5;
    music_lcd_font font(.clk(clk),.code(code4),.row(row4),.bits(bits5));
    reg [3:0] col5;
    reg on5;
    reg [15:0] base5, ink5;
    always @(posedge clk) begin
        col5<=col4; on5<=on4; base5<=base4; ink5<=ink4;
        rgb<=(on5 && col5<12 && bits5[4'd11-col5])?ink5:base5;
    end
endmodule
