`timescale 1ns/1ps
module lcd_test_top(input wire sys_clk,
    output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,lcd_rst_n,lcd_bl,
    output wire uart_tx_out,rgb_out);
    reg [15:0] por=0;
    always @(posedge sys_clk)if(!(&por))por<=por+1'b1;
    wire rst_n=&por;
    wire ready,done,initialized,pixel_ready,busy,req_error;
    wire [15:0] x,y,color;
    reg [15:0] frames;
    reg [7:0] phase;
    reg [25:0] timer;
    reg request,waiting,first,first_drawn;
    st7789_driver driver(.clk(sys_clk),.rst_n(rst_n),.req_valid(request),
        .x0(16'd0),.y0(16'd0),.x1(16'd239),.y1(16'd319),.req_ready(ready),.req_error(req_error),
        .pixel_valid(1'b1),.pixel_data(color),.pixel_ready(pixel_ready),.pixel_x(x),.pixel_y(y),
        .init_done(initialized),.update_done(done),.busy(busy),
        .lcd_sclk(lcd_sclk),.lcd_mosi(lcd_mosi),.lcd_cs_n(lcd_cs_n),.lcd_dc(lcd_dc),.lcd_rst_n(lcd_rst_n));
    lcd_test_pattern pattern(.x(x),.y(y),.phase(phase),.color(color));
    assign lcd_bl=first_drawn; // Remains lit when the diagnostic frame counter wraps.
    always @(posedge sys_clk or negedge rst_n)begin
        if(!rst_n)begin frames<=0;phase<=0;timer<=0;request<=0;waiting<=0;first<=1;first_drawn<=0;end
        else begin
            if(timer<26'd50000000)timer<=timer+1'b1;
            if(!waiting && ready && (first || timer>=26'd50000000))begin
                request<=1;waiting<=1;timer<=0;first<=0;end
            if(request&&ready)request<=0;
            if(done)begin frames<=frames+1'b1;phase<=phase+8'd17;waiting<=0;first_drawn<=1;end
        end
    end
    lcd_report report(.clk(sys_clk),.rst_n(rst_n),.locked(initialized),
        .frames_alive(first_drawn),.frames(frames),.tx(uart_tx_out));
    status_rgb led(.clk(sys_clk),.rst_n(rst_n),.grb(initialized?24'h080000:24'h000800),.pin(rgb_out));
endmodule
