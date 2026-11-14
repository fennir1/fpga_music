`timescale 1ns/1ps
// ============================================================================
// bt_cmd_parse.v -- 把一行文本拆成「命令字 + 最多 4 个整数参数」
//
// 输入是 bt_line_buf 里攒好的一行（通过 rd_addr / rd_data 自己走地址），
// 输出与具体命令无关的通用结果：
//   cmd_code  命令字左对齐到 32 位，例如 "PING"、"KEY?"、"T"
//             （1 字符命令是 "T\0\0\0"，即 8'h54_000000）
//   a0..a3    四个参数，有符号 16 位（只有 O 命令会用到负数）
//   arg_cnt   实际给了几个参数（0..4）
//   ok        语法合法；不合法时上层回 ERR,2
//
// 为什么从 3 个扩到 4 个：
//   下载一首歌要用 "E,起始tick,时长tick,音高,力度" —— 四个值。
//   硬塞成三个就得把力度和音高打包成一个数，App 那边多一步拆分，
//   对协议可读性不好，不如直接把解析器加宽一个参数。
//
// 为什么用 32 位字符码而不是枚举：
//   命令表在文档里改一次，枚举就得在解析器和分发器两处同步改；
//   而字符码可以直接和字面量比较（cmd_code == "PING"），
//   加一条命令只需要动分发器那一处。
//
// 流程：IDLE → BYTE(逐字节) → FINAL(收尾提交最后一个参数) → IDLE
//   每字节一个时钟，行最长 64 字节，所以最慢 66 拍，远小于 1 个 tick。
//
// 语法规则（对应协议 2.2）：
//   命令字   大写字母，或 '?'（KEY? 用）
//   分隔符   半角逗号
//   参数     十进制；负号只允许出现在参数开头
//   空参数   T,  或  ,12  → ok = 0
//   多参数   超过 4 个 → ok = 0
//   超范围   超出 -32768 ~ 32767 → ok = 0
//            参数寄存器是有符号 16 位，再大就装不下。不能靠截断后交给
//            各命令自己查范围：截断会把值变成一个"看起来合法"的负数或小数
//            （-65534 → +2），范围检查就漏过去了。正常参数里最大的是
//            起始 tick，上限 32767（约 682 拍），够用。
// ============================================================================
module bt_cmd_parse #(
    parameter integer MAX_LEN = 64
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,       // 一行就绪，拉一拍
    input  wire [6:0]  len,         // 本行字节数

    output reg  [5:0]  rd_addr,     // 组合读地址
    input  wire [7:0]  rd_data,

    output reg  [31:0] cmd_code,
    output reg  signed [15:0] a0,
    output reg  signed [15:0] a1,
    output reg  signed [15:0] a2,
    output reg  signed [15:0] a3,
    output reg  [2:0]  arg_cnt,
    output reg         ok,
    output reg         done         // 解析结束，拉一拍
);

    localparam [1:0] S_IDLE  = 2'd0;
    localparam [1:0] S_BYTE  = 2'd1;
    localparam [1:0] S_FINAL = 2'd2, S_FETCH = 2'd3;

    reg [1:0]  st;
    reg [6:0]  idx;

    reg [31:0] cbuf;        // 命令字，右对齐累积
    reg [2:0]  clen;
    reg        in_arg;      // 已经越过第一个逗号
    reg [2:0]  rcnt;        // 已提交的参数个数，饱和在 4
    reg [15:0] val;         // 当前参数已累积的值（未经过符号处理）
    reg        neg;
    reg        has_digit;

    wire [7:0] c = rd_data;

    // val*10+digit 用 20 位算（最大 65535*10+9，19 位就够，留一位余量）。
    // 用 16 位算会回绕：65536 变成 0，再乘什么都还是 0，范围检查就形同虚设。
    wire [19:0] val_next = ({4'd0, val} << 3) + ({4'd0, val} << 1) + {16'd0, c - 8'h30};
    wire is_alpha = (c >= 8'h41) && (c <= 8'h5A);
    wire is_qmark = (c == 8'h3F);
    wire is_digit = (c >= 8'h30) && (c <= 8'h39);
    wire is_comma = (c == 8'h2C);
    wire is_minus = (c == 8'h2D);

    // 把当前累积值提交成第 rcnt 个参数。
    // 超过 4 个就只报错，不再占位，这样 arg_cnt 保持在 4 而不是回绕成 0。
    task commit_arg;
        reg signed [16:0] sv;       // 17 位有符号：能装 -65535..65535，先算再判范围
        begin
            sv = neg ? -$signed({1'b0, val}) : $signed({1'b0, val});

            if (rcnt == 3'd4) begin
                ok <= 1'b0;             // 参数过多，不占位
            end else begin
                if (sv < -17'sd32768 || sv > 17'sd32767) begin
                    // 装不进 16 位有符号寄存器。这一条不能省：例如 O,-65534，
                    // 截到 16 位正好是 +2，看着是个完全合法的八度值。
                    // 这个参数记 0，占位照旧，整行由 ok=0 作废。
                    ok <= 1'b0;
                end else begin
                    case (rcnt)
                        3'd0: a0 <= sv[15:0];
                        3'd1: a1 <= sv[15:0];
                        3'd2: a2 <= sv[15:0];
                        3'd3: a3 <= sv[15:0];
                    endcase
                end
                rcnt <= rcnt + 3'd1;
            end
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st       <= S_IDLE;
            idx      <= 7'd0;
            rd_addr  <= 6'd0;
            cbuf     <= 32'd0;
            clen     <= 3'd0;
            in_arg   <= 1'b0;
            rcnt     <= 3'd0;
            val      <= 16'd0;
            neg      <= 1'b0;
            has_digit<= 1'b0;
            cmd_code <= 32'd0;
            a0       <= 16'sd0;
            a1       <= 16'sd0;
            a2       <= 16'sd0;
            a3       <= 16'sd0;
            arg_cnt  <= 3'd0;
            ok       <= 1'b0;
            done     <= 1'b0;
        end else begin
            done <= 1'b0;

            case (st)
            // ------------------------------------------------------------
            S_IDLE: begin
                if (start) begin
                    idx      <= 7'd0;
                    rd_addr  <= 6'd0;
                    cbuf     <= 32'd0;
                    clen     <= 3'd0;
                    in_arg   <= 1'b0;
                    rcnt     <= 3'd0;
                    val      <= 16'd0;
                    neg      <= 1'b0;
                    has_digit<= 1'b0;
                    // 参数寄存器每行清零，避免上一条命令的残值被误用
                    a0       <= 16'sd0;
                    a1       <= 16'sd0;
                    a2       <= 16'sd0;
                    a3       <= 16'sd0;
                    arg_cnt  <= 3'd0;
                    ok       <= 1'b1;          // 先认为合法，出错再拉低

                    if (len == 7'd0) begin
                        st <= S_FINAL;         // 空行
                    end else begin
                        st <= S_FETCH;
                    end
                end
            end

            // ------------------------------------------------------------
            S_FETCH: st <= S_BYTE;

            S_BYTE: begin
                if (!in_arg) begin
                    // ---- 还在读命令字 ----
                    if (is_comma) begin
                        if (clen == 3'd0) ok <= 1'b0;   // ",12" 这种没有命令字
                        in_arg    <= 1'b1;
                        val       <= 16'd0;
                        neg       <= 1'b0;
                        has_digit <= 1'b0;
                    end else if (is_alpha || is_qmark) begin
                        cbuf <= {cbuf[23:0], c};
                        if (clen == 3'd4) ok <= 1'b0;   // 命令字超过 4 字符
                        else              clen <= clen + 3'd1;
                    end else begin
                        ok <= 1'b0;                     // 非法字符
                    end
                end else begin
                    // ---- 在读参数 ----
                    if (is_comma) begin
                        if (!has_digit) ok <= 1'b0;     // 空参数
                        else            commit_arg();
                        val       <= 16'd0;
                        neg       <= 1'b0;
                        has_digit <= 1'b0;
                    end else if (is_minus) begin
                        if (has_digit) ok <= 1'b0;      // 负号只能在参数开头
                        else           neg <= 1'b1;
                    end else if (is_digit) begin
                        if (val_next > 20'd65535) begin
                            // 数值太大：钳到上限并且整行按语法错误上报。
                            // 钳住而不是让它回绕，是因为回绕后的值可能正好合法
                            // （65536 → 0，0 是音高/力度/速度的合法值）
                            val <= 16'hFFFF;
                            ok  <= 1'b0;
                        end else begin
                            val <= val_next[15:0];
                        end
                        has_digit <= 1'b1;
                    end else begin
                        ok <= 1'b0;
                    end
                end

                idx     <= idx + 7'd1;
                rd_addr <= rd_addr + 6'd1;
                if (idx + 7'd1 >= len) st <= S_FINAL;
                else st <= S_FETCH;
            end

            // ------------------------------------------------------------
            S_FINAL: begin
                // 收尾：行尾那个参数还没提交
                if (in_arg) begin
                    if (!has_digit) ok <= 1'b0;
                    else            commit_arg();
                end

                // 命令字左对齐到 32 位
                case (clen)
                    3'd0:    cmd_code <= 32'd0;
                    3'd1:    cmd_code <= cbuf << 24;
                    3'd2:    cmd_code <= cbuf << 16;
                    3'd3:    cmd_code <= cbuf << 8;
                    default: cmd_code <= cbuf;
                endcase

                // arg_cnt 在写过 a0..a3 之后才稳定，这里用行尾实际个数。
                // rcnt 已经饱和在 4，所以不会回绕成 0。
                arg_cnt <= (in_arg && has_digit && (rcnt != 3'd4)) ? (rcnt + 3'd1)
                                                                   : rcnt;

                done <= 1'b1;
                st   <= S_IDLE;
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule
