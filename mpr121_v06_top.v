`timescale 1ns/1ps
// V06: Forencich I2C core, 50 kHz, 12 electrodes, short touch-state polling.
module mpr121_v06_top #(
    parameter integer CLK_HZ=50000000, BAUD=115200,
    parameter integer POR_CYCLES=1048575,
    parameter integer REPORT_CYCLES=CLK_HZ/10,
    parameter integer BOOT_CYCLES=CLK_HZ/10
)(
    input wire sys_clk, key_reset_n,
    inout wire mpr_scl, mpr_sda,
    input wire mpr_irq_n,
    output wire uart_tx_out, rgb_out
);
    reg [19:0] por_count=0;
    reg [1:0] key_sync=0, irq_sync=2'b11;
    wire power_ready=por_count>=POR_CYCLES;
    wire sensor_ready=power_ready && key_sync[1];
    always @(posedge sys_clk) begin
        if(por_count<POR_CYCLES) por_count<=por_count+1'b1;
        key_sync<={key_sync[0],key_reset_n};
        irq_sync<={irq_sync[0],mpr_irq_n};
    end
    wire [1:0] status, levels, drive, fault_levels, fault_drive;
    wire [7:0] error_code, signature, cdc, filter, ecr, fault_register;
    wire [11:0] touch;
    wire [2:0] fault_job;
    wire [3:0] fault_stage, fault_engine;
    wire [5:0] fault_index;
    wire fault_valid, diag_valid;
    wire [15:0] bus_ok, bus_errors, config_ok;
    mpr121_controller #(.CLK_HZ(CLK_HZ),.I2C_HZ(50000),
        .ENABLE_DIAGNOSTICS(0),.BOOT_CYCLES(BOOT_CYCLES)) sensor(
        .clk(sys_clk),.rst_n(sensor_ready),.scl(mpr_scl),.sda(mpr_sda),
        .status(status),.error_code(error_code),.touch(touch),.diag_valid(diag_valid),
        .reset_signature(signature),.config_cdc(cdc),.config_filter(filter),.config_ecr(ecr),
        .debug_job(fault_job),.debug_register(fault_register),.debug_stage(fault_stage),
        .debug_engine(fault_engine),.debug_index(fault_index),.debug_first_valid(fault_valid),
        .debug_levels(fault_levels),.debug_drive(fault_drive),
        .live_levels(levels),.live_drive(drive),
        .bus_ok_count(bus_ok),.bus_error_count(bus_errors),.config_ok_count(config_ok));
    // UART/LED depend only on power-up reset, never on the external button or I2C.
    mpr121_v06_report #(.CLK_HZ(CLK_HZ),.BAUD(BAUD),.REPORT_CYCLES(REPORT_CYCLES)) report(
        .clk(sys_clk),.rst_n(power_ready),.key_n(key_sync[1]),.sensor_ready(sensor_ready),
        .status(status),.error_code(error_code),.touch(touch),.signature(signature),
        .cdc(cdc),.filter(filter),.ecr(ecr),.bus_ok(bus_ok),.bus_errors(bus_errors),.config_ok(config_ok),
        .fault_valid(fault_valid),.fault_job(fault_job),.fault_register(fault_register),
        .fault_stage(fault_stage),.fault_engine(fault_engine),.fault_index(fault_index),
        .fault_levels(fault_levels),.fault_drive(fault_drive),.levels(levels),.drive(drive),
        .irq_n(irq_sync[1]),.diag_valid(diag_valid),.uart_out(uart_tx_out));
    v06_heartbeat #(.CLK_HZ(CLK_HZ)) led(
        .clk(sys_clk),.rst_n(power_ready),.status(status),.key_n(key_sync[1]),.rgb_out(rgb_out));
endmodule

// Proven UART-smoke WS2812 pulse widths, status added; no connection to I2C.
module v06_heartbeat #(parameter integer CLK_HZ=50000000)(
    input wire clk, rst_n, key_n, input wire [1:0] status, output reg rgb_out
);
    reg [31:0] blink_count;
    reg lit, active;
    reg [23:0] frame;
    reg [4:0] bit_index;
    reg [15:0] bit_count;
    wire [23:0] color=!key_n ? 24'h000808 : status==2 ? 24'h080000 :
        status==3 ? 24'h000800 : 24'h000008; // GRB: purple/green/red/blue
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            blink_count<=0; lit<=0; active<=0; frame<=0;
            bit_index<=23; bit_count<=0; rgb_out<=0;
        end else begin
            if(blink_count>=CLK_HZ/2-1) begin blink_count<=0; lit<=!lit; end
            else blink_count<=blink_count+1'b1;
            if(!active) begin
                rgb_out<=0;
                if(bit_count==14999) begin
                    bit_count<=0; bit_index<=23; frame<=lit ? color : 24'h000000; active<=1;
                end else bit_count<=bit_count+1'b1;
            end else begin
                rgb_out<=bit_count < (frame[bit_index] ? 35 : 18);
                if(bit_count==62) begin
                    bit_count<=0;
                    if(bit_index==0) active<=0;
                    else bit_index<=bit_index-1'b1;
                end else bit_count<=bit_count+1'b1;
            end
        end
    end
endmodule

