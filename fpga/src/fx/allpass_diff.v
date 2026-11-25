`timescale 1ns/1ps
// ============================================================================
// allpass_diff.v -- one Schroeder allpass stage used as an input diffuser.
//
//   v[n] = x[n] + g * v[n-D]
//   y[n] = v[n-D] - g * v[n]
//
// The delay line has a two-clock read pipeline, so the stage computes v[n]
// and y[n] after the read data is available.  v[n] is written back on the
// next sample_en, which makes the effective loop delay D+1 samples.  That
// extra sample is harmless for diffusion.
//
// The allpass magnitude response is flat; only the phase is smeared.  Two
// stages in series per channel turn the sparse FDN injection into a dense,
// natural-sounding onset.
// ============================================================================
module allpass_diff #(
    parameter integer DATA_W            = 16,
    parameter integer MAX_DELAY_SAMPLES = 512,
    parameter integer ADDR_W            = 9,
    parameter integer FRAC_W            = 4,
    parameter integer DELAY_SAMPLES     = 142,
    parameter integer G_Q8              = 128
)(
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_en,
    input  wire signed [DATA_W-1:0]     data_in,
    output reg  signed [DATA_W-1:0]     data_out
);

    localparam [ADDR_W+FRAC_W-1:0] DELAY_FIXED = DELAY_SAMPLES << FRAC_W;

    reg signed [DATA_W-1:0] v_hold;
    reg signed [DATA_W-1:0] x_hold;
    reg [2:0]               proc_pipe;

    wire signed [DATA_W-1:0] dl_out;
    wire                     proc_valid;
    wire signed [31:0]       v_new;
    wire signed [31:0]       y_new;

    assign proc_valid = proc_pipe[2];

    delay_line_li #(
        .DATA_W(DATA_W),
        .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W),
        .FRAC_W(FRAC_W)
    ) u_delay (
        .clk(clk),
        .rst_n(rst_n),
        .data_in(v_hold),
        .data_out(dl_out),
        .delay_samples(DELAY_FIXED),
        .sample_en(sample_en)
    );

    // v_new = x + g * v_d,  y = v_d - g * v_new
    assign v_new = $signed(x_hold) + (($signed(dl_out) * $signed(G_Q8)) >>> 8);
    assign y_new = $signed(dl_out) - (($signed(v_new) * $signed(G_Q8)) >>> 8);

    function signed [DATA_W-1:0] sat_data;
        input signed [31:0] v;
        begin
            if (v > 32'sd32767)
                sat_data = 16'sd32767;
            else if (v < -32'sd32768)
                sat_data = -16'sd32768;
            else
                sat_data = v[DATA_W-1:0];
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            proc_pipe <= 3'd0;
        else
            proc_pipe <= {proc_pipe[1:0], sample_en};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_hold   <= {DATA_W{1'b0}};
            x_hold   <= {DATA_W{1'b0}};
            data_out <= {DATA_W{1'b0}};
        end else begin
            if (sample_en)
                x_hold <= data_in;

            if (proc_valid) begin
                v_hold   <= sat_data(v_new);
                data_out <= sat_data(y_new);
            end
        end
    end

endmodule

