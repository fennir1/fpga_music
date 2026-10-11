`timescale 1ns/1ps
// MIDI note number -> 32-bit phase increment.
// Table assumptions: Fs=48000 Hz, A4=440 Hz, 12-tone equal temperament.
// Generated offline by generate_table.py. No run-time floating point.
// Valid known note_id values: 0..127. This module does not turn notes on/off.
module note_to_freq_word (
    input wire [6:0] note_id,
    output reg [31:0] freq_word
);
    always @(*) begin
        case (note_id)
            7'd0: freq_word = 32'd731558; // C-1, 8.175799 Hz
            7'd1: freq_word = 32'd775059; // C#-1, 8.661957 Hz
            7'd2: freq_word = 32'd821146; // D-1, 9.177024 Hz
            7'd3: freq_word = 32'd869974; // D#-1, 9.722718 Hz
            7'd4: freq_word = 32'd921705; // E-1, 10.300861 Hz
            7'd5: freq_word = 32'd976513; // F-1, 10.913382 Hz
            7'd6: freq_word = 32'd1034579; // F#-1, 11.562326 Hz
            7'd7: freq_word = 32'd1096099; // G-1, 12.249857 Hz
            7'd8: freq_word = 32'd1161276; // G#-1, 12.978272 Hz
            7'd9: freq_word = 32'd1230329; // A-1, 13.750000 Hz
            7'd10: freq_word = 32'd1303488; // A#-1, 14.567618 Hz
            7'd11: freq_word = 32'd1380998; // B-1, 15.433853 Hz
            7'd12: freq_word = 32'd1463116; // C0, 16.351598 Hz
            7'd13: freq_word = 32'd1550118; // C#0, 17.323914 Hz
            7'd14: freq_word = 32'd1642292; // D0, 18.354048 Hz
            7'd15: freq_word = 32'd1739948; // D#0, 19.445436 Hz
            7'd16: freq_word = 32'd1843411; // E0, 20.601722 Hz
            7'd17: freq_word = 32'd1953026; // F0, 21.826764 Hz
            7'd18: freq_word = 32'd2069159; // F#0, 23.124651 Hz
            7'd19: freq_word = 32'd2192197; // G0, 24.499715 Hz
            7'd20: freq_word = 32'd2322552; // G#0, 25.956544 Hz
            7'd21: freq_word = 32'd2460658; // A0, 27.500000 Hz
            7'd22: freq_word = 32'd2606977; // A#0, 29.135235 Hz
            7'd23: freq_word = 32'd2761996; // B0, 30.867706 Hz
            7'd24: freq_word = 32'd2926232; // C1, 32.703196 Hz
            7'd25: freq_word = 32'd3100235; // C#1, 34.647829 Hz
            7'd26: freq_word = 32'd3284585; // D1, 36.708096 Hz
            7'd27: freq_word = 32'd3479896; // D#1, 38.890873 Hz
            7'd28: freq_word = 32'd3686822; // E1, 41.203445 Hz
            7'd29: freq_word = 32'd3906052; // F1, 43.653529 Hz
            7'd30: freq_word = 32'd4138318; // F#1, 46.249303 Hz
            7'd31: freq_word = 32'd4384395; // G1, 48.999429 Hz
            7'd32: freq_word = 32'd4645104; // G#1, 51.913087 Hz
            7'd33: freq_word = 32'd4921317; // A1, 55.000000 Hz
            7'd34: freq_word = 32'd5213953; // A#1, 58.270470 Hz
            7'd35: freq_word = 32'd5523991; // B1, 61.735413 Hz
            7'd36: freq_word = 32'd5852465; // C2, 65.406391 Hz
            7'd37: freq_word = 32'd6200470; // C#2, 69.295658 Hz
            7'd38: freq_word = 32'd6569170; // D2, 73.416192 Hz
            7'd39: freq_word = 32'd6959793; // D#2, 77.781746 Hz
            7'd40: freq_word = 32'd7373644; // E2, 82.406889 Hz
            7'd41: freq_word = 32'd7812103; // F2, 87.307058 Hz
            7'd42: freq_word = 32'd8276635; // F#2, 92.498606 Hz
            7'd43: freq_word = 32'd8768789; // G2, 97.998859 Hz
            7'd44: freq_word = 32'd9290209; // G#2, 103.826174 Hz
            7'd45: freq_word = 32'd9842633; // A2, 110.000000 Hz
            7'd46: freq_word = 32'd10427907; // A#2, 116.540940 Hz
            7'd47: freq_word = 32'd11047982; // B2, 123.470825 Hz
            7'd48: freq_word = 32'd11704930; // C3, 130.812783 Hz
            7'd49: freq_word = 32'd12400941; // C#3, 138.591315 Hz
            7'd50: freq_word = 32'd13138339; // D3, 146.832384 Hz
            7'd51: freq_word = 32'd13919586; // D#3, 155.563492 Hz
            7'd52: freq_word = 32'd14747287; // E3, 164.813778 Hz
            7'd53: freq_word = 32'd15624207; // F3, 174.614116 Hz
            7'd54: freq_word = 32'd16553270; // F#3, 184.997211 Hz
            7'd55: freq_word = 32'd17537579; // G3, 195.997718 Hz
            7'd56: freq_word = 32'd18580418; // G#3, 207.652349 Hz
            7'd57: freq_word = 32'd19685267; // A3, 220.000000 Hz
            7'd58: freq_word = 32'd20855814; // A#3, 233.081881 Hz
            7'd59: freq_word = 32'd22095965; // B3, 246.941651 Hz
            7'd60: freq_word = 32'd23409859; // C4, 261.625565 Hz
            7'd61: freq_word = 32'd24801882; // C#4, 277.182631 Hz
            7'd62: freq_word = 32'd26276679; // D4, 293.664768 Hz
            7'd63: freq_word = 32'd27839171; // D#4, 311.126984 Hz
            7'd64: freq_word = 32'd29494575; // E4, 329.627557 Hz
            7'd65: freq_word = 32'd31248413; // F4, 349.228231 Hz
            7'd66: freq_word = 32'd33106541; // F#4, 369.994423 Hz
            7'd67: freq_word = 32'd35075158; // G4, 391.995436 Hz
            7'd68: freq_word = 32'd37160835; // G#4, 415.304698 Hz
            7'd69: freq_word = 32'd39370534; // A4, 440.000000 Hz
            7'd70: freq_word = 32'd41711627; // A#4, 466.163762 Hz
            7'd71: freq_word = 32'd44191930; // B4, 493.883301 Hz
            7'd72: freq_word = 32'd46819719; // C5, 523.251131 Hz
            7'd73: freq_word = 32'd49603764; // C#5, 554.365262 Hz
            7'd74: freq_word = 32'd52553357; // D5, 587.329536 Hz
            7'd75: freq_word = 32'd55678342; // D#5, 622.253967 Hz
            7'd76: freq_word = 32'd58989149; // E5, 659.255114 Hz
            7'd77: freq_word = 32'd62496826; // F5, 698.456463 Hz
            7'd78: freq_word = 32'd66213081; // F#5, 739.988845 Hz
            7'd79: freq_word = 32'd70150316; // G5, 783.990872 Hz
            7'd80: freq_word = 32'd74321671; // G#5, 830.609395 Hz
            7'd81: freq_word = 32'd78741067; // A5, 880.000000 Hz
            7'd82: freq_word = 32'd83423255; // A#5, 932.327523 Hz
            7'd83: freq_word = 32'd88383859; // B5, 987.766603 Hz
            7'd84: freq_word = 32'd93639437; // C6, 1046.502261 Hz
            7'd85: freq_word = 32'd99207528; // C#6, 1108.730524 Hz
            7'd86: freq_word = 32'd105106715; // D6, 1174.659072 Hz
            7'd87: freq_word = 32'd111356685; // D#6, 1244.507935 Hz
            7'd88: freq_word = 32'd117978298; // E6, 1318.510228 Hz
            7'd89: freq_word = 32'd124993653; // F6, 1396.912926 Hz
            7'd90: freq_word = 32'd132426162; // F#6, 1479.977691 Hz
            7'd91: freq_word = 32'd140300631; // G6, 1567.981744 Hz
            7'd92: freq_word = 32'd148643341; // G#6, 1661.218790 Hz
            7'd93: freq_word = 32'd157482134; // A6, 1760.000000 Hz
            7'd94: freq_word = 32'd166846509; // A#6, 1864.655046 Hz
            7'd95: freq_word = 32'd176767719; // B6, 1975.533205 Hz
            7'd96: freq_word = 32'd187278874; // C7, 2093.004522 Hz
            7'd97: freq_word = 32'd198415056; // C#7, 2217.461048 Hz
            7'd98: freq_word = 32'd210213429; // D7, 2349.318143 Hz
            7'd99: freq_word = 32'd222713370; // D#7, 2489.015870 Hz
            7'd100: freq_word = 32'd235956596; // E7, 2637.020455 Hz
            7'd101: freq_word = 32'd249987305; // F7, 2793.825851 Hz
            7'd102: freq_word = 32'd264852324; // F#7, 2959.955382 Hz
            7'd103: freq_word = 32'd280601263; // G7, 3135.963488 Hz
            7'd104: freq_word = 32'd297286682; // G#7, 3322.437581 Hz
            7'd105: freq_word = 32'd314964268; // A7, 3520.000000 Hz
            7'd106: freq_word = 32'd333693018; // A#7, 3729.310092 Hz
            7'd107: freq_word = 32'd353535438; // B7, 3951.066410 Hz
            7'd108: freq_word = 32'd374557749; // C8, 4186.009045 Hz
            7'd109: freq_word = 32'd396830112; // C#8, 4434.922096 Hz
            7'd110: freq_word = 32'd420426858; // D8, 4698.636287 Hz
            7'd111: freq_word = 32'd445426740; // D#8, 4978.031740 Hz
            7'd112: freq_word = 32'd471913192; // E8, 5274.040911 Hz
            7'd113: freq_word = 32'd499974611; // F8, 5587.651703 Hz
            7'd114: freq_word = 32'd529704648; // F#8, 5919.910763 Hz
            7'd115: freq_word = 32'd561202526; // G8, 6271.926976 Hz
            7'd116: freq_word = 32'd594573365; // G#8, 6644.875161 Hz
            7'd117: freq_word = 32'd629928537; // A8, 7040.000000 Hz
            7'd118: freq_word = 32'd667386037; // A#8, 7458.620184 Hz
            7'd119: freq_word = 32'd707070876; // B8, 7902.132820 Hz
            7'd120: freq_word = 32'd749115498; // C9, 8372.018090 Hz
            7'd121: freq_word = 32'd793660223; // C#9, 8869.844191 Hz
            7'd122: freq_word = 32'd840853716; // D9, 9397.272573 Hz
            7'd123: freq_word = 32'd890853480; // D#9, 9956.063479 Hz
            7'd124: freq_word = 32'd943826385; // E9, 10548.081821 Hz
            7'd125: freq_word = 32'd999949222; // F9, 11175.303406 Hz
            7'd126: freq_word = 32'd1059409297; // F#9, 11839.821527 Hz
            7'd127: freq_word = 32'd1122405052; // G9, 12543.853951 Hz
            default: freq_word = 32'd0; // Simulation X/Z fallback; NOT mute.
        endcase
    end
endmodule
