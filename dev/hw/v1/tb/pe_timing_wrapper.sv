`timescale 1ns / 1ps

// Os registradores externos permitem medir os caminhos internos do PE isolado.
// Este módulo de ensaio não define as restrições de E/S da placa.
module pe_timing_wrapper (
    input  logic clk, rst, clear, in_valid,
    input  logic signed [7:0] data_in, weight_in,
    output logic in_ready, out_valid,
    output logic signed [31:0] acc_out
);
    logic rst_q, clear_q, valid_q;
    logic signed [7:0] data_q, weight_q;
    wire ready_pe, valid_pe;
    wire signed [31:0] acc_pe;

    always_ff @(posedge clk) begin
        rst_q <= rst;
        clear_q <= clear;
        valid_q <= in_valid;
        data_q <= data_in;
        weight_q <= weight_in;
        in_ready <= ready_pe;
        out_valid <= valid_pe;
        acc_out <= acc_pe;
    end

    processing_element pe (
        .clk(clk), .rst(rst_q), .clear(clear_q), .in_valid(valid_q),
        .in_ready(ready_pe), .data_in(data_q), .weight_in(weight_q),
        .out_valid(valid_pe), .acc_out(acc_pe)
    );
endmodule
