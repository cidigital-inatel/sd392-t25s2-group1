`timescale 1ns / 1ps
// Cada pacote contém os painéis A e B no formato descrito em docs/gemm16.md.
// Quatro bancos de RAM fornecem 32 bytes com sinal por ciclo aos 256 MACs.
// O registrador de deslocamento envia um bloco enquanto os PEs calculam o próximo.
module npu_gemm16 (
    input wire clk, resetn,
    input wire [63:0] din,
    input wire [7:0] keep,
    input wire valid, last,
    output wire ready,
    output wire [31:0] dout,
    output wire out_valid, out_last,
    input wire out_ready
);
    localparam HEADER=0, CHECK=1, LOAD_A=2, LOAD_B=3, DISCARD=4,
               REPORT=5, CLEAR=6, RUN=7, FLUSH=8, SAVE=9, WAIT_END=10;
    reg [3:0] state;
    reg [12:0] k;
    reg [8:0] mb, nb, mi, ni;
    reg [13:0] wr; // Índice da metade de 64 bits em cada linha do painel
    reg [12:0] ai, bi, a_base, count;
    reg failed;
    wire [21:0] rows_a = mb*k, rows_b = nb*k;
    wire [17:0] blocks = mb*nb;
    // O cabeçalho traz K, os números de blocos nas duas dimensões e a assinatura 0x474D.
    wire [15:0] in_k = din[15:0], in_m = din[31:16], in_n = din[47:32];
    wire bad_header = din[63:48] != 16'h474d || in_k == 0 || in_k > 4096 ||
                      in_m == 0 || in_m > 256 || in_n == 0 || in_n > 256;
    assign ready = resetn && (state == HEADER || state == LOAD_A || state == LOAD_B || state == DISCARD);
    wire take = ready && valid;
    reg [13:0] end_a, end_b;
    wire end_input = state == LOAD_B && wr == end_b;
    wire end_block = mi+1'b1 == mb && ni+1'b1 == nb;

    (* ram_style="block" *) reg [63:0] al [0:8191], ah [0:8191];
    (* ram_style="block" *) reg [63:0] bl [0:8191], bh [0:8191];
    reg [127:0] a_rd, b_rd, a_data, b_data;
    // Os dois estágios de leitura da RAM alinham os operandos com issue[1].
    always @(posedge clk) begin
        if (take && state==LOAD_A && !wr[0]) al[wr[13:1]] <= din;
        if (take && state==LOAD_A &&  wr[0]) ah[wr[13:1]] <= din;
        if (take && state==LOAD_B && !wr[0]) bl[wr[13:1]] <= din;
        if (take && state==LOAD_B &&  wr[0]) bh[wr[13:1]] <= din;
        if (state == RUN) begin
            a_rd <= {ah[ai], al[ai]};
            b_rd <= {bh[bi], bl[bi]};
        end
        a_data <= a_rd;
        b_data <= b_rd;
    end
    reg [1:0] issue;
    wire [31:0] sums [0:255];
    reg [31:0] shift [0:255];
    reg [8:0] remaining;
    reg final_block;
    wire pop = remaining != 0 && out_ready;
    // Só substitui o bloco anterior quando o DMA já recebeu sua última palavra
    // ou a aceita nesta borda. Assim, uma pausa na saída não perde resultados.
    wire save = state == SAVE && (remaining == 0 || (remaining == 1 && out_ready));
    genvar i;
    // O PE de índice i multiplica a linha i/16 de A pela coluna i%16 de B.
    generate for (i=0; i<256; i=i+1) begin: pe
        processing_element mac (
            .clk(clk), .rst(!resetn), .clear(state == CLEAR),
            .in_valid(issue[1]), .in_ready(), .out_valid(),
            .data_in(a_data[(i/16)*8 +: 8]), .weight_in(b_data[(i%16)*8 +: 8]),
            .acc_out(sums[i]));
        always @(posedge clk) begin
            if (save) shift[i] <= sums[i];
            else if (pop) shift[i] <= shift[(i+1)%256];
        end
    end endgenerate
    assign out_valid = resetn && (state == REPORT || remaining != 0);
    assign dout = state == REPORT ? {31'd0,failed} : shift[0];
    assign out_last = state == REPORT ? failed : (final_block && remaining == 1);

    always @(posedge clk) begin
        if (!resetn) begin
            state <= HEADER;
            issue <= 0;
            remaining <= 0;
            failed <= 0;
            final_block <= 0;
        end else begin
            issue <= {issue[0],state == RUN};
            if (pop) remaining <= remaining - 1'b1;
            case (state)
                HEADER: if (take) begin
                    k <= in_k[12:0];
                    mb <= in_m[8:0];
                    nb <= in_n[8:0];
                    failed <= bad_header || keep != 8'hff || last;
                    if (last) state <= REPORT;
                    else if (bad_header || keep != 8'hff) state <= DISCARD;
                    else state <= CHECK;
                end
                // Os limites de memória usam as dimensões completas antes do ajuste dos índices.
                CHECK: begin
                    if (rows_a > 8192 || rows_b > 8192 || blocks > 256) begin
                        failed <= 1;
                        state <= DISCARD;
                    end else begin
                        end_a <= (rows_a << 1) - 1'b1;
                        end_b <= (rows_b << 1) - 1'b1;
                        wr <= 0;
                        state <= LOAD_A;
                    end
                end
                LOAD_A, LOAD_B: if (take) begin
                    if (keep != 8'hff || last != end_input) begin
                        failed <= 1;
                        state <= last ? REPORT : DISCARD;
                    end else if (last) state <= REPORT;
                    else if (state == LOAD_A && wr == end_a) begin
                        wr <= 0;
                        state <= LOAD_B;
                    end else wr <= wr + 1'b1;
                end
                // Drena o restante de um pacote inválido para realinhar o próximo cabeçalho.
                DISCARD: if (take && last) state <= REPORT;
                REPORT: if (out_ready) begin
                    mi <= 0;
                    ni <= 0;
                    ai <= 0;
                    bi <= 0;
                    a_base <= 0;
                    state <= failed ? HEADER : CLEAR;
                end
                CLEAR: begin
                    count <= k;
                    state <= RUN;
                end
                RUN: begin
                    ai <= ai + 1'b1;
                    bi <= bi + 1'b1;
                    count <= count - 1'b1;
                    if (count == 1) state <= FLUSH;
                end
                // Aguarda o último produto chegar ao acumulador antes de copiar as somas.
                FLUSH: if (!issue[0]) state <= SAVE;
                SAVE: if (save) begin
                    remaining <= 256;
                    final_block <= end_block;
                    if (end_block) state <= WAIT_END;
                    else begin
                        // Ao esgotar as colunas de B, avança para o próximo bloco de linhas de A.
                        // Caso contrário, reutiliza as linhas de A com as próximas colunas de B.
                        if (ni + 1'b1 == nb) begin
                            mi <= mi + 1'b1;
                            ni <= 0;
                            a_base <= ai;
                            bi <= 0;
                        end else begin
                            ni <= ni + 1'b1;
                            ai <= a_base;
                        end
                        state <= CLEAR;
                    end
                end
                WAIT_END: if (pop && remaining == 1) state <= HEADER;
                default: state <= HEADER;
            endcase
        end
    end
endmodule
