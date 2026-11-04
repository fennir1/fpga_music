`timescale 1ns/1ps
// Extracted from poly_instrument_engine: one registered addition per level.
// All input slices belong to ONE audio frame. Inactive voices must be zero.
module voice_mixer_tree #(
    parameter integer VOICE_COUNT = 32,
    parameter integer MIX_HEADROOM_SHIFT = 2
) (
    input wire clk,
    input wire rst_n,
    input wire [VOICE_COUNT*16-1:0] voice_samples,
    input wire frame_valid,
    output wire signed [15:0] sample_out,
    output wire sample_valid,
    // Optional wide result, same valid/latency as sample_out. Existing named
    // port instantiations remain compatible. With SHIFT=0 this is the exact sum.
    output wire signed [16+$clog2(VOICE_COUNT)-1:0] sum_out
);
    function integer clog2;
        input integer value;
        integer v;
        begin
            v=value-1; clog2=0;
            while(v>0) begin v=v>>1; clog2=clog2+1; end
        end
    endfunction
    localparam integer LEVELS=clog2(VOICE_COUNT);
    localparam integer SUM_WIDTH=16+LEVELS;
    wire [LEVELS:0] valid_stage;
    wire signed [SUM_WIDTH-1:0] tree_data [1:2*VOICE_COUNT];
    assign valid_stage[0]=frame_valid;
    genvar v,level,node;
    generate
        for(v=0;v<VOICE_COUNT;v=v+1) begin:g_leaf
            wire signed [15:0] voice_sample=voice_samples[v*16 +:16];
            assign tree_data[VOICE_COUNT+v]=
                {{LEVELS{voice_sample[15]}},voice_sample};
        end
        for(level=0;level<LEVELS;level=level+1) begin:g_level
            reg valid_reg;
            always @(posedge clk or negedge rst_n) begin
                if(!rst_n) valid_reg<=1'b0;
                else valid_reg<=valid_stage[level];
            end
            assign valid_stage[level+1]=valid_reg;
            for(node=(VOICE_COUNT>>(level+1));
                node<(VOICE_COUNT>>level);node=node+1) begin:g_node
                reg signed [SUM_WIDTH-1:0] sum_reg;
                always @(posedge clk or negedge rst_n) begin
                    if(!rst_n) sum_reg<={SUM_WIDTH{1'b0}};
                    else if(valid_stage[level])
                        sum_reg<=tree_data[2*node]+tree_data[2*node+1];
                end
                assign tree_data[node]=sum_reg;
            end
        end
    endgenerate
    wire signed [SUM_WIDTH-1:0] mix_scaled=
        $signed(tree_data[1]) >>> MIX_HEADROOM_SHIFT;
    reg signed [15:0] mix_sample_reg;
    reg signed [SUM_WIDTH-1:0] wide_sum_reg;
    reg mix_valid_reg;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            mix_sample_reg<=16'sd0; mix_valid_reg<=1'b0; wide_sum_reg<=0;
        end
        else begin
            mix_valid_reg<=valid_stage[LEVELS];
            if(valid_stage[LEVELS]) begin
                wide_sum_reg<=mix_scaled;
                if(mix_scaled>32'sd32767) mix_sample_reg<=16'sh7fff;
                else if(mix_scaled < -32'sd32768) mix_sample_reg<=16'sh8000;
                else mix_sample_reg<=mix_scaled[15:0];
            end
        end
    end
    assign sample_out=mix_sample_reg;
    assign sample_valid=mix_valid_reg;
    assign sum_out=wide_sum_reg;
`ifndef SYNTHESIS
    initial begin
        if(VOICE_COUNT<1 || VOICE_COUNT>32 || (VOICE_COUNT&(VOICE_COUNT-1))!=0)
            $fatal(1,"VOICE_COUNT must be 1/2/4/8/16/32");
        if(MIX_HEADROOM_SHIFT<0) $fatal(1,"Invalid MIX_HEADROOM_SHIFT");
    end
`endif
endmodule
