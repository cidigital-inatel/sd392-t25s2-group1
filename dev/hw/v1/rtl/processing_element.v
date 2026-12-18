`timescale 1ns / 1ps
// Acumula produtos com sinal. rst e clear têm prioridade sobre uma nova entrada.
// out_valid indica uma soma atualizada. O controle externo identifica o último termo.
module processing_element #(
    parameter integer DATA_WIDTH = 8,
    parameter integer WEIGHT_WIDTH = 8,
    parameter integer ACC_WIDTH = 32
)(
    input wire clk, rst, clear,
    input wire in_valid,
    output wire in_ready,
    input wire signed [DATA_WIDTH-1:0] data_in,
    input wire signed [WEIGHT_WIDTH-1:0] weight_in,
    output reg out_valid,
    output reg signed [ACC_WIDTH-1:0] acc_out
);
    localparam integer PROD_WIDTH = DATA_WIDTH + WEIGHT_WIDTH;
    wire signed [PROD_WIDTH-1:0] product;
    wire signed [ACC_WIDTH-1:0] product_ext;
    // Mantém o produto e a soma no mesmo caminho de cálculo para inferir um DSP48.
    (* use_dsp = "yes" *) wire signed [ACC_WIDTH-1:0] mac_sum;
    assign in_ready = !rst && !clear;
    assign product = data_in * weight_in;
    assign product_ext = product;
    assign mac_sum = acc_out + product_ext;
    always @(posedge clk) begin
        if (rst || clear) begin
            acc_out <= {ACC_WIDTH{1'b0}};
            out_valid <= 1'b0;
        end else begin
            out_valid <= 1'b0;
            if (in_valid && in_ready) begin
                acc_out <= mac_sum;
                out_valid <= 1'b1;
            end
        end
    end
endmodule
