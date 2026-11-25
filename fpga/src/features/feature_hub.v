// 功能：扩展功能总入口；命令、游戏、远程琴键和鼓音；不接物理引脚。
`timescale 1ns/1ps
// Public integration boundary. No top-level pins, no old RTL instantiations.
// Decoded commands <=4 chars/4 ints reuse bt_cmd_parse unchanged.
// XM,mode (0 normal / 1 remote keys / 2 drums); XG,song,mode;
// XS stop game; XN,slot,pitch,velocity (zero=release); XD,id,velocity;
// XP heartbeat; XA panic+normal; XQ game snapshot. All are NEW proposed commands.
// cmd_claim routes these away from old bt_cmd_apply. Commands execute independently
// of the reporter; a small reply FIFO absorbs overlap with periodic XGS frames.
// cmd_ready reports reply capacity, not formatter idle. The reference App sends
// one command at a time; overload beyond FIFO capacity returns XERR,2.
// mode changes require no game running; XG only allowed in normal mode.
module feature_hub #(
    parameter integer REMOTE_TIMEOUT_SAMPLES=48000,
    parameter integer REMOTE_DRUM_ENABLE=1
)(
    input wire clk, rst_n, sample_ce,
    input wire shift_press, audio_ready, link_connected,
    input wire [6:0] panel_press,
    input wire score_ready,
    output wire score_valid,
    output wire [863:0] score_state,
    output wire shift_on,page_score,
    output wire [1:0] session_mode,session_state,session_setting,
    output wire [3:0] session_song,
    output wire session_test,
    output wire [11:0] feedback_mask,
    output wire [1:0] feedback,
    input wire cmd_valid, parse_ok, test_mode, playback_running,
    input wire [31:0] cmd_code,
    input wire [2:0] arg_count,
    input wire signed [15:0] a0,a1,a2,a3,
    output wire cmd_claim, cmd_ready,
    input wire [11:0] physical_on,
    input wire [2:0] physical_pad_on,
    input wire [83:0] effective_key_notes, physical_velocities, physical_notes,
    input wire load_begin,load_write,load_commit,download_available,
    input wire [7:0] load_count,load_addr,
    input wire [15:0] load_fpt,load_start,
    input wire [7:0] load_duration,
    input wire [6:0] load_pitch,
    output wire custom_valid,load_error,
    output reg [1:0] performance_mode,
    output wire game_running,game_finished,
    output wire [11:0] guide_mask,
    output wire [3:0] guide_next_key,
    output wire [15:0] guide_ticks_to_target,
    output wire [5:0] guide_beat,
    output wire game_hit,game_wrong,game_miss,
    output wire [7:0] remote_gate,remote_on,remote_off,
    output wire [55:0] remote_notes,remote_velocities,
    output wire remote_timed_out,
    output wire signed [15:0] drum_sample,
    output wire drum_valid,
    output wire [2:0] drum_active,
    input wire tx_ready,
    output wire tx_valid,
    output wire [7:0] tx_data,
    output wire tx_busy
);
    localparam C_XM=32'h584d0000,C_XG=32'h58470000,C_XS=32'h58530000,
               C_XN=32'h584e0000,C_XD=32'h58440000,C_XP=32'h58500000,
               C_XA=32'h58410000,C_XQ=32'h58510000;
    assign cmd_claim=session_claim || cmd_code==C_XM || cmd_code==C_XG || cmd_code==C_XS ||
                     cmd_code==C_XN || cmd_code==C_XD || cmd_code==C_XP ||
                     cmd_code==C_XA || cmd_code==C_XQ;
    reg report_request;
    reg [1:0] report_kind;
    reg [3:0] report_error;
    reg extended_reports;
    reg dirty,connected_q,pending_error,pending_reply;
    wire game_start,game_mode;
    wire [2:0] fault;
    wire session_stop,session_paused,session_claim,session_reply,session_error,session_changed;
    reg game_stop;
    wire [3:0] game_song=session_song;
    assign game_mode=(session_mode==2);
    session_control control(
        .clk(clk),.rst_n(rst_n),.shift_press(shift_press),.abort(game_stop),.panel_press(panel_press),
        .cmd_valid(cmd_valid),.parse_ok(parse_ok),.can_start(audio_ready && performance_mode==0),
        .custom_valid(custom_valid),.cmd_code(cmd_code),.arg_count(arg_count),.a0(a0),.a1(a1),
        .core_finished(game_finished),.core_running(game_running),.core_fault(fault),
        .cmd_claim(session_claim),.reply(session_reply),.reply_error(session_error),
        .shift_on(shift_on),.page_score(page_score),.mode(session_mode),.setting(session_setting),
        .song(session_song),.state(session_state),.start_pulse(game_start),.stop_pulse(session_stop),
        .paused(session_paused),.test_active(session_test),.changed(session_changed));
    reg panic,heartbeat,remote_event;
    reg [2:0] remote_slot,remote_drum_trigger;
    reg [6:0] remote_pitch,remote_velocity;
    reg [20:0] remote_drum_velocities;
    // The UART parser produces a one-cycle command pulse and has no ready input.
    // Never gate command execution on reporter busy: doing so drops a command
    // whenever an unsolicited XGS frame owns the formatter.
    // Reserve one FIFO entry for the registered command-reply stage below.
    reg command_reply_valid;
    reg [1:0] command_reply_kind;
    reg [3:0] command_reply_error;
    reg [5:0] reply_fifo [0:7];
    reg [2:0] reply_read,reply_write;
    reg [3:0] reply_count;
    reg reply_overflow;
    wire incoming_command=cmd_valid && cmd_claim && !session_claim;
    wire execute_command=incoming_command && cmd_ready;
    assign cmd_ready=link_connected && (reply_count<4'd7) && !reply_overflow;
    wire [7:0] gi,read_gi,count,duration;
    wire [15:0] fpt,start_tick,next_start,tick,hits,wrong,missed,combo,max_combo;
    wire [7:0] fail_streak,display_index;
    wire [35:0] display_event;
    wire target_active;
    wire [6:0] pitch,preview,bank_pitch;
    wire preview_valid,event_ready,display_active;
    wire [11:0] raw_guide;
    wire [3:0] raw_next;
    game_song_bank bank(
        .clk(clk),.rst_n(rst_n),.locked(session_state==1 || session_state==2 || game_start),.song(game_song),.index(read_gi),.read_index(read_gi),
        .display_index(display_index),.display_event(display_event),.next_start(next_start),
        .load_begin(load_begin),.load_write(load_write),.load_commit(load_commit),
        .download_available(download_available),
        .load_count(load_count),.load_addr(load_addr),.load_fpt(load_fpt),
        .load_start(load_start),.load_duration(load_duration),.load_pitch(load_pitch),
        .count(count),.fpt(fpt),.start_tick(start_tick),.duration(duration),
        .pitch(bank_pitch),.next_pitch(),.next_valid(),
        .custom_valid(custom_valid),.load_error(load_error),.event_ready(event_ready));
    game_core game(
        .clk(clk),.rst_n(rst_n),.sample_ce(sample_ce),.start(game_start),.stop(game_stop || session_stop),.mode(game_mode),
        .paused(session_paused),.setting(session_setting),
        .song_count(count),.song_fpt(fpt),.target_start(start_tick),
        .target_pitch(bank_pitch),.event_ready(event_ready),.read_index(read_gi),
        .head_pitch(pitch),.head_preview(preview),.head_preview_valid(preview_valid),
        .display_index(display_index),.display_active(display_active),
        .key_on(physical_on),.onset_notes(physical_notes),.key_notes(effective_key_notes),.index(gi),
        .running(game_running),.finished(game_finished),.tick(tick),.hits(hits),.wrong(wrong),.missed(missed),
        .combo(combo),.max_combo(max_combo),.fail_streak(fail_streak),
        .target_active(target_active),.feedback_mask(feedback_mask),.feedback(feedback),
        .hit_pulse(game_hit),.wrong_pulse(game_wrong),.miss_pulse(game_miss),.fault(fault),
        .target_mask(raw_guide),.preview_key(raw_next),.ticks_to_target(guide_ticks_to_target),.beat_pos(guide_beat));
    assign guide_mask=target_active && !session_paused && game_running ? raw_guide : 12'd0;
    assign guide_next_key=game_running ? raw_next : 4'd15;
    wire [175:0] ui_state;
    assign ui_state={58'd0,link_connected,feedback,fault,fail_streak,count,gi,
        max_combo,combo,missed,wrong,hits,session_setting,shift_on,1'b0,session_state,session_mode};
    wire [15:0] display_fpt=session_mode!=1 ? fpt : session_setting==0 ? fpt+(fpt>>1) :
        session_setting==2 ? fpt-(fpt>>2) : fpt;
    hdmi_practice_score score(.clk(clk),.rst_n(rst_n),.state_ready(score_ready),
        .song(game_song),.index(gi),.count(count),.tick(tick),.fpt(display_fpt),.beat(guide_beat),
        .running(session_state==1),.target_active(target_active),.target_mask(raw_guide),
        .display_active(display_active),
        .target_pitch(pitch),.key_notes(effective_key_notes),.ui_state(ui_state),
        .display_index(display_index),.display_event(display_event),
        .state_valid(score_valid),.state_data(score_state));
    generate if (REMOTE_DRUM_ENABLE != 0) begin : g_remote_drum
        remote_note_bank #(.TIMEOUT_SAMPLES(REMOTE_TIMEOUT_SAMPLES)) remote(
            .clk(clk),.rst_n(rst_n),.sample_ce(sample_ce),.enable(performance_mode==1),
            .panic(panic),.heartbeat(heartbeat),.event_valid(remote_event),
            .slot(remote_slot),.pitch(remote_pitch),.velocity(remote_velocity),
            .note_gate(remote_gate),.note_on(remote_on),.note_off(remote_off),
            .notes(remote_notes),.velocities(remote_velocities),.timed_out(remote_timed_out));
        // Physical pads 0/1/2; explicit mapping, unaffected by melodic pitch/octave.
        wire [2:0] pad_trigger=(performance_mode==2 ? physical_pad_on : 3'd0)|remote_drum_trigger;
        wire [20:0] pad_velocities={
            remote_drum_trigger[2] ? remote_drum_velocities[20:14] : physical_velocities[20:14],
            remote_drum_trigger[1] ? remote_drum_velocities[13:7] : physical_velocities[13:7],
            remote_drum_trigger[0] ? remote_drum_velocities[6:0] : physical_velocities[6:0]};
        drum_engine drums(.clk(clk),.rst_n(rst_n),.sample_ce(sample_ce),.enable(performance_mode==2),
            .panic(panic),.trigger(pad_trigger),.velocities(pad_velocities),
            .sample_out(drum_sample),.sample_valid(drum_valid),.active(drum_active));
    end else begin : g_no_remote_drum
        assign remote_gate = 8'd0;
        assign remote_on = 8'd0;
        assign remote_off = 8'd0;
        assign remote_notes = 56'd0;
        assign remote_velocities = 56'd0;
        assign remote_timed_out = 1'b0;
        assign drum_sample = 16'sd0;
        assign drum_valid = 1'b0;
        assign drum_active = 3'd0;
    end endgenerate
    feature_report reporter(.clk(clk),.rst_n(rst_n && link_connected),.request(report_request),.kind(report_kind),
        .error(report_error),.running(game_running),.finished(game_finished),.index(gi),.count(count),
        .extended(extended_reports),
        .target(pitch),.preview(preview),.preview_valid(preview_valid),.left_ticks(guide_ticks_to_target),
        .hits(hits),.wrong(wrong),.missed(missed),.fault(fault),
        .session_mode(session_mode),.session_state(session_state),.session_song(session_song),
        .shift_on(shift_on),.setting(session_setting),.combo(combo),.max_combo(max_combo),
        .fail_streak(fail_streak),.page_score(page_score),
        .tx_ready(tx_ready),.tx_valid(tx_valid),.tx_data(tx_data),.busy(tx_busy));
    wire reporter_idle=link_connected && !tx_busy && !report_request;
    wire send_session_reply=reporter_idle && pending_reply;
    wire send_command_reply=reporter_idle && !pending_reply && (reply_count!=0);
    wire send_overflow_reply=reporter_idle && !pending_reply &&
                             (reply_count==0) && !command_reply_valid && reply_overflow;
    wire [5:0] next_command_reply=reply_fifo[reply_read];

    // Only metadata is queued. Notes, drum triggers, panic and heartbeat still
    // execute on reception; they do not wait for serial status transmission.
    // No bulk reset of the FIFO RAM; reset/connection loss invalidates pointers.
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            reply_read<=0;reply_write<=0;reply_count<=0;reply_overflow<=0;
        end else if(!link_connected)begin
            reply_read<=0;reply_write<=0;reply_count<=0;reply_overflow<=0;
        end else begin
            if(command_reply_valid)begin
                reply_fifo[reply_write]<={command_reply_kind,command_reply_error};
                reply_write<=reply_write+3'd1;
            end
            if(send_command_reply)reply_read<=reply_read+3'd1;
            case({command_reply_valid,send_command_reply})
                2'b10:reply_count<=reply_count+4'd1;
                2'b01:reply_count<=reply_count-4'd1;
                default:begin end
            endcase
            if(send_overflow_reply)reply_overflow<=0;
            // Out-of-contract bursts must not execute without a reply. Report
            // one explicit overload error after draining all accepted replies.
            if(incoming_command && !cmd_ready)reply_overflow<=1;
        end
    end
    reg [14:0] report_samples;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            dirty<=1;connected_q<=0;report_samples<=0;pending_error<=0;pending_reply<=0;
            extended_reports<=0;
        end
        else begin
            connected_q<=link_connected;
            if(report_request && report_kind==2'd2)begin
                dirty<=0;
            end
            if(send_session_reply)begin pending_reply<=0;pending_error<=0;end
            // Ordinary M uses OK/ERR from bt_cmd_apply, never a second XOK.
            if(session_reply && cmd_code!=32'h4D000000)begin
                pending_reply<=1;pending_error<=session_error;
            end
            if(!link_connected)begin pending_reply<=0;pending_error<=0;extended_reports<=0;end
            if(cmd_valid && parse_ok)begin
                if(cmd_code==C_XG)extended_reports<=0;
                else if(cmd_code==32'h554D0000 || cmd_code==32'h55530000 ||
                        cmd_code==32'h55500000 || cmd_code==32'h55430000 ||
                        cmd_code==32'h55560000 || cmd_code==32'h55480000)extended_reports<=1;
            end
            if(session_changed || game_hit || game_wrong || game_miss ||
               (link_connected && !connected_q))dirty<=1;
            if(sample_ce)begin
                if(report_samples==23999)begin report_samples<=0;dirty<=1;end
                else report_samples<=report_samples+1'b1;
            end
        end
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            performance_mode<=0; report_request<=0; report_kind<=0; report_error<=0;
            command_reply_valid<=0;command_reply_kind<=0;command_reply_error<=0;
            game_stop<=0;
            panic<=0; heartbeat<=0; remote_event<=0; remote_slot<=0;
            remote_pitch<=0; remote_velocity<=0; remote_drum_trigger<=0; remote_drum_velocities<=0;
        end else begin
            report_request<=0;command_reply_valid<=0;game_stop<=0;panic<=0;
            heartbeat<=0;remote_event<=0;remote_drum_trigger<=0;
            // Complete the current frame, then prioritize replies over status.
            // Suppress a new periodic frame when a reply is just being staged.
            if(send_session_reply)begin
                report_request<=1;report_kind<=pending_error ? 1 : 0;report_error<=2;
            end else if(send_command_reply)begin
                report_request<=1;report_kind<=next_command_reply[5:4];
                report_error<=next_command_reply[3:0];
            end else if(send_overflow_reply)begin
                report_request<=1;report_kind<=1;report_error<=2;
            end else if(reporter_idle && dirty && !command_reply_valid &&
                        !incoming_command && !session_reply)begin
                report_request<=1;report_kind<=2;report_error<=0;
            end
            if(execute_command)begin
                command_reply_valid<=1;command_reply_kind<=0;command_reply_error<=0;
                if(!parse_ok) begin command_reply_kind<=1; command_reply_error<=1; end
                else case(cmd_code)
                    C_XM: begin
                        if(arg_count!=1 || a0<0 || a0>2) begin command_reply_kind<=1;command_reply_error<=1;end
                        else if(session_mode!=0 || game_running || test_mode ||
                                (a0!=0 && (REMOTE_DRUM_ENABLE==0 || playback_running))) begin
                            command_reply_kind<=1;command_reply_error<=2;
                        end
                        else begin
                            performance_mode <= (REMOTE_DRUM_ENABLE != 0) ? a0[1:0] : 2'd0;
                            panic <= 1'b1;
                        end
                    end
                    C_XN: begin
                        if(arg_count!=3 || a0<0 || a0>7 || a1<0 || a1>127 || a2<0 || a2>127) begin command_reply_kind<=1;command_reply_error<=1;end
                        else if(performance_mode!=1) begin command_reply_kind<=1;command_reply_error<=2;end
                        else begin remote_event<=1;remote_slot<=a0[2:0];remote_pitch<=a1[6:0];remote_velocity<=a2[6:0];end
                    end
                    C_XD: begin
                        if(arg_count!=2 || a0<0 || a0>2 || a1<1 || a1>127) begin command_reply_kind<=1;command_reply_error<=1;end
                        else if(performance_mode!=2) begin command_reply_kind<=1;command_reply_error<=2;end
                        else begin remote_drum_trigger[a0]<=1;remote_drum_velocities[a0*7 +:7]<=a1[6:0];end
                    end
                    C_XP: begin
                        if(arg_count!=0) begin command_reply_kind<=1;command_reply_error<=1;end
                        else heartbeat<=1;
                    end
                    C_XA: begin
                        if(arg_count!=0) begin command_reply_kind<=1;command_reply_error<=1;end
                        else begin panic<=1;game_stop<=1;performance_mode<=0;end
                    end
                    C_XQ: begin
                        if(arg_count!=0) begin command_reply_kind<=1;command_reply_error<=1;end
                        else command_reply_kind<=2;
                    end
                endcase
            end
        end
    end
endmodule


