// Fixed C-major / 4/4 treble guide, 48 ticks per quarter note.
// Upstream owns transport, pagination and the actual target state.
module hdmi_guide_pack(
 input wire [575:0] events,input wire [15:0] event_valid,
 input wire [3:0] cursor,input wire [11:0] target_keys,
 input wire [3:0] octave,target_octave,input wire [2:0] target_dynamic,
 input wire [15:0] transport_tick,input wire [5:0] beat_tick,
 input wire [3:0] song_id,input wire [15:0] bpm,input wire playing,target_valid,
 input wire [15:0] page_start_tick,output wire [687:0] packed_state);
 assign packed_state={page_start_tick,1'b0,8'd0,target_valid,playing,bpm,song_id,beat_tick,
  transport_tick,target_dynamic,target_octave,octave,target_keys,cursor,event_valid,events};
endmodule
