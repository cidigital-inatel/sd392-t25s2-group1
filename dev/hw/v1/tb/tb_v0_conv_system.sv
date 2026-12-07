`timescale 1ns / 1ps

module tb_v0_conv_system;
    logic clk = 0, resetn = 0;
    logic [15:0] awaddr = 0, araddr = 0;
    logic awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    logic [31:0] wdata = 0;
    logic [3:0] wstrb = 4'hf;
    wire awready, wready, bvalid, arready, rvalid;
    wire [1:0] bresp, rresp;
    wire [31:0] rdata;
    logic [63:0] input_data = 0;
    logic [7:0] input_keep = 8'hff;
    logic input_valid = 0, input_last = 0, output_ready = 0;
    wire input_ready, output_valid, output_last;
    wire [31:0] output_data;
    wire [3:0] output_keep;
    reg [63:0] beats [0:24];
    reg [31:0] raw [0:15], expected_u8 [0:15], correction [0:3];
    integer step, received, cycles, index, attempt;
    reg signed [31:0] corrected;
    reg [31:0] status;

    always #5 clk = ~clk;
    npu_system_axi dut (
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

    task automatic axi_write(input logic [15:0] addr, input logic [31:0] data);
        @(negedge clk); awaddr = addr; awvalid = 1;
        do @(posedge clk); while (awready !== 1'b1);
        @(negedge clk); awvalid = 0; wdata = data; wvalid = 1;
        do @(posedge clk); while (wready !== 1'b1);
        @(negedge clk); wvalid = 0; bready = 1;
        do @(posedge clk); while (bvalid !== 1'b1);
        if (bresp !== 0) $fatal(1, "AXI write error at %h", addr);
        @(negedge clk); bready = 0;
    endtask

    task automatic axi_read(input logic [15:0] addr, output logic [31:0] data);
        @(negedge clk); araddr = addr; arvalid = 1;
        do @(posedge clk); while (arready !== 1'b1);
        @(negedge clk); arvalid = 0; rready = 1;
        do @(posedge clk); while (rvalid !== 1'b1);
        if (rresp !== 0) $fatal(1, "AXI read error at %h", addr);
        data = rdata;
        @(negedge clk); rready = 0;
    endtask

    initial begin
        $readmemh("v0_conv_beats.mem", beats);
        $readmemh("v0_conv_raw.mem", raw);
        $readmemh("v0_conv_unsigned.mem", expected_u8);
        $readmemh("v0_conv_correction.mem", correction);
        repeat (3) @(negedge clk);
        resetn = 1;
        axi_write(16'h0400, 32'h4100); // COMPUTE tile instruction
        axi_write(16'h0008, 32'd1);
        axi_write(16'h000c, 32'h07);   // clear status and start
        for (step = 0; step < 25; step = step + 1) begin
            if (step % 4 == 1) @(negedge clk);
            input_data = beats[step];
            input_valid = 1;
            input_last = (step == 24);
            do @(posedge clk); while (input_ready !== 1'b1);
            @(negedge clk);
            input_valid = 0;
        end
        input_last = 0;
        received = 0;
        cycles = 0;
        while (received < 17) begin
            output_ready = (cycles % 4) != 0;
            @(posedge clk);
            if (output_valid && output_ready) begin
                if (output_keep !== 4'hf || output_last !== (received == 16))
                    $fatal(1, "Invalid output framing at word %0d", received);
                if (received == 0) begin
                    if (output_data !== 0) $fatal(1, "Unexpected tile status %h", output_data);
                end else begin
                    index = received - 1;
                    if (output_data !== raw[index])
                        $fatal(1, "Raw output %0d: got %0d expected %0d",
                               index, $signed(output_data), $signed(raw[index]));
                    corrected = $signed(output_data) + $signed(correction[index % 4]);
                    if (corrected !== $signed(expected_u8[index]))
                        $fatal(1, "Corrected output %0d: got %0d expected %0d",
                               index, corrected, $signed(expected_u8[index]));
                end
                received = received + 1;
            end
            @(negedge clk);
            cycles = cycles + 1;
        end
        status = 0;
        for (attempt = 0; attempt < 16 && status[1] !== 1'b1; attempt = attempt + 1)
            axi_read(16'h0010, status);
        if (status[1:0] !== 2'b10) $fatal(1, "NPU did not finish: status=%h", status);
        axi_read(16'h0014, status);
        if (status !== 0) $fatal(1, "Unexpected NPU error %h", status);
        $display("PASS v0 CNN conv: integrated NPU, four windows, three trained filters and zero-point correction");
        $finish;
    end

    initial begin
        #20000;
        $fatal(1, "v0 CNN convolution test timed out");
    end
endmodule
