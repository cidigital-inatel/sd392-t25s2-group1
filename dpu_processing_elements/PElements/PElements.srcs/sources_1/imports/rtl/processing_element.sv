`timescale 1ns / 1ps
module processing_element #(
    parameter integer DATA_WIDTH = 8,
    parameter integer WEIGHT_WIDTH = 8,
    parameter integer ACC_WIDTH = 32
)(
    input logic clk, rst, clear,
    input logic in_valid,
    output logic in_ready,
    input logic signed [DATA_WIDTH-1:0] data_in,
    input logic signed [WEIGHT_WIDTH-1:0] weight_in,
    output logic out_valid,
    output logic signed [ACC_WIDTH-1:0] acc_out
);
    localparam integer PROD_WIDTH = DATA_WIDTH + WEIGHT_WIDTH;
    logic signed [PROD_WIDTH-1:0] product;
    logic signed [ACC_WIDTH-1:0] product_ext;
    assign in_ready = !rst && !clear;
    assign product = data_in * weight_in;
    assign product_ext = product;
    always_ff @(posedge clk) begin
        if (rst || clear) begin
            acc_out <= '0;
            out_valid <= 1'b0;
        end else begin
            out_valid <= 1'b0;
            if (in_valid && in_ready) begin
                acc_out <= acc_out + product_ext;
                out_valid <= 1'b1;
            end
        end
    end
endmodule
