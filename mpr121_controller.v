`timescale 1ns/1ps
module mpr121_controller #(
    parameter integer CLK_HZ=50000000, parameter integer I2C_HZ=50000,
    parameter integer ENABLE_DIAGNOSTICS=1,
    parameter [6:0] ADDRESS=7'h5A,
    parameter [7:0] TOUCH_THRESHOLD=8'd12, RELEASE_THRESHOLD=8'd6,
    parameter integer BOOT_CYCLES=CLK_HZ/10,
    parameter integer RESET_CYCLES=CLK_HZ/500,
    parameter integer POLL_CYCLES=CLK_HZ/500,
    parameter integer DIAG_CYCLES=CLK_HZ/4,
    parameter integer RETRY_CYCLES=CLK_HZ/2,
    parameter integer TIMEOUT_CYCLES=CLK_HZ/500
)(
    input wire clk, input wire rst_n,
    inout wire scl, inout wire sda,
    output reg [1:0] status, // 0 boot, 1 configuring, 2 running, 3 retry wait
    output reg [7:0] error_code,
    output reg [11:0] touch, output reg [11:0] pressed, released,
    output reg touch_valid, output reg diag_valid,
    output reg [119:0] filtered, output reg [95:0] baseline,
    output reg [15:0] oor_status,
    output reg [7:0] reset_signature, config_cdc, config_filter, config_ecr,
    output reg [2:0] debug_job,
    output reg [7:0] debug_register,
    output reg [3:0] debug_stage, debug_engine,
    output reg [5:0] debug_index,
    output wire debug_first_valid,
    output reg [1:0] debug_levels, debug_drive,
    output wire [1:0] live_levels, live_drive,
    output reg [15:0] bus_ok_count, bus_error_count, config_ok_count
);
    localparam BOOT=0, ISSUE=1, WAIT_BUS=2, RESET_WAIT=3, POLL_WAIT=4, RETRY=5;
    localparam JOB_RESET=0, JOB_SIGNATURE=1, JOB_INIT=2, JOB_CHECK=3, JOB_POLL=4;
    localparam integer INIT_COUNT=41;
    reg [2:0] state, job;
    reg [5:0] init_index;
    integer delay_count, diag_count;
    reg command_start, command_read, diagnostic_read;
    reg [7:0] command_register, command_data;
    reg [5:0] command_length;
    wire bus_busy, bus_done;
    wire [7:0] bus_error;
    wire [343:0] bus_data;
    wire [3:0] bus_error_stage, bus_error_engine;
    wire [5:0] bus_error_index;
    wire [1:0] bus_error_levels, bus_error_drive;
    reg [15:0] init_word;
    integer i;
    reg debug_captured;
    assign debug_first_valid=debug_captured;
    // Configuration writes are performed with ECR stopped, then start all 12 electrodes.
    always @* begin
        init_word=16'h0000;
        case(init_index)
            0:init_word=16'h5E00;
            1:init_word=16'h2B01; 2:init_word=16'h2C01;
            3:init_word=16'h2D0E; 4:init_word=16'h2E00;
            5:init_word=16'h2F01; 6:init_word=16'h3005;
            7:init_word=16'h3101; 8:init_word=16'h3200;
            9:init_word=16'h3300; 10:init_word=16'h3400; 11:init_word=16'h3500;
            36:init_word=16'h5B00; // no additional touch/release debounce
            37:init_word=16'h5C10; // FFI=6, CDC=16 uA
            38:init_word=16'h5D20; // CDT=0.5 us, SFI=4, ESI=1 ms
            39:init_word=16'h7B00; // auto configuration disabled
            40:init_word=16'h5E8C; // baseline initialization, 12 electrodes
            default: begin
                init_word[15:8]=8'h41+({2'b00,init_index}-8'd12);
                init_word[7:0]=init_index[0] ? RELEASE_THRESHOLD : TOUCH_THRESHOLD;
            end
        endcase
    end
    i2c_reg_master #(.CLK_HZ(CLK_HZ),.I2C_HZ(I2C_HZ),.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) bus (
        .clk(clk),.rst_n(rst_n),.start(command_start),
        .read_not_write(command_read),.address(ADDRESS),
        .reg_address(command_register),.write_data(command_data),
        .read_length(command_length),.busy(bus_busy),.done(bus_done),
        .error_code(bus_error),.read_data(bus_data),.error_stage(bus_error_stage),
        .error_engine(bus_error_engine),.error_index(bus_error_index),
        .error_levels(bus_error_levels),.error_drive(bus_error_drive),
        .live_levels(live_levels),.live_drive(live_drive),.scl(scl),.sda(sda));
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=BOOT; job<=JOB_RESET; init_index<=0;
            delay_count<=0; diag_count<=0; status<=0; error_code<=0;
            touch<=0; pressed<=0; released<=0; touch_valid<=0; diag_valid<=0;
            filtered<=0; baseline<=0; oor_status<=0;
            reset_signature<=0; config_cdc<=0; config_filter<=0; config_ecr<=0;
            debug_job<=0; debug_register<=0; debug_stage<=0; debug_engine<=0; debug_index<=0;
            debug_captured<=0;
            debug_levels<=0; debug_drive<=0;
            bus_ok_count<=0; bus_error_count<=0; config_ok_count<=0;
            command_start<=0; command_read<=0; command_register<=0;
            command_data<=0; command_length<=0; diagnostic_read<=0;
        end else begin
            command_start<=0; touch_valid<=0; pressed<=0; released<=0;
            if(status==2 && diag_count<DIAG_CYCLES) diag_count<=diag_count+1;
            case(state)
                BOOT: if(delay_count>=BOOT_CYCLES-1) begin
                    delay_count<=0; status<=1; job<=JOB_RESET; state<=ISSUE;
                end else delay_count<=delay_count+1;
                ISSUE: if(!bus_busy) begin
                    command_start<=1; command_read<=0; command_length<=1;
                    command_register<=0; command_data<=0; state<=WAIT_BUS;
                    case(job)
                        JOB_RESET: begin command_register<=8'h80; command_data<=8'h63; end
                        JOB_SIGNATURE: begin command_read<=1; command_register<=8'h5D; end
                        JOB_INIT: begin command_register<=init_word[15:8]; command_data<=init_word[7:0]; end
                        JOB_CHECK: begin command_read<=1; command_register<=8'h5C; command_length<=3; end
                        JOB_POLL: begin
                            command_read<=1; command_register<=0;
                            diagnostic_read<=ENABLE_DIAGNOSTICS && diag_count>=DIAG_CYCLES;
                            command_length<=(ENABLE_DIAGNOSTICS && diag_count>=DIAG_CYCLES) ? 43 : 2;
                            if(ENABLE_DIAGNOSTICS && diag_count>=DIAG_CYCLES) diag_count<=0;
                        end
                        default: job<=JOB_RESET;
                    endcase
                end
                WAIT_BUS: if(bus_done) begin
                    if(bus_error==0 && bus_ok_count!=16'hFFFF) bus_ok_count<=bus_ok_count+1'b1;
                    if(bus_error!=0) begin
                        if(bus_error_count!=16'hFFFF) bus_error_count<=bus_error_count+1'b1;
                        // Preserve the original failure while later retry attempts run.
                        if(!debug_captured) begin
                            debug_job<=job; debug_register<=command_register;
                            debug_stage<=bus_error_stage; debug_engine<=bus_error_engine;
                            debug_index<=bus_error_index; debug_captured<=1;
                            debug_levels<=bus_error_levels; debug_drive<=bus_error_drive;
                        end
                        error_code<=bus_error; status<=3; delay_count<=0; state<=RETRY;
                        released<=touch; touch<=0; touch_valid<=1; diag_valid<=0;
                    end else case(job)
                        JOB_RESET: begin delay_count<=0; state<=RESET_WAIT; end
                        JOB_SIGNATURE: begin
                            reset_signature<=bus_data[7:0];
                            if(bus_data[7:0]!=8'h24) begin
                                error_code<=8'h08; status<=3; delay_count<=0; state<=RETRY;
                            end else begin init_index<=0; job<=JOB_INIT; state<=ISSUE; end
                        end
                        JOB_INIT: begin
                            if(init_index==INIT_COUNT-1) job<=JOB_CHECK;
                            else init_index<=init_index+1'b1;
                            state<=ISSUE;
                        end
                        JOB_CHECK: begin
                            config_cdc<=bus_data[7:0]; config_filter<=bus_data[15:8]; config_ecr<=bus_data[23:16];
                            if(bus_data[23:0]!=24'h8C2010) begin
                                error_code<=8'h09; status<=3; delay_count<=0; state<=RETRY;
                            end else begin
                                status<=2; error_code<=0; job<=JOB_POLL;
                                if(config_ok_count!=16'hFFFF) config_ok_count<=config_ok_count+1'b1;
                                diag_count<=ENABLE_DIAGNOSTICS ? DIAG_CYCLES : 0; delay_count<=0; state<=POLL_WAIT;
                            end
                        end
                        JOB_POLL: begin
                            if(bus_data[15]) begin // REXT over-current: chip stops conversion
                                error_code<=8'h0A; status<=3; delay_count<=0; state<=RETRY;
                                released<=touch; touch<=0; touch_valid<=1; diag_valid<=0;
                            end else begin
                                touch<=bus_data[11:0]; touch_valid<=1;
                                pressed<=bus_data[11:0] & ~touch;
                                released<=touch & ~bus_data[11:0];
                                if(diagnostic_read) begin
                                    oor_status<=bus_data[31:16]; diag_valid<=1;
                                    for(i=0;i<12;i=i+1) begin
                                        filtered[i*10 +: 10]<=bus_data[(4+i*2)*8 +: 10];
                                        baseline[i*8 +: 8]<=bus_data[(30+i)*8 +: 8];
                                    end
                                end
                                delay_count<=0; state<=POLL_WAIT;
                            end
                        end
                        default: state<=BOOT;
                    endcase
                end
                RESET_WAIT: if(delay_count>=RESET_CYCLES-1) begin
                    delay_count<=0; job<=JOB_SIGNATURE; state<=ISSUE;
                end else delay_count<=delay_count+1;
                POLL_WAIT: if(delay_count>=POLL_CYCLES-1) begin
                    delay_count<=0; job<=JOB_POLL; state<=ISSUE;
                end else delay_count<=delay_count+1;
                RETRY: if(delay_count>=RETRY_CYCLES-1) begin
                    status<=1; job<=JOB_RESET; delay_count<=0; state<=ISSUE;
                end else delay_count<=delay_count+1;
                default: state<=BOOT;
            endcase
        end
    end
endmodule
