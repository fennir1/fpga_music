`timescale 1ns/1ps
// Static Bank4 GPIO analog input, AA20/AA21 = IOB126 A/B.
module pressure_adc(
    input wire adc_p, adc_n,
    input wire reset_n, enable, request,
    output wire ready,
    output wire [13:0] value
);
    ADCLRC #(
        .DYN_BKEN("FALSE"),.BUF_BK4_EN(6'b000001),.ADC_MODE(1'b1),
        .CLK_SEL(1'b0),.PIOCLK_SEL(1'b0),.DIV_CTL(2'd0),
        .VSEN_CTL_SEL(1'b0),.VSEN_CTL(3'b011),
        .SAMPLE_CNT_SEL(3'd3),.RATE_CHANGE_CTRL(3'd3)
    ) adc_hard (
        .ADCINBK2A(1'b0),.ADCINBK2B(1'b0),.ADCINBK3A(1'b0),.ADCINBK3B(1'b0),
        .ADCINBK4A(adc_p),.ADCINBK4B(adc_n),.ADCINBK5A(1'b0),.ADCINBK5B(1'b0),
        .VSENCTL(3'b011),.FSCAL_VALUE(10'd653),.OFFSET_VALUE(12'd0),
        .ADCEN(enable),.CLK(1'b0),.DRSTN(reset_n),.ADCREQI(request),
        .ADCRDY(ready),.ADCVALUE(value));
endmodule
