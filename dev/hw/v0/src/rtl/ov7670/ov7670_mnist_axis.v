`timescale 1ns / 1ps

// Liga a OV7670 a CNN MNIST sem retirar o caminho original pelo DMA.
//   ctrl[0]=0: S_AXIS -> M_CNN e S_RES -> M_AXIS (comportamento da v0)
//   ctrl[0]=1: a cada disparo, captura um quadro, normaliza, envia a CNN e devolve em M_AXIS
//              um pacote de 785 bytes: 784 pixels vistos pela CNN + 1 byte de resultado.
// O mapa completo de ctrl/status esta em src/rtl/ov7670/README.md.
module ov7670_mnist_axis #(
    parameter integer XCLK_HALF_CYCLES    = 4,         // 100 MHz / 8 = 12,5 MHz
    parameter integer SCCB_QUARTER_CYCLES = 250,
    parameter integer CAM_RESET_CYCLES    = 1000000,
    parameter integer CAM_SETTLE_CYCLES   = 30000000
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXIS:M_CNN:S_RES:M_AXIS, ASSOCIATED_RESET aresetn:cam_aresetn" *)
    input  wire        aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        aresetn,      // reset do fluxo (o mesmo da CNN e dos FIFOs)
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 cam_aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        cam_aresetn,  // reset geral: reinicia tambem a configuracao da camera

    input  wire [31:0] ctrl,
    output wire [31:0] status,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TDATA" *)
    input  wire [7:0]  s_axis_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TKEEP" *)
    input  wire [0:0]  s_axis_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TLAST" *)
    input  wire        s_axis_tlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TVALID" *)
    input  wire        s_axis_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TREADY" *)
    output wire        s_axis_tready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_CNN TDATA" *)
    output wire [7:0]  m_cnn_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_CNN TKEEP" *)
    output wire [0:0]  m_cnn_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_CNN TLAST" *)
    output wire        m_cnn_tlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_CNN TVALID" *)
    output wire        m_cnn_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_CNN TREADY" *)
    input  wire        m_cnn_tready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_RES TDATA" *)
    input  wire [7:0]  s_res_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_RES TLAST" *)
    input  wire        s_res_tlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_RES TVALID" *)
    input  wire        s_res_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_RES TREADY" *)
    output wire        s_res_tready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TDATA" *)
    output wire [7:0]  m_axis_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TLAST" *)
    output wire        m_axis_tlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TVALID" *)
    output wire        m_axis_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TREADY" *)
    input  wire        m_axis_tready,

    // Sem X_INTERFACE_IGNORE o Vivado trataria estes pinos como clock/reset pelo nome.
    (* X_INTERFACE_IGNORE = "true" *) output reg        cam_xclk,
    (* X_INTERFACE_IGNORE = "true" *) input  wire       cam_pclk,
    (* X_INTERFACE_IGNORE = "true" *) input  wire       cam_href,
    (* X_INTERFACE_IGNORE = "true" *) input  wire       cam_vsync,
    (* X_INTERFACE_IGNORE = "true" *) input  wire [7:0] cam_d,
    (* X_INTERFACE_IGNORE = "true" *) output wire       cam_reset_n,
    (* X_INTERFACE_IGNORE = "true" *) output wire       cam_pwdn,

    (* X_INTERFACE_INFO = "xilinx.com:interface:iic:1.0 SCCB SCL_I" *) input  wire sccb_scl_i,
    (* X_INTERFACE_INFO = "xilinx.com:interface:iic:1.0 SCCB SCL_O" *) output wire sccb_scl_o,
    (* X_INTERFACE_INFO = "xilinx.com:interface:iic:1.0 SCCB SCL_T" *) output wire sccb_scl_t,
    (* X_INTERFACE_INFO = "xilinx.com:interface:iic:1.0 SCCB SDA_I" *) input  wire sccb_sda_i,
    (* X_INTERFACE_INFO = "xilinx.com:interface:iic:1.0 SCCB SDA_O" *) output wire sccb_sda_o,
    (* X_INTERFACE_INFO = "xilinx.com:interface:iic:1.0 SCCB SDA_T" *) output wire sccb_sda_t
);
    wire       cam_mode      = ctrl[0];
    wire       trigger       = ctrl[1];
    wire       y_second      = ctrl[3];
    wire       reinit        = ctrl[6];

    // ---------------------------------------------------------------- camera
    reg [7:0] xclk_count;
    always @(posedge aclk) begin
        if (!cam_aresetn) begin
            xclk_count <= 0; cam_xclk <= 0;
        end else if (xclk_count == XCLK_HALF_CYCLES - 1) begin
            xclk_count <= 0; cam_xclk <= ~cam_xclk;
        end else
            xclk_count <= xclk_count + 1'b1;
    end
    assign cam_pwdn = 1'b0;

    wire scl, sda_low, cfg_done, id_ok, nack;
    assign sccb_scl_o = scl;
    assign sccb_scl_t = 1'b0;
    assign sccb_sda_o = 1'b0;
    assign sccb_sda_t = ~sda_low;

    reg sccb_rst_n;
    always @(posedge aclk) sccb_rst_n <= cam_aresetn && !reinit;

    ov7670_sccb #(
        .QUARTER_CYCLES(SCCB_QUARTER_CYCLES), .RESET_CYCLES(CAM_RESET_CYCLES),
        .SETTLE_CYCLES(CAM_SETTLE_CYCLES)
    ) sccb (
        .clk(aclk), .rst_n(sccb_rst_n), .mirror(ctrl[4]), .flip(ctrl[5]),
        .cam_rst_n(cam_reset_n), .scl(scl), .sda_low(sda_low), .sda_in(sccb_sda_i),
        .done(cfg_done), .id_ok(id_ok), .nack(nack)
    );

    reg        request;
    reg  [9:0] pixel_index;
    wire       frame_done, frame_error;
    wire [7:0] frame_count, pixel_min, pixel_max, raw_pixel;
    ov7670_capture capture (
        .clk(aclk), .rst_n(cam_aresetn), .cam_pclk(cam_pclk), .cam_href(cam_href),
        .cam_vsync(cam_vsync), .cam_d(cam_d), .y_second(y_second), .request(request),
        .frame_done(frame_done), .frame_error(frame_error), .frame_count(frame_count),
        .pixel_min(pixel_min), .pixel_max(pixel_max),
        .read_addr(pixel_index), .read_data(raw_pixel)
    );

    // ---------------------------------------------------------------- controle
    localparam [3:0] IDLE = 0, CAPTURE = 1, RANGE = 2, SPAN = 3, DIVIDE = 4, FETCH = 5, DIFF = 6,
                     LEVEL = 7, SCALE = 8, CLAMP = 9, SEND = 10, RESULT = 11, FINISH = 12;
    reg [3:0]  state;
    reg        trigger_last, trigger_pending;
    reg        to_host;             // 0: primeira passagem (CNN); 1: segunda (M_AXIS)
    reg        dma_frame;           // quadro do DMA iniciado e ainda sem TLAST
    reg        invert;
    reg [3:0]  floor_level;
    reg [7:0]  min_contrast;
    reg        low_contrast;
    reg [7:0]  range, low_level, span;
    reg [4:0]  div_step;
    reg [15:0] quotient;
    reg [8:0]  remainder;
    reg [7:0]  difference, above;
    reg [23:0] product;
    reg [7:0]  out_data;
    reg [3:0]  digit;
    wire       cam_sel = (state != IDLE);

    // Deslocamento de um bit da divisao 65280 / span (255 em formato 8.8).
    wire [8:0] trial = {remainder[7:0], quotient[15]};
    wire       fits  = (trial >= {1'b0, span});
    wire [11:0] low_product  = range * floor_level;
    wire [7:0]  high_level   = range - {2'b00, range[7:2]};  // 3/4 da faixa = branco pleno

    always @(posedge aclk) begin
        if (!aresetn) begin
            state <= IDLE; trigger_last <= 1; trigger_pending <= 0; to_host <= 0;
            request <= 0; pixel_index <= 0; invert <= 1; floor_level <= 0; min_contrast <= 0;
            low_contrast <= 0; range <= 0; low_level <= 0; span <= 1; div_step <= 0; quotient <= 0;
            remainder <= 0; difference <= 0; above <= 0; product <= 0; out_data <= 0; digit <= 0;
        end else begin
            trigger_last <= trigger;
            if (!cam_mode) trigger_pending <= 0;
            else if (trigger && !trigger_last && state == IDLE) trigger_pending <= 1;

            case (state)
                // So troca de origem com a CNN livre: TREADY dela fica baixo da inferencia ate a
                // entrega do resultado.
                IDLE: if (cam_mode && trigger_pending && cfg_done && !dma_frame && m_cnn_tready) begin
                    trigger_pending <= 0;
                    invert <= ctrl[2];
                    floor_level <= (ctrl[11:8] > 4'd10) ? 4'd10 : ctrl[11:8];
                    min_contrast <= ctrl[23:16];
                    request <= 1;
                    state <= CAPTURE;
                end
                CAPTURE: if (!cam_mode) begin      // cancelamento pelo software
                    request <= 0; state <= IDLE;
                end else if (frame_done) begin
                    request <= 0; state <= RANGE;
                end
                RANGE: begin
                    range <= pixel_max - pixel_min;
                    state <= SPAN;
                end
                SPAN: begin
                    low_contrast <= (range < min_contrast) || (range < 8'd8);
                    low_level <= low_product[11:4];
                    span <= (high_level > low_product[11:4]) ? high_level - low_product[11:4] : 8'd1;
                    quotient <= 16'hFF00; remainder <= 0; div_step <= 0;
                    to_host <= 0; pixel_index <= 0;
                    state <= DIVIDE;
                end
                DIVIDE: begin
                    remainder <= fits ? trial - {1'b0, span} : trial;
                    quotient <= {quotient[14:0], fits};
                    div_step <= div_step + 1'b1;
                    if (div_step == 5'd15) state <= FETCH;
                end
                FETCH: state <= DIFF;              // latencia de leitura da memoria
                DIFF: begin
                    difference <= invert ? pixel_max - raw_pixel : raw_pixel - pixel_min;
                    state <= LEVEL;
                end
                LEVEL: begin
                    if (low_contrast || difference <= low_level) above <= 0;
                    else if (difference - low_level > span) above <= span;
                    else above <= difference - low_level;
                    state <= SCALE;
                end
                SCALE: begin product <= above * quotient; state <= CLAMP; end
                CLAMP: begin
                    out_data <= (above == span && !low_contrast) ? 8'hFF : product[15:8];
                    state <= SEND;
                end
                SEND: if (to_host ? m_axis_tready : m_cnn_tready) begin
                    if (pixel_index == 10'd783) begin
                        pixel_index <= 0;
                        state <= to_host ? FINISH : RESULT;
                    end else begin
                        pixel_index <= pixel_index + 1'b1;
                        state <= FETCH;
                    end
                end
                RESULT: if (s_res_tvalid) begin
                    digit <= s_res_tdata[3:0];
                    to_host <= 1;
                    state <= FETCH;
                end
                FINISH: if (m_axis_tready) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end

    // ---------------------------------------------------------------- multiplexacao AXI4-Stream
    // Com cam_mode=1 nenhum quadro novo do DMA comeca; um quadro ja iniciado e concluido.
    always @(posedge aclk)
        if (!aresetn) dma_frame <= 0;
        else if (s_axis_tvalid && s_axis_tready) dma_frame <= !s_axis_tlast;
    wire dma_open = aresetn && !cam_sel && (!cam_mode || dma_frame);

    assign m_cnn_tvalid  = cam_sel ? (state == SEND && !to_host) : (dma_open && s_axis_tvalid);
    assign m_cnn_tdata   = cam_sel ? out_data : s_axis_tdata;
    assign m_cnn_tkeep   = cam_sel ? 1'b1 : s_axis_tkeep;
    assign m_cnn_tlast   = cam_sel ? (pixel_index == 10'd783) : s_axis_tlast;
    assign s_axis_tready = dma_open && m_cnn_tready;

    assign s_res_tready  = cam_sel ? (state == RESULT) : m_axis_tready;
    assign m_axis_tvalid = cam_sel ? ((state == SEND && to_host) || state == FINISH) : s_res_tvalid;
    assign m_axis_tdata  = !cam_sel ? s_res_tdata :
                           (state == FINISH) ? {low_contrast, 3'b000, digit} : out_data;
    assign m_axis_tlast  = cam_sel ? (state == FINISH) : s_res_tlast;

    assign status = {pixel_max, pixel_min, frame_count, 2'b00, frame_error, low_contrast,
                     (cam_sel || trigger_pending), nack, id_ok, cfg_done};
endmodule
