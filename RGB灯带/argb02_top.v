`timescale 1ns/1ps
module argb02_top(input wire sys_clk,key_mode_n,inout wire mpr_scl,mpr_sda,
 output wire rgb_out,uart_tx_out);
 reg [10:0] por=0;
 always @(posedge sys_clk)if(!por[10])por<=por+1'b1;
 wire rst_n=por[10];wire guide_mode;
 guide_button mode_key(.clk(sys_clk),.rst_n(rst_n),.key_n(key_mode_n),.guide_mode(guide_mode));
 wire [1:0] sensor_status;wire [7:0] sensor_error;wire [11:0] touch;
 mpr121_controller #(.ENABLE_DIAGNOSTICS(0)) sensor(.clk(sys_clk),.rst_n(rst_n),
  .scl(mpr_scl),.sda(mpr_sda),.status(sensor_status),.error_code(sensor_error),.touch(touch));
 wire [11:0] live_keys=(sensor_status==2 && sensor_error==0)?touch:12'd0;
 wire [11:0] target;
 twinkle_guide song(.clk(sys_clk),.rst_n(rst_n),.enable(guide_mode),.target_keys(target));
 wire [23:0] status_grb=guide_mode ? 24'h000008 :
  sensor_status==3 ? 24'h000800 : sensor_status==2 ? 24'h080000 : 24'h000008;
 note_strip leds(.clk(sys_clk),.rst_n(rst_n),.guide_mode(guide_mode),
  .live_keys(live_keys),.guide_keys(target),.status_grb(status_grb),.pin(rgb_out));
    // Identity is independent of strip operation: 115200 8N1, about once/sec.
    localparam [271:0] MESSAGE="ARGB02 EXT15 KEYGUIDE LOW08 B138\r\n";
    reg [25:0] report_count;
    reg [5:0] report_index;
    reg reporting,tx_start;
    wire tx_busy,tx_done;
    wire [7:0] tx_data=MESSAGE[(33-report_index)*8 +: 8];
    uart_tx serial(.clk(sys_clk),.rst_n(rst_n),.start(tx_start),.data(tx_data),
                   .tx(uart_tx_out),.busy(tx_busy),.done(tx_done));
    always @(posedge sys_clk or negedge rst_n) begin
        if(!rst_n) begin report_count<=0;report_index<=0;reporting<=0;tx_start<=0;end
        else begin
            tx_start<=0;
            if(!reporting) begin
                if(report_count==49999999) begin
                    report_count<=0;report_index<=0;reporting<=1;tx_start<=1;
                end else report_count<=report_count+1'b1;
            end else if(tx_done) begin
                if(report_index==33) reporting<=0;
                else begin report_index<=report_index+1'b1;tx_start<=1;end
            end
        end
    end
endmodule
