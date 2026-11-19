`timescale 1ns/1ps
// octave_control.v -- 12-key octave transpose, Verilog-2001.
// Inputs are synchronous to clk. up_event/down_event are ONE-CLOCK press events;
// use two existing button_event instances for raw pins and hold/bounce filtering.
// Insert BEFORE music_voice_allocator.key_notes. Never transpose its voice_notes:
// allocator snapshots notes on a new key event, so existing notes/tails retain pitch.
// Same-edge octave event + allocator event_valid uses the OLD octave for that batch.
module octave_control #(
    parameter integer MIN_OCTAVE = -2,
    parameter integer MAX_OCTAVE = 2,
    parameter integer DEFAULT_OCTAVE = 0
)(
    input wire clk, rst_n,
    input wire up_event, down_event,
    input wire [83:0] note_ids_in,
    input wire ext_set,
    input wire signed [3:0] ext_value,
    output wire [83:0] note_ids_out,
    output reg signed [7:0] octave_offset,
    output reg octave_changed,
    output wire at_min, at_max,
    output wire [11:0] note_valid,
    output wire range_error,
    output reg  [1:0] src          // 0=实体 1=蓝牙 2=系统默认
);
    // Wide signed arithmetic prevents negative offsets wrapping as unsigned MIDI.
    // Configured range is -10..10 octaves; sum range is then -120..247.
    wire signed [11:0] semitone_shift =
        $signed(octave_offset) * 12'sd12;
    assign at_min = ($signed(octave_offset) == MIN_OCTAVE);
    assign at_max = ($signed(octave_offset) == MAX_OCTAVE);
    assign range_error = !(&note_valid);
    wire signed [7:0] ext_octave = {{4{ext_value[3]}}, ext_value};
    localparam signed [7:0] MIN_OFFSET = MIN_OCTAVE;
    localparam signed [7:0] MAX_OFFSET = MAX_OCTAVE;
    wire signed [7:0] ext_octave_clamped =
        (ext_octave < MIN_OFFSET) ? MIN_OFFSET :
        (ext_octave > MAX_OFFSET) ? MAX_OFFSET : ext_octave;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            octave_offset <= DEFAULT_OCTAVE;
            octave_changed <= 1'b0;
            src <= 2'd2;
        end else begin
            octave_changed <= 1'b0;
            if (ext_set === 1'b1) begin
                octave_offset <= ext_octave_clamped;
                octave_changed <= (octave_offset != ext_octave_clamped);
                src <= 2'd1;
            end else begin
                case ({up_event, down_event})
                    2'b10: if ($signed(octave_offset) < MAX_OCTAVE) begin
                        octave_offset <= octave_offset + 8'sd1;
                        octave_changed <= 1'b1;
                        src <= 2'd0;
                    end
                    2'b01: if ($signed(octave_offset) > MIN_OCTAVE) begin
                        octave_offset <= octave_offset - 8'sd1;
                        octave_changed <= 1'b1;
                        src <= 2'd0;
                    end
                    default: ;
                endcase
            end
        end
    end

    genvar key;
    generate
        for(key=0;key<12;key=key+1) begin : g_note
            wire signed [11:0] base_note =
                $signed({5'b00000,note_ids_in[key*7 +: 7]});
            wire signed [11:0] shifted_note = base_note + semitone_shift;
            assign note_valid[key] =
                (shifted_note >= 12'sd0) && (shifted_note <= 12'sd127);
            // 0 is a real MIDI note, NOT mute. Invalid notes must be blocked at
            // NEW-key admission: allocator.key_on = mapper.note_on & note_valid.
            // Keep allocator.key_gate unmasked so old notes release correctly.
            assign note_ids_out[key*7 +: 7] =
                note_valid[key] ? shifted_note[6:0] : 7'd0;
        end
    endgenerate

`ifndef SYNTHESIS
    initial begin
        if(MIN_OCTAVE < -10 || MAX_OCTAVE > 10 ||
           MIN_OCTAVE > MAX_OCTAVE ||
           DEFAULT_OCTAVE < MIN_OCTAVE || DEFAULT_OCTAVE > MAX_OCTAVE)
            $fatal(1,"Require -10 <= MIN <= DEFAULT <= MAX <= 10");
    end
`endif
endmodule


