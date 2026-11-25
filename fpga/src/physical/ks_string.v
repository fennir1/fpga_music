`timescale 1ns/1ps
// Karplus-Strong: one shared signed 18x16 multiplier per string.
// Original states, capture edges and arithmetic truncation points are preserved.
// At 50 MHz allow >= 16 clocks between sample_ce pulses; actual audio uses
// >=1041. Delay RAM is not reset; note_on fills every used cell before reading.
module ks_string #(
    parameter integer DEPTH=1024,
    parameter integer ADDR_W=10,
    parameter integer FRAC_BITS=10,
    parameter [15:0] ATTEN_DECAY=16'd656,
    parameter [15:0] ATTEN_RELEASE=16'd5572,
    parameter integer EXC_LP_SHIFT=1,
    parameter integer EXC_GAIN_Q8=142,
    parameter [15:0] LFSR_SEED=16'hACE1,
    parameter integer QUIET_LIMIT=4096,
    parameter integer QUIET_LEVEL=8
) (
    input wire clk,rst_n,sample_ce,note_on,note_off,
    input wire [ADDR_W-1:0] delay_int,
    input wire [FRAC_BITS-1:0] delay_frac,
    input wire [6:0] velocity,
    output reg signed [15:0] sample_out,
    output reg sample_valid,
    output wire active
);
    localparam integer QUIET_W=13;
    localparam [3:0] S_IDLE=0,S_RD0=1,S_RD1=2,S_INTERP_MUL=3,
        S_INTERP_ADD=4,S_LP=5,S_ATT_MUL=6,S_ATT_ADD=7,S_ATT_SUB=8,
        S_WR=9,S_QUIET=10,S_EXC_MUL=11,S_EXC_WR=12;
    reg signed [15:0] mem[0:DEPTH-1] /* synthesis syn_ramstyle="block_ram" */;
    reg [ADDR_W-1:0] raddr;
    reg signed [15:0] rdata;
    always @(posedge clk) rdata<=mem[raddr];

    reg [3:0] state;
    reg [ADDR_W-1:0] ptr,n_reg,fill_left;
    reg [FRAC_BITS-1:0] frac_reg;
    reg [14:0] att_res;
    reg [7:0] amp_reg;
    reg signed [15:0] x_prev,exc_lp,a_data;
    reg [15:0] lfsr;
    reg damping_r,active_r;
    reg [QUIET_W-1:0] quiet_cnt;
    assign active=active_r;

    reg signed [31:0] interp_prod_reg,att_prod_reg,att_sum_reg;
    reg signed [15:0] x_reg,lp_reg,lp_out_reg,exc_val_reg;
    reg [15:0] atten_frame;

    wire lfsr_bit=lfsr[0]^lfsr[2]^lfsr[3]^lfsr[5];
    wire [15:0] lfsr_next={lfsr_bit,lfsr[15:1]};
    wire signed [15:0] noise_s=$signed(lfsr_next^16'h8000);
    wire signed [16:0] noise_w={noise_s[15],noise_s};
    wire signed [16:0] exc_lp_w={exc_lp[15],exc_lp};
    wire signed [16:0] exc_next=exc_lp_w+((noise_w-exc_lp_w)>>>EXC_LP_SHIFT);
    wire signed [16:0] delta_a={a_data[15],a_data};
    wire signed [16:0] delta_b={rdata[15],rdata};
    wire signed [17:0] delta=delta_b-delta_a;
    wire signed [16:0] x_wide=delta_a+(interp_prod_reg>>>FRAC_BITS);
    wire signed [16:0] lp_sum={x_reg[15],x_reg}+{x_prev[15],x_prev};
    wire signed [31:0] att_sum=att_prod_reg+$signed({1'b0,att_res});
    wire signed [15:0] lp_out=lp_reg-att_sum_reg[30:15];
    wire [ADDR_W:0] ptr_inc={1'b0,ptr}+1'b1;
    wire wrap=(ptr_inc>={1'b0,n_reg});
    wire is_quiet=(lp_out_reg<QUIET_LEVEL)&&(lp_out_reg > -QUIET_LEVEL);

    // These operations are captured in mutually exclusive FSM states.
    // Select operands BEFORE the only variable multiply so synthesis does not
    // build three independent multipliers followed by an output selector.
    // A covers the original signed 18-bit interpolation difference.
    // B covers signed attenuation16 and zero-extended fraction/amp values.
    reg signed [17:0] shared_mul_a;
    reg signed [15:0] shared_mul_b;
    always @* begin
        shared_mul_a=18'sd0;
        shared_mul_b=16'sd0;
        case(state)
            S_EXC_MUL: begin
                // exc_lp already holds exc_next16 on this capture edge.
                shared_mul_a={{2{exc_lp[15]}},exc_lp};
                shared_mul_b={8'd0,amp_reg};
            end
            S_INTERP_MUL: begin
                shared_mul_a=delta;
                shared_mul_b={{(16-FRAC_BITS){1'b0}},frac_reg};
            end
            S_ATT_MUL: begin
                shared_mul_a={{2{lp_reg[15]}},lp_reg};
                // Preserve the original $signed(atten_frame), including bit15.
                shared_mul_b=$signed(atten_frame);
            end
            default: begin end
        endcase
    end
    wire signed [33:0] shared_product_full /* synthesis syn_dspstyle="dsp" */;
    assign shared_product_full=shared_mul_a*shared_mul_b;
    // The original three products were signed 32-bit wires. Truncate BEFORE
    // their shifts/additions, exactly as the old RTL did.
    wire signed [31:0] shared_product=shared_product_full[31:0];

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=S_IDLE; ptr<=0; raddr<=0; n_reg<=0; frac_reg<=0;
            att_res<=0; amp_reg<=0; fill_left<=0; x_prev<=0; exc_lp<=0;
            a_data<=0; lfsr<=LFSR_SEED; damping_r<=0; active_r<=0;
            quiet_cnt<=0; sample_out<=0; sample_valid<=0;
            interp_prod_reg<=0; x_reg<=0; lp_reg<=0; atten_frame<=0;
            att_prod_reg<=0; att_sum_reg<=0; lp_out_reg<=0; exc_val_reg<=0;
        end else begin
            sample_valid<=1'b0;
            // Retrigger cancels every pending pipeline write of the old note.
            if(note_on) begin
                state<=S_IDLE; ptr<=0; n_reg<=delay_int; frac_reg<=delay_frac;
                att_res<=0; amp_reg<=(velocity*EXC_GAIN_Q8)>>7;
                fill_left<=delay_int; x_prev<=0; exc_lp<=0;
                damping_r<=0; active_r<=1; quiet_cnt<=0;
            end else begin
                if(note_off && active_r) damping_r<=1'b1;
                case(state)
                    S_IDLE: if(active_r && sample_ce) begin
                        if(fill_left!=0) begin
                            lfsr<=lfsr_next;
                            exc_lp<=exc_next[15:0];
                            state<=S_EXC_MUL;
                        end else begin raddr<=ptr; state<=S_RD0; end
                    end
                    S_EXC_MUL: begin
                        exc_val_reg<=shared_product>>>8;
                        state<=S_EXC_WR;
                    end
                    S_EXC_WR: begin
                        mem[ptr]<=exc_val_reg;
                        ptr<=(fill_left==1)?{ADDR_W{1'b0}}:ptr+1'b1;
                        fill_left<=fill_left-1'b1;
                        sample_out<=exc_val_reg; sample_valid<=1'b1;
                        state<=S_IDLE;
                    end
                    S_RD0: begin
                        raddr<=wrap?{ADDR_W{1'b0}}:ptr+1'b1;
                        state<=S_RD1;
                    end
                    S_RD1: begin a_data<=rdata; state<=S_INTERP_MUL; end
                    S_INTERP_MUL: begin
                        interp_prod_reg<=shared_product;
                        // Same attenuation decision edge as the old S_WR.
                        atten_frame<=damping_r?ATTEN_RELEASE:ATTEN_DECAY;
                        state<=S_INTERP_ADD;
                    end
                    S_INTERP_ADD: begin x_reg<=x_wide[15:0]; state<=S_LP; end
                    S_LP: begin lp_reg<=lp_sum>>>1; state<=S_ATT_MUL; end
                    S_ATT_MUL: begin att_prod_reg<=shared_product; state<=S_ATT_ADD; end
                    S_ATT_ADD: begin att_sum_reg<=att_sum; state<=S_ATT_SUB; end
                    S_ATT_SUB: begin lp_out_reg<=lp_out; state<=S_WR; end
                    S_WR: begin
                        mem[ptr]<=lp_out_reg;
                        ptr<=wrap?{ADDR_W{1'b0}}:ptr+1'b1;
                        x_prev<=x_reg; att_res<=att_sum_reg[14:0];
                        sample_out<=lp_out_reg; sample_valid<=1'b1;
                        state<=S_QUIET;
                    end
                    S_QUIET: begin
                        if(!is_quiet) quiet_cnt<=0;
                        else if(quiet_cnt==QUIET_LIMIT) active_r<=1'b0;
                        else quiet_cnt<=quiet_cnt+1'b1;
                        state<=S_IDLE;
                    end
                    default: state<=S_IDLE;
                endcase
            end
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(DEPTH<2 || DEPTH>(2**ADDR_W) || FRAC_BITS<1 || FRAC_BITS>14)
            $fatal(1,"Invalid KS RAM/fraction parameters");
        if(QUIET_LIMIT<0 || QUIET_LIMIT>8191) $fatal(1,"QUIET_LIMIT exceeds counter");
    end
`endif
endmodule

