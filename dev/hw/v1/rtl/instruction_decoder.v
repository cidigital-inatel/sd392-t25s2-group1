
`timescale 1ns/1ps

module instruction_decoder (

    input wire [15:0] instruction,

    // Campos da instrucao
    output wire [1:0] unit_id,
    output wire [1:0] reserved,
    output wire [3:0] opcode,
    output wire [7:0] desc_index,

    // Sinais de controle
    output reg load_en,
    output reg compute_en,
    output reg store_en,

    // Indicacao de instrucao invalida
    output reg invalid_instr
);

    // ==========================================
    // 1. SEPARACAO DOS CAMPOS DA INSTRUCAO
    // ==========================================

    assign unit_id    = instruction[15:14];
    assign reserved   = instruction[13:12];
    assign opcode     = instruction[11:8];
    assign desc_index = instruction[7:0];

    // ==========================================
    // 2. DECODIFICACAO DA INSTRUCAO
    // ==========================================

    always @(*) begin

        // Valores padrao
        load_en       = 1'b0;
        compute_en    = 1'b0;
        store_en      = 1'b0;
        invalid_instr = 1'b0;

        // Os bits reservados devem ser zero
        if (reserved != 2'b00) begin

            invalid_instr = 1'b1;

        end

        else begin

            case (opcode)

                4'h0: begin
                    // NOP
                end

                4'h1: begin
                    // LOAD
                    load_en = 1'b1;
                end

                4'h2: begin
                    // COMPUTE
                    compute_en = 1'b1;
                end

                4'h3: begin
                    // STORE
                    store_en = 1'b1;
                end

                default: begin
                    // Opcode desconhecido
                    invalid_instr = 1'b1;
                end

            endcase

        end

    end

endmodule
