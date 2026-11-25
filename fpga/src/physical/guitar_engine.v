`timescale 1ns/1ps
// Existing note queue/table and KS strings, with a complete per-voice frame.
// In the integrated engine LOCAL_MIX_ENABLE=0: no group mixer is instantiated.
// The single shared VOICE_COUNT-way mixer combines all selected voice samples.
module guitar_engine #(
    parameter integer STRINGS=8,
    parameter integer ADDR_W=10,
    parameter integer FRAC_BITS=10,
    parameter integer MIX_SHIFT=1,
    parameter integer LOCAL_MIX_ENABLE=1
) (
    input wire clk,rst_n,sample_ce,
    input wire [STRINGS-1:0] voice_gate,voice_trigger,
    input wire [STRINGS*7-1:0] voice_notes,voice_velocities,
    output wire signed [15:0] sample_out,
    output wire sample_valid,
    output wire [STRINGS-1:0] string_active,
    output reg [STRINGS*16-1:0] voice_samples,
    output reg voice_frame_valid
);
    reg [6:0] look_note;
    wire [9:0] tbl_int,tbl_frac;
    note_to_delay u_delay_table(
        .note_id(look_note),.delay_int(tbl_int),.delay_frac(tbl_frac)
    );
    reg [STRINGS-1:0] pending,start_bus,off_bus,gate_prev;
    reg [6:0] pend_note[0:STRINGS-1];
    reg [6:0] pend_vel[0:STRINGS-1];
    reg [2:0] cur;
    reg busy;
    reg [6:0] vel_cur;
    reg [2:0] idx_sel;
    reg idx_ok;
    integer p,j;
    always @* begin
        idx_sel=0; idx_ok=0;
        for(p=STRINGS-1;p>=0;p=p-1) begin
            if(pending[p]) begin idx_sel=p[2:0]; idx_ok=1'b1; end
        end
    end
    wire signed [15:0] str_sample[0:STRINGS-1];
    wire [STRINGS-1:0] str_valid;
    genvar gi;
    generate for(gi=0;gi<STRINGS;gi=gi+1) begin:g_str
        ks_string #(.ADDR_W(ADDR_W),.FRAC_BITS(FRAC_BITS)) u_str(
            .clk(clk),.rst_n(rst_n),.sample_ce(sample_ce),
            .note_on(start_bus[gi]),.note_off(off_bus[gi]),
            .delay_int(tbl_int),.delay_frac(tbl_frac),.velocity(vel_cur),
            .sample_out(str_sample[gi]),.sample_valid(str_valid[gi]),
            .active(string_active[gi])
        );
    end endgenerate
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pending<=0; start_bus<=0; off_bus<=0; look_note<=7'd60;
            cur<=0; busy<=0; vel_cur<=0; gate_prev<=0;
            for(j=0;j<STRINGS;j=j+1) begin pend_note[j]<=0; pend_vel[j]<=0; end
        end else begin
            start_bus<=0;
            off_bus<=gate_prev & ~voice_gate;
            gate_prev<=voice_gate;
            if(!busy) begin
                if(idx_ok) begin
                    look_note<=pend_note[idx_sel]; vel_cur<=pend_vel[idx_sel];
                    cur<=idx_sel; busy<=1'b1;
                end
            end else begin
                start_bus[cur]<=1'b1; pending[cur]<=1'b0; busy<=1'b0;
            end
            // A fresh trigger wins over clearing a just-serviced request.
            for(j=0;j<STRINGS;j=j+1) begin
                if(voice_trigger[j]) begin
                    pend_note[j]<=voice_notes[j*7 +:7];
                    pend_vel[j]<=voice_velocities[j*7 +:7];
                    pending[j]<=1'b1;
                end
            end
        end
    end

    // The longest KS path emits at sample_ce+9; its valid is collected at +10.
    // Register the capture-start control locally: shared-engine busy/state
    // decode must not drive the wide voice_samples register's CE directly.
    // KS sample_ce itself is unchanged, so note/KS arithmetic timing is kept.
    // Publish at +17, with zero for every inactive/aborted voice in THIS frame.
    // Integrated poly engine still selects this frame on the much later synth
    // completion edge. Standalone local-mixer output moves by one clk only.
    // Complete frames are emitted even when all strings are inactive.
    localparam [4:0] CAPTURE_LAST=5'd15;
    reg [4:0] capture_count;
    reg capturing;
    (* syn_preserve = 1 *) reg capture_start_q;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) capture_start_q<=1'b0;
        else capture_start_q<=sample_ce;
    end
    integer k;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            capture_count<=0; capturing<=0;
            voice_samples<=0; voice_frame_valid<=0;
        end else begin
            voice_frame_valid<=1'b0;
            if(capture_start_q) begin
                voice_samples<=0; capture_count<=0; capturing<=1'b1;
            end else if(capturing) begin
                for(k=0;k<STRINGS;k=k+1)
                    if(str_valid[k]) voice_samples[k*16 +:16]<=str_sample[k];
                if(capture_count==CAPTURE_LAST) begin
                    voice_frame_valid<=1'b1; capturing<=1'b0;
                end else capture_count<=capture_count+1'b1;
            end
        end
    end
    generate if(LOCAL_MIX_ENABLE!=0) begin:g_compat_mixer
        // Standalone backward-compatible mixed output, using the SAME module.
        voice_mixer_tree #(.VOICE_COUNT(STRINGS),.MIX_HEADROOM_SHIFT(MIX_SHIFT)) u_mix(
            .clk(clk),.rst_n(rst_n),.voice_samples(voice_samples),
            .frame_valid(voice_frame_valid),.sample_out(sample_out),
            .sample_valid(sample_valid)
        );
    end else begin:g_no_local_mixer
        assign sample_out=16'sd0;
        assign sample_valid=1'b0;
    end endgenerate
`ifndef SYNTHESIS
    initial begin
        if(!(STRINGS==1 || STRINGS==2 || STRINGS==4 || STRINGS==8))
            $fatal(1,"STRINGS must be 1/2/4/8");
        if(ADDR_W!=10 || FRAC_BITS!=10)
            $fatal(1,"The existing note_to_delay table uses 10-bit integer/fraction fields");
    end
`endif
endmodule
