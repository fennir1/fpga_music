// 功能：独立底鼓、军鼓、闭镲音源，不修改旧音色引擎。
`timescale 1ns/1ps
// Independent 48kHz procedural drums. No samples/audio downloads, no external IO.
// id 0 kick (descending square+triangle-like body), 1 snare, 2 closed hat.
// One tail per kind; different kinds overlap. Same kind retriggers.
// trig is sys_clk-wide; internally latched until sample_ce. Latest velocity wins.
module drum_engine (
    input wire clk, rst_n, sample_ce, enable, panic,
    input wire [2:0] trigger,
    input wire [20:0] velocities,
    output reg signed [15:0] sample_out,
    output reg sample_valid,
    output wire [2:0] active
);
    reg [2:0] pending;
    reg [6:0] vel [0:2];
    reg [15:0] envelope [0:2];
    reg [31:0] phase, increment, lfsr;
    integer j;
    localparam [2:0] IDLE=0, MUL_KICK=1, MUL_SNARE=2, MUL_HAT=3, OUTPUT=4;
    reg [2:0] mix_state;
    reg signed [17:0] kick_q;
    reg snare_sign, hat_sign;
    reg [15:0] env_q [0:2];
    reg signed [17:0] wave_operand;
    reg [15:0] env_operand;
    reg signed [34:0] product;
    reg signed [35:0] sum;
    wire signed [35:0] total = sum + $signed(product);
    wire signed [18:0] scaled = total[35:17];

    assign active={envelope[2]!=0,envelope[1]!=0,envelope[0]!=0};

    always @* begin
        case (mix_state)
            MUL_KICK: begin wave_operand=kick_q; env_operand=env_q[0]; end
            MUL_SNARE: begin
                wave_operand=snare_sign ? 18'sd24000 : -18'sd24000;
                env_operand=env_q[1];
            end
            default: begin
                wave_operand=hat_sign ? 18'sd16000 : -18'sd16000;
                env_operand=env_q[2];
            end
        endcase
    end

    // Each sample snapshots all three voices, then uses one multiplier.
    // At 50 MHz / 48 kHz there are more than 1,000 clocks between samples.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mix_state <= IDLE;
            kick_q <= 0;
            snare_sign <= 0;
            hat_sign <= 0;
            env_q[0] <= 0;
            env_q[1] <= 0;
            env_q[2] <= 0;
            product <= 0;
            sum <= 0;
            sample_out <= 0;
            sample_valid <= 0;
        end else begin
            sample_valid <= 1'b0;
            if (mix_state == MUL_KICK || mix_state == MUL_SNARE || mix_state == MUL_HAT)
                product <= wave_operand * $signed({1'b0,env_operand});
            case (mix_state)
                IDLE: if (sample_ce) begin
                    if (enable && !panic) begin
                        kick_q <= phase[31] ? -$signed({2'b0,phase[30:15]}) :
                                              $signed({2'b0,phase[30:15]});
                        snare_sign <= lfsr[0];
                        hat_sign <= lfsr[0]^lfsr[3];
                        env_q[0] <= envelope[0];
                        env_q[1] <= envelope[1];
                        env_q[2] <= envelope[2];
                        mix_state <= MUL_KICK;
                    end else begin
                        sample_out <= 16'sd0;
                        sample_valid <= 1'b1;
                    end
                end
                MUL_KICK: mix_state <= MUL_SNARE;
                MUL_SNARE: begin
                    sum <= $signed(product);
                    mix_state <= MUL_HAT;
                end
                MUL_HAT: begin
                    sum <= sum + $signed(product);
                    mix_state <= OUTPUT;
                end
                OUTPUT: begin
                    if (scaled > 19'sd32767) sample_out <= 16'sh7fff;
                    else if (scaled < -19'sd32768) sample_out <= 16'sh8000;
                    else sample_out <= scaled[15:0];
                    sample_valid <= 1'b1;
                    mix_state <= IDLE;
                end
                default: mix_state <= IDLE;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pending<=0;
            phase<=0; increment<=32'd13421773; lfsr<=32'h1aceb00c;
            for(j=0;j<3;j=j+1) begin vel[j]<=0; envelope[j]<=0; end
        end else begin
            if(!enable || panic) begin
                pending<=0;
                for(j=0;j<3;j=j+1) envelope[j]<=0;
            end else begin
                pending<=pending|trigger;
                for(j=0;j<3;j=j+1) if(trigger[j]) vel[j]<=velocities[j*7 +:7];
                if(sample_ce) begin
                    pending<=0;
                    lfsr<={lfsr[30:0],lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};
                    phase<=phase+increment;
                    if(increment>32'd4473924) increment<=increment-((increment-32'd4473924)>>9)-1;
                    for(j=0;j<3;j=j+1) begin
                        if(pending[j] || trigger[j]) begin
                            envelope[j]<={2'b0,(trigger[j] ? velocities[j*7 +:7] : vel[j]),7'b0};
                            if(j==0) begin phase<=0; increment<=32'd13421773; end
                        end else if(envelope[j]!=0) begin
                            case(j)
                                0: envelope[j]<=envelope[j]-(envelope[j]>>11)-1;
                                1: envelope[j]<=envelope[j]-(envelope[j]>>9)-1;
                                2: envelope[j]<=envelope[j]-(envelope[j]>>7)-1;
                            endcase
                        end
                    end
                end
            end
        end
    end
endmodule

