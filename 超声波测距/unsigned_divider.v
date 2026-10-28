`timescale 1ns/1ps
// Restoring unsigned divider: WIDTH cycles, one compare/subtract per clock.
module unsigned_divider #(parameter integer WIDTH=20,DIVISOR=58)(
    input wire clk,rst_n,start,input wire [WIDTH-1:0] numerator,
    output reg busy,done,output reg [WIDTH-1:0] quotient
);
    reg [WIDTH-1:0] work;
    reg [WIDTH:0] remainder;
    integer count;
    wire [WIDTH:0] shifted={remainder[WIDTH-1:0],work[WIDTH-1]};
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin busy<=0;done<=0;quotient<=0;work<=0;remainder<=0;count<=0;end
        else begin
            done<=0;
            if(!busy)begin
                if(start)begin work<=numerator;remainder<=0;count<=0;busy<=1;end
            end else begin
                remainder<=shifted>=DIVISOR ? shifted-DIVISOR : shifted;
                work<={work[WIDTH-2:0],shifted>=DIVISOR};
                if(count==WIDTH-1)begin
                    quotient<={work[WIDTH-2:0],shifted>=DIVISOR};busy<=0;done<=1;
                end else count<=count+1;
            end
        end
    end
endmodule
