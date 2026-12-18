`timescale 1ns / 1ps
module tb_processing_element;
    logic clk = 0;
    logic rst, clear, in_valid, in_ready, out_valid;
    logic signed [7:0] data_in, weight_in;
    logic signed [31:0] acc_out;
    integer tests = 0;
    always #5 clk = ~clk;
    processing_element dut (.*);
    task automatic step(input logic r, c, v,
        input logic signed [7:0] x, w,
        input logic signed [31:0] expected,
        input logic expected_valid);
        @(negedge clk);
        rst = r; clear = c; in_valid = v;
        data_in = x; weight_in = w;
        #1;
        if (in_ready !== (!r && !c)) $fatal(1, "FAIL: in_ready");
        @(posedge clk); #1;
        tests = tests + 1;
        if (acc_out !== expected || out_valid !== expected_valid)
            $fatal(1, "FAIL test %0d: expected=%0d got=%0d valid=%b", tests, expected, acc_out, out_valid);
        $display("PASS %0d: acc=%0d valid=%b", tests, acc_out, out_valid);
    endtask
    initial begin
        rst=1; clear=0; in_valid=0; data_in=0; weight_in=0;
        // O modelo funcional do Vivado mantém o reset global ativo nos primeiros 100 ns.
        if ($test$plusargs("POST_SYNTH")) #120;
        step(1,0,0,0,0,0,0);
        step(0,0,1,3,4,12,1);
        step(0,0,1,5,2,22,1);
        step(0,0,1,-3,4,10,1);
        step(0,0,1,-2,-5,20,1);
        step(0,0,0,99,99,20,0);
        step(0,1,1,99,99,0,0);
        step(0,0,1,-128,-128,16384,1);
        step(0,0,1,127,127,32513,1);
        step(0,0,1,-128,127,16257,1);
        step(1,0,1,99,99,0,0);
        step(0,0,1,0,-128,0,1);
        step(0,0,1,-128,127,-16256,1);
        $display("ALL TESTS PASSED (%0d)", tests);
        $finish;
    end
endmodule
