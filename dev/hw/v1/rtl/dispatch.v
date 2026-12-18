`timescale 1ns / 1ps
// Despacho combinacional entre as unidades LOAD, COMPUTE e STORE.
// O escalonador seleciona uma unidade por vez. A máscara também detecta
// uma conclusão indevida de outra unidade enquanto a selecionada trabalha.
module dispatch (
    input  wire [1:0] sel,         // Unidade selecionada pelo escalonador
    input  wire       issue,       // Tentativa de despacho durante S_ISSUE
    input  wire [2:0] u_ready,     // Disponibilidade de cada unidade
    input  wire [2:0] u_done,      // Pulso de conclusão de cada unidade
    output wire [2:0] u_start,     // Pulso de partida apenas para a unidade selecionada
    output wire       sel_ready,   // Disponibilidade da unidade selecionada
    output wire       sel_done,    // Conclusão da unidade selecionada
    output wire       other_done   // Conclusão inesperada em outra unidade
);
    // A máscara ativa um único bit. COMPUTE ocupa o bit 1.
    wire [2:0] sel_onehot = (sel == 2'd0) ? 3'b001 :
                            (sel == 2'd1) ? 3'b010 :
                            (sel == 2'd2) ? 3'b100 :
                                            3'b000;   // Seleção reservada

    // Verifica a disponibilidade no próprio ciclo do despacho.
    assign u_start    = (issue && sel_ready) ? sel_onehot : 3'b000;
    assign sel_ready  = |(u_ready & sel_onehot);
    assign sel_done   = |(u_done  & sel_onehot);
    assign other_done = |(u_done  & ~sel_onehot);
endmodule
