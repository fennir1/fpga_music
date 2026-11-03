`timescale 1ns/1ps
module tb_features;
    reg clk=0; always #5 clk=~clk;
    reg rst_n=0,sample_ce=1,cmd_valid=0,parse_ok=1;
    reg [31:0] code=0;
    reg [2:0] argc=0;
    reg signed [15:0] a0=0,a1=0,a2=0,a3=0;
    wire claim,ready;
    reg [11:0] physical_on=0;
    reg [83:0] notes=0,velocities={12{7'd96}};
    reg lb=0,lw=0,lc=0;
    reg [7:0] lcount=2,laddr=0,ldur=4;
    reg [15:0] lfpt=1,lstart=2;
    reg [6:0] lpitch=60;
    wire custom_valid,load_error;
    wire [1:0] mode;
    wire running,finished,hit,wrong,miss;
    wire [11:0] guide;
    wire [3:0] next_key;
    wire [15:0] left_ticks;
    wire [5:0] beat;
    wire [7:0] rg,ron,roff;
    wire [55:0] rn,rv;
    wire timed_out;
    wire signed [15:0] ds;
    wire dv;
    wire [2:0] da;
    reg tx_ready=1;
    wire tx_valid,tx_busy;
    wire [7:0] tx_data;
    feature_hub #(.REMOTE_TIMEOUT_SAMPLES(16)) dut(
        clk,rst_n,sample_ce,cmd_valid,parse_ok,1'b0,code,argc,a0,a1,a2,a3,claim,ready,
        physical_on,physical_on[2:0],notes,velocities,lb,lw,lc,lcount,laddr,lfpt,lstart,ldur,lpitch,
        custom_valid,load_error,mode,running,finished,guide,next_key,left_ticks,beat,
        hit,wrong,miss,rg,ron,roff,rn,rv,timed_out,ds,dv,da,tx_ready,tx_valid,tx_data,tx_busy);
    integer line_len=0,line_count=0;
    reg [511:0] line=0;
    reg [7:0] stalled_byte;
    reg was_stalled=0;
    always @(posedge clk) if(rst_n) begin
        if(was_stalled && (!tx_valid || tx_data!==stalled_byte)) $fatal(1,"TX changed under backpressure");
        was_stalled=tx_valid && !tx_ready;
        stalled_byte=tx_data;
        if(tx_valid && tx_ready) begin
            line={line[503:0],tx_data}; line_len=line_len+1;
            if(line_len>64) $fatal(1,"Report longer than protocol line limit");
            if(tx_data==10) begin
                line_count=line_count+1;
                $display("REPLY %0s",line);
                line=0;line_len=0;
            end
        end
    end
    task cycles; input integer n; integer i; begin for(i=0;i<n;i=i+1) @(negedge clk); end endtask
    task command;
        input [31:0] c; input [2:0] ac;
        input signed [15:0] p0,p1,p2;
        begin
            while(!ready) @(negedge clk);
            code=c; argc=ac; a0=p0;a1=p1;a2=p2;cmd_valid=1;
            @(negedge clk); cmd_valid=0;
            cycles(3); while(!ready) @(negedge clk);
        end
    endtask
    task load_two;
        input [6:0] p0,p1;
        begin
            lb=1;cycles(1);lb=0;
            laddr=0;lstart=2;lpitch=p0;lw=1;cycles(1);lw=0;cycles(1);
            laddr=1;lstart=20;lpitch=p1;lw=1;cycles(1);lw=0;cycles(1);
            lc=1;cycles(1);lc=0;cycles(1);
            if(!custom_valid) $fatal(1,"Valid custom song rejected");
        end
    endtask
    task tap; input integer k; begin physical_on=12'b1<<k;cycles(1);physical_on=0;cycles(2);end endtask
    integer i;
    initial begin
        for(i=0;i<12;i=i+1) notes[i*7 +:7]=60+i;
        cycles(3);rst_n=1;cycles(2);
        code=32'h50494e47; #1; if(claim) $fatal(1,"Old PING claimed");
        command(32'h584d0000,1,9,0,0); if(mode!=0) $fatal(1,"Invalid mode changed state");
        load_two(60,60);
        command(32'h58470000,2,3,0,0); // practice
        if(!running || guide!=1) $fatal(1,"Practice did not start");
        tap(1); if(dut.wrong!=1 || dut.gi!=0) $fatal(1,"Wrong key advanced game");
        tap(0); if(dut.hits!=1 || dut.gi!=1) $fatal(1,"Correct key not accepted");
        cycles(25);if(!running || dut.hits!=1) $fatal(1,"Held key advanced twice");
        tap(0);if(!finished || dut.hits!=2) $fatal(1,"Repeated note game failed");
        command(32'h58510000,0,0,0,0); // snapshot
        // Challenge with no presses: both targets miss, independent of UART state.
        command(32'h58470000,2,3,1,0);cycles(45);
        if(!finished || dut.missed!=2) $fatal(1,"Challenge misses failed");
        // Rhythm hits use board tick, not delayed UART reply arrival.
        sample_ce=0;command(32'h58470000,2,3,1,0);
        sample_ce=1;cycles(2);sample_ce=0;tap(0);
        if(dut.hits!=1 || dut.gi!=1) $fatal(1,"Rhythm first hit failed");
        sample_ce=1;cycles(18);sample_ce=0;tap(0);
        if(!finished || dut.hits!=2 || dut.missed!=0) $fatal(1,"Rhythm second hit failed");
        sample_ce=1;
        // At least one playable target is required, no modulo-12 wrong-octave guide.
        load_two(84,84);command(32'h58470000,2,3,0,0);cycles(3);
        if(running || dut.fault!=2) $fatal(1,"Unmapped octave not rejected");
        // Downloads overlapping in time are not accepted as monophonic game songs.
        lb=1;cycles(1);lb=0;
        laddr=0;lstart=2;lw=1;cycles(1);lw=0;cycles(1);
        laddr=1;lstart=3;lw=1;cycles(1);lw=0;cycles(1);
        lc=1;cycles(1);lc=0;cycles(1);
        if(custom_valid || !load_error) $fatal(1,"Overlapping game song accepted");
        // Freeze sample clock to keep keyboard held across command/reply duration.
        sample_ce=0;command(32'h584d0000,1,1,0,0);
        command(32'h584e0000,3,0,60,100);
        command(32'h584e0000,3,1,72,100);
        if(rg!=3 || rn[6:0]!=60 || rn[13:7]!=72) $fatal(1,"Remote octave collision");
        command(32'h584e0000,3,0,60,0);if(rg!=2) $fatal(1,"Remote note off failed");
        sample_ce=1;cycles(10);sample_ce=0;
        command(32'h58500000,0,0,0,0);
        sample_ce=1;cycles(10);
        if(rg!=2 || timed_out) $fatal(1,"Heartbeat did not renew keyboard lease");
        sample_ce=1;cycles(17);
        if(rg!=0 || !timed_out) $fatal(1,"Remote watchdog left notes stuck");
        command(32'h584d0000,1,2,0,0);
        command(32'h58440000,2,0,127,0);cycles(6);
        if(!da[0] || ds===16'bx) $fatal(1,"Kick not generated");
        command(32'h58440000,2,1,127,0);command(32'h58440000,2,2,127,0);
        if(da!=7) $fatal(1,"Different drums cannot overlap");
        command(32'h58410000,0,0,0,0);cycles(3);
        if(mode!=0 || da!=0 || rg!=0 || running) $fatal(1,"Panic failed");
        // Report transmitter under intermittent backpressure.
        while(!ready) cycles(1);
        code=32'h58510000;argc=0;cmd_valid=1;cycles(1);cmd_valid=0;
        repeat(80) begin tx_ready=0;cycles(2);tx_ready=1;cycles(1);end
        while(!ready) cycles(1);
        if(line_count<10) $fatal(1,"Missing replies");
        $display("PASS hub: practice, rhythm, repeat notes, map, load validation, remote, watchdog, drums, TX backpressure");
        $finish;
    end
    initial begin #20000000;$fatal(1,"Test timeout");end
endmodule
