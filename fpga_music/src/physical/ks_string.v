`timescale 1ns/1ps
// 一根弦：Karplus-Strong 拨弦物理模型的定点实现。
//
// 每个音频样本做一次：
//     x  = mem[ptr] 与 mem[ptr+1] 按 frac 线性插值   ← 波在弦上走了多远
//     lp = (x + x_prev) >>> 1                        ← 环路低通（弦的弯曲损耗，高次先死）
//     lp = lp - ((lp * atten + res) >>> 15)          ← 每圈衰减 = 延音长短，res 是余数
//     mem[ptr] = lp                                  ← 写回，波往前推一步
//
// 衰减为什么必须每个槽位都乘、不能"回卷时只乘回卷那一个"：波形周期是 N - frac/1024，
// 和指针的回卷周期差半个样本，每圈相位都漂移，只乘一个点的话增益总打在不同相位上，
// 实测衰减会比设计慢三倍，而且各音还不一样。这里写回时对每个槽位都乘一次，
// 等价于每个槽位每圈衰减一次。
// res 保存乘法的余数：整数截断会让小幅值卡住不动，误差累积后小信号仍按指数衰减。
//
// 起音：note_on 之后先用 delay_int 个样本的**滤波噪声**把延迟线灌满，相当于拨一下弦；
// 灌满后不再注入任何东西，全靠延迟线自己循环——这就是"物理建模"和加法合成的区别。
//
// 和 tools/ks_guitar.py 逐位一致（同一个 LFSR、同一种算术右移、同样的截断），
// sim/tb_ks_string.v 用 --golden 导出的样本序列逐样本比对。
//
// 时序：每个音频样本使用分级插值、滤波和衰减流水，最多八个时钟。48 kHz 下一个样本有
// 1041 个时钟，8 条弦并行也只占 4 个，余量很大。
//
// 延迟线 1024×16 bit，综合成 1 块 BSRAM（简单双口：一读一写）。
module ks_string #(
    parameter integer DEPTH        = 1024,
    parameter integer ADDR_W       = 10,
    parameter integer FRAC_BITS    = 10,
    parameter [15:0]  ATTEN_DECAY  = 16'd656,     // 每圈衰减：32768*(1-0.98)
    parameter [15:0]  ATTEN_RELEASE = 16'd5572,   // 松键后：32768*(1-0.98*0.85)
    parameter integer EXC_LP_SHIFT = 1,           // 激励噪声一阶低通
    parameter integer EXC_GAIN_Q8  = 142,         // 力度 127 的激励幅度（Q8）
    parameter [15:0]  LFSR_SEED    = 16'hACE1,
    parameter integer QUIET_LIMIT  = 4096,        // 连续这么多样本静音就收弦
    parameter integer QUIET_LEVEL  = 8            // |样本| < 这个值算静音（-72 dBFS）
) (
    input  wire                 clk,
    input  wire                 rst_n,
    input  wire                 sample_ce,     // 每个音频样本一个时钟的高脉冲
    input  wire                 note_on,       // 单拍脉冲：拨弦
    input  wire                 note_off,      // 单拍脉冲：松键（余音自然衰减）
    input  wire [ADDR_W-1:0]    delay_int,     // 来自 note_to_delay.v
    input  wire [FRAC_BITS-1:0] delay_frac,
    input  wire [6:0]           velocity,      // 1..127
    output reg  signed [15:0]   sample_out,
    output reg                  sample_valid,  // 上面这个样本有效（48 kHz）
    output wire                 active         // 还在发声（含余音）
);
    localparam integer QUIET_W = 13;

    localparam [2:0] S_IDLE=0,S_RD0=1,S_RD1=2,S_INTERP=3,S_FILTER=4,S_ATTEN=5,S_RESIDUE=6,S_WR=7;

    // ---------------------------------------------------------------- 延迟线
    reg signed [15:0] mem [0:DEPTH-1];
    reg  [ADDR_W-1:0] raddr;
    reg signed [15:0] rdata;

    // 读口（写口在主状态机里；一读一写，综合成简单双口 BSRAM）
    always @(posedge clk) begin
        rdata <= mem[raddr];
    end

    // ---------------------------------------------------------------- 状态
    reg [2:0]         state;
    reg [ADDR_W-1:0]  ptr;          // 写指针 / 当前波前位置
    reg [ADDR_W-1:0]  n_reg;        // 本音的延迟线长度 N
    reg [FRAC_BITS-1:0] frac_reg;   // 本音的分数延迟
    reg [14:0]        att_res;      // 衰减乘法的余数（误差累积）
    reg [7:0]         amp_reg;      // 力度 → 激励幅度：amp = (vel*EXC_GAIN_Q8)>>7
    reg [ADDR_W-1:0]  fill_left;    // 还剩多少样本的激励噪声要灌
    reg signed [15:0] x_prev;       // 环路低通的上一拍输入
    reg signed [15:0] exc_lp;       // 激励噪声的一阶低通状态
    reg signed [15:0] a_data;       // mem[ptr]
    reg [15:0]        lfsr;
    reg               damping_r;    // 松键后为 1
    reg               active_r;
    reg [QUIET_W-1:0] quiet_cnt;

    assign active = active_r;

    // ---------------------------------------------------------------- 组合
    // 16 位最大长度 LFSR（x^16 + x^15 + x^14 + x^12 + 1 的逆向写法，和 Python 一致）
    wire lfsr_bit  = lfsr[0] ^ lfsr[2] ^ lfsr[3] ^ lfsr[5];
    wire [15:0] lfsr_next = {lfsr_bit, lfsr[15:1]};
    // 有符号噪声：0..65535 换算到 -32768..32767（和 Python 的 s-32768 一样）
    wire signed [15:0] noise_s = $signed(lfsr_next ^ 16'h8000);

    // 激励一阶低通：exc_lp += (noise - exc_lp) >>> EXC_LP_SHIFT
    wire signed [16:0] noise_w   = {noise_s[15], noise_s};
    wire signed [16:0] exc_lp_w  = {exc_lp[15], exc_lp};
    wire signed [16:0] exc_next  = exc_lp_w + ((noise_w - exc_lp_w) >>> EXC_LP_SHIFT);
    wire signed [15:0] exc_next16 = exc_next[15:0];
    wire signed [31:0] exc_prod  = exc_next16 * $signed({1'b0, amp_reg});
    wire signed [15:0] exc_val   = exc_prod >>> 8;

    // 分数延迟插值。|a|、|b| 都是 16 位样本值，插值结果落在两者之间，
    // 所以截断到 16 位不会丢信息（和 Python 的整数结果一致）。
    // 读口有 1 拍延迟：S_RD0 发 mem[ptr+1] 的地址，到 S_WR 时 rdata 正好是它。
    wire signed [16:0] delta_a   = {a_data[15], a_data};
    wire signed [16:0] delta_b   = {rdata[15], rdata};
    wire signed [17:0] delta     = delta_b - delta_a;
    reg signed [31:0] interp_prod;
    reg signed [15:0] x_q,lp_q;
    reg signed [31:0] att_prod_q,att_sum_q;
    wire signed [16:0] x_wide    = delta_a + (interp_prod >>> FRAC_BITS);
    wire signed [15:0] x_val     = x_wide[15:0];

    // 环路低通
    wire signed [16:0] lp_sum    = {x_val[15], x_val} + {x_prev[15], x_prev};
    wire signed [15:0] lp_raw    = lp_sum >>> 1;

    // 逐圈衰减：lp -= (lp*atten + res) >>> 15，余数留在 att_res 里，
    // 这样整数乘法的截断不会把小信号"卡住"（长期平均等于精确的 1-atten/32768）。
    // 参数声明成无符号，乘法前要 $signed，否则负样本会被当成大正数。
    wire [15:0]       atten_sel = damping_r ? ATTEN_RELEASE : ATTEN_DECAY;
    wire signed [31:0] att_prod = lp_q * $signed(atten_sel);
    wire signed [31:0] att_sum = att_sum_q;
    wire signed [15:0] lp_out = lp_q - att_sum[30:15];
    wire [14:0]       att_res_n = att_sum[14:0];

    wire [ADDR_W:0]   ptr_inc   = {1'b0, ptr} + 1'b1;
    wire              wrap      = (ptr_inc >= {1'b0, n_reg});
    wire              is_quiet  = (lp_out < QUIET_LEVEL) && (lp_out > -QUIET_LEVEL);

    // ---------------------------------------------------------------- 主状态机
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            interp_prod<=0;x_q<=0;lp_q<=0;att_prod_q<=0;att_sum_q<=0;
            state      <= S_IDLE;
            ptr        <= {ADDR_W{1'b0}};
            raddr      <= {ADDR_W{1'b0}};
            n_reg      <= {ADDR_W{1'b0}};
            frac_reg   <= {FRAC_BITS{1'b0}};
            att_res    <= 15'd0;
            amp_reg    <= 8'd0;
            fill_left  <= {ADDR_W{1'b0}};
            x_prev     <= 16'sd0;
            exc_lp     <= 16'sd0;
            a_data     <= 16'sd0;
            lfsr       <= LFSR_SEED;
            damping_r  <= 1'b0;
            active_r   <= 1'b0;
            quiet_cnt  <= {QUIET_W{1'b0}};
            sample_out <= 16'sd0;
            sample_valid <= 1'b0;
        end else begin
            sample_valid <= 1'b0;

            // ---- 拨弦：随时都可以打断当前音 ----
            if (note_on) begin
                state     <= S_IDLE;
                ptr       <= {ADDR_W{1'b0}};
                n_reg     <= delay_int;
                frac_reg  <= delay_frac;
                att_res   <= 15'd0;
                amp_reg   <= (velocity * EXC_GAIN_Q8) >> 7;
                fill_left <= delay_int;
                x_prev    <= 16'sd0;
                exc_lp    <= 16'sd0;
                damping_r <= 1'b0;
                active_r  <= 1'b1;
                quiet_cnt <= {QUIET_W{1'b0}};
            end else if (note_off && active_r) begin
                damping_r <= 1'b1;
            end

            if (!note_on) begin
                case (state)
                    // ---------------------------------------------- 空闲
                    S_IDLE: begin
                        if (active_r && sample_ce) begin
                            if (fill_left != {ADDR_W{1'b0}}) begin
                                // 灌激励噪声：单拍完成，不占读口
                                lfsr       <= lfsr_next;
                                exc_lp     <= exc_next16;
                                mem[ptr]   <= exc_val;
                                ptr        <= (fill_left == {{(ADDR_W-1){1'b0}}, 1'b1})
                                              ? {ADDR_W{1'b0}} : ptr + 1'b1;
                                fill_left  <= fill_left - 1'b1;
                                sample_out <= exc_val;
                                sample_valid <= 1'b1;
                            end else begin
                                raddr <= ptr;          // 发起第一个读
                                state <= S_RD0;
                            end
                        end
                    end

                    // ---------------------------------------------- 发第二个抽头的地址
                    // 第二抽头是"下一个写位置"，也就是 N 个样本之前写进去的那个值；
                    // 走到末尾时要接回 0，不能读 mem[N]（那是没写过的旧数据）。
                    S_RD0: begin
                        raddr  <= wrap ? {ADDR_W{1'b0}} : ptr + 1'b1;
                        state  <= S_RD1;
                    end

                    // ---------------------------------------------- 收 mem[ptr]
                    S_RD1: begin
                        a_data <= rdata;
                        state <= S_INTERP;
                    end

                    // ---------------------------------------------- 算 + 写回
                    S_INTERP: begin interp_prod<=delta*$signed({1'b0,frac_reg});state<=S_FILTER;end
                    S_FILTER: begin x_q<=x_val;lp_q<=lp_raw;state<=S_ATTEN;end
                    S_ATTEN: begin att_prod_q<=att_prod;state<=S_RESIDUE;end
                    S_RESIDUE: begin att_sum_q<=att_prod_q+$signed({1'b0,att_res});state<=S_WR;end
                    S_WR: begin
                        mem[ptr]   <= lp_out;
                        ptr        <= wrap ? {ADDR_W{1'b0}} : ptr + 1'b1;
                        x_prev     <= x_q;
                        att_res    <= att_res_n;
                        sample_out <= lp_out;
                        sample_valid <= 1'b1;
                        state      <= S_IDLE;

                        if (!is_quiet) begin
                            quiet_cnt <= {QUIET_W{1'b0}};
                        end else if (quiet_cnt == QUIET_LIMIT) begin
                            active_r  <= 1'b0;         // 余音散尽，收弦
                        end else begin
                            quiet_cnt <= quiet_cnt + 1'b1;
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
