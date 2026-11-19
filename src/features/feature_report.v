`timescale 1ns/1ps
// Sequential decimal formatter, captured fields and byte-level backpressure.
module feature_report (
    input wire clk,rst_n,request,
    input wire [1:0] kind,
    input wire [3:0] error,
    input wire running,finished,
    input wire extended,
    input wire [7:0] index,count,
    input wire [6:0] target,preview,
    input wire preview_valid,
    input wire [15:0] left_ticks,hits,wrong,missed,
    input wire [2:0] fault,
    input wire [1:0] session_mode,session_state,setting,
    input wire [3:0] session_song,
    input wire shift_on,page_score,
    input wire [15:0] combo,max_combo,
    input wire [7:0] fail_streak,
    input wire tx_ready,
    output wire tx_valid,
    output reg [7:0] tx_data,
    output wire busy
);
    localparam IDLE=0,PREFIX=1,COMMA=2,CALC=3,DIGIT=4,LF=5;
    reg [2:0] state;
    reg [1:0] kind_r,prefix_pos;
    reg [4:0] field,fields;reg [3:0] digit;
    reg [2:0] place;
    reg started;
    reg [15:0] values[0:19];
    reg [15:0] remain,power;
    always @(*) case(place)
        4:power=10000;3:power=1000;2:power=100;1:power=10;default:power=1;
    endcase
    assign busy=(state!=IDLE);
    assign tx_valid=(state==PREFIX || state==COMMA || state==DIGIT || state==LF);
    always @(*) begin
        tx_data=10;
        case(state)
            PREFIX: case(prefix_pos)
                0:tx_data="X";
                1:tx_data=(kind_r==0) ? "O" : (kind_r==1) ? "E" : "G";
                2:tx_data=(kind_r==0) ? "K" : (kind_r==1) ? "R" : "S";
                default:tx_data="R";
            endcase
            COMMA:tx_data=",";
            DIGIT:tx_data=8'd48+{4'd0,digit};
            default:tx_data=10;
        endcase
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin state<=IDLE;kind_r<=0;prefix_pos<=0;field<=0;fields<=0;digit<=0;place<=0;started<=0;remain<=0;end
        else case(state)
            IDLE:if(request)begin
                kind_r<=kind;prefix_pos<=0;field<=0;state<=PREFIX;
                fields<=(kind==0) ? 0 : (kind==1) ? 1 : extended ? 20 : 11;
                values[0]<=(kind==1) ? {12'd0,error} : {15'd0,running};
                values[1]<={15'd0,finished};values[2]<={8'd0,index};values[3]<={9'd0,target};
                values[4]<=preview_valid ? {9'd0,preview} : 16'd128;
                values[5]<=left_ticks;values[6]<=hits;values[7]<=wrong;values[8]<=missed;
                // Legacy App accepts fault 0..3; detailed faults remain on HDMI.
                values[9]<=(!extended && fault>3) ? 16'd3 : {13'd0,fault};
                values[10]<={8'd0,count};
                values[11]<={14'd0,session_mode};values[12]<={14'd0,session_state};
                values[13]<={12'd0,session_song};values[14]<={15'd0,shift_on};
                values[15]<={14'd0,setting};values[16]<=combo;values[17]<=max_combo;
                values[18]<={8'd0,fail_streak};values[19]<={15'd0,page_score};
            end
            PREFIX:if(tx_ready)begin
                if(prefix_pos==((kind_r==1)?3:2))state<=(fields==0)?LF:COMMA;
                else prefix_pos<=prefix_pos+1'b1;
            end
            COMMA:if(tx_ready)begin remain<=values[field];place<=4;digit<=0;started<=0;state<=CALC;end
            CALC:if(remain>=power)begin remain<=remain-power;digit<=digit+1'b1;end
                else if(digit!=0 || started || place==0)begin state<=DIGIT;started<=1;end
                else begin place<=place-1'b1;digit<=0;end
            DIGIT:if(tx_ready)begin
                if(place==0)begin
                    if(field+1'b1==fields)state<=LF;
                    else begin field<=field+1'b1;state<=COMMA;end
                end else begin place<=place-1'b1;digit<=0;state<=CALC;end
            end
            LF:if(tx_ready)state<=IDLE;
            default:state<=IDLE;
        endcase
    end
endmodule

