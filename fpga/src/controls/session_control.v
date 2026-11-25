`timescale 1ns/1ps
// One authority for panel and App. SHIFT is an input layer, not a run mode.
module session_control (
    input wire clk,rst_n,shift_press,abort,
    // [0] mode [1] page [2] previous [3] next [4] run [5] stop [6] parameter
    input wire [6:0] panel_press,
    input wire cmd_valid,parse_ok,can_start,custom_valid,
    input wire [31:0] cmd_code,
    input wire [2:0] arg_count,
    input wire signed [15:0] a0,a1,
    input wire core_finished,core_running,
    input wire [2:0] core_fault,
    output wire cmd_claim,
    output reg reply,reply_error,
    output reg shift_on,page_score,
    output reg [1:0] mode,setting,
    output reg [3:0] song,
    // 0 ready, 1 running, 2 paused, 3 result
    output reg [1:0] state,
    output reg start_pulse,stop_pulse,
    output wire paused,test_active,
    output reg changed
);
    localparam UM=32'h554d0000,US=32'h55530000,UP=32'h55500000,
        UC=32'h55430000,UV=32'h55560000,UH=32'h55480000,
        XG=32'h58470000,XS=32'h58530000,M=32'h4d000000;
    assign cmd_claim=cmd_code==UM || cmd_code==US || cmd_code==UP ||
        cmd_code==UC || cmd_code==UV || cmd_code==UH || cmd_code==XG ||
        cmd_code==XS || cmd_code==M;
    wire locked=(state==1 || state==2);
    localparam [3:0] LAST_BUILTIN_SONG=4'd5, DOWNLOAD_SONG=4'd8;
    assign paused=(state==2);
    assign test_active=(mode==3 && locked);
    reg [2:0] arm;
    reg op_valid;
    reg [3:0] op;
    reg [15:0] value;
    reg op_valid_q,command_q,syntax_error_q,rhythm_q,rhythm_valid_q;
    reg [3:0] op_q;
    reg [15:0] value_q;
    wire valid_song_value=(value_q<={12'd0,LAST_BUILTIN_SONG}) ||
        (value_q=={12'd0,DOWNLOAD_SONG} && custom_valid);
    // Normalized operations: mode/song/setting/action/page/shift.
    always @* begin
        op_valid=0;op=0;value=0;
        if(cmd_valid && cmd_claim) begin
            op_valid=1;
            case(cmd_code)
                UM:begin op=0;value=a0;end
                US:begin op=1;value=a0;end
                UP:begin op=2;value=a0;end
                UC:begin op=3;value=a0;end
                UV:begin op=4;value=a0;end
                UH:begin op=5;value=a0;end
                // Reference App uses XG,3 for its custom practice choice.
                // Translate only that legacy command; US,3 remains built-in 3.
                XG:begin op=6;value=(a0==16'sd3) ? 16'd8 : a0;end
                XS:begin op=3;value=3;end
                M:begin op=7;value=a0;end
                default:op_valid=0;
            endcase
        end else if(shift_press) begin op_valid=1;op=5;value={15'd0,!shift_on};end
        else if(shift_on) begin
            // Fixed priority prevents two simultaneous panel events acting twice.
            if(panel_press[5]) begin op_valid=1;op=3;value=3;end
            else if(panel_press[0]) begin op_valid=1;op=0;value={14'd0,mode+2'd1};end
            else if(panel_press[1]) begin op_valid=1;op=4;value={15'd0,!page_score};end
            else if(panel_press[2] && (mode==1 || mode==2)) begin
                op_valid=1;op=1;
                if(song==0)value=custom_valid ? {12'd0,DOWNLOAD_SONG} : {12'd0,LAST_BUILTIN_SONG};
                else if(song==DOWNLOAD_SONG)value={12'd0,LAST_BUILTIN_SONG};
                else value={12'd0,song}-16'd1;
            end else if(panel_press[3] && (mode==1 || mode==2)) begin
                op_valid=1;op=1;
                if(song<LAST_BUILTIN_SONG)value={12'd0,song}+16'd1;
                else if(song==LAST_BUILTIN_SONG && custom_valid)value={12'd0,DOWNLOAD_SONG};
                else value=0;
            end else if(panel_press[4]) begin
                op_valid=1;op=3;value=(state==1)?1:(state==2)?2:0;
            end else if(panel_press[6] && (mode==1 || mode==2)) begin
                op_valid=1;op=2;value=setting==2 ? 0 : {14'd0,setting}+16'd1;
            end
        end
    end
    // Break parser command-code -> normalize -> validate -> state feedback.
    // UART/panel transactions are separated by far more than this one clk.
    // The public claim remains combinational for message routing.
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            op_valid_q<=0;command_q<=0;syntax_error_q<=0;rhythm_q<=0;
            rhythm_valid_q<=0;op_q<=0;value_q<=0;
        end else if(abort)begin
            op_valid_q<=0;command_q<=0;
        end else begin
            op_valid_q<=op_valid;
            command_q<=cmd_valid && cmd_claim;
            syntax_error_q<=!parse_ok ||
                (cmd_code==XG ? arg_count!=2 : cmd_code==XS ? arg_count!=0 : arg_count!=1);
            rhythm_q<=a1[0];rhythm_valid_q<=(a1==0 || a1==1);
            if(op_valid)begin op_q<=op;value_q<=value;end
        end
    end
    task launch;
        begin state<=1;arm<=3;stop_pulse<=1;page_score<=(mode==1 || mode==2);changed<=1;end
    endtask
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            shift_on<=0;page_score<=0;mode<=0;setting<=1;song<=1;state<=0;
            start_pulse<=0;stop_pulse<=0;reply<=0;reply_error<=0;arm<=0;changed<=0;
        end else begin
            start_pulse<=0;stop_pulse<=0;reply<=0;reply_error<=0;changed<=0;
            if(arm!=0) begin
                arm<=arm-1'b1;
                if(arm==1 && (mode==1 || mode==2))start_pulse<=1;
            end
            if(locked && arm==0 && (mode==1 || mode==2) &&
               (core_finished || core_fault!=0)) begin state<=3;changed<=1;end
            if(abort)begin
                mode<=0;state<=0;page_score<=0;arm<=0;stop_pulse<=1;changed<=1;
            end else if(op_valid_q) begin
                if(command_q)reply<=1;
                if(command_q && syntax_error_q)
                    reply_error<=1;
                else case(op_q)
                    0:if(value_q>3 || locked)reply_error<=1;
                      else begin mode<=value_q[1:0];state<=0;stop_pulse<=1;arm<=0;
                          page_score<=(value_q==1 || value_q==2);changed<=1;end
                    1:if(locked || !valid_song_value || !(mode==1 || mode==2))reply_error<=1;
                      else begin song<=value_q[3:0];state<=0;stop_pulse<=1;changed<=1;end
                    2:if(locked || value_q>2 || !(mode==1 || mode==2))reply_error<=1;
                      else begin setting<=value_q[1:0];changed<=1;end
                    3:case(value_q)
                        0:if(locked || mode==0 || !can_start || (song==DOWNLOAD_SONG && !custom_valid && mode!=3))reply_error<=1;
                          else launch;
                        1:if(state!=1 || arm!=0)reply_error<=1;
                          else begin state<=2;changed<=1;end
                        2:if(state!=2)reply_error<=1;
                          else begin state<=1;changed<=1;end
                        3:begin state<=0;stop_pulse<=1;arm<=0;changed<=1;end
                        default:reply_error<=1;
                      endcase
                    4:if(value_q>1)reply_error<=1;
                      else begin page_score<=(value_q!=0 && (mode==1 || mode==2));changed<=1;end
                    5:if(value_q>1)reply_error<=1;
                      else begin shift_on<=value_q[0];changed<=1;end
                    // XG legacy custom choice 3 aliases internal RAM song 8.
                    6:if(locked || !valid_song_value || !rhythm_valid_q || !can_start)reply_error<=1;
                      else begin mode<=rhythm_q?2:1;song<=value_q[3:0];state<=1;
                          arm<=3;stop_pulse<=1;page_score<=1;changed<=1;end
                    7:if(value_q>1 || (value_q==1 && (locked || !can_start)))reply_error<=1;
                      else if(value_q==1)begin mode<=3;state<=1;page_score<=0;changed<=1;end
                      else if(mode==3)begin state<=0;stop_pulse<=1;changed<=1;end
                    default:reply_error<=1;
                endcase
            end
        end
    end
endmodule
