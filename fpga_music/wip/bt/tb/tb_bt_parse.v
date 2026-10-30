`timescale 1ns/1ps
// ============================================================================
// tb_bt_parse.v -- bt_line_buf + bt_cmd_parse 联合仿真
//
// 直接把一整行字符串打进 bt_line_buf（跳过 uart_rx，那部分另有 TB），
// 再看解析器吐出来的命令字和参数对不对。
//
// 覆盖：
//   - 协议里全部 18 条命令的语法
//   - 负数（O,-2）
//   - 三种错误：空参数、参数过多、小写命令
//   - 空行（只有 \r\n）
// 运行：iverilog -o sim tb_bt_parse.v ../bt_line_buf.v ../bt_cmd_parse.v && vvp sim
// ============================================================================
module tb_bt_parse;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    reg  [7:0] byte_data  = 8'd0;
    reg        byte_valid = 1'b0;

    wire [5:0] rd_addr;
    wire [7:0] rd_data;
    wire       line_valid;
    wire [6:0] line_len;
    wire       overrun;

    wire [31:0] cmd_code;
    wire signed [15:0] a0, a1, a2, a3;
    wire [2:0]  arg_cnt;
    wire        ok;
    wire        done;

    always #10 clk = ~clk;      // 50 MHz

    bt_line_buf #(.MAX_LEN(64)) u_buf (
        .clk        (clk),
        .rst_n      (rst_n),
        .byte_data  (byte_data),
        .byte_valid (byte_valid),
        .rd_addr    (rd_addr),
        .rd_data    (rd_data),
        .line_valid (line_valid),
        .line_len   (line_len),
        .overrun    (overrun)
    );

    bt_cmd_parse #(.MAX_LEN(64)) u_parse (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (line_valid),
        .len      (line_len),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .cmd_code (cmd_code),
        .a0       (a0),
        .a1       (a1),
        .a2       (a2),
        .a3       (a3),
        .arg_cnt  (arg_cnt),
        .ok       (ok),
        .done     (done)
    );

    // ------------------------------------------------------------------
    // 在 done 那拍把结果抓下来，主流程再比较
    // ------------------------------------------------------------------
    reg        cap_flag;
    reg [31:0] cap_cmd;
    reg signed [15:0] cap_a0, cap_a1, cap_a2, cap_a3;
    reg [2:0]  cap_argc;
    reg        cap_ok;
    reg        cap_overrun;
    reg [6:0]  cap_len;

    always @(posedge clk) begin
        if (done) begin
            cap_flag    <= 1'b1;
            cap_cmd     <= cmd_code;
            cap_a0      <= a0;
            cap_a1      <= a1;
            cap_a2      <= a2;
            cap_a3      <= a3;
            cap_argc    <= arg_cnt;
            cap_ok      <= ok;
            cap_overrun <= overrun;
            cap_len     <= line_len;
        end
    end

    // 把 n 个字符的字符串左对齐到 32 位，和 DUT 的 cmd_code 编码一致
    function [31:0] pack4(input [31:0] s, input integer n);
        begin
            case (n)
                0:       pack4 = 32'd0;
                1:       pack4 = s << 24;
                2:       pack4 = s << 16;
                3:       pack4 = s << 8;
                default: pack4 = s;
            endcase
        end
    endfunction

    integer errors = 0;

    // ------------------------------------------------------------------
    // 打一整行进去并等解析器给出 done。
    // 拆成 do_line + 两个比较任务，是因为大部分命令只有 3 个参数，
    // 只有 E（音符事件）要 4 个；分成两个包装就不用改二十几个调用点。
    //   s      含 '\n' 的整行
    //   n      s 的字符数（含 '\n'）
    // ------------------------------------------------------------------
    task do_line(input [511:0] s, input integer n, input [255:0] tag);
        integer i, guard;
        begin
            // 清标志必须在发字节之前，否则 done 可能先于清零到达
            cap_flag = 1'b0;

            // ---- 逐字节打进 line_buf ----
            for (i = 0; i < n; i = i + 1) begin
                @(negedge clk);
                byte_data  = s[8*(n-1-i) +: 8];
                byte_valid = 1'b1;
            end
            @(negedge clk);
            byte_valid = 1'b0;

            // ---- 等解析器给出 done ----
            guard = 0;
            while (!cap_flag && guard < 500) begin
                @(negedge clk);
                guard = guard + 1;
            end

            if (!cap_flag) begin
                $display("  FAIL [%0s] parse timeout", tag);
                errors = errors + 1;
            end
        end
    endtask

    task check_line(
        input [511:0] s,
        input integer n,
        input [31:0]  ecmd,
        input integer eargc,
        input integer e0,
        input integer e1,
        input integer e2,
        input         eok,
        input [255:0] tag
    );
        begin
            do_line(s, n, tag);
            if (cap_flag) begin
                if (cap_cmd !== ecmd || cap_argc !== eargc ||
                    cap_a0 !== e0 || cap_a1 !== e1 || cap_a2 !== e2 ||
                    cap_a3 !== 0 || cap_ok !== eok) begin
                    $display("  FAIL [%0s]", tag);
                    $display("       expect cmd=0x%08X argc=%0d a=(%0d,%0d,%0d,-) ok=%0b",
                             ecmd, eargc, $signed(e0), $signed(e1), $signed(e2), eok);
                    $display("       actual cmd=0x%08X argc=%0d a=(%0d,%0d,%0d,%0d) ok=%0b len=%0d ovr=%0b",
                             cap_cmd, cap_argc, cap_a0, cap_a1, cap_a2, cap_a3,
                             cap_ok, cap_len, cap_overrun);
                    errors = errors + 1;
                end else begin
                    $display("  ok   [%0s]", tag);
                end
            end
        end
    endtask

    // 四个参数的版本，给 E 命令用
    task check_line4(
        input [511:0] s,
        input integer n,
        input [31:0]  ecmd,
        input integer eargc,
        input integer e0,
        input integer e1,
        input integer e2,
        input integer e3,
        input         eok,
        input [255:0] tag
    );
        begin
            do_line(s, n, tag);
            if (cap_flag) begin
                if (cap_cmd !== ecmd || cap_argc !== eargc ||
                    cap_a0 !== e0 || cap_a1 !== e1 || cap_a2 !== e2 ||
                    cap_a3 !== e3 || cap_ok !== eok) begin
                    $display("  FAIL [%0s]", tag);
                    $display("       expect cmd=0x%08X argc=%0d a=(%0d,%0d,%0d,%0d) ok=%0b",
                             ecmd, eargc, $signed(e0), $signed(e1), $signed(e2),
                             $signed(e3), eok);
                    $display("       actual cmd=0x%08X argc=%0d a=(%0d,%0d,%0d,%0d) ok=%0b len=%0d ovr=%0b",
                             cap_cmd, cap_argc, cap_a0, cap_a1, cap_a2, cap_a3,
                             cap_ok, cap_len, cap_overrun);
                    errors = errors + 1;
                end else begin
                    $display("  ok   [%0s]", tag);
                end
            end
        end
    endtask

    initial begin
        $dumpfile("tb_bt_parse.vcd");
        $dumpvars(0, tb_bt_parse);

        #200;
        rst_n = 1'b1;
        #200;

        $display("=== bt_line_buf + bt_cmd_parse test ===");

        // ---- 无参数命令 ----
        check_line("PING\n", 5, pack4("PING", 4), 0, 0, 0, 0, 1'b1, "PING");
        check_line("VER\n",  4, pack4("VER",  3), 0, 0, 0, 0, 1'b1, "VER");
        check_line("END\n",  4, pack4("END",  3), 0, 0, 0, 0, 1'b1, "END");
        check_line("X\n",    2, pack4("X",    1), 0, 0, 0, 0, 1'b1, "X");
        check_line("KEY?\n", 5, pack4("KEY?", 4), 0, 0, 0, 0, 1'b1, "KEY?");

        // ---- 单参数 ----
        check_line("T,0\n",   4, pack4("T",1), 1, 0,   0, 0, 1'b1, "T,0");
        check_line("T,5\n",   4, pack4("T",1), 1, 5,   0, 0, 1'b1, "T,5");
        check_line("V,127\n", 6, pack4("V",1), 1, 127, 0, 0, 1'b1, "V,127");
        check_line("F,2\n",   4, pack4("F",1), 1, 2,   0, 0, 1'b1, "F,2");
        check_line("G,1\n",   4, pack4("G",1), 1, 1,   0, 0, 1'b1, "G,1");
        check_line("S,8\n",   4, pack4("S",1), 1, 8,   0, 0, 1'b1, "S,8");
        check_line("R,255\n", 6, pack4("R",1), 1, 255, 0, 0, 1'b1, "R,255");

        // ---- 负数 ----
        check_line("O,-2\n", 5, pack4("O",1), 1, -2, 0, 0, 1'b1, "O,-2");
        check_line("O,0\n",  4, pack4("O",1), 1,  0, 0, 0, 1'b1, "O,0");

        // ---- 多参数 ----
        check_line("KEY,11,127\n", 11, pack4("KEY",3), 2, 11, 127, 0, 1'b1, "KEY,11,127");
        check_line("N,60,48,31\n", 11, pack4("N",1),   3, 60, 48, 31, 1'b1, "N,60,48,31");
        check_line("SONG,500,42\n", 12, pack4("SONG",4), 2, 500, 42, 0, 1'b1, "SONG,500,42");

        // ---- 四个参数：音符事件 E,起始tick,时长tick,音高,力度 ----
        check_line4("E,48,48,60,100\n", 15, pack4("E",1), 4, 48, 48, 60, 100, 1'b1, "E,48,48,60,100");
        check_line4("E,0,1,0,1\n",       10, pack4("E",1), 4,  0,  1,  0,   1, 1'b1, "E min");
        // 注意 a0 是有符号 16 位，起始 tick 上限是 32767 而不是 65535。
        // 32767 tick ÷ 48 = 682 拍，100 BPM 下约 6.8 分钟，够用了。
        check_line4("E,32767,255,127,31\n", 19, pack4("E",1), 4, 32767, 255, 127, 31, 1'b1, "E max");
        // 下载会话的开头与结尾，顺便验证 2 字符命令字
        check_line("SB,185,600\n", 11, pack4("SB",2), 2, 185, 600, 0, 1'b1, "SB,185,600");
        check_line("SE\n", 3, pack4("SE",2), 0, 0, 0, 0, 1'b1, "SE");
        check_line("SA\n", 3, pack4("SA",2), 0, 0, 0, 0, 1'b1, "SA");

        // ---- 语法合法但命令未知：ok 仍为 1，由分发层回 ERR,2 ----
        check_line("Q,1\n", 4, pack4("Q",1), 1, 1, 0, 0, 1'b1, "Q,1 (unknown cmd)");

        // ---- 取值范围边界：-32768 ~ 32767 是合法上限 ----
        check_line("T,32767\n",   8, pack4("T",1), 1,  32767, 0, 0, 1'b1, "T,32767 (max)");
        check_line("O,-32768\n",  9, pack4("O",1), 1, -32768, 0, 0, 1'b1, "O,-32768 (min)");

        // ---- 数值溢出 ----
        // 16 位累加会回绕：65536 变成 0，而 0 是大多数参数的合法值，
        // 命令层自己查范围根本查不出来，必须在解析层拦下
        check_line("T,65536\n",   8, pack4("T",1), 1, 0, 0, 0, 1'b0, "T,65536 wraps to 0");
        check_line("V,131072\n",  9, pack4("V",1), 1, 0, 0, 0, 1'b0, "V,131072 wraps to 0");
        check_line("O,-65536\n",  9, pack4("O",1), 1, 0, 0, 0, 1'b0, "O,-65536 wraps to 0");
        // 这一条没溢出，但 -65534 截到 16 位正好是 +2，是个"看着合法"的八度值
        check_line("O,-65534\n",  9, pack4("O",1), 1, 0, 0, 0, 1'b0, "O,-65534 truncates to +2");
        // 单个参数越界，后面的参数位次不能乱（起始 tick 记 0，其余照常）
        check_line4("E,40000,48,60,20\n", 17, pack4("E",1), 4, 0, 48, 60, 20,
                    1'b0, "E start 40000 out of range");

        // ---- 语法错误 ----
        check_line("T,\n",        3, pack4("T",1), 0, 0, 0, 0, 1'b0, "T, empty arg");
        // 5 个参数：第 5 个不占位，arg_cnt 饱和在 4，ok 拉低
        check_line4("T,1,2,3,4,5\n", 12, pack4("T",1), 4, 1, 2, 3, 4, 1'b0, "too many args");
        check_line(",12\n",        4, 32'd0,       1, 12, 0, 0, 1'b0, "no command word");
        check_line("t,0\n",        4, 32'd0,       1, 0, 0, 0, 1'b0, "lowercase cmd");

        // ---- 空行：只有 \r\n，len=0，上层应当忽略 ----
        // 注意 Verilog 没有 \r 转义，必须用八进制 \015 表示 0x0D
        check_line("\015\n", 2, 32'd0, 0, 0, 0, 0, 1'b1, "blank line");

        if (errors == 0)
            $display("=== ALL PASS ===");
        else
            $display("=== %0d FAILURES ===", errors);

        $finish;
    end

endmodule
