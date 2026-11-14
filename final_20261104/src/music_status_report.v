`timescale 1ns/1ps

// 115200 baud, 8N1. 100 ms idle plus message transmission (~28 ms extended).
// Shift register serialization avoids a wide variable byte-select mux.
// Example: MUSIC R=1 E=0 C=0 T=001 IRQ=0
// R=ready, E=error, C=error code (hex), T=12-bit touch mask (hex).
module music_status_report #(
    parameter integer CLK_HZ=50000000,
    parameter integer EXTENDED_DIAG=0
)(
    input wire clk, rst_n, ready, error, irq_n,
    input wire [3:0] error_code,
    input wire [11:0] touch,
    input wire [15:0] error_count, recovery_count,
    input wire [3:0] last_error_code,
    input wire [7:0] last_error_register,
    input wire [167:0] pressure_raw,
    input wire [83:0] pressure_mapped,
    input wire [83:0] key_velocity,
    input wire [11:0] pressure_valid,
    input wire [11:0] velocity_fallback,
    input wire [11:0] pressure_overrange,
    input wire [95:0] captured_samples,
    input wire [11:0] zero_peak, pressure_stale,
    input wire [31:0] adc_slot_cycles, adc_round_cycles,
    input wire [15:0] adc_timeout_count,
    input wire [3:0] pipeline_errors,
    input wire [19:0] lat_capture, lat_alloc, lat_synth, lat_fx, lat_total,
    input wire [19:0] lat_min, lat_max,
    input wire [31:0] lat_sum,
    input wire [15:0] lat_count,
    output wire tx
);
    localparam integer LEN = (EXTENDED_DIAG!=0) ? 403 : 31;
    localparam [31:0] REPORT_CYCLES = CLK_HZ / 10;
    localparam [31:0] MESSAGE_LENGTH = LEN;
    localparam integer INDEX_W=$clog2(LEN);
    localparam [INDEX_W-1:0] LAST_INDEX = LEN - 1;
    function [7:0] hex_digit;
        input [3:0] n;
        reg [7:0] digit;
        begin
            digit={4'b0,n};
            hex_digit=(digit<8'd10) ? (8'h30+digit) : (8'h41+digit-8'd10);
        end
    endfunction
    function [63:0] hex32;
        input [31:0] value;
        integer h;
        begin for(h=0;h<8;h=h+1) hex32[h*8 +:8]=hex_digit(value[h*4 +:4]);end
    endfunction
    // 5 位十六进制，够表示 20 位的延迟计数值（50 MHz 下约 21 ms）。
    function [39:0] hex20;
        input [19:0] value;
        integer h;
        begin for(h=0;h<5;h=h+1) hex20[h*8 +:8]=hex_digit(value[h*4 +:4]);end
    endfunction
    wire [287:0] count_text;
    wire [479:0] raw_text;
    wire [287:0] pressure_text;
    wire [287:0] velocity_text;

    genvar di;
    generate
        for (di=0; di<12; di=di+1) begin:g_pressure_text
            wire [7:0] c = captured_samples[di*8 +:8];
            assign count_text[(11-di)*24 +:24] = {hex_digit(c[7:4]),hex_digit(c[3:0]),8'h20};
            wire [13:0] r = pressure_raw[di*14 +:14];
            wire [6:0] p = pressure_mapped[di*7 +:7];
            wire [6:0] v = key_velocity[di*7 +:7];

            assign raw_text[(11-di)*40 +:40] = {
                hex_digit({2'b00,r[13:12]}),
                hex_digit(r[11:8]),
                hex_digit(r[7:4]),
                hex_digit(r[3:0]), 8'h20
            };
            assign pressure_text[(11-di)*24 +:24] = {
                hex_digit({1'b0,p[6:4]}),
                hex_digit(p[3:0]), 8'h20
            };
            assign velocity_text[(11-di)*24 +:24] = {
                hex_digit({1'b0,v[6:4]}),
                hex_digit(v[3:0]), 8'h20
            };
        end
    endgenerate
    wire [29*8-1:0] base_message = {
        "MUSIC R=", (ready ? 8'h31:8'h30),
        " E=", (error ? 8'h31:8'h30), " C=", hex_digit(error_code),
        " T=", hex_digit(touch[11:8]), hex_digit(touch[7:4]), hex_digit(touch[3:0]),
        " IRQ=", (irq_n ? 8'h31:8'h30)
    };
    wire [LEN*8-1:0] live_message;
    generate if(EXTENDED_DIAG!=0) begin:g_extended
        assign live_message={base_message,
            " N=",hex_digit(error_count[15:12]),hex_digit(error_count[11:8]),
                hex_digit(error_count[7:4]),hex_digit(error_count[3:0]),
            " REC=",hex_digit(recovery_count[15:12]),hex_digit(recovery_count[11:8]),
                hex_digit(recovery_count[7:4]),hex_digit(recovery_count[3:0]),
            " LAST=",hex_digit(last_error_code),
            " REG=",hex_digit(last_error_register[7:4]),hex_digit(last_error_register[3:0]),
            " RAW=", raw_text,
            " P=", pressure_text,
            " V=", velocity_text,
            " F=", hex_digit(velocity_fallback[11:8]),
                   hex_digit(velocity_fallback[7:4]),
                   hex_digit(velocity_fallback[3:0]),
            " A=", hex_digit(pressure_valid[11:8]),
                   hex_digit(pressure_valid[7:4]),
                   hex_digit(pressure_valid[3:0]),
            " OV=", hex_digit(pressure_overrange[11:8]),
                    hex_digit(pressure_overrange[7:4]),
                    hex_digit(pressure_overrange[3:0]),
            " SC=",count_text,
            " SLOT=",hex32(adc_slot_cycles),
            " ROUND=",hex32(adc_round_cycles),
            " TO=",hex_digit(adc_timeout_count[15:12]),hex_digit(adc_timeout_count[11:8]),
                   hex_digit(adc_timeout_count[7:4]),hex_digit(adc_timeout_count[3:0]),
            " ERR=",hex_digit(pipeline_errors),
            " ST=",hex_digit(pressure_stale[11:8]),hex_digit(pressure_stale[7:4]),hex_digit(pressure_stale[3:0]),
            " Z=",hex_digit(zero_peak[11:8]),hex_digit(zero_peak[7:4]),hex_digit(zero_peak[3:0]),
            // 延迟统计，单位 sys_clk 周期。C=力度捕获 A=声部分配 S=合成 F=效果/音量
            // T=触摸到 DAC 总计 MIN/MAX/SUM 是 T 的最小/最大/累加，N 是样本数。
            // 微秒 = 周期 / (CLK_HZ/1e6) = 周期 / 50。
            " LAT C=",hex20(lat_capture),
            " A=",hex20(lat_alloc),
            " S=",hex20(lat_synth),
            " F=",hex20(lat_fx),
            " T=",hex20(lat_total),
            " MIN=",hex20(lat_min),
            " MAX=",hex20(lat_max),
            " SUM=",hex32(lat_sum),
            " N=",hex_digit(lat_count[15:12]),hex_digit(lat_count[11:8]),
                 hex_digit(lat_count[7:4]),hex_digit(lat_count[3:0]),
            8'h0D,8'h0A};
    end else begin:g_original
        assign live_message={base_message,8'h0D,8'h0A};
    end endgenerate
    reg [LEN*8-1:0] snapshot;
    reg [31:0] timer;
    reg [INDEX_W-1:0] index;
    reg [1:0] state;
    reg start;
    reg [7:0] data;
    wire busy, done;
    uart_tx #(.CLK_HZ(CLK_HZ),.BAUD(115200)) u_uart (
        .clk(clk),.rst_n(rst_n),.start(start),.data(data),
        .tx(tx),.busy(busy),.done(done)
    );
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            snapshot<=0; timer<=0; index<=0; state<=0; start<=0; data<=0;
        end else begin
            start<=0;
            case (state)
                0: if (timer==REPORT_CYCLES-32'd1) begin
                    timer<=0; index<=0; snapshot<=live_message; state<=1;
                end else timer<=timer+1'b1;
                1: if (!busy) begin
                    data <= snapshot[LEN*8-1 -:8];
                    start <= 1'b1;  // 启动当前字符发送
                    state <= 2;     // 等待发送完成
                end
                2: if (done) begin
                    if (index==LAST_INDEX) state<=0;
                    else begin index<=index+1'b1; snapshot<=snapshot<<8; state<=1; end
                end
                default: state<=0;
            endcase
        end
    end
endmodule

