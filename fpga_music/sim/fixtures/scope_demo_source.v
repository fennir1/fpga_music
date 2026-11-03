`timescale 1ns/1ps
module scope_demo_source #(parameter integer STAGE_SAMPLES=96000)(
    input wire clk,rst_n,sample_req,output reg signed [15:0] sample,
    output reg valid,clip,output reg [1:0] demo_stage);
    reg [31:0] phase_a,phase_b,stage_count;
    wire [15:0] sine_a,sine_b;
    scope_sine_rom a(clk,phase_a[31:22],sine_a);
    scope_sine_rom b(clk,phase_b[31:22],sine_b);
    reg v1,v2;reg [1:0] requested_stage,mixed_stage;
    reg signed [18:0] mixed;
    wire signed [18:0] sa=$signed(sine_a),sb=$signed(sine_b);
    wire signed [18:0] gained=(mixed_stage==3)?(mixed<<<2):mixed;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin phase_a<=0;phase_b<=0;stage_count<=0;demo_stage<=0;
            v1<=0;v2<=0;requested_stage<=0;mixed_stage<=0;mixed<=0;sample<=0;valid<=0;clip<=0;end
        else begin
            v1<=sample_req;v2<=v1;valid<=v2;
            if(sample_req)begin
                phase_a<=phase_a+32'd39370534;phase_b<=phase_b+32'd59055800;
                requested_stage<=demo_stage;
                if(stage_count==STAGE_SAMPLES-1)begin stage_count<=0;demo_stage<=demo_stage+1'b1;end
                else stage_count<=stage_count+1'b1;
            end
            if(v1)begin
                mixed_stage<=requested_stage;
                case(requested_stage)
                    0:mixed<=0;1:mixed<=sa>>>2;default:mixed<=(sa>>>2)+(sb>>>2);
                endcase
            end
            if(v2)begin
                clip<=gained>32767||gained< -32768;
                if(gained>32767)sample<=16'sh7fff;
                else if(gained< -32768)sample<=16'sh8000;
                else sample<=gained[15:0];
            end
        end
    end
endmodule
