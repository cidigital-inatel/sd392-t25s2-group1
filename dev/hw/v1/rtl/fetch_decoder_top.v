
`timescale 1ns/1ps

module fetch_decoder_top #(
    parameter ADDR_WIDTH = 8
)(

    // ==========================================
    // 1. ENTRADAS DO SISTEMA
    // ==========================================

    input wire clk,
    input wire reset,
    input wire start,
    input wire abort,

    // Carregamento da memoria
    input wire mem_we,
    input wire [ADDR_WIDTH-1:0] mem_addr,
    input wire [15:0] mem_wdata,
    input wire [ADDR_WIDTH:0] program_length,

    // Handshake com o Scheduler
    input wire instr_ready,

    // ==========================================
    // 2. SAIDAS DO INSTRUCTION FETCH
    // ==========================================

    output wire [15:0] instruction,
    output wire [ADDR_WIDTH:0] pc,
    output wire instr_valid,
    output wire busy,
    output wire done,

    // ==========================================
    // 3. SAIDAS DO INSTRUCTION DECODER
    // ==========================================

    output wire [1:0] unit_id,
    output wire [1:0] reserved,
    output wire [3:0] opcode,
    output wire [7:0] desc_index,

    output wire load_en,
    output wire compute_en,
    output wire store_en,
    output wire invalid_instr,

    output wire instruction_accept
);

    // ==========================================
    // 4. SINAIS INTERNOS
    // ==========================================

    wire load_dec;
    wire compute_dec;
    wire store_dec;
    wire invalid_dec;

    // ==========================================
    // 5. INSTANCIA DO INSTRUCTION FETCH
    // ==========================================

    instruction_fetch #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) fetch_inst (

        .clk            (clk),
        .reset          (reset),
        .start          (start),
        .abort          (abort),

        .mem_we         (mem_we),
        .mem_addr       (mem_addr),
        .mem_wdata      (mem_wdata),
        .program_length (program_length),

        .instr_ready    (instr_ready),

        .instruction    (instruction),
        .pc             (pc),
        .instr_valid    (instr_valid),
        .busy           (busy),
        .done           (done)
    );

    // ==========================================
    // 6. INSTANCIA DO INSTRUCTION DECODER
    // ==========================================

    instruction_decoder decoder_inst (

        .instruction   (instruction),

        .unit_id       (unit_id),
        .reserved      (reserved),
        .opcode        (opcode),
        .desc_index    (desc_index),

        .load_en       (load_dec),
        .compute_en    (compute_dec),
        .store_en      (store_dec),
        .invalid_instr (invalid_dec)
    );

    // ==========================================
    // 7. CONTROLE DO HANDSHAKE
    // ==========================================

    assign instruction_accept = instr_valid & instr_ready;

    // Comandos habilitados durante a transferencia
    assign load_en    = instruction_accept & load_dec;
    assign compute_en = instruction_accept & compute_dec;
    assign store_en   = instruction_accept & store_dec;

    // Indica uma instrucao invalida disponivel
    assign invalid_instr = instr_valid & invalid_dec;

endmodule
