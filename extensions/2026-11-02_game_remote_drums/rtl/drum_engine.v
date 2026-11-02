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
    reg signed [17:0] kick_wave, snare_wave, hat_wave;
    reg signed [35:0] mix;
    assign active={envelope[2]!=0,envelope[1]!=0,envelope[0]!=0};
    always @* begin
        // Bipolar triangle; avoids a unipolar/DC kick waveform.
        kick_wave=phase[31] ? -$signed({2'b0,phase[30:15]}) : $signed({2'b0,phase[30:15]});
        snare_wave=lfsr[0] ? 18'sd24000 : -18'sd24000;
        hat_wave=(lfsr[0]^lfsr[3]) ? 18'sd16000 : -18'sd16000;
        mix=(kick_wave*$signed({1'b0,envelope[0]}))+
            (snare_wave*$signed({1'b0,envelope[1]}))+
            (hat_wave*$signed({1'b0,envelope[2]}));
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            pending<=0; sample_out<=0; sample_valid<=0;
            phase<=0; increment<=32'd13421773; lfsr<=32'h1aceb00c;
            for(j=0;j<3;j=j+1) begin vel[j]<=0; envelope[j]<=0; end
        end else begin
            sample_valid<=0;
            if(!enable || panic) begin
                pending<=0; sample_out<=0;
                for(j=0;j<3;j=j+1) envelope[j]<=0;
                if(sample_ce) sample_valid<=1;
            end else begin
                pending<=pending|trigger;
                for(j=0;j<3;j=j+1) if(trigger[j]) vel[j]<=velocities[j*7 +:7];
                if(sample_ce) begin
                    pending<=0; sample_valid<=1;
                    // Divide by 65536 and reserve additional 2x mix headroom.
                    if((mix>>>17)>32767) sample_out<=32767;
                    else if((mix>>>17)<-32768) sample_out<=-32768;
                    else sample_out<=mix>>>17;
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

