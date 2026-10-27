`timescale 1ns/1ps
// Drop-in poly interface; group-shared engines plus the original pipelined adder tree.
// VOICE_COUNT:1/2/4/8/16/32. VOICES_PER_ENGINE:1/2/4(default).
// 32 voices / 4 voices per engine => 8 hardware engines, not 32.
// Every voice has independent state. No changes to master gain/vibrato/DAC chain.
// voice_busy marks the entire group busy; voice_valid_debug is a complete group frame.
// Mixer divides by VOICE_COUNT as before; it does NOT compensate for fewer active notes.
// Must meet a 1041-clock minimum frame interval at 50MHz/48kHz after synthesis/P&R.
module poly_voice_square #(
    parameter integer VOICE_COUNT = 4,
    parameter integer VOICES_PER_ENGINE = 4
) (
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_ce,
    input  wire [VOICE_COUNT-1:0]        note_gate,
    input  wire [VOICE_COUNT-1:0]        note_trigger,
    input  wire [VOICE_COUNT*32-1:0]     freq_words,
    input  wire [VOICE_COUNT*7-1:0]      velocities,
    input  wire [2:0]                   timbre_sel,
    input  wire [6:0]                   custom_brightness,
    output wire signed [15:0]           sample_out,
    output wire                         sample_valid,
    output wire [VOICE_COUNT-1:0]       voice_active,
    output wire [VOICE_COUNT-1:0]       voice_busy,
    output wire                         busy,
    output reg                          overrun,
    output reg                          alignment_error,
    output wire [VOICE_COUNT*16-1:0]    voice_samples_debug,
    output wire [VOICE_COUNT-1:0]       voice_valid_debug
);
    function integer clog2;
        input integer value;
        integer v;
        begin
            v=value-1;
            clog2=0;
            while (v>0) begin
                v=v>>1;
                clog2=clog2+1;
            end
        end
    endfunction

    localparam integer GROUP_SIZE = (VOICE_COUNT < VOICES_PER_ENGINE) ? VOICE_COUNT : VOICES_PER_ENGINE;
    localparam integer ENGINE_COUNT = VOICE_COUNT / GROUP_SIZE;
    localparam integer LEVELS=clog2(VOICE_COUNT);
    localparam integer SUM_WIDTH=16+LEVELS;

    wire [VOICE_COUNT-1:0] voice_valid;
    wire [VOICE_COUNT-1:0] voice_overrun;
    wire [LEVELS:0] valid_stage;
    // 多留一个不用的元素，兼容部分仿真器处理单元素线网数组的限制。
    wire signed [SUM_WIDTH-1:0] tree_data [1:2*VOICE_COUNT];
    wire launch_sample;

    assign busy=|voice_busy;
    assign launch_sample=sample_ce && !busy && !alignment_error;
    assign voice_valid_debug=voice_valid;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            overrun<=1'b0;
            alignment_error<=1'b0;
        end else begin
            if ((sample_ce && (busy || alignment_error)) || (|voice_overrun))
                overrun<=1'b1;
            if (((|voice_valid) && !(&voice_valid)) ||
                ((|voice_busy) && !(&voice_busy)))
                alignment_error<=1'b1;
        end
    end

    genvar e, v;
    generate
        for (e=0; e<ENGINE_COUNT; e=e+1) begin : g_engine
            wire group_valid, group_busy, group_overrun;
            wire [GROUP_SIZE*16-1:0] group_samples;
            instrument_voice_shared #(.VOICES_PER_ENGINE(GROUP_SIZE)) u_shared (
                .clk(clk), .rst_n(rst_n), .sample_ce(launch_sample),
                .note_gate(note_gate[e*GROUP_SIZE +: GROUP_SIZE]),
                .note_trigger(note_trigger[e*GROUP_SIZE +: GROUP_SIZE]),
                .freq_words(freq_words[e*GROUP_SIZE*32 +: GROUP_SIZE*32]),
                .velocities(velocities[e*GROUP_SIZE*7 +: GROUP_SIZE*7]),
                .timbre_sel(timbre_sel), .custom_brightness(custom_brightness),
                .voice_active(voice_active[e*GROUP_SIZE +: GROUP_SIZE]),
                .voice_samples(group_samples), .sample_out(),
                .sample_valid(group_valid), .busy(group_busy), .overrun(group_overrun)
            );
            assign voice_samples_debug[e*GROUP_SIZE*16 +: GROUP_SIZE*16] = group_samples;
            assign voice_valid[e*GROUP_SIZE +: GROUP_SIZE] = {GROUP_SIZE{group_valid}};
            assign voice_busy[e*GROUP_SIZE +: GROUP_SIZE] = {GROUP_SIZE{group_busy}};
            assign voice_overrun[e*GROUP_SIZE +: GROUP_SIZE] = {GROUP_SIZE{group_overrun}};
        end
        for (v=0; v<VOICE_COUNT; v=v+1) begin : g_leaf
            wire signed [15:0] voice_sample = voice_samples_debug[v*16 +: 16];
            assign tree_data[VOICE_COUNT+v]={{LEVELS{voice_sample[15]}},voice_sample};
        end
    endgenerate

    assign valid_stage[0]=(&voice_valid) && !alignment_error;

    genvar level,node;
    generate
        for (level=0; level<LEVELS; level=level+1) begin : g_level
            reg valid_reg;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) valid_reg<=1'b0;
                else valid_reg<=valid_stage[level];
            end
            assign valid_stage[level+1]=valid_reg;

            for (node=(VOICE_COUNT>>(level+1));
                 node<(VOICE_COUNT>>level); node=node+1) begin : g_node
                reg signed [SUM_WIDTH-1:0] sum_reg;
                always @(posedge clk or negedge rst_n) begin
                    if (!rst_n) sum_reg<={SUM_WIDTH{1'b0}};
                    else if (valid_stage[level])
                        sum_reg<=tree_data[2*node]+tree_data[2*node+1];
                end
                assign tree_data[node]=sum_reg;
            end
        end
    endgenerate

    assign sample_out=$signed(tree_data[1]) >>> LEVELS;
    assign sample_valid=valid_stage[LEVELS] && !alignment_error;
`ifndef SYNTHESIS
    initial begin
        if (!(VOICES_PER_ENGINE==1 || VOICES_PER_ENGINE==2 || VOICES_PER_ENGINE==4))
            $fatal(1,"VOICES_PER_ENGINE must be 1,2 or 4");
        if (!(VOICE_COUNT==1 || VOICE_COUNT==2 || VOICE_COUNT==4 ||
              VOICE_COUNT==8 || VOICE_COUNT==16 || VOICE_COUNT==32))
            $fatal(1,"VOICE_COUNT must be 1,2,4,8,16 or 32");
    end
`endif
endmodule

