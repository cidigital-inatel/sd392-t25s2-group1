`timescale 1ns / 1ps

// Somas de convolução 3 x 3 com dois canais de entrada e dois de saída.
// generate_pe_conv_vectors.py gera os vetores e as somas de referência.
module tb_processing_element_conv;
    localparam integer OUTPUTS = 8;
    localparam integer TERMS = 18;
    logic clk = 0, rst = 1, clear = 0, in_valid = 0;
    logic signed [7:0] data_in = 0, weight_in = 0;
    wire in_ready, out_valid;
    wire signed [31:0] acc_out;
    reg [15:0] pairs [0:OUTPUTS*TERMS-1];
    reg [31:0] expected [0:OUTPUTS-1];
    integer output_index, term;

    always #5 clk = ~clk;
    processing_element dut (.*);

    initial begin
        $readmemh("pe_conv_pairs.mem", pairs);
        $readmemh("pe_conv_expected.mem", expected);
        // Espera o fim do reset global no modelo pós-síntese do Vivado.
        if ($test$plusargs("POST_SYNTH")) #120;
        @(posedge clk); #1;
        if (acc_out !== 0 || out_valid !== 0)
            $fatal(1, "reset failed");
        @(negedge clk); rst = 0;

        for (output_index = 0; output_index < OUTPUTS; output_index = output_index + 1) begin
            // Um ciclo exclusivo de clear inicia cada produto escalar.
            clear = 1; in_valid = 0;
            #1;
            if (in_ready !== 0) $fatal(1, "ready during clear");
            @(posedge clk); #1;
            if (acc_out !== 0 || out_valid !== 0) $fatal(1, "clear failed");
            @(negedge clk); clear = 0;
            for (term = 0; term < TERMS; term = term + 1) begin
                // Insere um ciclo sem dados válidos e verifica se a soma parcial se mantém.
                if ((term % 5) == 2) begin
                    in_valid = 0;
                    @(posedge clk); #1;
                    if (out_valid !== 0) $fatal(1, "valid asserted in bubble");
                    @(negedge clk);
                end
                in_valid = 1;
                data_in = pairs[output_index*TERMS + term][15:8];
                weight_in = pairs[output_index*TERMS + term][7:0];
                #1;
                if (in_ready !== 1) $fatal(1, "input not accepted");
                @(posedge clk); #1;
                if (out_valid !== 1) $fatal(1, "missing partial-result valid");
                if (term == TERMS - 1 && acc_out !== $signed(expected[output_index]))
                    $fatal(1, "convolution output %0d: got %0d expected %0d",
                           output_index, acc_out, $signed(expected[output_index]));
                @(negedge clk);
            end
        end
        $display("PASS tb_processing_element_conv: eight INT8 convolution reductions");
        $finish;
    end
endmodule
