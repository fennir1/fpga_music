`timescale 1ns/1ps
// Standalone on-board protocol fixture. No audio, pressure, touch, LCD or HDMI.
// Defaults: external 50MHz clock V22, HC-05 TXD -> AB21, RXD <- AB22.
module bt_protocol_test_top #(
    parameter integer CLK_HZ = 50000000,
    parameter integer BAUD = 115200,
    parameter integer SAMPLE_HZ = 48000,
    parameter integer STATE_PERIOD_MS = 500,
    parameter integer POR_CYCLES = 65536
)(
    input wire sys_clk,
    input wire bt_rx,
    output wire bt_tx,
    output wire uart_tx_out,
    output wire rgb_out
);
    reg [31:0] por_count = 0;
    wire rst_n = (por_count >= POR_CYCLES);
    always @(posedge sys_clk)
        if (!rst_n) por_count <= por_count + 1'b1;

    // Fractional 48kHz clock enable; never use the serial/debug clock as a timebase.
    reg [31:0] sample_phase;
    reg sample_ce;
    always @(posedge sys_clk) begin
        if (!rst_n) begin sample_phase <= 0; sample_ce <= 0; end
        else if (sample_phase >= CLK_HZ-SAMPLE_HZ) begin
            sample_phase <= sample_phase - (CLK_HZ-SAMPLE_HZ);
            sample_ce <= 1;
        end else begin sample_phase <= sample_phase + SAMPLE_HZ; sample_ce <= 0; end
    end

    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels, key_notes;
    wire [3:0] song_sel;
    wire run, song_end, key_modified;
    wire [15:0] tick_pos;
    wire [5:0] beat_pos;
    wire t_set, v_set, o_set, f_set, b_set, m_set, l_set;
    wire [2:0] t_val;
    wire [6:0] v_val;
    wire signed [3:0] o_val;
    wire [1:0] f_val;
    wire b_val, m_val, l_val;

    bt_top #(.CLK_HZ(CLK_HZ),.BAUD(BAUD),.BASE_NOTE(60),.STATE_PERIOD_MS(STATE_PERIOD_MS)) u_bt (
        .clk(sys_clk),.rst_n(rst_n),.sample_ce(sample_ce),.bt_rx(bt_rx),.bt_tx(bt_tx),
        .ext_song_sel(4'd0),.ext_auto_play(1'b0),.ext_restart(1'b0),
        .ext_on(12'd0),.ext_off(12'd0),.ext_notes(84'd0),.ext_vels(84'd0),
        .seq_gate(seq_gate),.seq_on(seq_on),.seq_off(seq_off),.seq_notes(seq_notes),.seq_vels(seq_vels),
        .song_sel(song_sel),.run(run),.tick_pos(tick_pos),.beat_pos(beat_pos),.song_end(song_end),
        .key_notes(key_notes),.key_table_modified(key_modified),
        .t_set(t_set),.t_val(t_val),.v_set(v_set),.v_val(v_val),.o_set(o_set),.o_val(o_val),
        .f_set(f_set),.f_val(f_val),.b_set(b_set),.b_val(b_val),
        .m_set(m_set),.m_val(m_val),.l_set(l_set),.l_val(l_val)
    );

    // These are test registers only, NOT the real instrument controls.
    // Fold them into the LED signature so synthesis keeps all control sinks.
    reg [2:0] test_timbre;
    reg [6:0] test_volume;
    reg signed [3:0] test_octave;
    reg [1:0] test_fx;
    reg test_vibrato, test_mode, test_guide;
    always @(posedge sys_clk) begin
        if (!rst_n) begin
            test_timbre<=0;test_volume<=96;test_octave<=0;test_fx<=0;
            test_vibrato<=0;test_mode<=0;test_guide<=0;
        end else begin
            if(t_set) test_timbre<=t_val;
            if(v_set) test_volume<=v_val;
            if(o_set) test_octave<=o_val;
            if(f_set) test_fx<=f_val;
            if(b_set) test_vibrato<=b_val;
            if(m_set) test_mode<=m_val;
            if(l_set) test_guide<=l_val;
        end
    end
    wire signature = ^{test_timbre,test_volume,test_octave,test_fx,test_vibrato,test_mode,test_guide};
    reg [31:0] heartbeat, flash;
    reg rx_previous;
    always @(posedge sys_clk) begin
        if(!rst_n) begin heartbeat<=0;flash<=0;rx_previous<=1;end
        else begin
            heartbeat <= heartbeat>=CLK_HZ-1 ? 0 : heartbeat+1'b1;
            rx_previous <= bt_rx;
            if(rx_previous && !bt_rx) flash<=CLK_HZ/10;
            else if(flash!=0) flash<=flash-1'b1;
        end
    end
    // RX flash only proves electrical activity, not a valid command or pairing.
    wire [23:0] color = flash!=0 ? 24'h080808 :
        run ? 24'h000008 : heartbeat<CLK_HZ/2 ? {8'h08,8'h00,7'd0,signature} : 24'd0;
    status_rgb u_rgb (.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
    // USB debugger receives an exact copy of outgoing protocol; it has no RX path.
    assign uart_tx_out = bt_tx;
`ifndef SYNTHESIS
    initial begin
        if(CLK_HZ<SAMPLE_HZ || SAMPLE_HZ<1 || POR_CYCLES<1)
            $fatal(1,"Invalid test clock/reset parameters");
    end
`endif
endmodule
