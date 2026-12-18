`timescale 1ns / 1ps

// Captura um quadro VGA YUYV e o reduz a 28x28.
// Usa o recorte central de 448x448 e a media de cada bloco 16x16 do canal Y.
// PCLK, HREF, VSYNC e D sao amostrados por clk (100 MHz); PCLK nao e usado como clock, portanto
// nao precisa de um pino com acesso a rede de clock. Requer PCLK <= 12,5 MHz.
module ov7670_capture #(
    parameter integer H_PIXELS = 640,
    parameter integer V_LINES  = 480
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       cam_pclk,
    input  wire       cam_href,
    input  wire       cam_vsync,
    input  wire [7:0] cam_d,
    input  wire       y_second,        // 0: YUYV; 1: UYVY
    input  wire       request,         // nivel: mantenha em 1 ate frame_done
    output reg        frame_done,      // pulso: 784 medias prontas
    output reg        frame_error,     // ultimo quadro pedido terminou incompleto
    output reg  [7:0] frame_count,     // todos os quadros vistos, pedidos ou nao
    output reg  [7:0] pixel_min,
    output reg  [7:0] pixel_max,
    input  wire [9:0] read_addr,
    output reg  [7:0] read_data
);
    localparam [9:0] X0 = (H_PIXELS - 448) / 2, Y0 = (V_LINES - 448) / 2;

    (* ASYNC_REG = "TRUE" *) reg [10:0] meta;
    (* ASYNC_REG = "TRUE" *) reg [10:0] sync;
    reg [10:0] last;
    reg pclk_f, vsync_f;
    always @(posedge clk) begin
        meta <= {cam_pclk, cam_href, cam_vsync, cam_d};
        sync <= meta;
        last <= sync;
    end

    // Filtro: um nivel so vale depois de duas amostras iguais (elimina pulsos de 10 ns).
    wire pclk_rise  = !pclk_f && sync[10] && last[10];
    wire vsync_rise = !vsync_f && sync[8] && last[8];
    wire vsync_fall = vsync_f && !sync[8] && !last[8];
    // Os dados correspondem a primeira amostra em que PCLK ja estava alto.
    wire       href_s = last[9];
    wire [7:0] data_s = last[7:0];

    reg        active;          // captura do quadro atual
    reg        line_seen;       // linha atual ja teve HREF
    reg        byte_phase;
    reg [9:0]  x, y;
    reg [15:0] sum;
    reg [15:0] column_sum [0:27];
    reg [9:0]  write_addr;
    reg [7:0]  image [0:783];

    wire [9:0] xr = x - X0, yr = y - Y0;
    wire       in_crop = (x >= X0) && (xr < 10'd448) && (y >= Y0) && (yr < 10'd448);
    wire [4:0] block = xr[8:4];
    wire       y_byte = (byte_phase == y_second);
    wire [15:0] previous = (xr[3:0] != 0) ? sum : (yr[3:0] != 0) ? column_sum[block] : 16'd0;
    wire [15:0] next_sum = previous + data_s;
    wire        take = active && pclk_rise && href_s && y_byte && in_crop;
    wire        write_pixel = take && (xr[3:0] == 4'd15) && (yr[3:0] == 4'd15);

    always @(posedge clk) begin
        if (take && xr[3:0] == 4'd15) column_sum[block] <= next_sum;
        if (write_pixel) image[write_addr] <= next_sum[15:8];
        read_data <= image[read_addr];
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            pclk_f <= 0; vsync_f <= 0; active <= 0; line_seen <= 0; byte_phase <= 0;
            x <= 0; y <= 0; sum <= 0; write_addr <= 0; frame_done <= 0; frame_error <= 0;
            frame_count <= 0; pixel_min <= 8'hFF; pixel_max <= 0;
        end else begin
            frame_done <= 0;
            if (sync[10] == last[10]) pclk_f <= sync[10];
            if (sync[8] == last[8]) vsync_f <= sync[8];

            if (pclk_rise) begin
                if (href_s) begin
                    line_seen <= 1;
                    byte_phase <= ~byte_phase;
                    if (byte_phase) x <= x + 1'b1;
                end else begin
                    byte_phase <= 0;
                    x <= 0;
                    if (line_seen) begin line_seen <= 0; y <= y + 1'b1; end
                end
            end
            if (take) sum <= next_sum;
            if (write_pixel) begin
                write_addr <= write_addr + 1'b1;
                if (next_sum[15:8] < pixel_min) pixel_min <= next_sum[15:8];
                if (next_sum[15:8] > pixel_max) pixel_max <= next_sum[15:8];
                if (write_addr == 10'd783) begin
                    active <= 0; frame_done <= 1; frame_error <= 0;
                end
            end

            // VSYNC alto = intervalo vertical; a imagem comeca depois da descida.
            if (vsync_rise) begin
                frame_count <= frame_count + 1'b1;
                if (active) begin active <= 0; frame_error <= 1; end
            end
            if (vsync_fall) begin
                x <= 0; y <= 0; line_seen <= 0; byte_phase <= 0; write_addr <= 0;
                if (request) begin
                    active <= 1; pixel_min <= 8'hFF; pixel_max <= 0;
                end
            end
            if (!request) active <= 0;
        end
    end
endmodule
