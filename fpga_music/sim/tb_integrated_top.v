`timescale 1ns/1ps
module tb_integrated_top;
    reg clk=0; always #10 clk=~clk;
    reg reset_n=0,rx=1;
    wire tx;
    top #(.VOICE_COUNT(4),.BT_BAUD(1000000)) dut(.sys_clk(clk),.key_reset_n(reset_n),.bt_rx(rx),.bt_tx(tx),
        .mpr_irq_n(1'b1),.button_vibrato_s(1'b0),.button_timbre_s(1'b0),
        .button_octave_up_s(1'b0),.button_octave_down_s(1'b0),.button_fx_s(1'b0),.button_fx_bypass_s(1'b0),
        .enc_a(1'b0),.enc_b(1'b0),.sensor_adc_p(15'd0),.sensor_adc_n(15'd0));
    // The test covers digital integration. Sensor I2C/ADC and analog audio require hardware.
    initial begin
        force dut.por_count=16'hffff;
        force dut.sensor_ready=1'b1;force dut.sensor_error=1'b0;
        force dut.touch_state=12'd0;force dut.touch_valid=1'b0;
    end
    task byte_tx; input [7:0] b;integer i;begin
        rx=0;repeat(50) @(negedge clk);
        for(i=0;i<8;i=i+1)begin rx=b[i];repeat(50) @(negedge clk);end
        rx=1;repeat(50) @(negedge clk);
    end endtask
    task send;input [255:0] text;integer i;begin
        for(i=31;i>=0;i=i-1)if(text[i*8 +:8]!=0)byte_tx(text[i*8 +:8]);
        byte_tx(10);repeat(10000)@(negedge clk);
    end endtask
    integer line_n=0;reg [511:0] line;integer bidx;reg[7:0] rb;
    reg saw_pong=0,saw_version=0,saw_xok=0,saw_done=0,saw_k=0,saw_ko=0,saw_game=0,saw_err=0;
    always begin
        @(negedge tx);repeat(75)@(negedge clk);
        for(bidx=0;bidx<8;bidx=bidx+1)begin rb[bidx]=tx;repeat(50)@(negedge clk);end
        if(tx!==1) $fatal(1,"invalid UART stop bit");
        if(rb==10)begin
            $display("RX %0s",line);
            if(line=="PONG")saw_pong=1;
            if(line=="VER,M1")saw_version=1;
            if(line=="XOK")saw_xok=1;
            if(line=="DONE,2")saw_done=1;
            if(line=="ERR,3")saw_err=1;
            // No character-level mixing with STATE or K/KO may occur.
            if(line_n>=2 && line[(line_n-1)*8 +:8]=="K" && line[(line_n-2)*8 +:8]==",")saw_k=1;
            if(line_n>=3 && line[(line_n-1)*8 +:8]=="K" && line[(line_n-2)*8 +:8]=="O")saw_ko=1;
            if(line_n>=4 && line[(line_n-1)*8 +:8]=="X" && line[(line_n-2)*8 +:8]=="G" && line[(line_n-3)*8 +:8]=="S")saw_game=1;
            line=0;line_n=0;
        end else begin line={line[503:0],rb};line_n=line_n+1;if(line_n>63)$fatal(1,"overlong reply");end
    end
    initial begin
        line=0;repeat(10)@(negedge clk);reset_n=1;repeat(100)@(negedge clk);
        send("PING");if(!saw_pong)$fatal(1,"PING");
        send("VER");if(!saw_version)$fatal(1,"version");
        send("V,80");if(dut.master_volume!=80)$fatal(1,"volume wire");
        send("T,3");if(dut.timbre_sel!=3)$fatal(1,"timbre wire");
        send("O,-1");if(dut.u_octave_control.octave_offset!=-1)$fatal(1,"octave wire");
        send("KEY,0,62");if(dut.bt_key_notes[6:0]!=62 || dut.octave_key_notes[6:0]!=50)$fatal(1,"key mapping");
        send("B,1");if(!dut.bt_vibrato)$fatal(1,"vibrato latch");
        send("M,1");if(!dut.test_mode)$fatal(1,"test mode latch");
        if(dut.timbre_sel_engine!==3'd6 || !dut.test_freeze || !dut.test_vibrato_disable ||
           !dut.test_octave_disable || !dut.test_autoplay_disable ||
           !dut.test_guitar_disable)$fatal(1,"test mode policy");
        if(dut.u_octave_control.octave_offset!==0)$fatal(1,"test mode octave freeze");
        send("F,2");repeat(5000)@(negedge clk);if(dut.effect_mode!=0)$fatal(1,"test mode bypass");
        send("M,0");if(dut.test_mode || dut.timbre_sel_engine!==dut.timbre_sel)$fatal(1,"test mode release");send("O,0");send("KEY,0,60");
        send("SB,2,50");send("E,1,12,60,20");send("E,16,12,62,20");send("SE");
        if(!saw_done || !dut.u_bt.u_features.custom_valid)$fatal(1,"download mirror");
        send("S,8");repeat(100000)@(negedge clk);
        if(!saw_k)$fatal(1,"automatic playback not reported");
        send("X");if(dut.run || dut.seq_gate!=0)$fatal(1,"stop must clear sequencer");
        send("T,7");send("XM,1");if(dut.performance_mode!=1 || !saw_xok)$fatal(1,"remote mode");
        send("M,1");if(dut.test_mode)$fatal(1,"test mode must be blocked in remote mode");
        send("XN,0,60,96");if(!dut.final_gate[0] || dut.final_notes[6:0]!=60)$fatal(1,"remote route");
        send("XN,1,72,96");if(!dut.final_gate[1] || dut.final_notes[13:7]!=72)$fatal(1,"cross octave slots");
        if((dut.guitar_gate & (dut.guitar_gate-1))==0)$fatal(1,"independent guitar allocator must hold both octaves");
        send("XN,0,60,0");if(dut.final_gate[0])$fatal(1,"remote release");
        send("XA");if(dut.performance_mode!=0 || dut.remote_gate!=0)$fatal(1,"panic");
        send("XM,2");send("XD,0,96");if(!dut.u_bt.u_features.drum_active[0])$fatal(1,"drum trigger");
        force dut.velocity_note_allowed=12'd0;
        force dut.velocity_key_on=12'd2;
        repeat(2)@(negedge clk);force dut.velocity_key_on=12'd0;
        repeat(3000)@(negedge clk);
        if(!dut.u_bt.u_features.drum_active[1])$fatal(1,"physical drum pad must ignore invalid melodic range");
        release dut.velocity_key_on;release dut.velocity_note_allowed;
        send("XA");send("XG,0,0");if(!dut.game_running)$fatal(1,"game start");
        repeat(4)@(negedge clk);
        if(!dut.led_guide_mode || dut.led_seq_gate!==dut.guide_mask)$fatal(1,"game LED guide");
        send("SB,2,500");if(!saw_err)$fatal(1,"download must be blocked during game");
        send("XQ");repeat(30000)@(negedge clk);if(!saw_game)$fatal(1,"game snapshot");send("XA");
        if(!saw_ko)$fatal(1,"release report");
        $display("ALL PASS: integrated top controls/download/remote/drums/game/UART");$finish;
    end
    initial begin #100000000; $fatal(1,"timeout");end
endmodule
