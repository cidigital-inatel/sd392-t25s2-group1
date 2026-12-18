
`timescale 1ns/1ps

module fetch_decoder_top_tb;

    parameter ADDR_WIDTH = 8;
    localparam NUM_INSTR = 6;

    // ==========================================
    // 1. ENTRADAS DO SISTEMA
    // ==========================================

    reg clk;
    reg reset;
    reg start;
    reg abort;

    reg mem_we;
    reg [ADDR_WIDTH-1:0] mem_addr;
    reg [15:0] mem_wdata;
    reg [ADDR_WIDTH:0] program_length;

    reg instr_ready;

    // ==========================================
    // 2. SAÍDAS DO MÓDULO DE BUSCA
    // ==========================================

    wire [15:0] instruction;
    wire [ADDR_WIDTH:0] pc;
    wire instr_valid;
    wire busy;
    wire done;

    // ==========================================
    // 3. SAÍDAS DO DECODIFICADOR
    // ==========================================

    wire [1:0] unit_id;
    wire [1:0] reserved;
    wire [3:0] opcode;
    wire [7:0] desc_index;

    wire load_en;
    wire compute_en;
    wire store_en;
    wire invalid_instr;
    wire instruction_accept;

    // Variáveis auxiliares
    integer received;
    integer executions;
    integer errors;
    integer i;

    reg [15:0] expected [0:NUM_INSTR-1];

    reg [15:0] held_instruction;
    reg [ADDR_WIDTH:0] held_pc;

    // ==========================================
    // 4. INSTÂNCIA DO MÓDULO INTEGRADO
    // ==========================================

    fetch_decoder_top #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (

        .clk                (clk),
        .reset              (reset),
        .start              (start),
        .abort              (abort),

        .mem_we             (mem_we),
        .mem_addr           (mem_addr),
        .mem_wdata          (mem_wdata),
        .program_length     (program_length),

        .instr_ready        (instr_ready),

        .instruction        (instruction),
        .pc                 (pc),
        .instr_valid        (instr_valid),
        .busy               (busy),
        .done               (done),

        .unit_id            (unit_id),
        .reserved           (reserved),
        .opcode             (opcode),
        .desc_index         (desc_index),

        .load_en            (load_en),
        .compute_en         (compute_en),
        .store_en           (store_en),
        .invalid_instr      (invalid_instr),
        .instruction_accept (instruction_accept)
    );

    // ==========================================
    // 5. GERAÇÃO DO CLOCK - 100 MHz
    // ==========================================

    initial clk = 1'b0;

    always #5 clk = ~clk;

    // ==========================================
    // 6. CARREGAMENTO DA MEMÓRIA
    // ==========================================

    task write_instruction;

        input [ADDR_WIDTH-1:0] address;
        input [15:0] data;

        begin

            @(negedge clk);

            mem_we    = 1'b1;
            mem_addr  = address;
            mem_wdata = data;

            @(negedge clk);

            mem_we = 1'b0;

        end

    endtask

    // ==========================================
    // 7. INÍCIO DO PROGRAMA
    // ==========================================

    task start_program;

        begin

            @(negedge clk);
            start = 1'b1;

            @(negedge clk);
            start = 1'b0;

        end

    endtask

    // ==========================================
    // 8. VERIFICAÇÃO AUTOMÁTICA DO DECODIFICADOR
    // ==========================================

    task check_control;

        input expected_load;
        input expected_compute;
        input expected_store;
        input expected_invalid;

        begin

            if (load_en       !== expected_load    ||
                compute_en    !== expected_compute ||
                store_en      !== expected_store   ||
                invalid_instr !== expected_invalid) begin

                errors = errors + 1;

                $display(
                    "ERRO: sinais de controle da instrucao %h",
                    instruction
                );

            end

        end

    endtask

    // ==========================================
    // 9. MONITORAMENTO DO ACEITE
    // ==========================================

    always @(posedge clk) begin

        if (!reset) begin

            // Verifica o sinal de aceitação
            if (instruction_accept !==
                (instr_valid & instr_ready)) begin

                errors = errors + 1;
                $display("ERRO: handshake incorreto");

            end

            // Nenhum comando sem transferência
            if (!(instr_valid && instr_ready)) begin

                if ({load_en, compute_en, store_en}
                    !== 3'b000) begin

                    errors = errors + 1;
                    $display("ERRO: comando sem handshake");

                end

            end

            // Instrução aceita pelo escalonador
            if (instr_valid && instr_ready) begin

                if (received >= NUM_INSTR) begin

                    errors = errors + 1;
                    $display("ERRO: instrucao excedente");

                end

                else begin

                    // Verifica a ordem das instruções
                    if (instruction !== expected[received]) begin

                        errors = errors + 1;

                        $display(
                            "ERRO: esperado=%h recebido=%h",
                            expected[received], instruction
                        );

                    end

                    // Verifica os campos decodificados
                    if (unit_id    !== expected[received][15:14] ||
                        reserved   !== expected[received][13:12] ||
                        opcode     !== expected[received][11:8]  ||
                        desc_index !== expected[received][7:0]) begin

                        errors = errors + 1;
                        $display("ERRO: campos da instrucao");

                    end

                    // Verifica a operação esperada
                    case (received)

                        0: check_control(1, 0, 0, 0); // LOAD

                        1: check_control(1, 0, 0, 0); // LOAD

                        2: check_control(0, 1, 0, 0); // COMPUTE

                        3: check_control(0, 0, 1, 0); // STORE

                        4: check_control(0, 0, 0, 1); // Opcode inválido

                        5: check_control(0, 0, 0, 1); // Reservado inválido

                    endcase

                    $display(
                        "RECEBIDA: %h | unidade=%b opcode=%h descritor=%h invalida=%b",
                        instruction, unit_id, opcode,
                        desc_index, invalid_instr
                    );

                end

                received = received + 1;

            end

        end

    end

    // ==========================================
    // 10. ESTÍMULOS DA SIMULAÇÃO
    // ==========================================

    initial begin

        reset          = 1'b1;
        start          = 1'b0;
        abort          = 1'b0;
        mem_we         = 1'b0;
        mem_addr       = 0;
        mem_wdata      = 0;
        program_length = NUM_INSTR;
        instr_ready    = 1'b0;

        received   = 0;
        executions = 0;
        errors     = 0;

        // Programa genérico de teste
        expected[0] = 16'h0201; // LOAD de entrada
        expected[1] = 16'h0105; // LOAD
        expected[2] = 16'h420A; // COMPUTE
        expected[3] = 16'h8107; // STORE
        expected[4] = 16'h0F00; // Opcode inválido
        expected[5] = 16'h120A; // Reservado inválido

        // Libera o reset
        repeat (2) @(negedge clk);
        reset = 1'b0;

        // Carrega as instruções na memória
        for (i = 0; i < NUM_INSTR; i = i + 1)
            write_instruction(i, expected[i]);

        // ======================================
        // PRIMEIRA EXECUÇÃO
        // ======================================

        $display("INICIO DA PRIMEIRA EXECUCAO");

        instr_ready = 1'b1;

        start_program;

        // Aguarda duas instruções aceitas
        wait (received == 2);

        // Pausa o escalonador
        @(negedge clk);
        instr_ready = 1'b0;

        held_instruction = instruction;
        held_pc = pc;

        $display("SCHEDULER PAUSADO");

        // Verifica estabilidade durante três ciclos
        repeat (3) begin

            @(negedge clk);

            if (instruction !== held_instruction ||
                pc !== held_pc ||
                instr_valid !== 1'b1 ||
                busy !== 1'b1 ||
                done !== 1'b0 ||
                received != 2 ||
                instruction_accept !== 1'b0 ||
                {load_en, compute_en, store_en}
                !== 3'b000) begin

                errors = errors + 1;
                $display("ERRO: falha durante a pausa");

            end

        end

        // Libera o escalonador
        instr_ready = 1'b1;

        $display("SCHEDULER LIBERADO");

        // Aguarda o fim do programa
        wait (done == 1'b1);

        @(negedge clk);

        if (received != NUM_INSTR ||
            busy !== 1'b0 ||
            instr_valid !== 1'b0) begin

            errors = errors + 1;
            $display("ERRO: fim da primeira execucao");

        end

        executions = executions + 1;

        $display("FIM DA PRIMEIRA EXECUCAO");

        // Verifica o pulso de done
        @(negedge clk);

        if (done !== 1'b0) begin

            errors = errors + 1;
            $display("ERRO: duracao incorreta de done");

        end

        // ======================================
        // SEGUNDA EXECUÇÃO - SEM RESET
        // ======================================

        received = 0;

        $display("INICIO DA SEGUNDA EXECUCAO");

        start_program;

        wait (done == 1'b1);

        @(negedge clk);

        if (received != NUM_INSTR ||
            busy !== 1'b0 ||
            instr_valid !== 1'b0) begin

            errors = errors + 1;
            $display("ERRO: fim da segunda execucao");

        end

        executions = executions + 1;

        $display("FIM DA SEGUNDA EXECUCAO");

        // ======================================
        // CANCELAMENTO COM INSTRUÇÃO PENDENTE
        // ======================================

        received = 0;
        instr_ready = 1'b0;
        start_program;
        wait (instr_valid == 1'b1);
        @(negedge clk);

        if (busy !== 1'b1 || pc !== 1 || instruction !== expected[0])
            $fatal(1, "A primeira instrucao deveria estar pendente antes do cancelamento");

        abort = 1'b1;
        start = 1'b1;
        instr_ready = 1'b1;
        @(negedge clk);

        if (busy !== 1'b0 || instr_valid !== 1'b0 || done !== 1'b0 || pc !== 0 ||
            received != 0)
            $fatal(1, "Cancelamento aceitou uma instrucao anterior ou deixou o fetch ocupado");

        abort = 1'b0;
        start = 1'b0;
        expected[0] = 16'h017E;
        write_instruction(0, expected[0]);
        start_program;
        wait (done == 1'b1);
        @(negedge clk);

        if (received != NUM_INSTR || busy !== 1'b0 || instr_valid !== 1'b0)
            $fatal(1, "O fetch nao completou o programa novo apos o cancelamento");

        $display("CANCELAMENTO E REINICIO SEM RESET VERIFICADOS");

        // ======================================
        // RESULTADO FINAL
        // ======================================

        if (errors == 0 && executions == 2)
            $display("PASS: FETCH DECODER TOP");
        else
            $fatal(1, "FAIL: FETCH DECODER TOP (%0d erros)", errors);

        $finish;

    end

    // ==========================================
    // 11. LIMITE DE ESPERA DE SEGURANÇA
    // ==========================================

    initial begin

        #5000;

        $fatal(1, "FAIL: TIMEOUT DA SIMULACAO");

    end

endmodule
