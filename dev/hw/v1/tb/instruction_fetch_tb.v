
`timescale 1ns/1ps

module instruction_fetch_tb;

    parameter ADDR_WIDTH = 8;

    // ==========================================
    // 1. ENTRADAS DO TESTBENCH
    // ==========================================

    reg clk;
    reg reset;
    reg start;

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

    // Variáveis auxiliares de verificação
    integer received;
    integer executions;
    integer errors;

    reg [15:0] expected [0:4];
    reg [15:0] held_instruction;
    reg [ADDR_WIDTH:0] held_pc;

    // ==========================================
    // 3. INSTÂNCIA DO MÓDULO DE BUSCA
    // ==========================================

    instruction_fetch #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (
        .clk            (clk),
        .reset          (reset),
        .start          (start),
        .abort          (1'b0),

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
    // 4. GERAÇÃO DO CLOCK - 100 MHz
    // ==========================================

    initial clk = 1'b0;

    always #5 clk = ~clk;

    // ==========================================
    // 5. CARREGAMENTO DA MEMÓRIA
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
    // 6. INÍCIO DE UMA EXECUÇÃO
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
    // 7. VERIFICAÇÃO DAS INSTRUÇÕES RECEBIDAS
    // ==========================================

    always @(posedge clk) begin

        if (!reset && instr_valid && instr_ready) begin

            if (received >= 5) begin

                errors = errors + 1;
                $display("ERRO: instrucao excedente");

            end

            else if (instruction !== expected[received]) begin

                errors = errors + 1;

                $display(
                    "ERRO: esperado=%h recebido=%h",
                    expected[received], instruction
                );

            end

            else begin

                $display(
                    "OK: instrucao %0d recebida = %h",
                    received, instruction
                );

            end

            received = received + 1;

        end

    end

    // ==========================================
    // 8. ESTÍMULOS DA SIMULAÇÃO
    // ==========================================

    initial begin

        reset          = 1'b1;
        start          = 1'b0;
        mem_we         = 1'b0;
        mem_addr       = 0;
        mem_wdata      = 0;
        program_length = 5;
        instr_ready    = 1'b0;

        received   = 0;
        executions = 0;
        errors     = 0;

        // Instruções esperadas
        expected[0] = 16'h0000;
        expected[1] = 16'h0105;
        expected[2] = 16'h020A;
        expected[3] = 16'h0307;
        expected[4] = 16'h0F00;

        // Libera o reset
        repeat (2) @(negedge clk);
        reset = 1'b0;

        // Carrega a memória
        write_instruction(0, expected[0]);
        write_instruction(1, expected[1]);
        write_instruction(2, expected[2]);
        write_instruction(3, expected[3]);
        write_instruction(4, expected[4]);

        // ======================================
        // PRIMEIRA EXECUÇÃO
        // ======================================

        $display("INICIO DA PRIMEIRA EXECUCAO");

        instr_ready = 1'b1;

        start_program;

        // Aguarda duas instruções serem aceitas
        wait (received == 2);

        // Pausa o escalonador
        @(negedge clk);
        instr_ready = 1'b0;

        held_instruction = instruction;
        held_pc = pc;

        // Mantém a pausa por três ciclos
        repeat (3) begin

            @(negedge clk);

            if (instruction !== held_instruction ||
                pc !== held_pc ||
                instr_valid !== 1'b1 ||
                busy !== 1'b1 ||
                done !== 1'b0 ||
                received != 2) begin

                errors = errors + 1;
                $display("ERRO: falha durante a pausa");

            end

        end

        $display("FIM DO TESTE DE PAUSA");

        // Libera o escalonador
        instr_ready = 1'b1;

        // Aguarda o fim do programa
        wait (done == 1'b1);

        @(negedge clk);

        if (received != 5 ||
            busy !== 1'b0 ||
            instr_valid !== 1'b0) begin

            errors = errors + 1;
            $display("ERRO: fim da primeira execucao");

        end

        executions = executions + 1;

        $display("FIM DA PRIMEIRA EXECUCAO");

        // Verifica se done dura apenas um ciclo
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

        if (received != 5 ||
            busy !== 1'b0 ||
            instr_valid !== 1'b0) begin

            errors = errors + 1;
            $display("ERRO: fim da segunda execucao");

        end

        executions = executions + 1;

        $display("FIM DA SEGUNDA EXECUCAO");

        // ======================================
        // RESULTADO FINAL
        // ======================================

        if (errors == 0 && executions == 2)
            $display("PASS: INSTRUCTION FETCH");
        else
            $fatal(1, "FAIL: INSTRUCTION FETCH (%0d erros)", errors);

        $finish;

    end

    // ==========================================
    // 9. LIMITE DE ESPERA DE SEGURANÇA
    // ==========================================

    initial begin

        #5000;

        $fatal(1, "FAIL: TIMEOUT DA SIMULACAO");

    end

endmodule
