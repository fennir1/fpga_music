`timescale 1ns/1ps
// ============================================================================
// bt_up_arb.v -- 上行消息仲裁（谁的消息先发）
//
// 默认四路上行源；bt_app_link 使用第五路 GET/VAL，选择位宽随 N 扩展：
//   0  bt_cmd_apply       控制命令应答（OK / PONG / KEYS / ERR ...）
//   1  bt_song_writer     下载应答（RDY / DONE / ERR）
//   2  bt_note_monitor    演奏记录（K / KO）
//   3  bt_status_snapshot 周期状态（STATE）
//   4  GET 参数快照（仅 N=5 的配置）
//
// 为什么不能直接四路并联到组包器：
//   bt_uplink_fmt 一次只拼一条消息，busy 期间的 req 会被直接丢掉。
//   所以要先在这里挑一路，等这条消息真的发完（fmt_done）再放下一路。
//
// 优先级：编号小的优先。控制应答关系到手机能不能继续操作，
//   演奏记录关系到手上的手感，状态行是幂等的、丢一帧补一帧，排最后。
//
// 握手顺序（这个顺序不能省）：
//   fmt_done → 本模块给源发 ack → 等源的 req 真的落下 → 才回去挑下一路。
//   少了"等 req 落下"这一步，下一拍会挑到同一个源，同一条消息发两遍 ——
//   因为 ack 是寄存器输出，源要到下一个时钟沿才看到它。
//
// 源的约定（硬要求）：收到 ack 必须在本拍之内把 req 拉低。
//   四个源都是这么写的，各自的 testbench 也都查了 req 会不会落下。
// ============================================================================
module bt_up_arb #(
    parameter integer N = 4,
    parameter integer SEL_W = (N>1) ? $clog2(N) : 1
)(
    input  wire        clk,
    input  wire        rst_n,

    // 四路请求（电平，保持到 ack）
    input  wire [N-1:0] src_req,
    output reg  [N-1:0] src_ack,

    // 当前选中哪一路：外面用它做数据 mux
    output reg  [SEL_W-1:0] sel,

    // 交给 bt_uplink_fmt
    output reg         fmt_req,      // 单拍
    input  wire        fmt_done
);

    localparam [1:0] S_IDLE = 2'd0,
                     S_WAIT = 2'd1,
                     S_FALL = 2'd2;

    reg [1:0] st;

    // 最低位优先的优先编码器
    reg [SEL_W-1:0] pick;
    integer   i;
    always @(*) begin
        pick = {SEL_W{1'b0}};
        for (i = N - 1; i >= 0; i = i - 1) begin
            if (src_req[i]) pick = i[SEL_W-1:0];
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st      <= S_IDLE;
            sel     <= {SEL_W{1'b0}};
            fmt_req <= 1'b0;
            src_ack <= {N{1'b0}};
        end else begin
            fmt_req <= 1'b0;            // 默认单拍
            src_ack <= {N{1'b0}};

            case (st)
            // 挑一路，打一拍 fmt_req。sel 在这一拍末就稳定了，
            // 组包器下一拍采样时数据 mux 已经跟着 sel 切过去了。
            S_IDLE: begin
                if (|src_req) begin
                    sel     <= pick;
                    fmt_req <= 1'b1;
                    st      <= S_WAIT;
                end
            end

            // 等这条消息整条发完
            S_WAIT: begin
                if (fmt_done) begin
                    src_ack[sel] <= 1'b1;
                    st           <= S_FALL;
                end
            end

            // 等源把 req 拉低，避免同一拍又挑到它
            S_FALL: begin
                if (!src_req[sel]) st <= S_IDLE;
            end

            default: st <= S_IDLE;
            endcase
        end
    end

endmodule

