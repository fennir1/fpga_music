`timescale 1ns/1ps
// Timing-pipelined full-first-frame / changed-region LCD scheduler.
module music_lcd_panel #(
    parameter integer CLK_HZ=50000000,
    parameter integer SPI_HALF_CYCLES=4
)(
    input wire clk, rst_n,
    input wire [79:0] state_bus,
    output wire lcd_sclk, lcd_mosi, lcd_cs_n, lcd_dc, lcd_rst_n, lcd_bl,
    output wire initialized,
    output reg region_done,
    output reg [15:0] updates
);
    localparam IDLE=0, REQUEST=1, PIXELS=2, SETTLE=3;
    reg [1:0] state;
    reg boot, first_drawn;
    reg [2:0] region;
    reg [79:0] snapshot, observed_state;
    reg [79:0] last [0:6];
    reg [6:0] dirty_q;
    integer i;

    function dirty;
        input [2:0] region_id;
        input [79:0] current_state, previous_state;
        begin
            case (region_id)
                0: dirty = current_state[24:18]!=previous_state[24:18] ||
                           current_state[70]!=previous_state[70] ||
                           current_state[78]!=previous_state[78];
                1: dirty = current_state[36:25]!=previous_state[36:25];
                2: dirty = current_state[39:37]!=previous_state[39:37] ||
                           current_state[66]!=previous_state[66];
                3: dirty = current_state[47:40]!=previous_state[47:40] ||
                           current_state[67]!=previous_state[67];
                4: dirty = current_state[56:48]!=previous_state[56:48] ||
                           current_state[68]!=previous_state[68];
                5: dirty = current_state[57]!=previous_state[57] ||
                           current_state[69]!=previous_state[69] ||
                           current_state[77:71]!=previous_state[77:71];
                default: dirty = current_state[65:58]!=previous_state[65:58];
            endcase
        end
    endfunction

    // Compare all regions in parallel, retaining the state used for the flags.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dirty_q <= 0;
            observed_state <= 0;
        end else begin
            observed_state <= state_bus;
            dirty_q[0] <= dirty(3'd0, state_bus, last[0]);
            dirty_q[1] <= dirty(3'd1, state_bus, last[1]);
            dirty_q[2] <= dirty(3'd2, state_bus, last[2]);
            dirty_q[3] <= dirty(3'd3, state_bus, last[3]);
            dirty_q[4] <= dirty(3'd4, state_bus, last[4]);
            dirty_q[5] <= dirty(3'd5, state_bus, last[5]);
            dirty_q[6] <= dirty(3'd6, state_bus, last[6]);
        end
    end

    wire ready, done, pixel_ready, err, busy;
    wire [15:0] x, y, rgb;
    reg [15:0] y0, y1;
    always @* begin
        if (boot) begin y0=0; y1=319; end
        else case (region)
            0: begin y0=0;   y1=110; end
            1: begin y0=111; y1=143; end
            2: begin y0=144; y1=169; end
            3: begin y0=170; y1=194; end
            4: begin y0=195; y1=235; end
            5: begin y0=236; y1=283; end
            default: begin y0=284; y1=319; end
        endcase
    end

    // Wait for the six registered render stages before accepting RGB.
    localparam integer RENDER_CYCLES=6;
    reg [RENDER_CYCLES-1:0] pixel_wait;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) pixel_wait <= 0;
        else pixel_wait <= {pixel_wait[RENDER_CYCLES-2:0],pixel_ready};
    end
    music_lcd_render render(.clk(clk),.x(x),.y(y),.s(snapshot),.rgb(rgb));
    st7789_driver #(
        .CLK_HZ(CLK_HZ), .SPI_HALF_CYCLES(SPI_HALF_CYCLES)
    ) driver (
        .clk(clk), .rst_n(rst_n), .req_valid(state==REQUEST),
        .x0(16'd0), .y0(y0), .x1(16'd239), .y1(y1),
        .req_ready(ready), .req_error(err),
        .pixel_valid(state==PIXELS && (&pixel_wait)), .pixel_data(rgb),
        .pixel_ready(pixel_ready), .pixel_x(x), .pixel_y(y),
        .init_done(initialized), .update_done(done), .busy(busy),
        .lcd_sclk(lcd_sclk), .lcd_mosi(lcd_mosi), .lcd_cs_n(lcd_cs_n),
        .lcd_dc(lcd_dc), .lcd_rst_n(lcd_rst_n)
    );
    assign lcd_bl=first_drawn;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state<=IDLE; boot<=1; region<=0; snapshot<=0; first_drawn<=0;
            region_done<=0; updates<=0;
            for (i=0;i<7;i=i+1) last[i]<=0;
        end else begin
            region_done<=0;
            case (state)
                IDLE: if (initialized) begin
                    if (boot || dirty_q[region]) begin
                        snapshot<=observed_state;
                        state<=REQUEST;
                    end else region<=(region==6) ? 3'd0 : region+1'b1;
                end
                REQUEST: if (ready) state<=PIXELS;
                PIXELS: if (done) begin
                    // Allow dirty_q to see the newly committed snapshot.
                    state<=SETTLE;
                    region_done<=1;
                    updates<=updates+1'b1;
                    first_drawn<=1;
                    if (boot) begin
                        boot<=0;
                        for (i=0;i<7;i=i+1) last[i]<=snapshot;
                    end else begin
                        for (i=0;i<7;i=i+1)
                            if (region==i) last[i]<=snapshot;
                        region<=(region==6) ? 3'd0 : region+1'b1;
                    end
                end
                SETTLE: state<=IDLE;
                default: state<=IDLE;
            endcase
        end
    end
endmodule
