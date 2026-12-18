`timescale 1ns / 1ps

// A referência usa registradores com sinal e largura fixa para reproduzir o estouro da soma.
module tb_processing_element_random;
    logic clk = 0, rst = 1, clear = 0, in_valid = 0;
    logic signed [7:0] data_in = 0, weight_in = 0;
    wire [2:0] ready, valid;
    wire signed [31:0] acc32;
    wire signed [11:0] acc12;
    wire signed [7:0] acc8;
    logic signed [31:0] ref32 = 0;
    logic signed [11:0] ref12 = 0;
    logic signed [7:0] ref8 = 0;
    integer n;

    always #5 clk = ~clk;

    processing_element pe32 (
        .clk(clk), .rst(rst), .clear(clear), .in_valid(in_valid),
        .in_ready(ready[0]), .data_in(data_in), .weight_in(weight_in),
        .out_valid(valid[0]), .acc_out(acc32)
    );
    processing_element #(.DATA_WIDTH(4), .WEIGHT_WIDTH(5), .ACC_WIDTH(12)) pe12 (
        .clk(clk), .rst(rst), .clear(clear), .in_valid(in_valid),
        .in_ready(ready[1]), .data_in(data_in[3:0]), .weight_in(weight_in[4:0]),
        .out_valid(valid[1]), .acc_out(acc12)
    );
    processing_element #(.DATA_WIDTH(8), .WEIGHT_WIDTH(8), .ACC_WIDTH(8)) pe8 (
        .clk(clk), .rst(rst), .clear(clear), .in_valid(in_valid),
        .in_ready(ready[2]), .data_in(data_in), .weight_in(weight_in),
        .out_valid(valid[2]), .acc_out(acc8)
    );

    task automatic check_cycle;
        logic expected_valid;
        begin
            #1;
            if (ready !== {3{!rst && !clear}})
                $fatal(1, "in_ready mismatch at cycle %0d", n);
            expected_valid = !rst && !clear && in_valid;
            if (rst || clear) begin
                ref32 = 0;
                ref12 = 0;
                ref8 = 0;
            end else if (in_valid) begin
                ref32 = ref32 + $signed(data_in) * $signed(weight_in);
                ref12 = ref12 + $signed(data_in[3:0]) * $signed(weight_in[4:0]);
                ref8 = ref8 + $signed(data_in) * $signed(weight_in);
            end
            @(posedge clk); #1;
            if (acc32 !== ref32 || acc12 !== ref12 || acc8 !== ref8 ||
                valid !== {3{expected_valid}})
                $fatal(1, "cycle %0d: got %0d/%0d/%0d valid=%b; expected %0d/%0d/%0d valid=%b",
                       n, acc32, acc12, acc8, valid, ref32, ref12, ref8, expected_valid);
        end
    endtask

    initial begin
        n = -1;
        @(negedge clk); check_cycle;
        for (n = 0; n < 20000; n = n + 1) begin
            @(negedge clk);
            rst = ($urandom_range(0, 499) == 0);
            clear = ($urandom_range(0, 99) == 0);
            in_valid = $urandom_range(0, 1);
            data_in = $random;
            weight_in = $random;
            check_cycle;
        end
        @(negedge clk); rst = 0; clear = 1; in_valid = 0; check_cycle;
        // A soma repetida do maior produto positivo de INT8 ultrapassa o limite de INT32.
        for (n = 0; n < 131072; n = n + 1) begin
            @(negedge clk);
            clear = 0; in_valid = 1; data_in = -128; weight_in = -128;
            check_cycle;
        end
        if (acc32 !== 32'sh80000000)
            $fatal(1, "INT32 overflow did not wrap modulo 2^32");
        $display("PASS tb_processing_element_random: random cycles, parameters and INT32 overflow");
        $finish;
    end
endmodule
