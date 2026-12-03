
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

        load_en    = 1'b0;
        compute_en = 1'b0;
        store_en   = 1'b0;

        // O opcode e interpretado pela unidade selecionada, conforme sched_disp.
        if (reserved == 2'b00) begin
            case (unit_id)
                // LOAD: pesos (1), entrada (2)
                2'd0: load_en = (opcode == 4'd1) || (opcode == 4'd2);
                // COMPUTE: CONV (1), POOL+ReLU (2), FC (3), ARGMAX (4)
                2'd1: compute_en = (opcode >= 4'd1) && (opcode <= 4'd4);
                // STORE: resultado (1)
                2'd2: store_en = (opcode == 4'd1);
                default: ; // Unidade reservada
            endcase
        end

        invalid_instr = !(load_en || compute_en || store_en);
    end

endmodule
