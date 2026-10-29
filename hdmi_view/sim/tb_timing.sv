`timescale 1ns/1ps
module tb_timing;
    reg clk=0,rst_n=0;always #5 clk=~clk;
    wire [11:0] x,y;wire de,hs,vs,frame_end;
    video_timing dut(.clk(clk),.rst_n(rst_n),.x(x),.y(y),.de(de),.hs(hs),.vs(vs),.frame_end(frame_end));
    integer xx,yy,f,active,nhs,nvs,ends;
    initial begin
        #2;#20;rst_n=1;
        for(f=0;f<3;f=f+1)begin
            active=0;nhs=0;nvs=0;ends=0;
            for(yy=0;yy<635;yy=yy+1)for(xx=0;xx<1344;xx=xx+1)begin
                if(x!==xx||y!==yy)$fatal(1,"position %d,%d expected %d,%d",x,y,xx,yy);
                if(de!==((xx<1024)&&(yy<600)))$fatal(1,"DE");
                if(hs!==((xx>=1184)&&(xx<1204)))$fatal(1,"HS");
                if(vs!==((yy>=612)&&(yy<615)))$fatal(1,"VS");
                if(frame_end!==((xx==1343)&&(yy==634)))$fatal(1,"frame end");
                active=active+de;nhs=nhs+hs;nvs=nvs+vs;ends=ends+frame_end;
                @(posedge clk);#1;
            end
            if(active!=614400||nhs!=12700||nvs!=4032||ends!=1)$fatal(1,"frame totals");
        end
        #2;rst_n=0;#1;if(x!==0||y!==0)$fatal(1,"async reset");
        $display("ALL TIMING CHECKS PASSED: 3 native frames, totals/polarity/blanking/reset");$finish;
    end
endmodule
