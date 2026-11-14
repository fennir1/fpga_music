`timescale 1ns/1ps
// music_status_report 的报文长度自检：把 uart_tx 每个字节抓下来拼成字符串，
// 检查长度是否正好等于 LEN、结尾是否是 CRLF、LAT 字段是否可被 PC 端正则匹配。
module status_report_tb;
    localparam integer CLK_HZ = 1152000;   // 10 cycles per bit at 115200 baud

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    wire tx;

    reg [11:0] touch = 12'd0;
    reg [19:0] lat_capture = 20'd0, lat_alloc = 20'd0, lat_synth = 20'd0;
    reg [19:0] lat_fx = 20'd0, lat_total = 20'd0, lat_min = 20'hFFFFF, lat_max = 20'd0;
    reg [31:0] lat_sum = 32'd0;
    reg [15:0] lat_count = 16'd0;

    music_status_report #(.CLK_HZ(CLK_HZ), .EXTENDED_DIAG(1)) dut (
        .clk(clk), .rst_n(rst_n),
        .ready(1'b1), .error(1'b0), .irq_n(1'b1),
        .error_code(4'h0), .touch(touch),
        .error_count(16'd0), .recovery_count(16'd0),
        .last_error_code(4'h0), .last_error_register(8'h00),
        .pressure_raw(168'd0), .pressure_mapped(84'd0), .key_velocity(84'd0),
        .pressure_valid(12'd0), .velocity_fallback(12'd0), .pressure_overrange(12'd0),
        .captured_samples(96'd0), .zero_peak(12'd0), .pressure_stale(12'd0),
        .adc_slot_cycles(32'd0), .adc_round_cycles(32'd0), .adc_timeout_count(16'd0),
        .pipeline_errors(4'h0),
        .lat_capture(lat_capture), .lat_alloc(lat_alloc), .lat_synth(lat_synth),
        .lat_fx(lat_fx), .lat_total(lat_total), .lat_min(lat_min), .lat_max(lat_max),
        .lat_sum(lat_sum), .lat_count(lat_count),
        .tx(tx)
    );

    always #500 clk = ~clk;   // 1 us

    integer i;
    integer nbytes = 0;
    integer errors = 0;
    reg [7:0] msg [0:1023];

    // 抓取 uart_tx 的启动瞬间，把要发的字节存下来。
    always @(posedge clk) begin
        if (rst_n && dut.start && nbytes < 1024) begin
            msg[nbytes] = dut.data;
            nbytes = nbytes + 1;
        end
    end

    initial begin
        // 一组好认的数：C=100 A=5 S=15 F=5 T=125，min=100 max=200 sum=1250 n=10
        lat_capture = 20'd100; lat_alloc = 20'd5; lat_synth = 20'd15;
        lat_fx = 20'd5; lat_total = 20'd125;
        lat_min = 20'd100; lat_max = 20'd200;
        lat_sum = 32'd1250; lat_count = 16'd10;

        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        // 等一个完整周期：REPORT_CYCLES(115200) + 报文发送时间(403*10*10)
        repeat (115200 + 60000) @(negedge clk);

        $write("message (%0d bytes): ", nbytes);
        for (i = 0; i < nbytes; i = i + 1) $write("%c", msg[i]);
        $write("\n");

        if (nbytes != 403) begin
            $display("FAIL length: got %0d want 403", nbytes);
            errors = errors + 1;
        end else $display("ok   length = 403");

        if (msg[nbytes-2] != 8'h0D || msg[nbytes-1] != 8'h0A) begin
            $display("FAIL terminator: got %02x %02x", msg[nbytes-2], msg[nbytes-1]);
            errors = errors + 1;
        end else $display("ok   ends with CRLF");

        // 长度检查通过后，这里再按 PC 端正则的形状逐字段核对。
        // 期望片段（十进制值对应的 5 位十六进制）：
        //   C=00064 A=00005 S=0000F F=00005 T=0007D MIN=00064 MAX=000C8
        //   SUM=000004E2 N=000A
        if (!find("LAT C=00064 A=00005 S=0000F F=00005 T=0007D MIN=00064 MAX=000C8 SUM=000004E2 N=000A")) begin
            $display("FAIL LAT field text");
            errors = errors + 1;
        end else $display("ok   LAT field text");

        if (errors == 0) $display("PASS");
        else $display("FAIL (%0d errors)", errors);
        $finish;
    end

    // 在 msg 里找一段 ASCII 子串
    function integer find;
        input [8*200-1:0] needle;
        integer len, j, k, hit;
        begin
            find = 0;
            len = 0;
            // 子串长度：找最后一个非零字节
            for (j = 199; j >= 0; j = j - 1) begin
                if (needle[j*8 +: 8] != 8'h00) begin
                    len = j + 1;
                    j = -1;
                end
            end
            for (j = 0; j <= nbytes - len; j = j + 1) begin
                hit = 1;
                for (k = 0; k < len; k = k + 1) begin
                    if (msg[j+k] != needle[(len-1-k)*8 +: 8]) hit = 0;
                end
                if (hit) begin
                    find = 1;
                    j = nbytes;
                end
            end
        end
    endfunction
endmodule
