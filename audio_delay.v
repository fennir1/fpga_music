`timescale 1ns/1ps
// audio_delay.v -- 可综合单声道回声湿声引擎，Verilog-2001。
// 默认14400个样本，在48kHz下为300ms；不产生采样时钟。
// 推子和干湿混合在effect_control/audio_effects中，本模块只输出湿声。
//
// HISTORY EQUATION (accepted audio sample index n):
//   wet[n] = history[n-D]
//   history[n] = trunc_zero(((256-F)*input[n] + F*wet[n])/256)
// D=DELAY_SAMPLES, F=FEEDBACK_Q8. The convex write mix reserves headroom;
// default F=128 gives an impulse echoes 1/2,1/4,1/8,... at D,2D,3D,... .
// Feedback=0 gives one full-amplitude delayed copy. F is compile-time, 0..192.
// Truncation toward zero makes both positive and negative tails decay to zero.
//
// CLK/STREAM: clk is the fast system clock, normally 50MHz. Inputs synchronous.
// Accept when sample_valid_in && ready && !busy. Output exactly ONE clk later.
// Accepts at most every 2 clk; rejected busy-time samples set sticky overrun.
// Normal 48kHz audio is ~1041/1042 clk apart at 50MHz, leaving ample local time.
// ready means initialization complete/enabled (it may remain high while busy).
// Before accepting data, a producer must test ready && !busy, or meet the gap.
// Invalid/disabled/clearing inputs are ignored, not queued or marked overrun.
//
// LIFECYCLE: reset, clear, or disable invalidate all history. While disabled,
// no RAM access occurs. After enable, one address is zeroed per clk until ready.
// This avoids resetting a whole inferred RAM array. ready rises after exactly D
// clearing writes. No input is accepted on that final clearing-write edge.
// clear is synchronous active-high; holding it high keeps initialization reset.
// clear/disable cancels a pending sample/result and suppresses its RAM write.
// clear or global reset clears overrun; disable alone preserves the fault flag.
// A global reset alone does NOT reset the RAM storage, only its clearing scanner.
//
// INTEGRATION: wet engine only, no dry mix/gain/ADC/button/DAC. Future wrapper:
// enable=(effect_mode==1), clear=(mode_changed && effect_mode==1), feed ready
// to effect_control.effect_ready when delay is selected. Snapshot input dry
// sample and Q8 gains at acceptance, align them to this output-valid one clk
// later. Mask unready wet data, preserve dry flow through init/other modes.
// sample_out holds its last value when invalid (zeroed on clear/disable/reset).
module audio_delay #(
    parameter integer DELAY_SAMPLES = 14400,
    parameter integer FEEDBACK_Q8 = 128
)(
    input wire clk, rst_n,
    input wire enable, clear,
    input wire signed [15:0] sample_in,
    input wire sample_valid_in,
    output reg signed [15:0] sample_out,
    output reg sample_valid_out,
    output wire ready,
    output wire busy,
    output reg overrun
);
    function integer clog2;
        input integer value;
        integer n;
        begin
            n=value-1; clog2=0;
            while(n>0) begin n=n>>1; clog2=clog2+1; end
            if(clog2<1) clog2=1;
        end
    endfunction
    localparam integer ADDR_W=clog2(DELAY_SAMPLES);
    localparam [ADDR_W-1:0] LAST_ADDR=DELAY_SAMPLES-1;
    localparam signed [9:0] INPUT_COEFF=256-FEEDBACK_Q8;
    localparam signed [9:0] FEEDBACK_COEFF=FEEDBACK_Q8;
    reg clearing, processing;
    reg [ADDR_W-1:0] clear_addr, write_ptr;
    reg signed [15:0] input_latched;
    reg [15:0] delay_mem [0:DELAY_SAMPLES-1];
    reg signed [15:0] read_sample;

    assign ready=rst_n && enable && !clear && !clearing;
    assign busy=processing;
    wire accept_sample=sample_valid_in && ready && !processing;

    // Unsigned coefficient magnitudes are explicitly positive signed 10-bit
    // constants; full-width products and an extra sum bit avoid signed overflow.
    wire signed [25:0] input_product=input_latched*INPUT_COEFF;
    wire signed [25:0] feedback_product=read_sample*FEEDBACK_COEFF;
    wire signed [26:0] write_sum=
        {input_product[25],input_product}+{feedback_product[25],feedback_product};
    // For negative values, +255 before arithmetic >>8 implements /256 toward 0.
    wire signed [26:0] trunc_sum=write_sum[26] ? write_sum+27'sd255 : write_sum;
    wire signed [26:0] quantized=trunc_sum >>> 8;

    function [15:0] saturate16;
        input signed [26:0] value;
        begin
            if(value>27'sd32767) saturate16=16'h7fff;
            else if(value < -27'sd32768) saturate16=16'h8000;
            else saturate16=value[15:0];
        end
    endfunction

    wire mem_write=rst_n && enable && !clear && (clearing || processing);
    wire [ADDR_W-1:0] mem_write_addr=clearing ? clear_addr : write_ptr;
    wire [15:0] mem_write_data=clearing ? 16'd0 : saturate16(quantized);
    // No asynchronous reset or whole-array reset here: inferred synchronous RAM.
    // Read and write enables are mutually exclusive during normal operation.
    always @(posedge clk) begin
        if(mem_write) delay_mem[mem_write_addr] <= mem_write_data;
        if(accept_sample) read_sample <= delay_mem[write_ptr];
    end

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            clearing<=1'b1;
            processing<=1'b0;
            clear_addr<=0; write_ptr<=0; input_latched<=0;
            sample_out<=0; sample_valid_out<=1'b0; overrun<=1'b0;
        end else begin
            sample_valid_out<=1'b0;
            if(clear) overrun<=1'b0;
            if(!enable || clear) begin
                clearing<=1'b1;
                processing<=1'b0;
                clear_addr<=0; write_ptr<=0; input_latched<=0;
                sample_out<=0;
            end else if(clearing) begin
                if(clear_addr==LAST_ADDR) begin
                    clearing<=1'b0;
                    clear_addr<=0;
                end else clear_addr<=clear_addr+1'b1;
            end else if(processing) begin
                sample_out<=read_sample;
                sample_valid_out<=1'b1;
                processing<=1'b0;
                if(write_ptr==LAST_ADDR) write_ptr<=0;
                else write_ptr<=write_ptr+1'b1;
                if(sample_valid_in) overrun<=1'b1;
            end else if(accept_sample) begin
                input_latched<=sample_in;
                processing<=1'b1;
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if(DELAY_SAMPLES<1 || DELAY_SAMPLES>65536)
            $fatal(1,"DELAY_SAMPLES must be 1..65536");
        if(FEEDBACK_Q8<0 || FEEDBACK_Q8>192)
            $fatal(1,"FEEDBACK_Q8 must be 0..192");
    end
`endif
endmodule
