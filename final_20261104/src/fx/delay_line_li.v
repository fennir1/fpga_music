`timescale 1ns/1ps
// ============================================================================
// delay_line_li.v -- circular delay line with linear interpolation.
//
// Verilog-2001, synthesizable.  One write and two adjacent reads per
// sample_en pulse.  The delay is a fixed-point value:
//
//   delay_samples = integer_part * 2^FRAC_W + fractional_part
//
// data_out is registered and has a two-clock read latency.  The module is
// intended for modulated delays (FDN reverb, chorus) where the delay time
// changes slowly and fractional positioning is required.
//
// Reset walks the whole buffer once, writing zero.  The walk is a
// synchronous counter that starts when rst_n is released; it is NOT run
// from the asynchronous reset branch.  Doing the walk asynchronously put
// rst_n combinationally in front of the BSRAM write port, which cost about
// 26 ns at 50 MHz and made Gowin report "both asynchronous set and reset".
//
// The BRAM write port is registered.  write_ptr, the clear counter and the
// incoming sample are all captured one clock before they reach the BSRAM, so
// neither rst_n nor the write-pointer arithmetic appears in the BSRAM
// address/write-enable timing path.
// ============================================================================
module delay_line_li #(
    parameter integer DATA_W            = 16,
    parameter integer MAX_DELAY_SAMPLES = 4096,
    parameter integer ADDR_W            = 12,
    parameter integer FRAC_W            = 4
)(
    input  wire                            clk,
    input  wire                            rst_n,
    input  wire signed [DATA_W-1:0]        data_in,
    output reg  signed [DATA_W-1:0]        data_out,
    input  wire [ADDR_W+FRAC_W-1:0]        delay_samples,
    input  wire                            sample_en
);

    localparam [ADDR_W+FRAC_W-1:0] MAX_DELAY_FIXED =
        (MAX_DELAY_SAMPLES - 2) << FRAC_W;
    localparam [ADDR_W+FRAC_W-1:0] MIN_DELAY_FIXED =
        1 << FRAC_W;

    reg signed [DATA_W-1:0] buffer [0:MAX_DELAY_SAMPLES-1];

    reg [ADDR_W-1:0] write_ptr;
    reg [ADDR_W-1:0] clear_addr;
    reg              clear_busy;
    reg [ADDR_W-1:0] read_ptr0;
    reg [ADDR_W-1:0] read_ptr1;
    reg signed [DATA_W-1:0] ram_out0;
    reg signed [DATA_W-1:0] ram_out1;
    reg signed [DATA_W-1:0] data_in_d;
    reg [ADDR_W-1:0] delay_int_d;
    reg [FRAC_W-1:0] frac_reg;
    reg              read_valid_d;

    // Registered BRAM write port: clear walk, otherwise normal sample write.
    reg [ADDR_W-1:0]        bram_wr_addr;
    reg signed [DATA_W-1:0] bram_wr_data;
    reg                     bram_we;

    wire [ADDR_W+FRAC_W-1:0] delay_limited;
    wire [ADDR_W-1:0]        delay_int;
    wire [FRAC_W-1:0]        delay_frac;

    // WIDTH_OPT_INTERP: PCM16 => 17-bit difference and 22-bit full product.
    localparam integer INTERP_W=DATA_W+FRAC_W+2;
    reg signed [DATA_W-1:0] s0;
    reg signed [DATA_W-1:0] s1;
    reg signed [DATA_W:0] diff;
    reg signed [INTERP_W-1:0] product;
    reg signed [INTERP_W-1:0] interpolated;

    // The clear walk owns the write port, so the sample pipeline is idle
    // until the buffer has been zeroed.
    wire sample_en_i = sample_en && !clear_busy;

    assign delay_limited =
        (delay_samples < MIN_DELAY_FIXED) ? MIN_DELAY_FIXED :
        (delay_samples > MAX_DELAY_FIXED) ? MAX_DELAY_FIXED :
        delay_samples;

    assign delay_int  = delay_limited[ADDR_W+FRAC_W-1:FRAC_W];
    assign delay_frac = delay_limited[FRAC_W-1:0];

    // ------------------------------------------------------------------
    // Read addresses
    // ------------------------------------------------------------------
    // WIDTH_OPT_ADDRESS: power-of-two buffers use one ADDR_W-bit subtractor.
    generate if(MAX_DELAY_SAMPLES == (2**ADDR_W)) begin : g_pow2_address
        always @* begin
            read_ptr0 = write_ptr-delay_int; // intentional modulo 2^ADDR_W
            read_ptr1 = read_ptr0+1'b1;
        end
    end else begin : g_general_address
        localparam [ADDR_W:0] BUFFER_SIZE=MAX_DELAY_SAMPLES;
        reg [ADDR_W:0] wrapped_address;
        always @* begin
            wrapped_address = {1'b0,write_ptr}+BUFFER_SIZE-{1'b0,delay_int};
            if(write_ptr>=delay_int) read_ptr0=write_ptr-delay_int;
            else read_ptr0=wrapped_address[ADDR_W-1:0];
            if(read_ptr0==MAX_DELAY_SAMPLES-1) read_ptr1=0;
            else read_ptr1=read_ptr0+1'b1;
        end
    end endgenerate

    // ------------------------------------------------------------------
    // Write port: registered clear walk / sample write
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bram_wr_addr <= {ADDR_W{1'b0}};
            bram_wr_data <= {DATA_W{1'b0}};
            bram_we      <= 1'b1;
        end else if (clear_busy) begin
            bram_wr_addr <= clear_addr;
            bram_wr_data <= {DATA_W{1'b0}};
            bram_we      <= 1'b1;
        end else begin
            bram_wr_addr <= write_ptr;
            bram_wr_data <= data_in;
            bram_we      <= sample_en;
        end
    end

    always @(posedge clk) begin
        if (bram_we)
            buffer[bram_wr_addr] <= bram_wr_data;
    end

    // ------------------------------------------------------------------
    // Read port and pointer management
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (sample_en_i) begin
            ram_out0   <= buffer[read_ptr0];
            ram_out1   <= buffer[read_ptr1];
            data_in_d  <= data_in;
            delay_int_d <= delay_int;
            frac_reg   <= delay_frac;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_ptr    <= {ADDR_W{1'b0}};
            read_valid_d <= 1'b0;
            clear_addr   <= {ADDR_W{1'b0}};
            clear_busy   <= 1'b1;
        end else if (clear_busy) begin
            // Synchronous clear walk: one address per clock.  The counter
            // only ever moves on a clock edge, so its reset value is a
            // constant and no asynchronous set/reset conflict is inferred.
            clear_addr <= clear_addr + 1'b1;
            read_valid_d <= 1'b0;
            if (clear_addr == MAX_DELAY_SAMPLES - 1)
                clear_busy <= 1'b0;
        end else begin
            read_valid_d <= sample_en_i;

            if (sample_en_i) begin
                if (write_ptr == MAX_DELAY_SAMPLES - 1)
                    write_ptr <= {ADDR_W{1'b0}};
                else
                    write_ptr <= write_ptr + 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Linear interpolation:
    //   out = s0 + frac * (s1 - s0)
    //
    // For an integer delay of one sample, s1 is the current input (not yet
    // written into the buffer), so it is taken from the registered input.
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out <= {DATA_W{1'b0}};
        end else if (read_valid_d) begin
            s0 = ram_out0;
            if (delay_int_d == 1)
                s1 = data_in_d;
            else
                s1 = ram_out1;

            diff         = s1 - s0;
            product      = diff * $signed({1'b0, frac_reg});
            interpolated = (s0 <<< FRAC_W) + product;
            data_out     <= interpolated[DATA_W+FRAC_W-1:FRAC_W];
        end
    end

`ifndef SYNTHESIS
    initial if(DATA_W<2 || FRAC_W<1 || MAX_DELAY_SAMPLES<4 ||
               MAX_DELAY_SAMPLES>2**ADDR_W)
        $fatal(1,"Invalid delay line dimensions");
`endif
endmodule

