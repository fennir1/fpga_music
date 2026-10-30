`timescale 1ns/1ps
// note_map 的穷举 TB：MIDI 0..127 全部走一遍，逐个比对
//   slot   = note % 12
//   octave = note/12 - BASE_NOTE/12（BASE_NOTE=60 时即 -5..+5）
// (note*43)>>9 是近似除法，这里就是为了证明它在 0..127 上没有一丝误差。
module tb_note_map;
    reg  [6:0]        note = 7'd0;
    wire [3:0]        slot;
    wire signed [4:0] octave;

    note_map #(.BASE_NOTE(60)) dut (
        .note(note), .slot(slot), .octave(octave)
    );

    integer errors = 0;
    integer n;
    integer exp_slot, exp_oct;
    integer last_oct = -99;
    integer octave_min = 99, octave_max = -99;

    initial begin
        for (n = 0; n < 128; n = n + 1) begin
            note = n[6:0];
            #1;
            exp_slot = n % 12;
            exp_oct  = n / 12 - 5;
            if (slot !== exp_slot[3:0]) begin
                $display("FAIL note=%0d slot=%0d expect %0d", n, slot, exp_slot);
                errors = errors + 1;
            end
            if ($signed(octave) !== exp_oct) begin
                $display("FAIL note=%0d octave=%0d expect %0d", n, octave, exp_oct);
                errors = errors + 1;
            end
            if (exp_oct < octave_min) octave_min = exp_oct;
            if (exp_oct > octave_max) octave_max = exp_oct;
            if (exp_oct != last_oct) begin
                $display("  MIDI%3d.. slot%2d octave%+0d", n, exp_slot, exp_oct);
                last_oct = exp_oct;
            end
        end

        $display("octave range %0d..%0d (expect -5..5)", octave_min, octave_max);
        if (octave_min != -5 || octave_max != 5) errors = errors + 1;

        if (errors == 0) $display("PASS: 128/128 note_map");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
