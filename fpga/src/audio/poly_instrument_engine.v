`timescale 1ns/1ps
// Original shared synthesis engines + existing KS guitar, ONE common mixer.
// The original fixed-latency synthesis frame is the scheduling reference.
// Guitar publishes its raw frame early; both modes enter the same adder tree
// on the original synthesis-valid edge. Downstream sample timing is preserved.
module poly_instrument_engine #(
    parameter integer VOICE_COUNT=4,
    parameter integer VOICES_PER_ENGINE=4,
    parameter integer MIX_HEADROOM_SHIFT=2,
    parameter integer GUITAR_ENABLE=1
) (
    input wire clk,rst_n,sample_ce,
    input wire [VOICE_COUNT-1:0] note_gate,note_trigger,
    input wire [VOICE_COUNT*32-1:0] freq_words,
    input wire [VOICE_COUNT*7-1:0] velocities,
    input wire [2:0] timbre_sel,
    input wire [6:0] custom_brightness,
    output wire signed [15:0] sample_out,
    output wire sample_valid,
    output wire [VOICE_COUNT-1:0] voice_active,voice_busy,
    output wire busy,
    output reg overrun,alignment_error,
    output wire [VOICE_COUNT*16-1:0] voice_samples_debug,
    output wire [VOICE_COUNT-1:0] voice_valid_debug,
    // NEW: MIDI note IDs for the existing note_to_delay lookup.
    input wire [VOICE_COUNT*7-1:0] note_ids
);
    localparam integer GROUP_SIZE=(VOICE_COUNT<VOICES_PER_ENGINE)?VOICE_COUNT:VOICES_PER_ENGINE;
    localparam integer ENGINE_COUNT=VOICE_COUNT/GROUP_SIZE;
    localparam integer GUITAR_STRINGS=(VOICE_COUNT<8)?VOICE_COUNT:8;
    localparam integer GUITAR_BANKS=VOICE_COUNT/GUITAR_STRINGS;
    wire [VOICE_COUNT-1:0] voice_valid,voice_overrun,synth_voice_active;
    wire [VOICE_COUNT*16-1:0] synth_samples,guitar_samples;
    wire [VOICE_COUNT-1:0] guitar_voice_active;
    wire [GUITAR_BANKS-1:0] guitar_bank_valid;
    wire guitar_mode=(GUITAR_ENABLE!=0)&&(timbre_sel==3'd7);
    wire launch_sample=sample_ce && !busy && !alignment_error;
    wire synth_frame_valid=&voice_valid;
    reg guitar_frame,guitar_ready;

    assign busy=|voice_busy;
    assign voice_active=guitar_mode?guitar_voice_active:synth_voice_active;
    assign voice_samples_debug=guitar_frame?guitar_samples:synth_samples;
    wire selected_frame_valid=synth_frame_valid && !alignment_error &&
        (!guitar_frame || guitar_ready);
    assign voice_valid_debug={VOICE_COUNT{selected_frame_valid}};

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            overrun<=0; alignment_error<=0; guitar_frame<=0; guitar_ready<=0;
        end else begin
            if((sample_ce && (busy || alignment_error)) || (|voice_overrun))
                overrun<=1'b1;
            if(((|voice_valid)&&!(&voice_valid)) ||
               ((|voice_busy)&&!(&voice_busy))) alignment_error<=1'b1;
            if(launch_sample) begin guitar_frame<=guitar_mode; guitar_ready<=1'b0; end
            else if(&guitar_bank_valid) guitar_ready<=1'b1;
            if(synth_frame_valid && guitar_frame && !guitar_ready)
                alignment_error<=1'b1;
        end
    end
    genvar e,g;
    generate
        for(e=0;e<ENGINE_COUNT;e=e+1) begin:g_engine
            wire group_valid,group_busy,group_overrun;
            shared_instrument_engine #(.VOICES_PER_ENGINE(GROUP_SIZE)) u_shared(
                .clk(clk),.rst_n(rst_n),.sample_ce(launch_sample),
                .note_gate(note_gate[e*GROUP_SIZE +:GROUP_SIZE]),
                .note_trigger(note_trigger[e*GROUP_SIZE +:GROUP_SIZE]),
                .freq_words(freq_words[e*GROUP_SIZE*32 +:GROUP_SIZE*32]),
                .velocities(velocities[e*GROUP_SIZE*7 +:GROUP_SIZE*7]),
                .timbre_sel(timbre_sel),.custom_brightness(custom_brightness),
                .voice_active(synth_voice_active[e*GROUP_SIZE +:GROUP_SIZE]),
                .voice_samples(synth_samples[e*GROUP_SIZE*16 +:GROUP_SIZE*16]),
                .sample_out(),.sample_valid(group_valid),
                .busy(group_busy),.overrun(group_overrun)
            );
            assign voice_valid[e*GROUP_SIZE +:GROUP_SIZE]={GROUP_SIZE{group_valid}};
            assign voice_busy[e*GROUP_SIZE +:GROUP_SIZE]={GROUP_SIZE{group_busy}};
            assign voice_overrun[e*GROUP_SIZE +:GROUP_SIZE]={GROUP_SIZE{group_overrun}};
        end
        if(GUITAR_ENABLE!=0) begin:g_guitar_enabled
            for(g=0;g<GUITAR_BANKS;g=g+1) begin:g_guitar
                guitar_engine #(
                    .STRINGS(GUITAR_STRINGS),.LOCAL_MIX_ENABLE(0)
                ) u_guitar(
                    .clk(clk),.rst_n(rst_n),.sample_ce(launch_sample),
                    .voice_gate(note_gate[g*GUITAR_STRINGS +:GUITAR_STRINGS]),
                    .voice_trigger(note_trigger[g*GUITAR_STRINGS +:GUITAR_STRINGS]),
                    .voice_notes(note_ids[g*GUITAR_STRINGS*7 +:GUITAR_STRINGS*7]),
                    .voice_velocities(velocities[g*GUITAR_STRINGS*7 +:GUITAR_STRINGS*7]),
                    .sample_out(),.sample_valid(),
                    .string_active(guitar_voice_active[g*GUITAR_STRINGS +:GUITAR_STRINGS]),
                    .voice_samples(guitar_samples[g*GUITAR_STRINGS*16 +:GUITAR_STRINGS*16]),
                    .voice_frame_valid(guitar_bank_valid[g])
                );
            end
        end else begin:g_no_guitar
            assign guitar_samples=0;
            assign guitar_voice_active=0;
            assign guitar_bank_valid=0;
        end
    endgenerate
    voice_mixer_tree #(
        .VOICE_COUNT(VOICE_COUNT),.MIX_HEADROOM_SHIFT(MIX_HEADROOM_SHIFT)
    ) u_mixer(
        .clk(clk),.rst_n(rst_n),.voice_samples(voice_samples_debug),
        .frame_valid(selected_frame_valid),.sample_out(sample_out),
        .sample_valid(sample_valid)
    );
`ifndef SYNTHESIS
    initial begin
        if(!(VOICE_COUNT==1 || VOICE_COUNT==2 || VOICE_COUNT==4 ||
             VOICE_COUNT==8 || VOICE_COUNT==16 || VOICE_COUNT==32))
            $fatal(1,"VOICE_COUNT must be 1/2/4/8/16/32");
        if(!(VOICES_PER_ENGINE==1 || VOICES_PER_ENGINE==2 || VOICES_PER_ENGINE==4))
            $fatal(1,"VOICES_PER_ENGINE must be 1/2/4");
    end
`endif
endmodule
