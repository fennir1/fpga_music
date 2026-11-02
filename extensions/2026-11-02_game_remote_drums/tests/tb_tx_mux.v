`timescale 1ns/1ps
module tb_tx_mux;
    reg clk=0;always #5 clk=~clk;
    reg rst=0,ov=0,ob=0,fv=0,fb=0,ready=0;
    reg [7:0] od=0,fd=0;
    wire ory,fry,v,b;wire [7:0] d;
    feature_tx_mux mux(clk,rst,ov,ob,od,ory,fv,fb,fd,fry,v,b,d,ready);
    integer fi=0,oi=0,total=0,cycle=0;
    reg [63:0] captured=0;
    always @(posedge clk) if(rst) begin
        if(v && ready) begin
            captured={captured[55:0],d};total=total+1;
            if(fry) fi=fi+1;
            if(ory) oi=oi+1;
        end
    end
    initial begin
        repeat(3) @(negedge clk);rst=1;fv=1;fb=1;fd="X";
        repeat(80) begin
            @(negedge clk);cycle=cycle+1;ready=(cycle%3==0);
            if(fi>=1) begin ov=1;ob=1;end // old source starts during feature message
            case(fi) 0:fd="X";1:fd="Y";2:fd="Z";3:fd=10;default:begin fv=0;fb=0;end endcase
            case(oi) 0:od="A";1:od="B";2:od="C";3:od=10;default:begin ov=0;ob=0;end endcase
        end
        if(total!=8 || captured!={"X","Y","Z",8'd10,"A","B","C",8'd10}) $fatal(1,"Messages interleaved: %h",captured);
        $display("PASS whole-line Bluetooth arbitration with competing source and stalls");$finish;
    end
endmodule
