`timescale 1ns/1ps
module distance_process #(
    parameter integer CLK_HZ=50000000, NEAR_MM=100,FAR_MM=600,SLEW_US=5000
)(input wire clk,rst_n,measurement_done,input wire [15:0] measured_us,
  input wire [2:0] measured_status,
  output reg sample_done,valid,output reg [2:0] status,
  output reg [15:0] echo_us,distance_mm,filtered_mm,
  output reg [6:0] target,control,
  output reg [15:0] samples,bad_samples);
    reg [2:0] state;
    reg seeded,start_div;
    reg [15:0] pending_us;
    reg [19:0] numerator;
    reg [6:0] mapped;
    reg [15:0] candidate,next_filtered;
    wire div_done,div_busy;
    wire [19:0] quotient;
    // WIDTH_OPT_DISTANCE: only evaluated/latching in NEAR_MM < value < FAR_MM.
    localparam integer SPAN=FAR_MM-NEAR_MM;
    localparam integer GAP_W=SPAN>1 ? $clog2(SPAN+1) : 1;
    localparam integer MAP_W=$clog2(SPAN*127+SPAN/2+1);
    localparam [15:0] FAR_CODE=FAR_MM;
    localparam [MAP_W-1:0] ROUND_CODE=SPAN/2;
    wire [15:0] gap_full=FAR_CODE-next_filtered;
    wire [GAP_W-1:0] map_gap=gap_full[GAP_W-1:0];
    wire [MAP_W-1:0] gap_wide={{(MAP_W-GAP_W){1'b0}},map_gap};
    wire [MAP_W-1:0] map_numerator=(gap_wide<<7)-gap_wide+ROUND_CODE;
    // Two small fixed-divisor serial datapaths avoid a long combinational division.
    unsigned_divider dist_div(.clk(clk),.rst_n(rst_n),.start(start_div && state==1),
        .numerator(numerator),.busy(div_busy),.done(div_done),.quotient(quotient));
    reg start_map;
    wire map_done,map_busy;
    wire [19:0] map_q;
    unsigned_divider #(.DIVISOR(FAR_MM-NEAR_MM)) map_div(
        .clk(clk),.rst_n(rst_n),.start(start_map),.numerator(numerator),
        .busy(map_busy),.done(map_done),.quotient(map_q));
    localparam integer SLEW_CYCLES=(CLK_HZ/1000000)*SLEW_US;
    localparam integer SLEW_W=SLEW_CYCLES>1 ? $clog2(SLEW_CYCLES) : 1;
    reg [SLEW_W-1:0] slew_count;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=0;seeded<=0;start_div<=0;start_map<=0;numerator<=0;pending_us<=0;
            sample_done<=0;valid<=0;status<=5;echo_us<=0;distance_mm<=0;filtered_mm<=0;
            target<=0;control<=0;samples<=0;bad_samples<=0;candidate<=0;next_filtered<=0;mapped<=0;slew_count<=0;
        end else begin
            sample_done<=0;start_div<=0;start_map<=0;
            if(slew_count==SLEW_CYCLES-1)begin
                slew_count<=0;
                if(control<target)control<=control+1'b1;
                else if(control>target)control<=control-1'b1;
            end else slew_count<=slew_count+1'b1;
            case(state)
                0: if(measurement_done)begin
                    pending_us<=measured_us;
                    if(measured_status!=0)begin
                        echo_us<=measured_us;status<=measured_status;valid<=0;seeded<=0;
                        distance_mm<=0;filtered_mm<=0;target<=0;sample_done<=1;
                        samples<=samples+1'b1;
                        if(bad_samples!=65535)bad_samples<=bad_samples+1'b1;
                    end else begin
                        numerator<=({4'b0,measured_us}<<3)+({4'b0,measured_us}<<1)+20'd29;
                        start_div<=1;state<=1;
                    end
                end
                1: if(div_done)begin
                    if(quotient<20 || quotient>4000)begin
                        echo_us<=pending_us;distance_mm<=0;filtered_mm<=0;
                        status<=4;valid<=0;seeded<=0;target<=0;sample_done<=1;
                        samples<=samples+1'b1;
                        if(bad_samples!=65535)bad_samples<=bad_samples+1'b1;
                        state<=0;
                    end else begin
                        candidate<=quotient[15:0];
                        state<=2;
                    end
                end
                2: begin
                    if(!seeded)next_filtered<=candidate;
                    else next_filtered<=({1'b0,filtered_mm}+{1'b0,candidate}+17'd1)>>1;
                    state<=3;
                end
                3: begin
                    if(next_filtered<=NEAR_MM)begin mapped<=127;state<=5;end
                    else if(next_filtered>=FAR_MM)begin mapped<=0;state<=5;end
                    else begin
                        numerator<={{(20-MAP_W){1'b0}},map_numerator};
                        start_map<=1;state<=4;
                    end
                end
                4: if(map_done)begin mapped<=map_q[6:0];state<=5;end
                5: begin
                    echo_us<=pending_us;distance_mm<=candidate;filtered_mm<=next_filtered;
                    status<=0;valid<=1;seeded<=1;
                    target<=mapped;sample_done<=1;samples<=samples+1'b1;state<=0;
                end
            endcase
        end
    end
`ifndef SYNTHESIS
    initial if(NEAR_MM<0 || FAR_MM>65535 || SPAN<1 || MAP_W>20 || SLEW_CYCLES<1)
        $fatal(1,"Distance parameters exceed the 20-bit mapping path");
`endif
endmodule

