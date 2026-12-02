
`timescale 1ns/1ps

module instruction_fetch #(
    parameter ADDR_WIDTH = 8
)(
    input wire clk,
    input wire reset,
    input wire start,

    // Carregamento da memoria pelo software
    input wire mem_we,
    input wire [ADDR_WIDTH-1:0] mem_addr,
    input wire [15:0] mem_wdata,

    // Quantidade de instrucoes do programa
    input wire [ADDR_WIDTH:0] program_length,

    // Handshake com o Scheduler
    input wire instr_ready,

    // Saidas do Fetch
    output reg [15:0] instruction,
    output reg [ADDR_WIDTH:0] pc,
    output reg instr_valid,
    output reg busy,
    output reg done
);

    // Memoria parametrizavel de instrucoes
    localparam MEM_DEPTH = 2**ADDR_WIDTH;

    reg [15:0] memory [0:MEM_DEPTH-1];

    // Armazena o tamanho do programa atual
    reg [ADDR_WIDTH:0] active_length;

    // ==========================================
    // 1. CARREGAMENTO DA MEMORIA
    // ==========================================

    always @(posedge clk) begin
        if (!reset && mem_we && !busy)
            memory[mem_addr] <= mem_wdata;
    end

    // ==========================================
    // 2. CONTROLE DA BUSCA DE INSTRUCOES
    // ==========================================

    always @(posedge clk or posedge reset) begin

        if (reset) begin
            pc            <= 0;
            instruction   <= 16'h0000;
            instr_valid   <= 1'b0;
            busy          <= 1'b0;
            done          <= 1'b0;
            active_length <= 0;
        end

        else begin

            // Done permanece ativo por um ciclo
            done <= 1'b0;

            // Inicio de uma nova execucao
            if (!busy) begin

                if (start && !mem_we &&
                    (program_length > 0) &&
                    (program_length <= MEM_DEPTH)) begin

                    pc            <= 0;
                    instr_valid   <= 1'b0;
                    busy          <= 1'b1;
                    active_length <= program_length;

                end
            end

            // Programa em andamento
            else begin

                // Busca somente quando a saida esta livre
                // ou quando a instrucao atual foi aceita
                if (!instr_valid || instr_ready) begin

                    if (pc < active_length) begin

                        instruction <= memory[pc[ADDR_WIDTH-1:0]];
                        pc          <= pc + 1'b1;
                        instr_valid <= 1'b1;

                    end

                    // Fim do programa
                    else begin

                        instr_valid <= 1'b0;
                        busy        <= 1'b0;
                        done        <= 1'b1;

                    end
                end

                // Se instr_valid = 1 e instr_ready = 0,
                // mantem instruction, pc e instr_valid.

            end
        end
    end

endmodule
