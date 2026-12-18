`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// Modelo de simulação da busca de instruções.
//
// O vetor prog armazena o programa de teste. Apenas uma instrução pode ficar
// pendente por vez. O modelo avança no ciclo em que instr_valid e instr_ready
// estão ativos ao mesmo tempo. Até lá, mantém a instrução estável.
// restart reinicia a busca na posição zero quando o escalonador aceita o programa.
// abort descarta a instrução pendente e suspende a entrega.
// cfg_gap determina a pausa após cada instrução aceita.
// cfg_stall bloqueia a entrega para testar o limite de espera.
// O banco de testes escreve o programa diretamente em fetch0.prog[i].
// -----------------------------------------------------------------------------
module mock_fetch (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        restart,
    input  wire        abort,
    input  wire        instr_ready,
    output wire        instr_valid,
    output wire [15:0] instr_data,
    input  wire [7:0]  cfg_gap,
    input  wire        cfg_stall
);
    reg [15:0] prog [0:255];
    reg [7:0]  ptr;       // próxima instrução a entregar
    reg [7:0]  gap_cnt;   // pausa restante
    reg        active;
    integer    accepted;  // quantas instruções foram aceitas desde o restart

    assign instr_valid = active && !abort && !cfg_stall && (gap_cnt == 8'd0);
    assign instr_data  = prog[ptr];

    always @(posedge clk) begin
        if (!rst_n) begin
            ptr      <= 8'd0;
            gap_cnt  <= 8'd0;
            active   <= 1'b0;
            accepted <= 0;
        end else if (abort) begin
            active   <= 1'b0;
        end else if (restart) begin
            ptr      <= 8'd0;
            gap_cnt  <= 8'd0;
            active   <= 1'b1;
            accepted <= 0;
        end else begin
            if (gap_cnt != 8'd0) gap_cnt <= gap_cnt - 1'b1;
            if (instr_valid && instr_ready) begin
                ptr      <= ptr + 1'b1;
                gap_cnt  <= cfg_gap;
                accepted <= accepted + 1;
            end
        end
    end
endmodule
