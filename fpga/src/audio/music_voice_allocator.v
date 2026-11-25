`timescale 1ns/1ps

// 分周期声部分配：所有逻辑仍使用50MHz，音频采样率仍为48kHz。
// 先处理整批松键，再按ELE0..11处理新按键；每拍仅检查一个声部。
// 优先级：同键旧声部 -> 已静音空闲声部 -> 已松键的尾音声部。
// 所有声部均按住时，忽略新按键，需松开重按才重新申请。
// 一批最坏耗时 <= 13*VOICE_COUNT+26 拍（4声部约1.56us，32声部约8.84us）。
// 16-entry complete-event FIFO; two clocks to fetch each batch.
// Overflow: flush queue and release all gates; sticky diagnostic until reset.
// Held keys require release/repress after overflow. Audio envelopes may finish releases.
module music_voice_allocator #(
    parameter integer VOICE_COUNT = 4,
    parameter integer EVENT_FIFO_DEPTH = 16
)(
    input wire clk, rst_n, event_valid,
    input wire [11:0] key_gate, key_on,
    input wire [83:0] key_notes, key_velocities,
    input wire [VOICE_COUNT-1:0] env_active,
    output wire [VOICE_COUNT-1:0] voice_gate, voice_trigger,
    output wire [VOICE_COUNT*7-1:0] voice_notes, voice_velocities,
    output reg event_fifo_overflow
);
    localparam integer INDEX_W = (VOICE_COUNT > 1) ? $clog2(VOICE_COUNT) : 1;
    localparam [INDEX_W-1:0] LAST_VOICE = VOICE_COUNT-1;
    localparam [2:0] ST_IDLE=0, ST_RELEASE=1, ST_KEY=2,
                     ST_SCAN=3, ST_COMMIT=4, ST_FETCH=5;
    reg [2:0] state;
    reg [INDEX_W-1:0] voice_index;
    reg [3:0] key_index;
    wire [VOICE_COUNT*4-1:0] owners;

    wire fifo_empty, fifo_ready;
    wire [191:0] fifo_data;
    wire fifo_pop=(state==ST_IDLE) && !fifo_empty;
    wire overflow_now=event_valid && !fifo_ready;
    note_event_fifo #(.WIDTH(192),.DEPTH(EVENT_FIFO_DEPTH)) u_event_fifo (
        .clk(clk),.rst_n(rst_n),.flush(overflow_now),
        .push(event_valid),.pop(fifo_pop),
        .write_data({key_gate,key_on,key_notes,key_velocities}),
        .read_data(fifo_data),.empty(fifo_empty),.full(),.write_ready(fifo_ready)
    );
    always @(posedge clk or negedge rst_n)
        if(!rst_n) event_fifo_overflow<=0;
        else if(overflow_now) event_fifo_overflow<=1;
    reg [11:0] batch_gate, batch_on;
    reg [83:0] batch_notes, batch_velocities;
    reg [VOICE_COUNT-1:0] active_snapshot;
    reg [6:0] current_note, current_velocity;

    // 三类候选分别记录，扫描结束后再选，避免串接多轮优先查找。
    reg same_found, free_found, tail_found;
    reg [INDEX_W-1:0] same_index, free_index, tail_index;
    wire [3:0] scan_owner = owners[{voice_index,2'b00} +: 4];
    wire candidate_valid = same_found | free_found | tail_found;
    wire [INDEX_W-1:0] candidate_index = same_found ? same_index :
                                               free_found ? free_index : tail_index;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_IDLE;
            voice_index <= 0;
            key_index <= 0;
            batch_gate <= 0; batch_on <= 0;
            batch_notes <= 0; batch_velocities <= 0;
            active_snapshot <= 0;
            current_note <= 0; current_velocity <= 0;
            same_found <= 0; free_found <= 0; tail_found <= 0;
            same_index <= 0; free_index <= 0; tail_index <= 0;
        end else begin
            case (state)
                ST_IDLE: if(fifo_pop) state<=ST_FETCH;
                ST_FETCH: begin
                    {batch_gate,batch_on,batch_notes,batch_velocities}<=fifo_data;
                    active_snapshot<=env_active;
                    voice_index<=0;key_index<=0;
                    state<=ST_RELEASE;
                end
                ST_RELEASE: begin
                    if (voice_index == LAST_VOICE) begin
                        voice_index <= 0;
                        state <= ST_KEY;
                    end else voice_index <= voice_index + 1'b1;
                end
                ST_KEY: begin
                    if (batch_on[key_index] && batch_gate[key_index]) begin
                        current_note <= batch_notes[key_index*7 +: 7];
                        current_velocity <= batch_velocities[key_index*7 +: 7];
                        same_found <= 0; free_found <= 0; tail_found <= 0;
                        same_index <= 0; free_index <= 0; tail_index <= 0;
                        voice_index <= 0;
                        state <= ST_SCAN;
                    end else if (key_index == 4'd11) state <= ST_IDLE;
                    else key_index <= key_index + 1'b1;
                end
                ST_SCAN: begin
                    if (!same_found && scan_owner == key_index) begin
                        same_found <= 1;
                        same_index <= voice_index;
                    end
                    if (!free_found && !voice_gate[voice_index] &&
                        !active_snapshot[voice_index]) begin
                        free_found <= 1;
                        free_index <= voice_index;
                    end
                    if (!tail_found && !voice_gate[voice_index]) begin
                        tail_found <= 1;
                        tail_index <= voice_index;
                    end
                    if (voice_index == LAST_VOICE) state <= ST_COMMIT;
                    else voice_index <= voice_index + 1'b1;
                end
                ST_COMMIT: begin
                    // 候选已在上一拍登记；此拍写入一个声部。
                    if (key_index == 4'd11) state <= ST_IDLE;
                    else begin
                        key_index <= key_index + 1'b1;
                        state <= ST_KEY;
                    end
                end
                default: state <= ST_IDLE;
            endcase

            if(overflow_now) state<=ST_IDLE;

        end
    end

    // 每声部使用固定切片写寄存器，避免宽总线的可变下标写入网络。
    genvar v;
    generate
        for (v=0; v<VOICE_COUNT; v=v+1) begin : g_slot
            localparam [INDEX_W-1:0] SLOT_INDEX = v;
            reg [3:0] owner;
            reg gate_reg, trigger_reg;
            reg [6:0] note_reg, velocity_reg;
            assign owners[v*4 +: 4] = owner;
            assign voice_gate[v] = gate_reg;
            assign voice_trigger[v] = trigger_reg;
            assign voice_notes[v*7 +: 7] = note_reg;
            assign voice_velocities[v*7 +: 7] = velocity_reg;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    owner <= 4'hF;
                    gate_reg <= 0; trigger_reg <= 0;
                    note_reg <= 0; velocity_reg <= 0;
                end else if(overflow_now) begin
                    owner<=4'hF;gate_reg<=0;trigger_reg<=0;
                end else begin
                    trigger_reg <= 0;
                    if (state == ST_RELEASE && voice_index == SLOT_INDEX) begin
                        if (!gate_reg && !active_snapshot[v]) owner <= 4'hF;
                        if (owner < 4'd12) begin
                            if (!batch_gate[owner]) gate_reg <= 0;
                        end
                    end
                    if (state == ST_COMMIT && candidate_valid &&
                        candidate_index == SLOT_INDEX) begin
                        owner <= key_index;
                        gate_reg <= 1;
                        trigger_reg <= 1;
                        note_reg <= current_note;
                        velocity_reg <= current_velocity;
                    end
                end
            end
        end
    endgenerate
endmodule

