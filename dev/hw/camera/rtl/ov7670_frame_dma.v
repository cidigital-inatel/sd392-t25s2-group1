`timescale 1ns / 1ps

// Cada comando de captura envia um quadro VGA RGB565 em um pacote DMA S2MM.
module ov7670_frame_dma #(
    parameter integer CLK_HZ = 100_000_000,
    parameter integer SCCB_HZ = 100_000,
    parameter integer WIDTH = 640,
    parameter integer HEIGHT = 480
)(
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF M_AXIS, ASSOCIATED_RESET aresetn" *)
    input  wire        aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        aresetn,
    input  wire [1:0]  control,
    output wire [3:0]  status,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 fifo_aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    output reg         fifo_aresetn,
    output wire        cam_xclk,
    inout  wire        cam_sioc,
    inout  wire        cam_siod,
    input  wire        cam_pclk,
    input  wire        cam_vsync,
    input  wire        cam_href,
    input  wire [7:0]  cam_d,
    output wire        cam_reset,
    output wire        cam_pwdn,
    output reg  [31:0] m_axis_tdata,
    output wire [3:0]  m_axis_tkeep,
    output reg         m_axis_tvalid,
    input  wire        m_axis_tready,
    output reg         m_axis_tlast
);
    localparam integer INIT_CYCLES = CLK_HZ / 1000 * 5;
    reg [1:0] xclk_div;
    reg [$clog2(INIT_CYCLES+1)-1:0] startup_time;
    wire sensor_released = startup_time == INIT_CYCLES;
    // O cancelamento do GPIO limpa a FIFO e a máquina de captura no domínio de aclk.
    always @(posedge aclk) fifo_aresetn <= aresetn && !control[1];
    assign m_axis_tkeep = 4'b1111;
    always @(posedge aclk) begin
        if (!aresetn) begin
            xclk_div <= 0;
            startup_time <= 0;
        end else begin
            xclk_div <= xclk_div + 1'b1;
            if (!sensor_released) startup_time <= startup_time + 1'b1;
        end
    end
    assign cam_xclk = xclk_div[1]; // XCLK de 25 MHz a partir do clock de 100 MHz da PL
    assign cam_reset = sensor_released;
    assign cam_pwdn = 1'b0;

    wire sioc_high, siod_low, configured;
    ov7670_config #(.CLK_HZ(CLK_HZ), .SCCB_HZ(SCCB_HZ)) config_rom (
        .clk(aclk), .rst(!sensor_released), .restart(1'b0),
        .config_done(configured), .sioc(sioc_high), .siod_drive_low(siod_low)
    );
    assign cam_sioc = sioc_high ? 1'bz : 1'b0;
    assign cam_siod = siod_low ? 1'b0 : 1'bz;

    // Para PCLK de até 12,5 MHz, amostra um ciclo de 100 MHz após a borda
    // sincronizada para acomodar os sincronizadores de dados e de controle.
    (* ASYNC_REG = "TRUE" *) reg [1:0] pclk_sync, vsync_sync, href_sync;
    (* ASYNC_REG = "TRUE" *) reg [7:0] data_meta, data_sync;
    reg pclk_previous, href_previous, sample;
    always @(posedge aclk) begin
        pclk_sync <= {pclk_sync[0], cam_pclk};
        vsync_sync <= {vsync_sync[0], cam_vsync};
        href_sync <= {href_sync[0], cam_href};
        data_meta <= cam_d;
        data_sync <= data_meta;
        pclk_previous <= pclk_sync[1];
        href_previous <= href_sync[1];
        sample <= pclk_sync[1] && !pclk_previous;
    end

    localparam IDLE = 3'd0, SYNC_HIGH = 3'd1, SYNC_LOW = 3'd2,
               RECORD = 3'd3, DRAIN = 3'd4;
    reg [2:0] state;
    reg arm_previous, capture_error, done, second_byte;
    reg [$clog2(WIDTH+1)-1:0] column;
    reg [$clog2(HEIGHT+1)-1:0] line;
    reg [7:0] high_byte;
    reg [15:0] first_pixel;
    reg [31:0] final_word;
    // A câmera envia o byte alto primeiro. Cada palavra AXI reúne dois pixels.
    wire [15:0] pixel = {high_byte, data_sync};
    wire axis_space = !m_axis_tvalid || m_axis_tready;
    wire href_fall = href_previous && !href_sync[1];
    assign status = {done, capture_error, state != IDLE, configured};

    always @(posedge aclk) begin
        if (!fifo_aresetn) begin
            state <= IDLE;
            arm_previous <= 0;
            capture_error <= 0;
            done <= 0;
            second_byte <= 0;
            column <= 0;
            line <= 0;
            high_byte <= 0;
            first_pixel <= 0;
            final_word <= 0;
            m_axis_tdata <= 0;
            m_axis_tvalid <= 0;
            m_axis_tlast <= 0;
        end else begin
            arm_previous <= control[0];
            if (m_axis_tvalid && m_axis_tready) m_axis_tvalid <= 0;

            case (state)
            IDLE: if (configured && axis_space && control[0] && !arm_previous) begin
                capture_error <= 0;
                done <= 0;
                second_byte <= 0;
                column <= 0;
                line <= 0;
                state <= SYNC_HIGH;
            end
            SYNC_HIGH: if (vsync_sync[1]) state <= SYNC_LOW;
            SYNC_LOW: if (!vsync_sync[1]) state <= RECORD;
            RECORD: begin
                if (vsync_sync[1]) begin
                    capture_error <= 1;
                    state <= IDLE;
                end else if (href_fall) begin
                    // Rejeita uma linha incompleta antes de liberar a última palavra e TLAST.
                    if (second_byte || column != WIDTH) begin
                        capture_error <= 1;
                        state <= IDLE;
                    end else if (line == HEIGHT-1) begin
                        if (axis_space) begin
                            m_axis_tdata <= final_word;
                            m_axis_tlast <= 1;
                            m_axis_tvalid <= 1;
                            state <= DRAIN;
                        end else begin
                            capture_error <= 1;
                            state <= IDLE;
                        end
                    end else begin
                        column <= 0;
                        line <= line + 1'b1;
                    end
                end else if (sample && href_sync[1]) begin
                    if (column == WIDTH) begin
                        capture_error <= 1;
                        state <= IDLE;
                    end else if (!second_byte) begin
                        high_byte <= data_sync;
                        second_byte <= 1;
                    end else begin
                        column <= column + 1'b1;
                        second_byte <= 0;
                        if (!column[0]) begin
                            first_pixel <= pixel;
                        end else if (line == HEIGHT-1 && column == WIDTH-1) begin
                            // Retém o último par de pixels até a queda de HREF confirmar a largura da linha.
                            final_word <= {pixel, first_pixel};
                        end else if (axis_space) begin
                            m_axis_tdata <= {pixel, first_pixel};
                            m_axis_tlast <= 0;
                            m_axis_tvalid <= 1;
                        end else begin
                            capture_error <= 1;
                            state <= IDLE;
                        end
                    end
                end
            end
            DRAIN: if (m_axis_tready) begin
                done <= 1;
                state <= IDLE;
            end
            default: state <= IDLE;
            endcase
        end
    end
endmodule
