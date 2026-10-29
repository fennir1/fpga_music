`timescale 1ns/1ps
module hdmi_visual_top(input wire sys_clk,
    output wire tmds_clk_p,tmds_clk_n,
    output wire [2:0] tmds_d_p,tmds_d_n,
    output wire uart_tx_out,rgb_out,HP_BCK,HP_WS,HP_DIN,PA_EN);
    reg [15:0] por=0;
    always @(posedge sys_clk)if(!(&por))por<=por+1'b1;
    wire sys_rst_n=&por;
    wire pix_clk,serial_clk,pll_lock;
    hdmi_pll video_pll(.clkin(sys_clk),.lock(pll_lock),.clkout0(pix_clk),.clkout1(serial_clk));
    wire pix_async_n=sys_rst_n&&pll_lock;
    reg [3:0] pix_release;
    always @(posedge pix_clk or negedge pix_async_n)
        if(!pix_async_n)pix_release<=0;else pix_release<={pix_release[2:0],1'b1};
    wire pix_rst_n=&pix_release;
    wire [11:0] x,y;
    wire de,hs,vs,frame_end;
    wire [23:0] rgb;
    video_timing timing(.clk(pix_clk),.rst_n(pix_rst_n),.x(x),.y(y),.de(de),.hs(hs),.vs(vs),.frame_end(frame_end));
    wire signed [15:0] source_pcm,played_pcm;
    wire source_valid,source_clip,request_pcm,played_valid,played_clip;
    wire [1:0] demo_stage;
    scope_demo_source source(.clk(sys_clk),.rst_n(sys_rst_n),.sample_req(request_pcm),
        .sample(source_pcm),.valid(source_valid),.clip(source_clip),.demo_stage(demo_stage));
    pt8211_scope_tx dac(.clk(sys_clk),.rst_n(sys_rst_n),.sample_in(source_pcm),
        .valid_in(source_valid),.clip_in(source_clip),.sample_req(request_pcm),
        .HP_BCK(HP_BCK),.HP_WS(HP_WS),.HP_DIN(HP_DIN),
        .played_sample(played_pcm),.played_valid(played_valid),.played_clip(played_clip));
    assign PA_EN=1'b1; // Active-low speaker amplifier: muted for display acceptance.
    reg [3:0] observer_release;
    always @(posedge sys_clk or negedge pix_async_n)
        if(!pix_async_n)observer_release<=0;else observer_release<={observer_release[2:0],1'b1};
    wire scope_de,scope_hs,scope_vs;
    wire xy_valid;wire signed [15:0] xy_x,xy_y;
    pcm_delay32 xy_delay(sys_clk,sys_rst_n,played_valid,played_pcm,xy_valid,xy_x,xy_y);
    audio_visualizer display(.audio_clk(sys_clk),.audio_rst_n(&observer_release),
        .sample_valid(played_valid),.sample(played_pcm),.clip_in(played_clip),
        .xy_valid(xy_valid),.x_sample(xy_x),.y_sample(xy_y),
        .pixel_clk(pix_clk),.pixel_rst_n(pix_rst_n),.x(x),.y(y),.de(de),.hs(hs),.vs(vs),
        .frame_end(frame_end),.test_source(1'b1),.delay_xy(1'b1),
        .rgb(rgb),.out_de(scope_de),.out_hs(scope_hs),.out_vs(scope_vs));
    dvi_tx_top transmitter(.pixel_clock(pix_clk),.ddr_bit_clock(serial_clk),.reset(!pix_rst_n),
        .den(scope_de),.hsync(scope_hs),.vsync(scope_vs),.pixel_data(rgb),
        .tmds_clk({tmds_clk_p,tmds_clk_n}),
        .tmds_d0({tmds_d_p[0],tmds_d_n[0]}),
        .tmds_d1({tmds_d_p[1],tmds_d_n[1]}),
        .tmds_d2({tmds_d_p[2],tmds_d_n[2]}));
    // Gray counter crosses to diagnostics only; neither UART nor LED gates video.
    reg [15:0] frame_binary,frame_gray;
    always @(posedge pix_clk or negedge pix_rst_n)begin
        if(!pix_rst_n)begin frame_binary<=0;frame_gray<=0;end
        else if(frame_end)begin frame_binary<=frame_binary+1'b1;
            frame_gray<=((frame_binary+16'd1)>>1)^(frame_binary+16'd1);end
    end
    reg [15:0] gray_meta,gray_sync,last_gray;
    reg lock_meta,lock_stable;
    reg [23:0] age,heartbeat;
    wire [15:0] observed_frames;
    genvar b;
    generate for(b=0;b<16;b=b+1)begin:decode_gray
        assign observed_frames[b]=^(gray_sync>>b);
    end endgenerate
    wire alive=lock_stable&&(age<24'd12500000);
    always @(posedge sys_clk or negedge sys_rst_n)begin
        if(!sys_rst_n)begin gray_meta<=0;gray_sync<=0;last_gray<=0;lock_meta<=0;lock_stable<=0;
            age<=24'hffffff;heartbeat<=0;end
        else begin
            lock_meta<=pll_lock;lock_stable<=lock_meta;gray_meta<=frame_gray;gray_sync<=gray_meta;last_gray<=gray_sync;
            heartbeat<=heartbeat+1'b1;
            if(gray_sync!=last_gray)age<=0;else if(age!=24'hffffff)age<=age+1'b1;
        end
    end
    wire [23:0] grb=!lock_stable?24'h001000:!alive?24'h101000:
        heartbeat[23]?24'h100000:24'h020000;
    status_rgb status(.clk(sys_clk),.rst_n(sys_rst_n),.grb(grb),.pin(rgb_out));
    hdmi_report report(.clk(sys_clk),.rst_n(sys_rst_n),.locked(lock_stable),
        .frames_alive(alive),.frames(observed_frames),.tx(uart_tx_out));
endmodule
