`timescale 1ns/1ps
// Existing seven-mode bell model, with parallel ROM/multiply lanes and the
// common pipelined adder tree. Frequencies, envelopes, noise and gain unchanged.
// PARALLEL_PARTIALS=1: 7 sine_rom instances / 7 modal multipliers in parallel.
// PARALLEL_PARTIALS=0: 1 streamed sine_rom/multiplier, same samples, +6 cycles.
// Noise multiplication runs independently in both configurations.
module bell_voice #(
    parameter integer SAMPLE_HZ=48000,
    parameter [15:0] GAIN_Q15=16'd8192,
    parameter integer PARALLEL_PARTIALS=1,
    parameter integer SELF_TEST_ON_BOOT=0
) (
    input wire clk,rst_n,sample_ce,trigger,
    output reg signed [15:0] sample,
    output wire active,
    output reg sample_valid,
    output reg overrun,
    output reg [15:0] trigger_count
);
    function [31:0] phase_step;
        input integer i;
        begin
            case(i)
                0:phase_step=32'd4384446;
                1:phase_step=32'd8768892;
                2:phase_step=32'd10434981;
                3:phase_step=32'd13153337;
                4:phase_step=32'd17537783;
                5:phase_step=32'd22009918;
                default:phase_step=32'd26394364;
            endcase
        end
    endfunction
    function [31:0] initial_env;
        input integer i;
        begin
            case(i)
                0:initial_env=32'd1717986918;
                1:initial_env=32'd2362232013;
                2:initial_env=32'd1288490189;
                3:initial_env=32'd944892805;
                4:initial_env=32'd1503238554;
                5:initial_env=32'd644245094;
                default:initial_env=32'd429496730;
            endcase
        end
    endfunction
    function integer decay_shift;
        input integer i;
        begin
            case(i)
                0:decay_shift=16;
                1:decay_shift=15;
                2,3,4:decay_shift=14;
                default:decay_shift=13;
            endcase
        end
    endfunction
    localparam [31:0] ENV_NOISE=32'd515396076;
    reg [31:0] phase[0:6];
    reg [31:0] env[0:6];
    reg [31:0] noise_env,noise_lfsr;
    reg pending,busy,launch_d;
    wire accept_frame=sample_ce && !busy;
    wire restart_frame=pending || trigger;
    wire [7:0] active_bits;
    genvar a;
    generate for(a=0;a<7;a=a+1) begin:g_active
        assign active_bits[a]=|env[a][31:16];
    end endgenerate
    assign active_bits[7]=|noise_env[31:16];
    assign active=|active_bits;

    wire [111:0] modal_terms;
    wire terms_valid;
    generate if(PARALLEL_PARTIALS!=0) begin:g_parallel
        wire [6:0] rom_valid;
        reg product_valid,term_valid;
        assign terms_valid=term_valid;
        always @(posedge clk or negedge rst_n) begin
            if(!rst_n) begin product_valid<=0;term_valid<=0;end
            else begin product_valid<=&rom_valid;term_valid<=product_valid;end
        end
        genvar m;
        for(m=0;m<7;m=m+1) begin:g_mode
            wire signed [15:0] sine_value;
            reg signed [32:0] product_reg;
            reg signed [15:0] term_reg;
            sine_rom u_sine(
                .clk(clk),.rst_n(rst_n),.sample_ce(launch_d),
                .phase(phase[m]),.sample_out(sine_value),.sample_valid(rom_valid[m])
            );
            always @(posedge clk or negedge rst_n) begin
                if(!rst_n) begin product_reg<=0;term_reg<=0;end
                else begin
                    if(rom_valid[m])
                        product_reg<=sine_value*$signed({1'b0,env[m][31:16]});
                    if(product_valid) term_reg<=$signed(product_reg[31:16]);
                end
            end
            assign modal_terms[m*16 +:16]=term_reg;
        end
    end else begin:g_streamed
        reg [3:0] issue_count;
        reg [2:0] rom_tag,product_tag;
        wire rom_fire=busy && (issue_count<7);
        wire [2:0] safe_index=(issue_count<7)?issue_count[2:0]:3'd0;
        wire signed [15:0] sine_value;
        wire rom_valid;
        reg signed [32:0] product_reg;
        reg product_valid,term_valid;
        reg [111:0] term_regs;
        sine_rom u_sine(
            .clk(clk),.rst_n(rst_n),.sample_ce(rom_fire),
            .phase(phase[safe_index]),.sample_out(sine_value),.sample_valid(rom_valid)
        );
        assign modal_terms=term_regs;
        assign terms_valid=term_valid;
        always @(posedge clk or negedge rst_n) begin
            if(!rst_n) begin
                issue_count<=7;rom_tag<=0;product_tag<=0;product_reg<=0;
                product_valid<=0;term_valid<=0;term_regs<=0;
            end else begin
                term_valid<=0;product_valid<=rom_valid;
                if(accept_frame) issue_count<=0;
                else if(rom_fire) begin
                    issue_count<=issue_count+1'b1;rom_tag<=safe_index;
                end
                if(rom_valid) begin
                    product_reg<=sine_value*$signed({1'b0,env[rom_tag][31:16]});
                    product_tag<=rom_tag;
                end
                if(product_valid) begin
                    term_regs[product_tag*16 +:16]<=$signed(product_reg[31:16]);
                    if(product_tag==6) term_valid<=1'b1;
                end
            end
        end
    end endgenerate

    // Noise is an independent parallel lane. Its result is ready with mode 0.
    reg [1:0] noise_launch;
    reg noise_product_valid;
    reg signed [32:0] noise_product_reg;
    reg signed [15:0] noise_term_reg;
    wire signed [15:0] noise_value=$signed(noise_lfsr[15:0]);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            noise_launch<=0;noise_product_valid<=0;
            noise_product_reg<=0;noise_term_reg<=0;
        end else begin
            noise_launch<={noise_launch[0],accept_frame};
            noise_product_valid<=noise_launch[1];
            if(noise_launch[1])
                noise_product_reg<=noise_value*$signed({1'b0,noise_env[31:16]});
            if(noise_product_valid) noise_term_reg<=$signed(noise_product_reg[31:16]);
        end
    end
    wire [127:0] all_terms={noise_term_reg,modal_terms};
    wire signed [18:0] sum_wide;
    wire sum_valid;
    voice_mixer_tree #(.VOICE_COUNT(8),.MIX_HEADROOM_SHIFT(0)) u_mode_sum(
        .clk(clk),.rst_n(rst_n),.voice_samples(all_terms),.frame_valid(terms_valid),
        .sample_out(),.sample_valid(sum_valid),.sum_out(sum_wide)
    );
    reg signed [35:0] scaled_reg;
    reg scaled_valid;
    wire signed [20:0] shaped=$signed(scaled_reg[35:15]);
    integer i;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            for(i=0;i<7;i=i+1) begin phase[i]<=0;env[i]<=0;end
            noise_env<=0;noise_lfsr<=32'h1ACEB00C;
            pending<=(SELF_TEST_ON_BOOT!=0);busy<=0;launch_d<=0;
            scaled_reg<=0;scaled_valid<=0;sample<=0;sample_valid<=0;
            overrun<=0;trigger_count<=0;
        end else begin
            launch_d<=accept_frame;
            sample_valid<=scaled_valid;
            scaled_valid<=sum_valid;
            if(trigger) pending<=1'b1;
            if(sample_ce && busy) overrun<=1'b1;
            if(accept_frame) begin
                busy<=1'b1;
                if(restart_frame) begin
                    pending<=0;trigger_count<=trigger_count+1'b1;
                    for(i=0;i<7;i=i+1) begin phase[i]<=0;env[i]<=initial_env(i);end
                    noise_env<=ENV_NOISE;noise_lfsr<=32'h1ACEB00C;
                end else begin
                    for(i=0;i<7;i=i+1) phase[i]<=phase[i]+phase_step(i);
                end
            end
            if(sum_valid) scaled_reg<=sum_wide*$signed({1'b0,GAIN_Q15});
            if(scaled_valid) begin
                if(shaped>21'sd32767) sample<=16'sh7fff;
                else if(shaped < -21'sd32768) sample<=16'sh8000;
                else sample<=shaped[15:0];
                for(i=0;i<7;i=i+1) env[i]<=env[i]-(env[i]>>decay_shift(i));
                noise_env<=noise_env-(noise_env>>11);
                noise_lfsr<={noise_lfsr[30:0],noise_lfsr[31]^noise_lfsr[21]^noise_lfsr[1]^noise_lfsr[0]};
                busy<=1'b0;
            end
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(SAMPLE_HZ!=48000) $fatal(1,"Existing bell increments require 48000 Hz");
        if(!(PARALLEL_PARTIALS==0 || PARALLEL_PARTIALS==1))
            $fatal(1,"PARALLEL_PARTIALS must be 0 or 1");
    end
`endif
endmodule
