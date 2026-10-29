`timescale 1ns/1ps
// note_merge 的模块级 TB：触摸优先、音序器接管、松手交还、auto_play 屏蔽。
// 激励在下降沿改，脉冲类输出在出现后的 #1 处检查。
`define CHECK(tag, got, exp) \
    if ((got) !== (exp)) begin \
        $display("** %0s：期望 %0d，实际 %0d", tag, (exp), (got)); \
        errors = errors + 1; \
    end

module tb_note_merge;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg auto_play = 1'b0;

    reg [11:0] key_gate = 12'd0, key_on = 12'd0;
    reg [83:0] key_notes = 84'd0, key_velocities = 84'd0;
    reg        key_event_valid = 1'b0;

    reg [11:0] seq_gate = 12'd0, seq_on = 12'd0;
    reg [83:0] seq_notes = 84'd0, seq_vels = 84'd0;

    wire [11:0] mix_gate, mix_on;
    wire [83:0] mix_notes, mix_velocities;
    wire        mix_event_valid;

    always #10 clk = ~clk;

    note_merge dut (
        .clk(clk), .rst_n(rst_n), .auto_play(auto_play),
        .key_gate(key_gate), .key_on(key_on),
        .key_notes(key_notes), .key_velocities(key_velocities),
        .key_event_valid(key_event_valid),
        .seq_gate(seq_gate), .seq_on(seq_on),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .mix_gate(mix_gate), .mix_on(mix_on),
        .mix_notes(mix_notes), .mix_velocities(mix_velocities),
        .mix_event_valid(mix_event_valid)
    );

    integer errors = 0;
    integer batches = 0;
    always @(posedge clk) if (rst_n && mix_event_valid) batches = batches + 1;

    initial begin
        repeat (4) @(posedge clk);
        rst_n <= 1'b1;
        repeat (4) @(posedge clk);

        // 1) 触摸那边每 2 ms 的例行批次：event_valid 透传，但没有任何 on
        @(negedge clk);
        key_event_valid = 1'b1;
        #1;
        `CHECK("例行批次下的 mix_on", mix_on, 12'd0)
        `CHECK("例行批次下 event_valid", mix_event_valid, 1'b1)
        @(negedge clk);
        key_event_valid = 1'b0;
        #1;
        `CHECK("撤掉批次后 event_valid", mix_event_valid, 1'b0)

        // 2) 手指按下键 3（音高 67、力度 90）
        key_gate[3] = 1'b1; key_on[3] = 1'b1;
        key_notes[3*7 +: 7] = 7'd67;
        key_velocities[3*7 +: 7] = 7'd90;
        key_event_valid = 1'b1;
        #1;
        `CHECK("按键 3 的 on 位", mix_on, 12'h008)
        `CHECK("按键 3 的 gate 位", mix_gate, 12'h008)
        `CHECK("按键 3 的音高", mix_notes[3*7 +: 7], 7'd67)
        `CHECK("按键 3 的力度", mix_velocities[3*7 +: 7], 7'd90)
        @(posedge clk);
        @(negedge clk);
        key_on[3] = 1'b0; key_event_valid = 1'b0;

        // 3) 手指还按着，音序器在同一键起音（音高 60）：不重复起音，音高仍是 67
        auto_play = 1'b1;
        seq_gate[3] = 1'b1; seq_on[3] = 1'b1;
        seq_notes[3*7 +: 7] = 7'd60;
        seq_vels[3*7 +: 7] = 7'd100;
        #1;
        `CHECK("触摸按住时抑制自动起音", mix_on, 12'd0)
        `CHECK("触摸优先的音高", mix_notes[3*7 +: 7], 7'd67)
        @(posedge clk);
        @(negedge clk);
        seq_on[3] = 1'b0;

        // 4) 手指松开：交还音序器，补一个 on，音高切到 60
        key_gate[3] = 1'b0;
        #1;
        `CHECK("松手交还的 on 位", mix_on, 12'h008)
        `CHECK("交还后 gate 仍为 1", mix_gate, 12'h008)
        `CHECK("交还后的音高", mix_notes[3*7 +: 7], 7'd60)
        `CHECK("交还时要有批次", mix_event_valid, 1'b1)
        @(posedge clk);
        #1;
        `CHECK("交还脉冲只有一拍", mix_on, 12'd0)

        // 5) 音序器自己收音：gate 落下，并给出一批供 allocator 释放
        @(negedge clk);
        seq_gate[3] = 1'b0;
        #1;
        `CHECK("自动音收音后 gate", mix_gate, 12'd0)
        `CHECK("收音要有批次", mix_event_valid, 1'b1)
        @(posedge clk);
        #1;
        `CHECK("gate 稳定后不再出批次", mix_event_valid, 1'b0)

        // 6) 纯音序器起音（键 5，音高 65）
        @(negedge clk);
        seq_gate[5] = 1'b1; seq_on[5] = 1'b1;
        seq_notes[5*7 +: 7] = 7'd65;
        seq_vels[5*7 +: 7] = 7'd100;
        #1;
        `CHECK("自动起音 on 位", mix_on, 12'h020)
        `CHECK("自动起音 gate 位", mix_gate, 12'h020)
        `CHECK("自动起音音高", mix_notes[5*7 +: 7], 7'd65)
        `CHECK("自动起音力度", mix_velocities[5*7 +: 7], 7'd100)
        @(posedge clk);
        @(negedge clk);
        seq_on[5] = 1'b0;

        // 7) 关掉自动演奏：整路屏蔽，gate 落下并出批次
        auto_play = 1'b0;
        #1;
        `CHECK("关自动演奏后 gate", mix_gate, 12'd0)
        `CHECK("关自动演奏要出批次", mix_event_valid, 1'b1)
        `CHECK("关自动演奏后 on", mix_on, 12'd0)
        @(posedge clk);
        #1;
        `CHECK("关自动演奏后批次收住", mix_event_valid, 1'b0)

        repeat (2) @(posedge clk);
        $display("一共送出 %0d 个批次", batches);
        if (errors == 0) $display("ALL NOTE_MERGE TESTS PASSED");
        else             $display("NOTE_MERGE TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #1_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
