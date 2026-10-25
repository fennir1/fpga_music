`timescale 1ns/1ps
// GPIO pair E13/E14 -> analog input buffer -> ADCLRC bank2 bus.
module slider_adc(
    input wire adc_p, adc_n,
    input wire reset_n, enable, request,
    output wire ready,
    output wire [13:0] value
);
    TLVDS_IBUF_ADC pad_buffer(.I(adc_p),.IB(adc_n),.ADCEN(enable));
    ADCLRC #(
        .DYN_BKEN("TRUE"),.BUF_BK2_EN(6'b000001),.BUF_BK3_EN(6'b000001),.ADC_MODE(1'b1),
        .CLK_SEL(1'b0),.PIOCLK_SEL(1'b0),.DIV_CTL(2'd0),
        .VSEN_CTL_SEL(1'b0),.VSEN_CTL(3'b010),
        .SAMPLE_CNT_SEL(3'd3),.RATE_CHANGE_CTRL(3'd3)
    ) adc_hard (
        .ADCINBK2A(1'b0),.ADCINBK2B(1'b0),.ADCINBK3A(1'b0),.ADCINBK3B(1'b0),
        .ADCINBK4A(1'b0),.ADCINBK4B(1'b0),.ADCINBK5A(1'b0),.ADCINBK5B(1'b0),
        .VSENCTL(3'b010),.FSCAL_VALUE(10'd653),.OFFSET_VALUE(12'd0),
        .ADCEN(enable),.CLK(1'b0),.DRSTN(reset_n),.ADCREQI(request),
        .ADCRDY(ready),.ADCVALUE(value));
endmodule

