
`timescale 1ns/1ps

module instruction_decoder_tb;

    // ==========================================
    // 1. ENTRADA DO DECODER
    // ==========================================

    reg [15:0] instruction;

    // ==========================================
    // 2. SAIDAS DO DECODER
    // ==========================================

    wire [1:0] unit_id;
    wire [1:0] reserved;
    wire [3:0] opcode;
    wire [7:0] desc_index;

    wire load_en;
    wire compute_en;
    wire store_en;
    wire invalid_instr;

    integer errors;

    // ==========================================
    // 3. INSTANCIA DO INSTRUCTION DECODER
    // ==========================================

    instruction_decoder dut (

        .instruction   (instruction),

        .unit_id       (unit_id),
        .reserved      (reserved),
        .opcode        (opcode),
        .desc_index    (desc_index),

        .load_en       (load_en),
        .compute_en    (compute_en),
        .store_en      (store_en),
        .invalid_instr (invalid_instr)
    );

    // ==========================================
    // 4. VERIFICACAO AUTOMATICA
    // ==========================================

    task check_instruction;

        input [15:0] test_instr;

        input [1:0] expected_unit;
        input [1:0] expected_reserved;
        input [3:0] expected_opcode;
        input [7:0] expected_desc;

        input expected_load;
        input expected_compute;
        input expected_store;
        input expected_invalid;

        begin

            instruction = test_instr;

            #10;

            if (unit_id       !== expected_unit     ||
                reserved      !== expected_reserved ||
                opcode        !== expected_opcode   ||
                desc_index    !== expected_desc     ||
                load_en       !== expected_load     ||
                compute_en    !== expected_compute  ||
                store_en      !== expected_store    ||
                invalid_instr !== expected_invalid) begin

                errors = errors + 1;

                $display(
                    "ERRO: instrucao %h",
                    instruction
                );

            end

            else begin

                $display(
                    "OK: instrucao %h decodificada corretamente",
                    instruction
                );

            end

        end

    endtask

    // ==========================================
    // 5. SEQUENCIA DE TESTES
    // ==========================================

    initial begin

        errors = 0;

        // Opcode zero reservado
        check_instruction(
            16'h0000,
            2'b00, 2'b00, 4'h0, 8'h00,
            0, 0, 0, 1
        );

        // LOAD de pesos
        check_instruction(
            16'h0105,
            2'b00, 2'b00, 4'h1, 8'h05,
            1, 0, 0, 0
        );

        // O opcode 2 na unidade 0 e LOAD de entrada.
        check_instruction(
            16'h020A,
            2'b00, 2'b00, 4'h2, 8'h0A,
            1, 0, 0, 0
        );

        // O mesmo opcode na unidade 1 e COMPUTE.
        check_instruction(
            16'h420A,
            2'b01, 2'b00, 4'h2, 8'h0A,
            0, 1, 0, 0
        );

        // STORE usa opcode 1 na unidade 2.
        check_instruction(
            16'h8107,
            2'b10, 2'b00, 4'h1, 8'h07,
            0, 0, 1, 0
        );

        // O opcode 3 nao e valido na unidade LOAD.
        check_instruction(
            16'h0307,
            2'b00, 2'b00, 4'h3, 8'h07,
            0, 0, 0, 1
        );

        // Opcode desconhecido
        check_instruction(
            16'h0F00,
            2'b00, 2'b00, 4'hF, 8'h00,
            0, 0, 0, 1
        );

        // Bits reservados invalidos
        check_instruction(
            16'h120A,
            2'b00, 2'b01, 4'h2, 8'h0A,
            0, 0, 0, 1
        );

        // O opcode 1 na unidade COMPUTE seleciona a operacao de convolucao.
        check_instruction(
            16'h41AB,
            2'b01, 2'b00, 4'h1, 8'hAB,
            0, 1, 0, 0
        );

        // O opcode 2 nao e valido na unidade STORE.
        check_instruction(
            16'h82CD,
            2'b10, 2'b00, 4'h2, 8'hCD,
            0, 0, 0, 1
        );

        // Unidade 3 reservada
        check_instruction(
            16'hC1FF,
            2'b11, 2'b00, 4'h1, 8'hFF,
            0, 0, 0, 1
        );

        // Limite do intervalo de opcodes da unidade COMPUTE
        check_instruction(
            16'h44FE,
            2'b01, 2'b00, 4'h4, 8'hFE,
            0, 1, 0, 0
        );
        check_instruction(
            16'h45FE,
            2'b01, 2'b00, 4'h5, 8'hFE,
            0, 0, 0, 1
        );

        // ======================================
        // 6. RESULTADO FINAL
        // ======================================

        if (errors == 0)
            $display("PASS: INSTRUCTION DECODER");
        else
            $fatal(1, "FAIL: INSTRUCTION DECODER (%0d erros)", errors);

        $finish;

    end

endmodule
