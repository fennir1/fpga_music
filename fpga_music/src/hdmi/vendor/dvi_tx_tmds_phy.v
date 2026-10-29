module dvi_tx_tmds_phy(
	
	input				pixel_clock,
	input				ddr_bit_clock,
	input				reset,
	input	[9 : 0]		data,
	output	[1 : 0]		tmds_lane
);
	
	// Async assert, four-stage release on falling PIXEL-clock edges.
	// With the current zero-phase PLL outputs (FCLK = 5 * PCLK), each
	// falling PCLK edge is also a falling FCLK edge in the ideal clock model.
	// Keep reset flops out of the 256.25MHz fabric clock domain. Physical
	// OSER10 reset recovery/removal must still be checked after place & route.
	(* syn_preserve = 1 *) reg [3:0] reset_pipe;
	
	wire dq_tmds;
	
	always@(negedge pixel_clock or posedge reset)begin
		if(reset)reset_pipe <= 4'b1111;
		else reset_pipe <= {reset_pipe[2:0],1'b0};
	end
	
	OSER10 tmds_serdes_inst0 (
		.Q(dq_tmds),
		.D0(data[0]),
		.D1(data[1]),
		.D2(data[2]),
		.D3(data[3]),
		.D4(data[4]),
		.D5(data[5]),
		.D6(data[6]),
		.D7(data[7]),
		.D8(data[8]),
		.D9(data[9]),
		.PCLK(pixel_clock),
		.FCLK(ddr_bit_clock),
		.RESET(reset_pipe[3])
	);
	
	ELVDS_OBUF tmds_bufds_isnt0 (
		.I(dq_tmds),
		.O(tmds_lane[1]),
		.OB(tmds_lane[0])
	);
	
endmodule

