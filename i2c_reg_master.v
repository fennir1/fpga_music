`timescale 1ns/1ps
// Register adapter for the unmodified Alex Forencich i2c_master.
// A watchdog measures lack of bus/host progress, not total burst duration.
module i2c_reg_master #(
    parameter integer CLK_HZ=50000000, I2C_HZ=50000,
    parameter integer TIMEOUT_CYCLES=CLK_HZ/500
)(
    input wire clk,rst_n,start,read_not_write,
    input wire [6:0] address,
    input wire [7:0] reg_address,write_data,
    input wire [5:0] read_length,
    output reg busy,done,
    output reg [7:0] error_code,
    output reg [343:0] read_data,
    output reg [3:0] error_stage,error_engine,
    output reg [5:0] error_index,
    output reg [1:0] error_levels,error_drive,
    output wire [1:0] live_levels,live_drive,
    inout wire scl,sda
);
    localparam integer QUARTER=(CLK_HZ/(I2C_HZ*4)<2) ? 2 : CLK_HZ/(I2C_HZ*4);
    localparam [15:0] PRESCALE=QUARTER;
    localparam IDLE=0, QUIET=1, CLEAR_LOW=2, CLEAR_HIGH=3,
        CLEAR_STOP_LOW=4, CLEAR_STOP_HIGH=5, CLEAR_RELEASE=6,
        CMD_WRITE=7, DATA_REG=8, DATA_VALUE=9, CMD_READ=10,
        RX_BYTE=11, WAIT_END=12, ABORT=13, COMPLETE=14;
    reg [3:0] state,last_state;
    reg reading,recover_pending,clear_scl_low,clear_sda_low;
    reg [6:0] addr_latched;
    reg [7:0] reg_latched,data_latched;
    reg [5:0] length_latched,byte_index;
    reg [3:0] pulses;
    reg [1:0] scl_sync,sda_sync;
    reg last_scl;
    integer timing_count,wait_count;
    wire core_active=state>=CMD_WRITE && state<=WAIT_END;
    wire core_reset=!rst_n || !core_active;
    wire cmd_ready,data_ready,rx_valid,core_busy,core_control,core_bus_active,missed_ack;
    wire [7:0] rx_data;
    wire core_scl_o,core_sda_o;
    wire cmd_valid=state==CMD_WRITE || state==CMD_READ;
    wire data_valid=state==DATA_REG || state==DATA_VALUE;
    wire rx_ready=state==RX_BYTE;
    wire progress=(scl_sync[1]!=last_scl) || (state!=last_state) ||
        (cmd_valid && cmd_ready) || (data_valid && data_ready) || (rx_valid && rx_ready);
    assign live_levels={scl_sync[1],sda_sync[1]};
    assign live_drive=core_active ? {~core_scl_o,~core_sda_o} : {clear_scl_low,clear_sda_low};
    assign scl=live_drive[1] ? 1'b0 : 1'bz;
    assign sda=live_drive[0] ? 1'b0 : 1'bz;
    i2c_master core(
        .clk(clk),.rst(core_reset),.s_axis_cmd_address(addr_latched),
        .s_axis_cmd_start(state==CMD_WRITE || (state==CMD_READ && byte_index==0)),
        .s_axis_cmd_read(state==CMD_READ),.s_axis_cmd_write(state==CMD_WRITE),
        .s_axis_cmd_write_multiple(state==CMD_WRITE),
        .s_axis_cmd_stop(state==CMD_WRITE ? !reading : byte_index==length_latched-1),
        .s_axis_cmd_valid(cmd_valid),.s_axis_cmd_ready(cmd_ready),
        .s_axis_data_tdata(state==DATA_REG ? reg_latched : data_latched),
        .s_axis_data_tvalid(data_valid),.s_axis_data_tready(data_ready),
        .s_axis_data_tlast(reading || state==DATA_VALUE),
        .m_axis_data_tdata(rx_data),.m_axis_data_tvalid(rx_valid),
        .m_axis_data_tready(rx_ready),.m_axis_data_tlast(),
        .scl_i(scl),.scl_o(core_scl_o),.scl_t(),
        .sda_i(sda),.sda_o(core_sda_o),.sda_t(),
        .busy(core_busy),.bus_control(core_control),.bus_active(core_bus_active),
        .missed_ack(missed_ack),.prescale(PRESCALE),.stop_on_idle(1'b0));
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin scl_sync<=2'b11; sda_sync<=2'b11; end
        else begin scl_sync<={scl_sync[0],scl}; sda_sync<={sda_sync[0],sda}; end
    end
    reg [3:0] phase;
    always @* begin
        case(state)
            QUIET:phase=0;
            CLEAR_LOW,CLEAR_HIGH,CLEAR_STOP_LOW,CLEAR_STOP_HIGH,CLEAR_RELEASE:phase=7;
            CMD_WRITE,DATA_REG:phase=1;
            DATA_VALUE:phase=2;
            CMD_READ:phase=byte_index==0 ? 2 : 5;
            RX_BYTE:phase=5;
            WAIT_END:phase=reading ? 6 : 3;
            default:phase=0;
        endcase
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=IDLE; last_state<=IDLE; last_scl<=1;
            busy<=0; done<=0; error_code<=0; read_data<=0;
            error_stage<=0; error_engine<=0; error_index<=0;
            error_levels<=0; error_drive<=0;
            reading<=0; recover_pending<=1; clear_scl_low<=0; clear_sda_low<=0;
            addr_latched<=0; reg_latched<=0; data_latched<=0;
            length_latched<=0; byte_index<=0; pulses<=0;
            timing_count<=0; wait_count<=0;
        end else begin
            done<=0; last_scl<=scl_sync[1]; last_state<=state;
            if(progress || state==IDLE || state==ABORT || state==COMPLETE) wait_count<=0;
            else wait_count<=wait_count+1;
            if(core_active && missed_ack) begin
                // A data byte is accepted by the core before it is transmitted.
                case(state)
                    DATA_REG: begin error_code<=1; error_stage<=1; end
                    DATA_VALUE,CMD_READ: begin error_code<=2; error_stage<=2; end
                    RX_BYTE: begin error_code<=4; error_stage<=4; end
                    WAIT_END: begin error_code<=3; error_stage<=3; end
                    default: begin error_code<=6; error_stage<=phase; end
                endcase
                error_engine<=state; error_index<=byte_index;
                error_levels<=live_levels; error_drive<=live_drive;
                recover_pending<=1; timing_count<=0;
                clear_scl_low<=1; clear_sda_low<=live_drive[0]; state<=ABORT;
            end else if(state!=IDLE && state!=ABORT && state!=COMPLETE && !progress &&
                        wait_count>=TIMEOUT_CYCLES-1) begin
                error_code<=5; error_stage<=phase; error_engine<=state;
                error_index<=byte_index; error_levels<=live_levels; error_drive<=live_drive;
                recover_pending<=1; timing_count<=0;
                clear_scl_low<=1; clear_sda_low<=live_drive[0]; state<=ABORT;
            end else case(state)
                IDLE: if(start) begin
                    error_code<=0; read_data<=0; error_stage<=0; error_engine<=0;
                    error_index<=0; error_levels<=0; error_drive<=0;
                    if(read_not_write && (read_length==0 || read_length>43)) begin error_code<=7; done<=1; end
                    else begin
                        busy<=1; reading<=read_not_write; addr_latched<=address;
                        reg_latched<=reg_address; data_latched<=write_data;
                        length_latched<=read_length; byte_index<=0; timing_count<=0; state<=QUIET;
                    end
                end
                QUIET: begin
                    // Reset and input synchronizer settling before examining the bus.
                    if(timing_count<4) timing_count<=timing_count+1;
                    else if(scl_sync[1]) begin
                        timing_count<=0;
                        if(recover_pending || !sda_sync[1]) begin
                            pulses<=0; clear_scl_low<=1; clear_sda_low<=0; state<=CLEAR_LOW;
                        end else state<=CMD_WRITE;
                    end
                end
                CLEAR_LOW: if(timing_count>=2*QUARTER-1) begin
                    timing_count<=0; clear_scl_low<=0; state<=CLEAR_HIGH;
                end else timing_count<=timing_count+1;
                CLEAR_HIGH: if(scl_sync[1]) begin
                    if(timing_count>=2*QUARTER-1) begin
                        timing_count<=0; clear_scl_low<=1;
                        if(pulses==8) state<=CLEAR_STOP_LOW;
                        else begin pulses<=pulses+1'b1; state<=CLEAR_LOW; end
                    end else timing_count<=timing_count+1;
                end else timing_count<=0;
                CLEAR_STOP_LOW: begin
                    if(timing_count==QUARTER-1) clear_sda_low<=1;
                    if(timing_count>=2*QUARTER-1) begin
                        timing_count<=0; clear_scl_low<=0; state<=CLEAR_STOP_HIGH;
                    end else timing_count<=timing_count+1;
                end
                CLEAR_STOP_HIGH: if(scl_sync[1]) begin
                    if(timing_count>=QUARTER-1) begin
                        timing_count<=0; clear_sda_low<=0; state<=CLEAR_RELEASE;
                    end else timing_count<=timing_count+1;
                end else timing_count<=0;
                CLEAR_RELEASE: if(timing_count<2*QUARTER) timing_count<=timing_count+1;
                else if(live_levels==2'b11) begin recover_pending<=0; state<=CMD_WRITE; end
                CMD_WRITE: if(cmd_ready) state<=DATA_REG;
                DATA_REG: if(data_ready) state<=reading ? CMD_READ : DATA_VALUE;
                DATA_VALUE: if(data_ready) state<=WAIT_END;
                CMD_READ: if(cmd_ready) state<=RX_BYTE;
                RX_BYTE: if(rx_valid) begin
                    read_data[byte_index*8 +: 8]<=rx_data;
                    if(byte_index==length_latched-1) state<=WAIT_END;
                    else begin byte_index<=byte_index+1'b1; state<=CMD_READ; end
                end
                WAIT_END: if(!core_busy && !core_control && live_levels==2'b11) state<=COMPLETE;
                // Stop the core without releasing clock and data simultaneously.
                // Hold SCL low, release SDA, allow setup time, then release SCL.
                ABORT: begin
                    if(timing_count==QUARTER-1) clear_sda_low<=0;
                    if(timing_count>=2*QUARTER-1) begin
                        clear_scl_low<=0; timing_count<=0; state<=COMPLETE;
                    end else timing_count<=timing_count+1;
                end
                COMPLETE: begin busy<=0; done<=1; state<=IDLE; end
                default: begin error_code<=6; state<=ABORT; end
            endcase
        end
    end
endmodule
