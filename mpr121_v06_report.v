`timescale 1ns/1ps
module mpr121_v06_report #(
    parameter integer CLK_HZ=50000000, BAUD=115200, REPORT_CYCLES=CLK_HZ/10
)(
    input wire clk,rst_n,key_n,sensor_ready,
    input wire [1:0] status, levels,drive,fault_levels,fault_drive,
    input wire [7:0] error_code,signature,cdc,filter,ecr,fault_register,
    input wire [11:0] touch,
    input wire [15:0] config_ok,bus_ok,bus_errors,
    input wire fault_valid,irq_n,diag_valid,
    input wire [2:0] fault_job,
    input wire [3:0] fault_stage,fault_engine,
    input wire [5:0] fault_index,
    output wire uart_out
);
    localparam integer LENGTH=158;
    localparam [LENGTH*8-1:0] TEMPLATE="MPR121 V06 N=00000000 K=0 RST=0 S=0 E=00 T=000 SIG=00 CFG=00/00/00 OK=0000 TX=0000 BE=0000 FV=0 J=0 G=00 ST=0 BY=00 EN=0 FB=00 FD=00 BUS=00 DRV=00 IRQ=0 D=0\015\012";
    reg [LENGTH*8-1:0] formatted,snapshot;
    reg [31:0] report_seq;
    wire [31:0] next_sequence=report_seq+1'b1;
    function [7:0] hex;
        input [3:0] value;
        begin hex=value<10 ? 8'h30+value : 8'h41+value-10; end
    endfunction
    always @* begin
        formatted=TEMPLATE;
        formatted[(158-13)*8-1 -: 8]=hex(next_sequence[31 -: 4]);
        formatted[(158-14)*8-1 -: 8]=hex(next_sequence[27 -: 4]);
        formatted[(158-15)*8-1 -: 8]=hex(next_sequence[23 -: 4]);
        formatted[(158-16)*8-1 -: 8]=hex(next_sequence[19 -: 4]);
        formatted[(158-17)*8-1 -: 8]=hex(next_sequence[15 -: 4]);
        formatted[(158-18)*8-1 -: 8]=hex(next_sequence[11 -: 4]);
        formatted[(158-19)*8-1 -: 8]=hex(next_sequence[7 -: 4]);
        formatted[(158-20)*8-1 -: 8]=hex(next_sequence[3 -: 4]);
        formatted[(158-24)*8-1 -: 8]=8'h30+key_n;
        formatted[(158-30)*8-1 -: 8]=8'h30+sensor_ready;
        formatted[(158-34)*8-1 -: 8]=hex(status);
        formatted[(158-38)*8-1 -: 8]=hex(error_code[7 -: 4]);
        formatted[(158-39)*8-1 -: 8]=hex(error_code[3 -: 4]);
        formatted[(158-43)*8-1 -: 8]=hex(touch[11 -: 4]);
        formatted[(158-44)*8-1 -: 8]=hex(touch[7 -: 4]);
        formatted[(158-45)*8-1 -: 8]=hex(touch[3 -: 4]);
        formatted[(158-51)*8-1 -: 8]=hex(signature[7 -: 4]);
        formatted[(158-52)*8-1 -: 8]=hex(signature[3 -: 4]);
        formatted[(158-58)*8-1 -: 8]=hex(cdc[7 -: 4]);
        formatted[(158-59)*8-1 -: 8]=hex(cdc[3 -: 4]);
        formatted[(158-61)*8-1 -: 8]=hex(filter[7 -: 4]);
        formatted[(158-62)*8-1 -: 8]=hex(filter[3 -: 4]);
        formatted[(158-64)*8-1 -: 8]=hex(ecr[7 -: 4]);
        formatted[(158-65)*8-1 -: 8]=hex(ecr[3 -: 4]);
        formatted[(158-70)*8-1 -: 8]=hex(config_ok[15 -: 4]);
        formatted[(158-71)*8-1 -: 8]=hex(config_ok[11 -: 4]);
        formatted[(158-72)*8-1 -: 8]=hex(config_ok[7 -: 4]);
        formatted[(158-73)*8-1 -: 8]=hex(config_ok[3 -: 4]);
        formatted[(158-78)*8-1 -: 8]=hex(bus_ok[15 -: 4]);
        formatted[(158-79)*8-1 -: 8]=hex(bus_ok[11 -: 4]);
        formatted[(158-80)*8-1 -: 8]=hex(bus_ok[7 -: 4]);
        formatted[(158-81)*8-1 -: 8]=hex(bus_ok[3 -: 4]);
        formatted[(158-86)*8-1 -: 8]=hex(bus_errors[15 -: 4]);
        formatted[(158-87)*8-1 -: 8]=hex(bus_errors[11 -: 4]);
        formatted[(158-88)*8-1 -: 8]=hex(bus_errors[7 -: 4]);
        formatted[(158-89)*8-1 -: 8]=hex(bus_errors[3 -: 4]);
        formatted[(158-94)*8-1 -: 8]=8'h30+fault_valid;
        formatted[(158-98)*8-1 -: 8]=hex(fault_job);
        formatted[(158-102)*8-1 -: 8]=hex(fault_register[7 -: 4]);
        formatted[(158-103)*8-1 -: 8]=hex(fault_register[3 -: 4]);
        formatted[(158-108)*8-1 -: 8]=hex(fault_stage);
        formatted[(158-113)*8-1 -: 8]=hex({2'b00,fault_index[5:4]});
        formatted[(158-114)*8-1 -: 8]=hex(fault_index[3:0]);
        formatted[(158-119)*8-1 -: 8]=hex(fault_engine);
        formatted[(158-124)*8-1 -: 8]=8'h30+fault_levels[1];
        formatted[(158-125)*8-1 -: 8]=8'h30+fault_levels[0];
        formatted[(158-130)*8-1 -: 8]=8'h30+fault_drive[1];
        formatted[(158-131)*8-1 -: 8]=8'h30+fault_drive[0];
        formatted[(158-137)*8-1 -: 8]=8'h30+levels[1];
        formatted[(158-138)*8-1 -: 8]=8'h30+levels[0];
        formatted[(158-144)*8-1 -: 8]=8'h30+drive[1];
        formatted[(158-145)*8-1 -: 8]=8'h30+drive[0];
        formatted[(158-151)*8-1 -: 8]=8'h30+irq_n;
        formatted[(158-155)*8-1 -: 8]=8'h30+diag_valid;
    end
    integer count,position;
    reg [1:0] state;
    reg send;
    reg [7:0] byte_data;
    wire busy,done;
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(BAUD)) tx(
        .clk(clk),.rst_n(rst_n),.start(send),.data(byte_data),.tx(uart_out),.busy(busy),.done(done));
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            count<=0; position<=0; state<=0; send<=0; byte_data<=0; report_seq<=0; snapshot<=TEMPLATE;
        end else begin
            send<=0;
            case(state)
                0: if(count>=REPORT_CYCLES-1) begin
                    count<=0; position<=0; snapshot<=formatted; report_seq<=next_sequence; state<=1;
                end else count<=count+1;
                1: if(!busy) begin
                    byte_data<=snapshot[(LENGTH-position)*8-1 -: 8]; send<=1; state<=2;
                end
                2: if(done) begin
                    if(position==LENGTH-1) state<=0;
                    else begin position<=position+1; state<=1; end
                end
                default: state<=0;
            endcase
        end
    end
endmodule


