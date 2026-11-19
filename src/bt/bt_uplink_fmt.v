`timescale 1ns/1ps
// ============================================================================
// bt_uplink_fmt.v -- 板子 -> 手机 的消息组包器
//
// 把「消息类型 + 几个数」变成一行 ASCII 文本，比如
//     msg=K,  n0=60, n1=20, n2=1234  ->  "K,60,20,1234\n"
//     msg=KEYS, keys=...             ->  "KEYS,60,61,62,...,71\n"
//
// 做法：先整条消息拼进一个 64 字节的小缓冲，拼完再按 out_valid/out_ready
// 握手一个个吐给 bt_tx_arb。分两步是因为拼装过程要跑十进制拆位（多周期），
// 若边拼边发，握手会让状态机到处是「等 ready」的分支，很难读。
//
// 十进制拆位：用「反复减 10 的幂」，不用除法器。
//   24 位最大 16777215，最多 8 位；每位最多减 9 次，最坏 72 拍 ≈ 1.4 us。
//   比双 dabble 好懂，代价只是多几十个周期，而串口本身发一个字节就要 87 us。
//
// 缓冲长度：最长的是 KEYS —— 前缀 5 + 12 个三位数 36 + 11 个逗号 + 换行
//   = 53 字节，所以 64 字节够。
//
// 消息类型编码要和 bt_cmd_apply 保持一致。
// ============================================================================
module bt_uplink_fmt (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        req,          // 单拍请求
    input  wire [3:0]  msg,          // 消息类型，见下面的 M_xxx
    input  wire [23:0] n0,           // 三个数字参数
    input  wire [23:0] n1,
    input  wire [23:0] n2,
    input  wire [83:0] keys,         // KEYS 回读用

    output reg         out_valid,
    output reg  [7:0]  out_data,
    input  wire        out_ready,

    output reg         busy,         // 从 req 到最后一个字节发出，一直为高
    output reg         done          // 最后一个字节发完，单拍
);

    // ---- 消息类型 ----
    localparam [3:0] M_OK   = 4'd0,
                     M_PONG = 4'd1,
                     M_RDY  = 4'd2,
                     M_ERR  = 4'd3,
                     M_DONE = 4'd4,
                     M_KEYS = 4'd5,
                     M_K    = 4'd6,
                     M_KO   = 4'd7,
                     M_VER  = 4'd8,
                     M_STATE= 4'd9,
                     M_VAL  = 4'd10;

    // ---- 前缀字面量：每条消息 8 字节一格，'\0' 之后的不用 ----
    reg [7:0]  lit_rom [0:127];
    reg [3:0]  lit_len_rom [0:15];

    // ---- 10 的幂，拆位用 ----
    reg [23:0] pow_rom [0:7];

    integer i;
    initial begin
        for (i = 0; i < 128; i = i + 1) lit_rom[i] = 8'd0;
        for (i = 0; i < 16;  i = i + 1) lit_len_rom[i] = 4'd0;

        // "OK"
        lit_rom[0*8+0] = "O"; lit_rom[0*8+1] = "K";
        lit_len_rom[0] = 4'd2;
        // "PONG"
        lit_rom[1*8+0] = "P"; lit_rom[1*8+1] = "O";
        lit_rom[1*8+2] = "N"; lit_rom[1*8+3] = "G";
        lit_len_rom[1] = 4'd4;
        // "RDY"
        lit_rom[2*8+0] = "R"; lit_rom[2*8+1] = "D"; lit_rom[2*8+2] = "Y";
        lit_len_rom[2] = 4'd3;
        // "ERR,"
        lit_rom[3*8+0] = "E"; lit_rom[3*8+1] = "R";
        lit_rom[3*8+2] = "R"; lit_rom[3*8+3] = ",";
        lit_len_rom[3] = 4'd4;
        // "DONE,"
        lit_rom[4*8+0] = "D"; lit_rom[4*8+1] = "O"; lit_rom[4*8+2] = "N";
        lit_rom[4*8+3] = "E"; lit_rom[4*8+4] = ",";
        lit_len_rom[4] = 4'd5;
        // "KEYS,"
        lit_rom[5*8+0] = "K"; lit_rom[5*8+1] = "E"; lit_rom[5*8+2] = "Y";
        lit_rom[5*8+3] = "S"; lit_rom[5*8+4] = ",";
        lit_len_rom[5] = 4'd5;
        // "K,"
        lit_rom[6*8+0] = "K"; lit_rom[6*8+1] = ",";
        lit_len_rom[6] = 4'd2;
        // "KO,"
        lit_rom[7*8+0] = "K"; lit_rom[7*8+1] = "O"; lit_rom[7*8+2] = ",";
        lit_len_rom[7] = 4'd3;
        // "VER,v2"
        lit_rom[8*8+0] = "V"; lit_rom[8*8+1] = "E"; lit_rom[8*8+2] = "R";
        lit_rom[8*8+3] = ","; lit_rom[8*8+4] = "M"; lit_rom[8*8+5] = "1";
        lit_len_rom[8] = 4'd6;
        // "STATE,"
        lit_rom[9*8+0] = "S"; lit_rom[9*8+1] = "T"; lit_rom[9*8+2] = "A";
        lit_rom[9*8+3] = "T"; lit_rom[9*8+4] = "E"; lit_rom[9*8+5] = ",";
        lit_len_rom[9] = 4'd6;
        // "VAL,"
        lit_rom[10*8+0] = "V"; lit_rom[10*8+1] = "A";
        lit_rom[10*8+2] = "L"; lit_rom[10*8+3] = ",";
        lit_len_rom[10] = 4'd4;

        pow_rom[0] = 24'd1;
        pow_rom[1] = 24'd10;
        pow_rom[2] = 24'd100;
        pow_rom[3] = 24'd1000;
        pow_rom[4] = 24'd10000;
        pow_rom[5] = 24'd100000;
        pow_rom[6] = 24'd1000000;
        pow_rom[7] = 24'd10000000;
    end

    // ---- 状态 ----
    localparam [2:0] S_IDLE   = 3'd0,
                     S_PREF   = 3'd1,
                     S_FIELD  = 3'd2,
                     S_PUSH   = 3'd3,
                     S_ND_INIT= 3'd4,
                     S_ND     = 3'd5,
                     S_STREAM = 3'd6,
                     S_END    = 3'd7;

    reg [2:0]  st;
    reg [3:0]  msg_r;
    reg [23:0] n0_r, n1_r, n2_r;
    reg [83:0] keys_r;

    reg [7:0]  mem [0:63] /* synthesis syn_ramstyle="block_ram" */;
    reg [6:0]  wp;          // 写指针
    reg [6:0]  rd;          // 读指针
    // 5 位：KEYS 要数到 23（12 个数字 + 11 个逗号 + 终止），4 位装不下
    reg [4:0]  field;       // 当前处理到第几个字段
    reg [3:0]  lit_i;

    reg [7:0]  pend;        // 待压入缓冲的一个字节
    reg [1:0]  push_ret;    // 压完之后去哪：0=字段 1=拆位 2=发送

    reg [23:0] nd_val;      // 拆位：剩余值
    reg [23:0] nd_pow;      // 拆位：当前位的权重
    reg [3:0]  nd_d;        // 拆位：当前位的数字
    reg [2:0]  nd_pos;      // 拆位：第几位（7..0）
    reg        nd_printed;  // 拆位：已经输出过非零位（用于压前导零）

    // 拆位取数：键位表按 field/2 选槽
    reg [23:0] keys_sel;
    // field/2 就是键槽号。必须用 field[4:1]：只取 [3:1] 的话
    // field 到 16 时会绕回 0，第 9 个键开始就重复前 4 个音。
    always @(*) begin
        case (field[4:1])
            4'd0:  keys_sel = {17'd0, keys_r[0*7  +: 7]};
            4'd1:  keys_sel = {17'd0, keys_r[1*7  +: 7]};
            4'd2:  keys_sel = {17'd0, keys_r[2*7  +: 7]};
            4'd3:  keys_sel = {17'd0, keys_r[3*7  +: 7]};
            4'd4:  keys_sel = {17'd0, keys_r[4*7  +: 7]};
            4'd5:  keys_sel = {17'd0, keys_r[5*7  +: 7]};
            4'd6:  keys_sel = {17'd0, keys_r[6*7  +: 7]};
            4'd7:  keys_sel = {17'd0, keys_r[7*7  +: 7]};
            4'd8:  keys_sel = {17'd0, keys_r[8*7  +: 7]};
            4'd9:  keys_sel = {17'd0, keys_r[9*7  +: 7]};
            4'd10: keys_sel = {17'd0, keys_r[10*7 +: 7]};
            default: keys_sel = {17'd0, keys_r[11*7 +: 7]};
        endcase
    end

    // Address the next byte on the same edge that consumes the current one.
    // The registered RAM output stays stable while valid is backpressured.
    wire write_prefix = (st==S_PREF) && lit_i<lit_len_rom[msg_r];
    wire write_message = rst_n && (write_prefix || st==S_PUSH);
    wire [7:0] message_byte = write_prefix ? lit_rom[{msg_r,3'b000}+lit_i] : pend;
    wire pop_byte = out_valid && out_ready;
    wire [6:0] fetch_address = rd + {6'd0,pop_byte};
    wire fetch_byte = rst_n && st==S_STREAM && (!out_valid || out_ready) &&
                      fetch_address<wp;
    // Formatting and sending are mutually exclusive, allowing a single RAM port.
    wire [5:0] message_address = write_message ? wp[5:0] : fetch_address[5:0];
    always @(posedge clk) begin
        if(write_message) mem[message_address]<=message_byte;
        else if(fetch_byte) out_data<=mem[message_address];
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st         <= S_IDLE;
            msg_r      <= 4'd0;
            n0_r       <= 24'd0;
            n1_r       <= 24'd0;
            n2_r       <= 24'd0;
            keys_r     <= 84'd0;
            wp         <= 7'd0;
            rd         <= 7'd0;
            field      <= 4'd0;
            lit_i      <= 4'd0;
            pend       <= 8'd0;
            push_ret   <= 2'd0;
            nd_val     <= 24'd0;
            nd_pow     <= 24'd0;
            nd_d       <= 4'd0;
            nd_pos     <= 3'd0;
            nd_printed <= 1'b0;
            out_valid  <= 1'b0;
            busy       <= 1'b0;
            done       <= 1'b0;
        end else begin
            done <= 1'b0;

            case (st)
            // ==========================================================
            S_IDLE: begin
                if (req) begin
                    msg_r  <= msg;
                    n0_r   <= n0;
                    n1_r   <= n1;
                    n2_r   <= n2;
                    keys_r <= keys;
                    wp     <= 7'd0;
                    rd     <= 7'd0;
                    field  <= 4'd0;
                    lit_i  <= 4'd0;
                    busy   <= 1'b1;
                    st     <= S_PREF;
                end
            end

            // ==========================================================
            // 压前缀字面量
            S_PREF: begin
                if (lit_i < lit_len_rom[msg_r]) begin
                    wp      <= wp + 7'd1;
                    lit_i   <= lit_i + 4'd1;
                end else begin
                    st <= S_FIELD;
                end
            end

            // ==========================================================
            // 决定下一个字段：数字 / 逗号 / 换行
            S_FIELD: begin
                case (msg_r)

                // ---- 无参数消息，直接换行收尾 ----
                M_OK, M_PONG, M_RDY, M_VER: begin
                    pend     <= 8'h0A;
                    push_ret <= 2'd2;
                    st       <= S_PUSH;
                end

                // ---- "ERR,c" / "DONE,n" ----
                M_ERR, M_DONE: begin
                    if (field == 4'd0) begin
                        nd_val <= n0_r;
                        field  <= 4'd1;
                        st     <= S_ND_INIT;
                    end else begin
                        pend     <= 8'h0A;
                        push_ret <= 2'd2;
                        st       <= S_PUSH;
                    end
                end

                // ---- "K,pitch,vel,ms" ----
                M_K: begin
                    case (field)
                    4'd0: begin nd_val <= n0_r; field <= 4'd1; st <= S_ND_INIT; end
                    4'd1: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 4'd2; st <= S_PUSH; end
                    4'd2: begin nd_val <= n1_r; field <= 4'd3; st <= S_ND_INIT; end
                    4'd3: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 4'd4; st <= S_PUSH; end
                    4'd4: begin nd_val <= n2_r; field <= 4'd5; st <= S_ND_INIT; end
                    default: begin pend <= 8'h0A; push_ret <= 2'd2; st <= S_PUSH; end
                    endcase
                end

                // ---- "STATE,run,song,tick" ----
                M_STATE: begin
                    case (field)
                    4'd0: begin nd_val <= n0_r; field <= 4'd1; st <= S_ND_INIT; end
                    4'd1: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 4'd2; st <= S_PUSH; end
                    4'd2: begin nd_val <= n1_r; field <= 4'd3; st <= S_ND_INIT; end
                    4'd3: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 4'd4; st <= S_PUSH; end
                    4'd4: begin nd_val <= n2_r; field <= 4'd5; st <= S_ND_INIT; end
                    default: begin pend <= 8'h0A; push_ret <= 2'd2; st <= S_PUSH; end
                    endcase
                end

                // ---- "VAL,id,value,src" ----
                M_VAL: begin
                    case (field)
                    5'd0: begin nd_val <= n0_r; field <= 5'd1; st <= S_ND_INIT; end
                    5'd1: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 5'd2; st <= S_PUSH; end
                    5'd2: begin nd_val <= n1_r; field <= 5'd3; st <= S_ND_INIT; end
                    5'd3: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 5'd4; st <= S_PUSH; end
                    5'd4: begin nd_val <= n2_r; field <= 5'd5; st <= S_ND_INIT; end
                    default: begin pend <= 8'h0A; push_ret <= 2'd2; st <= S_PUSH; end
                    endcase
                end

                // ---- "KO,pitch,ms" ----
                M_KO: begin
                    case (field)
                    4'd0: begin nd_val <= n0_r; field <= 4'd1; st <= S_ND_INIT; end
                    4'd1: begin pend <= 8'h2C; push_ret <= 2'd0; field <= 4'd2; st <= S_PUSH; end
                    4'd2: begin nd_val <= n1_r; field <= 4'd3; st <= S_ND_INIT; end
                    default: begin pend <= 8'h0A; push_ret <= 2'd2; st <= S_PUSH; end
                    endcase
                end

                // ---- "KEYS,p0,...,p11"：偶数位放数字，奇数位放逗号 ----
                M_KEYS: begin
                    // 注意写 5'd23：写成 4'd23 会被截断成 7，第 4 个键就收尾了
                    if (field >= 5'd23) begin
                        pend     <= 8'h0A;
                        push_ret <= 2'd2;
                        st       <= S_PUSH;
                    end else if (field[0] == 1'b0) begin
                        nd_val <= keys_sel;
                        field  <= field + 4'd1;
                        st     <= S_ND_INIT;
                    end else begin
                        pend     <= 8'h2C;
                        push_ret <= 2'd0;
                        field    <= field + 4'd1;
                        st       <= S_PUSH;
                    end
                end

                default: begin
                    pend     <= 8'h0A;
                    push_ret <= 2'd2;
                    st       <= S_PUSH;
                end
                endcase
            end

            // ==========================================================
            // 把 pend 压进缓冲
            S_PUSH: begin
                wp      <= wp + 7'd1;
                case (push_ret)
                    2'd0:    st <= S_FIELD;
                    2'd1:    st <= S_ND;
                    default: st <= S_STREAM;
                endcase
            end

            // ==========================================================
            // 拆位初始化：从最高位 10^7 开始
            S_ND_INIT: begin
                nd_pow     <= pow_rom[3'd7];
                nd_pos     <= 3'd7;
                nd_d       <= 4'd0;
                nd_printed <= 1'b0;
                st         <= S_ND;
            end

            // ==========================================================
            // 反复减当前权重，减几次就是这一位的数字
            S_ND: begin
                if (nd_val >= nd_pow) begin
                    nd_val <= nd_val - nd_pow;
                    nd_d   <= nd_d + 4'd1;
                end else if (nd_d != 4'd0 || nd_printed || nd_pos == 3'd0) begin
                    // 这一位要输出
                    pend       <= 8'h30 + {4'd0, nd_d};   // '0' + 数字
                    nd_printed <= 1'b1;
                    nd_d       <= 4'd0;
                    if (nd_pos == 3'd0) begin
                        push_ret <= 2'd0;                 // 最后一位，回字段
                    end else begin
                        push_ret <= 2'd1;                 // 还有高位，继续拆
                        nd_pos   <= nd_pos - 3'd1;
                        nd_pow   <= pow_rom[nd_pos - 3'd1];  // 注意用的是减之前的值
                    end
                    st <= S_PUSH;
                end else begin
                    // 前导零，跳过这一位
                    nd_pos <= nd_pos - 3'd1;
                    nd_pow <= pow_rom[nd_pos - 3'd1];
                    nd_d   <= 4'd0;
                end
            end

            // ==========================================================
            // 按握手把缓冲吐出去
            S_STREAM: begin
                if (out_valid && out_ready) begin
                    rd <= rd + 7'd1;
                    if (rd + 7'd1 == wp) begin
                        out_valid <= 1'b0;
                        st        <= S_END;
                    end
                end else if (!out_valid && rd < wp) begin
                    out_valid <= 1'b1;
                end else if (!out_valid && rd >= wp) begin
                    st <= S_END;
                end
            end

            // ==========================================================
            S_END: begin
                busy <= 1'b0;
                done <= 1'b1;
                st   <= S_IDLE;
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule

