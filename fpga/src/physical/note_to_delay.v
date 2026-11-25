// MIDI note number -> Karplus-Strong delay-line length.
// Generated offline by tools/ks_guitar.py --gen-table. Do not edit.
// Fs = 48000 Hz. delay = fs / f - 0.5 (the loop one-pole already
// contributes half a sample of delay). N = integer part (1024-deep line),
// frac = fractional part in Q10. Notes below 31 are clamped up to it
// because they would need a line longer than 1024 samples.
module note_to_delay (
    input  wire [6:0]  note_id,
    output reg  [9:0]  delay_int,
    output reg  [9:0]  delay_frac
);
    always @(*) begin
        case (note_id)
            7'd0: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd1: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd2: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd3: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd4: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd5: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd6: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd7: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd8: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd9: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd10: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd11: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd12: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd13: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd14: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd15: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd16: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd17: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd18: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd19: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd20: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd21: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd22: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd23: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd24: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd25: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd26: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd27: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd28: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd29: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd30: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz  // clamp <- G1
            7'd31: begin delay_int = 10'd980; delay_frac = 10'd918; end // G1, 49.024 Hz
            7'd32: begin delay_int = 10'd925; delay_frac = 10'd899; end // G#1, 51.941 Hz
            7'd33: begin delay_int = 10'd873; delay_frac = 10'd791; end // A1, 55.032 Hz
            7'd34: begin delay_int = 10'd824; delay_frac = 10'd773; end // A#1, 58.306 Hz
            7'd35: begin delay_int = 10'd778; delay_frac = 10'd1012; end // B1, 61.775 Hz
            7'd36: begin delay_int = 10'd734; delay_frac = 10'd642; end // C2, 65.451 Hz
            7'd37: begin delay_int = 10'd693; delay_frac = 10'd835; end // C#2, 69.346 Hz
            7'd38: begin delay_int = 10'd654; delay_frac = 10'd710; end // D2, 73.472 Hz
            7'd39: begin delay_int = 10'd617; delay_frac = 10'd398; end // D#2, 77.845 Hz
            7'd40: begin delay_int = 10'd582; delay_frac = 10'd25; end // E2, 82.478 Hz
            7'd41: begin delay_int = 10'd550; delay_frac = 10'd733; end // F2, 87.386 Hz
            7'd42: begin delay_int = 10'd519; delay_frac = 10'd587; end // F#2, 92.588 Hz
            7'd43: begin delay_int = 10'd490; delay_frac = 10'd715; end // G2, 98.099 Hz
            7'd44: begin delay_int = 10'd462; delay_frac = 10'd193; end // G#2, 103.939 Hz
            7'd45: begin delay_int = 10'd436; delay_frac = 10'd140; end // A2, 110.126 Hz
            7'd46: begin delay_int = 10'd412; delay_frac = 10'd643; end // A#2, 116.683 Hz
            7'd47: begin delay_int = 10'd389; delay_frac = 10'd762; end // B2, 123.630 Hz
            7'd48: begin delay_int = 10'd367; delay_frac = 10'd577; end // C3, 130.991 Hz
            7'd49: begin delay_int = 10'd346; delay_frac = 10'd162; end // C#3, 138.792 Hz
            7'd50: begin delay_int = 10'd327; delay_frac = 10'd611; end // D3, 147.057 Hz
            7'd51: begin delay_int = 10'd309; delay_frac = 10'd967; end // D#3, 155.816 Hz
            7'd52: begin delay_int = 10'd291; delay_frac = 10'd269; end // E3, 165.097 Hz
            7'd53: begin delay_int = 10'd275; delay_frac = 10'd623; end // F3, 174.932 Hz
            7'd54: begin delay_int = 10'd259; delay_frac = 10'd38; end // F#3, 185.355 Hz
            7'd55: begin delay_int = 10'd245; delay_frac = 10'd614; end // G3, 196.399 Hz
            7'd56: begin delay_int = 10'd231; delay_frac = 10'd353; end // G#3, 208.103 Hz
            7'd57: begin delay_int = 10'd218; delay_frac = 10'd326; end // A3, 220.506 Hz
            7'd58: begin delay_int = 10'd206; delay_frac = 10'd577; end // A#3, 233.649 Hz
            7'd59: begin delay_int = 10'd194; delay_frac = 10'd125; end // B3, 247.578 Hz
            7'd60: begin delay_int = 10'd183; delay_frac = 10'd32; end // C4, 262.340 Hz
            7'd61: begin delay_int = 10'd173; delay_frac = 10'd337; end // C#4, 277.985 Hz
            7'd62: begin delay_int = 10'd163; delay_frac = 10'd49; end // D4, 294.565 Hz
            7'd63: begin delay_int = 10'd154; delay_frac = 10'd227; end // D#4, 312.138 Hz
            7'd64: begin delay_int = 10'd146; delay_frac = 10'd902; end // E4, 330.763 Hz
            7'd65: begin delay_int = 10'd137; delay_frac = 10'd55; end // F4, 350.502 Hz
            7'd66: begin delay_int = 10'd130; delay_frac = 10'd787; end // F#4, 371.427 Hz
            7'd67: begin delay_int = 10'd122; delay_frac = 10'd51; end // G4, 393.603 Hz
            7'd68: begin delay_int = 10'd116; delay_frac = 10'd944; end // G#4, 417.108 Hz
            7'd69: begin delay_int = 10'd109; delay_frac = 10'd419; end // A4, 442.026 Hz
            7'd70: begin delay_int = 10'd103; delay_frac = 10'd545; end // A#4, 468.440 Hz
            7'd71: begin delay_int = 10'd97; delay_frac = 10'd319; end // B4, 496.440 Hz
            7'd72: begin delay_int = 10'd92; delay_frac = 10'd784; end // C5, 526.117 Hz
            7'd73: begin delay_int = 10'd87; delay_frac = 10'd936; end // C#5, 557.582 Hz
            7'd74: begin delay_int = 10'd82; delay_frac = 10'd793; end // D5, 590.947 Hz
            7'd75: begin delay_int = 10'd77; delay_frac = 10'd370; end // D#5, 626.316 Hz
            7'd76: begin delay_int = 10'd73; delay_frac = 10'd707; end // E5, 663.813 Hz
            7'd77: begin delay_int = 10'd69; delay_frac = 10'd796; end // F5, 703.579 Hz
            7'd78: begin delay_int = 10'd65; delay_frac = 10'd649; end // F#5, 745.733 Hz
            7'd79: begin delay_int = 10'd61; delay_frac = 10'd281; end // G5, 790.441 Hz
            7'd80: begin delay_int = 10'd58; delay_frac = 10'd728; end // G#5, 837.856 Hz
            7'd81: begin delay_int = 10'd55; delay_frac = 10'd977; end // A5, 888.134 Hz
            7'd82: begin delay_int = 10'd51; delay_frac = 10'd16; end // A#5, 941.465 Hz
            7'd83: begin delay_int = 10'd49; delay_frac = 10'd927; end // B5, 998.030 Hz
            7'd84: begin delay_int = 10'd46; delay_frac = 10'd648; end // C6, 1058.033 Hz
            7'd85: begin delay_int = 10'd43; delay_frac = 10'd212; end // C#6, 1121.680 Hz
            7'd86: begin delay_int = 10'd41; delay_frac = 10'd652; end // D6, 1189.200 Hz
            7'd87: begin delay_int = 10'd39; delay_frac = 10'd953; end // D#6, 1260.857 Hz
            7'd88: begin delay_int = 10'd36; delay_frac = 10'd98; end // E6, 1336.887 Hz
            7'd89: begin delay_int = 10'd34; delay_frac = 10'd142; end // F6, 1417.546 Hz
            7'd90: begin delay_int = 10'd32; delay_frac = 10'd69; end // F#6, 1503.165 Hz
            7'd91: begin delay_int = 10'd31; delay_frac = 10'd909; end // G6, 1594.033 Hz
            7'd92: begin delay_int = 10'd29; delay_frac = 10'd620; end // G#6, 1690.466 Hz
            7'd93: begin delay_int = 10'd27; delay_frac = 10'd233; end // A6, 1792.887 Hz
            7'd94: begin delay_int = 10'd26; delay_frac = 10'd776; end // A#6, 1901.578 Hz
            7'd95: begin delay_int = 10'd24; delay_frac = 10'd208; end // B6, 2017.072 Hz
            7'd96: begin delay_int = 10'd23; delay_frac = 10'd580; end // C7, 2139.648 Hz
            7'd97: begin delay_int = 10'd22; delay_frac = 10'd874; end // C#7, 2269.881 Hz
            7'd98: begin delay_int = 10'd20; delay_frac = 10'd70; end // D7, 2408.231 Hz
            7'd99: begin delay_int = 10'd19; delay_frac = 10'd220; end // D#7, 2555.209 Hz
            7'd100: begin delay_int = 10'd18; delay_frac = 10'd305; end // E7, 2711.535 Hz
            7'd101: begin delay_int = 10'd17; delay_frac = 10'd327; end // F7, 2877.583 Hz
            7'd102: begin delay_int = 10'd16; delay_frac = 10'd290; end // F#7, 3054.057 Hz
            7'd103: begin delay_int = 10'd15; delay_frac = 10'd198; end // G7, 3241.789 Hz
            7'd104: begin delay_int = 10'd14; delay_frac = 10'd54; end // G#7, 3441.535 Hz
            7'd105: begin delay_int = 10'd14; delay_frac = 10'd884; end // A7, 3653.880 Hz
            7'd106: begin delay_int = 10'd13; delay_frac = 10'd644; end // A#7, 3880.013 Hz
            7'd107: begin delay_int = 10'd12; delay_frac = 10'd360; end // B7, 4120.724 Hz
            7'd108: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz
            7'd109: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd110: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd111: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd112: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd113: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd114: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd115: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd116: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd117: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd118: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd119: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd120: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd121: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd122: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd123: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd124: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd125: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd126: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            7'd127: begin delay_int = 10'd11; delay_frac = 10'd34; end // C8, 4376.848 Hz  // clamp <- C8
            default: begin delay_int = 10'd184; delay_frac = 10'd512; end
        endcase
    end
endmodule

