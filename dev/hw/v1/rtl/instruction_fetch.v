
`timescale 1ns/1ps

module instruction_fetch #(
    parameter ADDR_WIDTH = 8
)(
    input wire clk,
    input wire reset,
    input wire start,
    // Cancela a execução na borda do clock e preserva a memória.
    // O próximo start pode ser enviado depois de abort = 0 e busy = 0.
    input wire abort,

    // Carregamento da memória pelo software
    input wire mem_we,
    input wire [ADDR_WIDTH-1:0] mem_addr,
    input wire [15:0] mem_wdata,

    // Quantidade de instruções do programa
    input wire [ADDR_WIDTH:0] program_length,

    // Aceite da instrução pelo escalonador
    input wire instr_ready,

    // Saídas da busca
    output reg [15:0] instruction,
    output reg [ADDR_WIDTH:0] pc,
    output wire instr_valid,
    output reg busy,
    output reg done
);

    // Memória parametrizável de instruções
    localparam MEM_DEPTH = 2**ADDR_WIDTH;

    reg [15:0] memory [0:MEM_DEPTH-1];

    // Armazena o tamanho do programa atual
    reg [ADDR_WIDTH:0] active_length;
    reg pending_valid;

    // O cancelamento impede a transferência da instrução pendente.
    assign instr_valid = pending_valid && !abort;

    // ==========================================
    // 1. CARREGAMENTO DA MEMÓRIA
    // ==========================================

    always @(posedge clk) begin
        if (!reset && !abort && mem_we && !busy)
            memory[mem_addr] <= mem_wdata;
    end

    // ==========================================
    // 2. CONTROLE DA BUSCA DE INSTRUÇÕES
    // ==========================================

    always @(posedge clk or posedge reset) begin

        if (reset) begin
            pc            <= 0;
            instruction   <= 16'h0000;
            pending_valid <= 1'b0;
            busy          <= 1'b0;
            done          <= 1'b0;
            active_length <= 0;
        end

        else begin

            // Done permanece ativo por um ciclo
            done <= 1'b0;

            if (abort) begin
                pc            <= 0;
                instruction   <= 16'h0000;
                pending_valid <= 1'b0;
                busy          <= 1'b0;
                active_length <= 0;
            end

            // Início de uma nova execução
            else if (!busy) begin

                if (start && !mem_we &&
                    (program_length > 0) &&
                    (program_length <= MEM_DEPTH)) begin

                    pc            <= 0;
                    pending_valid <= 1'b0;
                    busy          <= 1'b1;
                    active_length <= program_length;

                end
            end

            // Programa em andamento
            else begin

                // Busca somente quando a saída está livre
                // ou quando a instrução atual foi aceita
                if (!pending_valid || instr_ready) begin

                    if (pc < active_length) begin

                        instruction <= memory[pc[ADDR_WIDTH-1:0]];
                        pc          <= pc + 1'b1;
                        pending_valid <= 1'b1;

                    end

                    // Fim do programa
                    else begin

                        pending_valid <= 1'b0;
                        busy          <= 1'b0;
                        done          <= 1'b1;

                    end
                end

                // Mantém a instrução e o PC até o aceite pelo escalonador.

            end
        end
    end

endmodule
