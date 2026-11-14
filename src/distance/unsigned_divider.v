`timescale 1ns/1ps
// Restoring unsigned divider: WIDTH cycles, one compare/subtract per clock.
module unsigned_divider #(parameter integer WIDTH=20,DIVISOR=58)(
    input wire clk,rst_n,start,input wire [WIDTH-1:0] numerator,
    output reg busy,done,output reg [WIDTH-1:0] quotient
);
    // WIDTH_OPT_DIV: remainder is always smaller than the constant divisor.
    localparam integer RW=DIVISOR>1 ? $clog2(DIVISOR) : 1;
    localparam integer CW=WIDTH>1 ? $clog2(WIDTH) : 1;
    localparam [RW:0] DIV_CODE=DIVISOR;
    reg [WIDTH-1:0] work;
    reg [RW-1:0] remainder;
    reg [CW-1:0] count;
    wire [RW:0] shifted={remainder,work[WIDTH-1]};
    wire subtract_now=shifted>=DIV_CODE;
    wire [RW:0] difference=shifted-DIV_CODE;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin busy<=0;done<=0;quotient<=0;work<=0;remainder<=0;count<=0;end
        else begin
            done<=0;
            if(!busy)begin
                if(start)begin work<=numerator;remainder<=0;count<=0;busy<=1;end
            end else begin
                remainder<=subtract_now ? difference[RW-1:0] : shifted[RW-1:0];
                work<={work[WIDTH-2:0],subtract_now};
                if(count==WIDTH-1)begin
                    quotient<={work[WIDTH-2:0],subtract_now};busy<=0;done<=1;
                end else count<=count+1'b1;
            end
        end
    end
`ifndef SYNTHESIS
    initial if(WIDTH<2 || DIVISOR<1) $fatal(1,"Invalid unsigned divider parameters");
`endif
endmodule

