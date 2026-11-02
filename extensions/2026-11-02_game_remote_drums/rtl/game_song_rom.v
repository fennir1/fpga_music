// 功能：三首默认音域游戏练习曲，可独立修改。
`timescale 1ns/1ps
// Independent monophonic game library. No audio and no physical pins.
// song 0: Do-Re-Mi (12 notes); 1: Twinkle excerpt (14); 2: rhythm (8).
// MIDI 60..69 fits the default chromatic 60..71 keyboard.
// start/duration are in ticks (48 ticks/beat), fpt=samples/tick at 48kHz.
module game_song_rom (
    input wire [1:0] song,
    input wire [7:0] index,
    output reg [7:0] count,
    output reg [15:0] fpt,
    output reg [15:0] start_tick,
    output reg [7:0] duration,
    output reg [6:0] pitch
);
    always @* begin
        count=0; fpt=500; start_tick=48+index*48; duration=48; pitch=60;
        case(song)
            0: begin
                count=12;
                case(index)
                    0,5,6,11: pitch=60;
                    1,4,7,10: pitch=62;
                    default: pitch=64;
                endcase
            end
            1: begin
                count=14; fpt=600;
                case(index)
                    0,1,13: pitch=60;
                    2,3,6: pitch=67;
                    4,5: pitch=69;
                    7,8: pitch=65;
                    9,10: pitch=64;
                    default: pitch=62;
                endcase
                // Two phrase-ending half notes, no overlap with the next note.
                if(index>=7) start_tick=start_tick+48;
                if(index==6 || index==13) duration=96;
            end
            2: begin
                count=8; pitch=index[0] ? 62 : 60;
                case(index)
                    0: begin start_tick=48; duration=24; end
                    1: begin start_tick=72; duration=24; end
                    2: begin start_tick=96; duration=48; end
                    3: begin start_tick=192; duration=24; end // one beat rest
                    4: begin start_tick=216; duration=24; end
                    5: begin start_tick=240; duration=48; end
                    6: begin start_tick=336; duration=48; end
                    7: begin start_tick=384; duration=96; end
                endcase
            end
        endcase
    end
endmodule

