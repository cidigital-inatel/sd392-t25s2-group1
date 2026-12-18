`timescale 1ns / 1ps

module tb_npu_system_axi #(parameter integer GEMM = 0);
    localparam logic [15:0] REG_ID = 16'h0000;
    localparam logic [15:0] REG_VERSION = 16'h0004;
    localparam logic [15:0] REG_COUNT = 16'h0008;
    localparam logic [15:0] REG_CMD = 16'h000c;
    localparam logic [15:0] REG_STATUS = 16'h0010;
    localparam logic [15:0] REG_ERROR = 16'h0014;
    localparam logic [15:0] PROGRAM_WORD_0 = 16'h0400;
    localparam logic [31:0] CMD_START_CLEAR = 32'h07;

    logic clk = 0;
    logic resetn = 0;
    always #5 clk = ~clk;

    logic [15:0] awaddr = 0, araddr = 0;
    logic awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    wire awready, wready, bvalid, arready, rvalid;
    logic [31:0] wdata = 0;
    logic [3:0] wstrb = 0;
    wire [31:0] rdata;
    wire [1:0] bresp, rresp;

    logic [63:0] input_data = 0;
    logic [7:0] input_keep = 0;
    logic input_valid = 0, input_last = 0;
    wire input_ready;
    wire [31:0] output_data;
    wire [3:0] output_keep;
    wire output_valid, output_last;
    logic output_ready = 0;

    bit output_stalled = 0;
    logic [36:0] held_output;
    int expected [16];

    npu_system_axi #(.ENABLE_GEMM(GEMM)) dut (
        .aclk(clk), .aresetn(resetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .s_axis_tdata(input_data), .s_axis_tkeep(input_keep),
        .s_axis_tvalid(input_valid), .s_axis_tready(input_ready), .s_axis_tlast(input_last),
        .m_axis_tdata(output_data), .m_axis_tkeep(output_keep),
        .m_axis_tvalid(output_valid), .m_axis_tready(output_ready), .m_axis_tlast(output_last)
    );

    always @(posedge clk) begin
        if (resetn && output_stalled &&
            (output_valid !== 1'b1 || {output_last, output_keep, output_data} !== held_output))
            $fatal(1, "M_AXIS changed while stalled");
        output_stalled <= resetn && output_valid && !output_ready;
        held_output <= {output_last, output_keep, output_data};
    end

    task automatic write_address(input logic [15:0] addr);
        @(negedge clk);
        awaddr = addr;
        awvalid = 1;
        do @(posedge clk); while (awready !== 1'b1);
        @(negedge clk);
        awvalid = 0;
    endtask

    task automatic write_data(input logic [31:0] data, input logic [3:0] strobe);
        @(negedge clk);
        wdata = data;
        wstrb = strobe;
        wvalid = 1;
        do @(posedge clk); while (wready !== 1'b1);
        @(negedge clk);
        wvalid = 0;
    endtask

    task automatic axi_write(input logic [15:0] addr, input logic [31:0] data,
                             input logic [3:0] strobe = 4'hf, input bit data_first = 0);
        if (data_first) begin
            write_data(data, strobe);
            write_address(addr);
        end else begin
            write_address(addr);
            write_data(data, strobe);
        end
        repeat (2) @(negedge clk);
        bready = 1;
        do @(posedge clk); while (bvalid !== 1'b1);
        if (bresp !== 2'b00) $fatal(1, "Write response %b at AXI offset %h", bresp, addr);
        @(negedge clk);
        bready = 0;
    endtask

    task automatic axi_read(input logic [15:0] addr, output logic [31:0] data);
        @(negedge clk);
        araddr = addr;
        arvalid = 1;
        do @(posedge clk); while (arready !== 1'b1);
        @(negedge clk);
        arvalid = 0;
        rready = 1;
        do @(posedge clk); while (rvalid !== 1'b1);
        if (rresp !== 2'b00) $fatal(1, "Read response %b at AXI offset %h", rresp, addr);
        data = rdata;
        @(negedge clk);
        rready = 0;
    endtask

    task automatic expect_terminal(input logic [7:0] wanted_error);
        logic [31:0] status, error_code;
        repeat (64) begin
            axi_read(REG_STATUS, status);
            axi_read(REG_ERROR, error_code);
            if (wanted_error == 0) begin
                if (error_code !== 0) $fatal(1, "Unexpected hardware error %h", error_code);
                if (status[1:0] === 2'b10) return;
            end else begin
                if (status[1] !== 0) $fatal(1, "A rejected command set DONE");
                if (error_code === {24'b0, wanted_error} && status[0] === 1'b0) return;
                if (error_code !== 0 && error_code !== {24'b0, wanted_error})
                    $fatal(1, "Error %h expected %h", error_code, wanted_error);
            end
        end
        $fatal(1, "Terminal condition missed, STATUS=%h ERROR=%h", status, error_code);
    endtask

    task automatic send_beat(input logic [63:0] data, input logic [7:0] keep, input bit last);
        input_data = data;
        input_keep = keep;
        input_last = last;
        input_valid = 1;
        do @(posedge clk); while (input_ready !== 1'b1);
        @(negedge clk);
        input_valid = 0;
    endtask

    task automatic check_result_word(input int index, input int tile_status);
        logic [31:0] wanted;
        wanted = index == 0 ? tile_status : tile_status == 0 ? expected[index - 1] : 0;
        if (output_data !== wanted || output_keep !== 4'hf || output_last !== (index == 16))
            $fatal(1, "Result word %0d: data=%h expected=%h keep=%h last=%b",
                   index, output_data, wanted, output_keep, output_last);
    endtask

    task automatic receive_matrix(input int tile_status);
        int received = 0;
        int cycle = 0;
        logic [31:0] status;
        while (received < 16) begin
            output_ready = (cycle % 5) >= 2;
            @(posedge clk);
            if (output_valid && output_ready) begin
                check_result_word(received, tile_status);
                received++;
            end
            @(negedge clk);
            cycle++;
        end

        // Bloqueia a última palavra do DMA enquanto o PS consulta o estado do escalonador.
        output_ready = 0;
        while (output_valid !== 1'b1) @(negedge clk);
        check_result_word(16, tile_status);
        axi_read(REG_STATUS, status);
        if (status[1:0] !== 2'b01)
            $fatal(1, "Scheduler completed before the output TLAST handshake: %h", status);
        output_ready = 1;
        @(posedge clk);
        if (output_valid !== 1'b1) $fatal(1, "Final DMA word disappeared");
        check_result_word(16, tile_status);
        @(negedge clk);
        output_ready = 0;
        expect_terminal(tile_status == 0 ? 8'h00 : 8'h0c);
        if (input_ready !== 1'b0 || output_valid !== 1'b0)
            $fatal(1, "Streaming interface was still active after the program ended");
    endtask

    task automatic matrix_packet(input int k, input int seed, input int bad_keep_at = -1);
        int left [4];
        int right [4];
        logic [63:0] beat;
        foreach (expected[index]) expected[index] = 0;
        for (int step = 0; step < k; step++) begin
            for (int lane = 0; lane < 4; lane++) begin
                left[lane] = ((seed + step * 37 + 127 * lane) % 256) - 128;
                right[lane] = ((seed + step * 19 + 113 * lane) % 256) - 128;
                beat[8 * lane +: 8] = left[lane][7:0];
                beat[32 + 8 * lane +: 8] = right[lane][7:0];
            end
            for (int row = 0; row < 4; row++)
                for (int column = 0; column < 4; column++)
                    expected[4 * row + column] += left[row] * right[column];
            if (step % 3 == 1) @(negedge clk);
            send_beat(beat, step == bad_keep_at ? 8'h7f : 8'hff, step == k - 1);
        end
        if (input_ready !== 1'b0) $fatal(1, "NPU accepted more than one input packet");
        receive_matrix(bad_keep_at < 0 ? 0 : 1);
    endtask

    task automatic panel_tests;
        integer fd, beats, words, i, packets;
        logic [63:0] data;
        logic [31:0] expected_word;
        fd = $fopen("gemm.txt", "r");
        if (!fd) $fatal(1, "Missing GEMM16 vectors");
        packets = 0;
        axi_write(PROGRAM_WORD_0, 32'h4101);
        while ($fscanf(fd, "%d %d", beats, words) == 2 && beats > 0) begin
            axi_write(REG_CMD, CMD_START_CLEAR);
            for (i=0; i<beats; i++) begin
                if ($fscanf(fd, "%h", data)!=1) $fatal(1, "Truncated input");
                if (i%7==1) @(negedge clk);
                send_beat(data, 8'hff, i==beats-1);
            end
            for (i=0; i<words; i++) begin
                if ($fscanf(fd, "%h", expected_word)!=1) $fatal(1, "Truncated expected results");
                output_ready = ($urandom%4 != 0);
                @(posedge clk);
                while (!output_valid || !output_ready) begin
                    @(negedge clk);
                    output_ready = ($urandom%4 != 0);
                    @(posedge clk);
                end
                if (output_data !== expected_word || output_keep !== 15 || output_last !== (i==words-1))
                    $fatal(1, "GEMM16 packet %0d word %0d got %h expected %h TLAST=%b",
                           packets, i, output_data, expected_word, output_last);
                @(negedge clk);
            end
            output_ready = 0;
            expect_terminal(words==1 ? 8'h0c : 8'h00);
            packets++;
            $display("GEMM16 packet %0d verified: %0d beats in, %0d words out", packets, beats, words);
        end
        $fclose(fd);
        if (packets != 10) $fatal(1, "Incomplete test");
        axi_write(PROGRAM_WORD_0, 32'h4100);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(13, 7);
        $display("PASS GEMM16 system");
    endtask

    task automatic reset_dut;
        resetn = 0;
        repeat (3) @(negedge clk);
        if (input_ready !== 1'b0 || output_valid !== 1'b0)
            $fatal(1, "Streaming interface active during reset");
        resetn = 1;
    endtask

    initial begin
        logic [31:0] value;
        reset_dut();
        axi_read(REG_ID, value);
        if (value !== 32'h4e505531) $fatal(1, "Unexpected AXI ID: %h", value);
        axi_read(REG_VERSION, value);
        if (value !== (32'h00010000 + GEMM)) $fatal(1, "Unexpected AXI version: %h", value);
        if (input_ready !== 1'b0 || output_valid !== 1'b0)
            $fatal(1, "Streaming interface active before START");

        // Rejeita instruções e contagens inválidas antes de liberar o fluxo do DMA.
        axi_write(REG_COUNT, 1);
        axi_write(REG_CMD, CMD_START_CLEAR);
        expect_terminal(8'h82);
        axi_write(PROGRAM_WORD_0, 32'h4100, 4'h1);
        axi_read(REG_ERROR, value);
        if (value !== 32'h82) $fatal(1, "Partial instruction write was accepted");
        axi_write(PROGRAM_WORD_0, 32'h0100, 4'h3, 1);
        axi_write(REG_COUNT, 1);
        axi_write(REG_CMD, CMD_START_CLEAR);
        expect_terminal(8'h0b);
        if (input_ready !== 1'b0 || output_valid !== 1'b0)
            $fatal(1, "An unsupported LOAD enabled streaming");
        axi_write(PROGRAM_WORD_0, 32'h4100, 4'h3, 1);
        axi_write(REG_COUNT, 2);
        axi_write(REG_CMD, CMD_START_CLEAR);
        expect_terminal(8'h0a);
        axi_write(REG_CMD, CMD_START_CLEAR);
        expect_terminal(8'h0a);

        // Reutiliza o programa e verifica o resultado nos dois limites de K.
        axi_write(REG_COUNT, 1);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(1, 0);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(13, 21);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(4096, 9);

        // Um pacote inválido deve ser drenado e sinalizado, preservando a palavra de estado.
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(4, 7, 2);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(3, 113);

        // Reinicia o sistema no meio do pacote e confirma a execução de um novo programa.
        axi_write(REG_CMD, CMD_START_CLEAR);
        send_beat(64'h7f_80_01_ff_01_ff_7f_80, 8'hff, 0);
        reset_dut();
        axi_read(REG_COUNT, value);
        if (value !== 0) $fatal(1, "Reset did not clear the program length");
        axi_write(PROGRAM_WORD_0, 32'h4100, 4'h3);
        axi_write(REG_COUNT, 1);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(7, 24);

        // Simula o vencimento do prazo do DMA. Uma palavra já oferecida permanece válida
        // até o aceite do DMA ou a reinicialização da NPU pelo PS.
        axi_write(REG_CMD, CMD_START_CLEAR);
        send_beat(64'h01_01_01_01_01_01_01_01, 8'hff, 1);
        wait (output_valid);
        repeat (16400) @(negedge clk);
        axi_read(REG_ERROR, value);
        if (value !== 32'h05 || !output_valid)
            $fatal(1, "Timed-out output was not held or error not registered: %h", value);
        axi_read(REG_STATUS, value);
        if (value[1:0] !== 2'b01 || input_ready !== 1'b0)
            $fatal(1, "NPU accepted work before recovery reset");
        reset_dut();
        axi_write(PROGRAM_WORD_0, 32'h4100);
        axi_write(REG_COUNT, 1);
        axi_write(REG_CMD, CMD_START_CLEAR);
        matrix_packet(1, 1);

        if (GEMM) panel_tests();
        $display("PASS NPU system: AXI-Lite program, INT8 results, TLAST backpressure, rejected instructions, malformed frame and reset");
        $finish;
    end

    initial begin
        #10000000;
        $fatal(1, "Integrated NPU testbench timeout");
    end
endmodule
