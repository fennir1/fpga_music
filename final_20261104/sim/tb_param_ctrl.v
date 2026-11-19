`timescale 1ns/1ps
// ============================================================================
// tb_param_ctrl.v -- 参数控制 v1 的模块级验证
//   A. bt_cmd_apply: BR/WD/PB/FXB/GET、测试模式锁定、F,0 旁路语义
//   B. slider_controls: 蓝牙设置、来源、实体接管阈值、测试模式覆盖
//   C. bt_uplink_fmt: VAL,id,value,src 组包
// ============================================================================
module tb_param_ctrl;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;
    integer errors = 0;

    task check(input cond, input [255:0] msg);
        begin
            if (!cond) begin
                $display("** FAIL: %0s", msg);
                errors = errors + 1;
            end
        end
    endtask

    // ======================================================================
    // A. bt_cmd_apply
    // ======================================================================
    reg         cmd_valid = 0;
    reg  [31:0] cmd_code = 0;
    reg  signed [15:0] a0 = 0;
    reg  [2:0]  arg_cnt = 0;
    reg         test_mode = 0;
    wire        br_set, wd_set, pb_set, fxb_set, fxb_val;
    wire [6:0]  br_val, wd_val, pb_val;
    wire        get_set;
    wire [3:0]  get_id;
    wire        t_set, v_set, o_set, f_set, b_set, m_set, l_set;
    wire [2:0]  t_val;
    wire [6:0]  v_val;
    wire signed [3:0] o_val;
    wire [1:0]  f_val;
    wire        b_val, m_val, l_val;
    wire        reply_req;
    wire [3:0]  reply_msg;
    wire [23:0] reply_n0;
    reg         reply_ack = 0;

    bt_cmd_apply u_apply (
        .clk(clk), .rst_n(rst_n),
        .blocked_cmd(1'b0), .song_end(1'b0),
        .cmd_valid(cmd_valid), .cmd_code(cmd_code),
        .a0(a0), .a1(16'sd0), .ok(1'b1), .arg_cnt(arg_cnt),
        .test_mode(test_mode),
        .ovf_pulse(1'b0),
        .song_sel(), .run(), .restart(),
        .local_song_next(1'b0), .local_play_toggle(1'b0), .dl_valid(1'b0),
        .kt_wr_en(), .kt_idx(), .kt_pitch(), .kt_notes(84'd0),
        .t_set(t_set), .t_val(t_val),
        .v_set(v_set), .v_val(v_val),
        .o_set(o_set), .o_val(o_val),
        .f_set(f_set), .f_val(f_val),
        .b_set(b_set), .b_val(b_val),
        .m_set(m_set), .m_val(m_val),
        .l_set(l_set), .l_val(l_val),
        .br_set(br_set), .br_val(br_val),
        .wd_set(wd_set), .wd_val(wd_val),
        .pb_set(pb_set), .pb_val(pb_val),
        .fxb_set(fxb_set), .fxb_val(fxb_val),
        .get_set(get_set), .get_id(get_id),
        .reply_req(reply_req), .reply_msg(reply_msg),
        .reply_n0(reply_n0), .reply_ack(reply_ack)
    );

    localparam [3:0] M_OK = 4'd0, M_ERR = 4'd3;
    localparam [31:0] C_T=32'h54000000, C_V=32'h56000000, C_O=32'h4F000000,
                      C_F=32'h46000000, C_B=32'h42000000,
                      C_BR=32'h42520000, C_WD=32'h57440000,
                      C_PB=32'h50420000, C_FXB=32'h46584200,
                      C_GET=32'h47455400;

    reg br_seen, wd_seen, pb_seen, fxb_seen, get_seen;
    reg [3:0] get_id_seen;
    always @(posedge clk) begin
        if (br_set)  br_seen  <= 1'b1;
        if (wd_set)  wd_seen  <= 1'b1;
        if (pb_set)  pb_seen  <= 1'b1;
        if (fxb_set) fxb_seen <= 1'b1;
        if (get_set) begin get_seen <= 1'b1; get_id_seen <= get_id; end
    end

    task send(input [31:0] code, input signed [15:0] v0, input [2:0] cnt);
        begin
            @(negedge clk);
            cmd_code = code; a0 = v0; arg_cnt = cnt; cmd_valid = 1'b1;
            @(negedge clk);
            cmd_valid = 1'b0;
            repeat (2) @(negedge clk);
        end
    endtask

    task ack;
        begin
            @(negedge clk); reply_ack = 1'b1;
            @(negedge clk); reply_ack = 1'b0;
        end
    endtask

    task clear_seen;
        begin
            br_seen=0; wd_seen=0; pb_seen=0; fxb_seen=0; get_seen=0;
            get_id_seen=0;
        end
    endtask

    // ======================================================================
    // B. slider_controls
    // ======================================================================
    reg  [6:0] timbre_pos=0, wet_pos=0, bend_pos=64;
    reg        timbre_valid=0, wet_valid=0, bend_valid=0;
    reg        freeze=0;
    reg        bt_br_set=0, bt_wd_set=0, bt_pb_set=0;
    reg  [6:0] bt_br_val=0, bt_wd_val=0, bt_pb_val=64;
    wire [6:0] br_setting, wd_setting, pb_setting;
    wire [1:0] br_src, wd_src, pb_src;
    wire [6:0] brightness;
    wire signed [15:0] bend_q15;
    wire [6:0] fx_wet_position;
    wire fx_wet_valid, fx_wet_strobe;

    slider_controls u_slider (
        .clk(clk), .rst_n(rst_n), .freeze(freeze),
        .timbre_pos(timbre_pos), .timbre_valid(timbre_valid),
        .bend_pos(bend_pos), .bend_valid(bend_valid),
        .wet_pos(wet_pos), .wet_valid(wet_valid),
        .bt_br_set(bt_br_set), .bt_br_val(bt_br_val),
        .bt_wd_set(bt_wd_set), .bt_wd_val(bt_wd_val),
        .bt_pb_set(bt_pb_set), .bt_pb_val(bt_pb_val),
        .br_setting(br_setting), .wd_setting(wd_setting), .pb_setting(pb_setting),
        .br_src(br_src), .wd_src(wd_src), .pb_src(pb_src),
        .brightness(brightness), .bend_q15(bend_q15),
        .fx_wet_position(fx_wet_position), .fx_wet_valid(fx_wet_valid),
        .fx_wet_strobe(fx_wet_strobe)
    );

    task pulse_timbre(input [6:0] v);
        begin
            @(negedge clk); timbre_pos=v; timbre_valid=1;
            @(negedge clk); timbre_valid=0;
        end
    endtask

    // ======================================================================
    // C. bt_uplink_fmt
    // ======================================================================
    reg         fmt_req=0;
    reg  [3:0]  fmt_msg=0;
    reg  [23:0] fmt_n0=0, fmt_n1=0, fmt_n2=0;
    wire        fmt_valid;
    wire [7:0]  fmt_data;
    reg         fmt_ready=1;
    wire        fmt_busy, fmt_done;
    reg  [7:0]  rx [0:63];
    integer     rx_n = 0;

    bt_uplink_fmt u_fmt (
        .clk(clk), .rst_n(rst_n),
        .req(fmt_req), .msg(fmt_msg),
        .n0(fmt_n0), .n1(fmt_n1), .n2(fmt_n2), .keys(84'd0),
        .out_valid(fmt_valid), .out_data(fmt_data), .out_ready(fmt_ready),
        .busy(fmt_busy), .done(fmt_done)
    );

    always @(posedge clk) begin
        if (fmt_valid && fmt_ready) begin
            rx[rx_n] <= fmt_data;
            rx_n <= rx_n + 1;
        end
    end

    task send_fmt(input [3:0] m, input [23:0] v0, v1, v2);
        begin
            rx_n = 0;
            @(negedge clk); fmt_req=1; fmt_msg=m; fmt_n0=v0; fmt_n1=v1; fmt_n2=v2;
            @(negedge clk); fmt_req=0;
            wait (fmt_done === 1'b1);
            repeat (2) @(negedge clk);
            $display("  fmt: wp=%0d rd=%0d rx_n=%0d", u_fmt.wp, u_fmt.rd, rx_n);
        end
    endtask

    function [7:0] ch(input [7:0] c); ch = c; endfunction

    task check_fmt(input [255:0] expected, input integer len);
        integer i; reg ok;
        begin
            ok = (rx_n == len);
            for (i = 0; i < len && i < 64; i = i + 1)
                if (rx[i] !== expected[8*(len-1-i) +: 8]) ok = 0;
            if (!ok) begin
                $display("** FAIL: VAL 组包不符，收到 %0d 字节", rx_n);
                for (i = 0; i < rx_n; i = i + 1) $write("%c", rx[i]);
                $write("\n");
                errors = errors + 1;
            end
        end
    endtask

    // ======================================================================
    // 主流程
    // ======================================================================
    initial begin
        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
        repeat (5) @(posedge clk);

        // ---- A1: 新设置命令 ----
        $display("== A: 命令解码 ==");
        clear_seen();
        send(C_BR, 64, 3'd1);
        check(br_seen && br_val === 7'd64, "BR,64 应产生 br_set/64");
        check(reply_msg === M_OK, "BR 应回 OK");
        ack();

        clear_seen();
        send(C_WD, 32, 3'd1);
        check(wd_seen && wd_val === 7'd32, "WD,32 应产生 wd_set/32");
        ack();

        clear_seen();
        send(C_PB, 80, 3'd1);
        check(pb_seen && pb_val === 7'd80, "PB,80 应产生 pb_set/80");
        ack();

        clear_seen();
        send(C_FXB, 1, 3'd1);
        check(fxb_seen && fxb_val === 1'b1, "FXB,1 应产生 fxb_set/1");
        ack();

        clear_seen();
        send(C_GET, 9, 3'd1);
        check(get_seen && get_id_seen === 4'd9, "GET,9 应产生 get_set/id=9");
        check(reply_req === 1'b0, "GET 不应立即回 OK/ERR");

        // ---- A2: F,0 旁路语义 ----
        clear_seen();
        send(C_F, 0, 3'd1);
        check(fxb_seen && fxb_val === 1'b1, "F,0 应设旁路");
        check(f_set === 1'b0, "F,0 不应改效果类型");
        ack();

        clear_seen();
        send(C_F, 2, 3'd1);
        check(fxb_seen && fxb_val === 1'b0, "F,2 应取消旁路");
        check(f_val === 2'd2, "F,2 应选效果 2");
        ack();

        // ---- A3: 测试模式锁定 ----
        test_mode <= 1'b1;
        send(C_T, 3, 3'd1);
        check(reply_msg === M_ERR && reply_n0 === 24'd3, "测试模式 T 应回 ERR,3");
        ack();
        send(C_O, 1, 3'd1);
        check(reply_msg === M_ERR && reply_n0 === 24'd3, "测试模式 O 应回 ERR,3");
        ack();
        send(C_B, 1, 3'd1);
        check(reply_msg === M_ERR && reply_n0 === 24'd3, "测试模式 B 应回 ERR,3");
        ack();
        send(C_BR, 64, 3'd1);
        check(reply_msg === M_ERR && reply_n0 === 24'd3, "测试模式 BR 应回 ERR,3");
        ack();
        send(C_V, 96, 3'd1);
        check(reply_msg === M_OK, "测试模式 V 应允许");
        ack();
        test_mode <= 1'b0;

        // ---- B: 滑杆接管 ----
        $display("== B: 滑杆接管 ==");
        pulse_timbre(40);
        repeat (2) @(negedge clk);
        check(br_setting === 7'd40 && br_src === 2'd0, "初始实体亮度应为 40/src0");

        @(negedge clk); bt_br_set=1; bt_br_val=100;
        @(negedge clk); bt_br_set=0;
        repeat (2) @(negedge clk);
        check(br_setting === 7'd100 && br_src === 2'd1, "蓝牙设置后应为 100/src1");

        // 差 2，连续 3 次：不应接管
        pulse_timbre(42); pulse_timbre(42); pulse_timbre(42);
        repeat (2) @(negedge clk);
        check(br_setting === 7'd100 && br_src === 2'd1, "差 2 不应接管");

        // 差 6，连续 3 次：应接管
        pulse_timbre(46); pulse_timbre(46); pulse_timbre(46);
        repeat (2) @(negedge clk);
        check(br_setting === 7'd46 && br_src === 2'd0, "差 6 连续 3 次应接管");

        // 测试模式覆盖湿干/弯音
        freeze <= 1'b1;
        repeat (2) @(negedge clk);
        check(wd_setting === 7'd0 && wd_src === 2'd2, "freeze 时湿干应为 0/src2");
        check(pb_setting === 7'd64 && pb_src === 2'd2, "freeze 时弯音应为 64/src2");
        check(br_setting === 7'd46, "freeze 时亮度应保持");
        freeze <= 1'b0;

        // ---- C: VAL 组包 ----
        $display("== C: VAL 组包 ==");
        send_fmt(4'd10, 24'd9, 24'd64, 24'd1);
        check_fmt("VAL,9,64,1\n", 11);
        send_fmt(4'd10, 24'd0, 24'd6, 24'd2);
        check_fmt("VAL,0,6,2\n", 10);

        repeat (10) @(negedge clk);
        if (errors == 0) $display("ALL PARAM-CONTROL TESTS PASSED");
        else             $display("PARAM-CONTROL TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
