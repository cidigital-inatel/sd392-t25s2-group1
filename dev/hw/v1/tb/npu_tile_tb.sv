`timescale 1ns / 1ps

module npu_tile_tb;
    logic clk = 0;
    always #5 clk = ~clk;
    logic resetn = 0;
    logic [63:0] input_data = 0;
    logic [7:0] input_keep = 0;
    logic input_valid = 0, input_last = 0;
    wire input_ready;
    wire [31:0] output_data;
    wire [3:0] output_keep;
    wire output_valid, output_last;
    logic output_ready = 0;
    int expected [16];
    bit stalled = 0;
    logic [36:0] held;
    int stalls = 0;

    npu_tile_axis dut (
        .aclk(clk), .aresetn(resetn),
        .s_axis_tdata(input_data), .s_axis_tkeep(input_keep),
        .s_axis_tvalid(input_valid), .s_axis_tready(input_ready), .s_axis_tlast(input_last),
        .m_axis_tdata(output_data), .m_axis_tkeep(output_keep),
        .m_axis_tvalid(output_valid), .m_axis_tready(output_ready), .m_axis_tlast(output_last)
    );

    always @(posedge clk) begin
        if (resetn && stalled && (!output_valid || {output_last, output_keep, output_data} !== held))
            $fatal(1, "AXI-Stream changed an output beat under backpressure");
        stalled <= resetn && output_valid && !output_ready;
        held <= {output_last, output_keep, output_data};
        if (resetn && output_valid && !output_ready)
            stalls <= stalls + 1;
    end

    task automatic send_beat(input logic [63:0] data, input logic [7:0] keep, input bit last);
        input_data = data;
        input_keep = keep;
        input_last = last;
        input_valid = 1;
        do @(posedge clk); while (!input_ready);
        @(negedge clk);
        input_valid = 0;
    endtask

    task automatic expect_response(input int status);
        int received = 0;
        int cycles = 0;
        logic [31:0] expected_word;
        while (received < 17) begin
            output_ready = (cycles % 5) >= 2;
            @(posedge clk);
            if (input_ready && output_valid)
                $fatal(1, "Input reopened before the result was delivered");
            if (output_ready && output_valid) begin
                expected_word = received == 0 ? status : status == 0 ? expected[received - 1] : 0;
                if (output_keep !== 4'hf || output_last !== (received == 16) ||
                    output_data !== expected_word)
                    $fatal(1, "Word %0d: got %h expected %h", received, output_data, expected_word);
                received++;
            end
            @(negedge clk);
            cycles++;
        end
        output_ready = 0;
        if (output_valid || !input_ready)
            $fatal(1, "Tile did not return to idle");
    endtask

    task automatic matrix_packet(input int k, input int bad_keep_at, input int status);
        logic [63:0] beat;
        int left [4];
        int right [4];
        foreach (expected[i]) expected[i] = 0;
        for (int step = 0; step < k; step++) begin
            for (int lane = 0; lane < 4; lane++) begin
                left[lane] = ((step * 37 + 127 * lane) % 256) - 128;
                right[lane] = ((step * 19 + 113 * lane) % 256) - 128;
                beat[8 * lane +: 8] = left[lane][7:0];
                beat[32 + 8 * lane +: 8] = right[lane][7:0];
            end
            for (int row = 0; row < 4; row++)
                for (int column = 0; column < 4; column++)
                    expected[row * 4 + column] += left[row] * right[column];
            if ((step % 3) == 1)
                @(negedge clk);
            send_beat(beat, step == bad_keep_at ? 8'h7f : 8'hff, step == k - 1);
        end
        expect_response(status);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        resetn = 1;
        matrix_packet(1, -1, 0);
        matrix_packet(13, -1, 0);
        matrix_packet(4, 1, 1);
        matrix_packet(4096, -1, 0);
        matrix_packet(4097, -1, 2);
        send_beat(64'h7f_80_01_ff_01_ff_7f_80, 8'hff, 0);
        resetn = 0;
        repeat (2) @(negedge clk);
        if (input_ready || output_valid) $fatal(1, "AXI remained active during reset");
        resetn = 1;
        matrix_packet(7, -1, 0);
        if (stalls == 0) $fatal(1, "Did not exercise output backpressure");
        $display("PASS NPU tile: signed INT8, reset, backpressure, invalid keep and K limits");
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "Testbench timeout");
    end
endmodule
