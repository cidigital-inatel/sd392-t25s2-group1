`timescale 1ns / 1ps

// Controle da NPU pela interface AXI4-Lite.
// Deslocamentos dos registradores em bytes
// 0x00 ID, 0x04 VERSION, 0x08 INSTR_COUNT, 0x0C CMD,
// 0x10 STATUS, 0x14 ERROR.
// Com ENABLE_INSTRUCTION_WRITES, o endereço 0x400 + 4*i grava a instrução i.
module npu_ctrl #(
    parameter [31:0] NPU_ID          = 32'h4E50_5531, // "NPU1"
    parameter [31:0] NPU_VERSION     = 32'h0001_0000,
    parameter [31:0] INSTR_COUNT     = 32'd0,
    parameter integer C_S_AXI_ADDR_WIDTH = 8,
    parameter integer PROGRAM_ADDR_WIDTH = 8,
    parameter integer ENABLE_INSTRUCTION_WRITES = 0
) (
    input  wire                         s_axi_aclk,
    input  wire                         s_axi_aresetn,

    input  wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire                         s_axi_awvalid,
    output wire                         s_axi_awready,
    input  wire [31:0]                  s_axi_wdata,
    input  wire [3:0]                   s_axi_wstrb,
    input  wire                         s_axi_wvalid,
    output wire                         s_axi_wready,
    output reg  [1:0]                   s_axi_bresp,
    output reg                          s_axi_bvalid,
    input  wire                         s_axi_bready,

    input  wire [C_S_AXI_ADDR_WIDTH-1:0] s_axi_araddr,
    input  wire                         s_axi_arvalid,
    output wire                         s_axi_arready,
    output reg  [31:0]                  s_axi_rdata,
    output reg  [1:0]                   s_axi_rresp,
    output reg                          s_axi_rvalid,
    input  wire                         s_axi_rready,

    output reg                          start,
    input  wire                         npu_busy,
    input  wire                         npu_done,
    input  wire [7:0]                   npu_error,
    input  wire                         npu_error_valid,
    output reg  [PROGRAM_ADDR_WIDTH:0]  program_length,
    output reg                          instruction_we,
    output reg  [PROGRAM_ADDR_WIDTH-1:0] instruction_addr,
    output reg  [15:0]                   instruction_wdata
);

    localparam [7:0] ADDR_ID          = 8'h00;
    localparam [7:0] ADDR_VERSION     = 8'h04;
    localparam [7:0] ADDR_INSTR_COUNT = 8'h08;
    localparam [7:0] ADDR_CMD         = 8'h0C;
    localparam [7:0] ADDR_STATUS      = 8'h10;
    localparam [7:0] ADDR_ERROR       = 8'h14;

    // As falhas do controlador usam códigos distintos dos erros do escalonador.
    localparam [7:0] ERR_BUSY = 8'h80;
    localparam [7:0] ERR_INSTR_COUNT = 8'h81;
    localparam [7:0] ERR_INSTR_WRITE = 8'h82;
    localparam [31:0] INSTRUCTION_BASE = 32'h400;
    localparam [31:0] MAX_INSTR_COUNT = 32'd1 << PROGRAM_ADDR_WIDTH;
    localparam [PROGRAM_ADDR_WIDTH:0] RESET_INSTR_COUNT =
        INSTR_COUNT <= MAX_INSTR_COUNT ? INSTR_COUNT[PROGRAM_ADDR_WIDTH:0] : 0;

    reg [C_S_AXI_ADDR_WIDTH-1:0] awaddr_hold;
    reg [31:0]                   wdata_hold;
    reg [3:0]                    wstrb_hold;
    reg                          aw_hold_valid;
    reg                          w_hold_valid;
    reg                          done_status;
    reg [7:0]                    error_status;
    reg                          previous_error_valid;
    reg                          instruction_zero_written;

    wire [31:0] instr_count_value = program_length;
    wire [31:0] instr_count_mask = {{8{wstrb_hold[3]}}, {8{wstrb_hold[2]}},
                                    {8{wstrb_hold[1]}}, {8{wstrb_hold[0]}}};
    wire [31:0] next_instr_count = (instr_count_value & ~instr_count_mask) |
                                   (wdata_hold & instr_count_mask);
    wire [31:0] instruction_offset = awaddr_hold - INSTRUCTION_BASE;
    wire instruction_selected = (ENABLE_INSTRUCTION_WRITES != 0) &&
                                (awaddr_hold >= INSTRUCTION_BASE) &&
                                (instruction_offset < (MAX_INSTR_COUNT << 2));

    reg [31:0] read_mux;
    assign s_axi_awready = s_axi_aresetn && !aw_hold_valid && !s_axi_bvalid;
    assign s_axi_wready  = s_axi_aresetn && !w_hold_valid  && !s_axi_bvalid;
    assign s_axi_arready = s_axi_aresetn && !s_axi_rvalid;

    // Os canais de endereço e dados podem chegar em ciclos distintos.
    // A escrita só ocorre depois que os dois canais concluem a transferência.
    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            awaddr_hold  <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            wdata_hold   <= 32'b0;
            wstrb_hold   <= 4'b0;
            aw_hold_valid <= 1'b0;
            w_hold_valid  <= 1'b0;
            s_axi_bresp  <= 2'b00;
            s_axi_bvalid <= 1'b0;
            start        <= 1'b0;
            done_status  <= 1'b0;
            error_status <= 8'b0;
            previous_error_valid <= 1'b0;
            program_length <= RESET_INSTR_COUNT;
            instruction_we <= 1'b0;
            instruction_addr <= 0;
            instruction_wdata <= 0;
            instruction_zero_written <= 1'b0;
        end else begin
            start <= 1'b0; // Pulso de um ciclo
            instruction_we <= 1'b0;
            previous_error_valid <= npu_error_valid;

            if (s_axi_awvalid && s_axi_awready) begin
                awaddr_hold   <= s_axi_awaddr;
                aw_hold_valid <= 1'b1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                wdata_hold   <= s_axi_wdata;
                wstrb_hold   <= s_axi_wstrb;
                w_hold_valid <= 1'b1;
            end

            if (s_axi_bvalid && s_axi_bready)
                s_axi_bvalid <= 1'b0;

            if (aw_hold_valid && w_hold_valid && !s_axi_bvalid) begin
                s_axi_bresp  <= 2'b00; // OKAY
                s_axi_bvalid <= 1'b1;
                aw_hold_valid <= 1'b0;
                w_hold_valid  <= 1'b0;

                if (instruction_selected) begin
                    if (npu_busy || start)
                        error_status <= ERR_BUSY;
                    else if (instruction_offset[1:0] != 0 || wstrb_hold[1:0] != 2'b11)
                        error_status <= ERR_INSTR_WRITE;
                    else begin
                        instruction_we <= 1'b1;
                        instruction_addr <= instruction_offset[PROGRAM_ADDR_WIDTH+1:2];
                        instruction_wdata <= wdata_hold[15:0];
                        if (instruction_offset == 0)
                            instruction_zero_written <= 1'b1;
                    end
                end else if (awaddr_hold == ADDR_INSTR_COUNT) begin
                    if (next_instr_count <= MAX_INSTR_COUNT)
                        program_length <= next_instr_count[PROGRAM_ADDR_WIDTH:0];
                    else
                        error_status <= ERR_INSTR_COUNT;
                end else if (awaddr_hold == ADDR_CMD && wstrb_hold[0]) begin
                    // O software escreve 1 para limpar os respectivos estados DONE e ERROR.
                    if (wdata_hold[1])
                        done_status <= 1'b0;
                    if (wdata_hold[2])
                        error_status <= 8'b0;

                    if (wdata_hold[0]) begin
                        if (npu_busy)
                            error_status <= ERR_BUSY;
                        else if (program_length == 0)
                            error_status <= ERR_INSTR_COUNT;
                        else if (ENABLE_INSTRUCTION_WRITES != 0 && !instruction_zero_written)
                            error_status <= ERR_INSTR_WRITE;
                        else
                            start <= 1'b1;
                    end
                end
            end

            // Um evento de hardware prevalece sobre a limpeza solicitada na mesma borda.
            if (npu_done)
                done_status <= 1'b1;
            // Um erro mantido em nível alto gera um único evento e permite a limpeza por software.
            if (npu_error_valid && !previous_error_valid)
                error_status <= npu_error;
        end
    end

    // Mantém RVALID e o dado de leitura estáveis enquanto o mestre não aceita a resposta.
    always @(*) begin
        case (s_axi_araddr)
            ADDR_ID:          read_mux = NPU_ID;
            ADDR_VERSION:     read_mux = NPU_VERSION;
            ADDR_INSTR_COUNT: read_mux = instr_count_value;
            ADDR_CMD:         read_mux = 32'b0;
            ADDR_STATUS:      read_mux = {30'b0, done_status, npu_busy};
            ADDR_ERROR:       read_mux = {24'b0, error_status};
            default:          read_mux = 32'b0;
        endcase
    end

    always @(posedge s_axi_aclk) begin
        if (!s_axi_aresetn) begin
            s_axi_rdata  <= 32'b0;
            s_axi_rresp  <= 2'b00;
            s_axi_rvalid <= 1'b0;
        end else begin
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rdata  <= read_mux;
                s_axi_rresp  <= 2'b00; // OKAY
                s_axi_rvalid <= 1'b1;
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
