`timescale 1ns / 1ps

module tb_npu_ctrl;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    reg [7:0] awaddr = 0; reg awvalid = 0; wire awready;
    reg [31:0] wdata = 0; reg [3:0] wstrb = 4'hF; reg wvalid = 0; wire wready;
    wire [1:0] bresp; wire bvalid; reg bready = 0;
    reg [7:0] araddr = 0; reg arvalid = 0; wire arready;
    wire [31:0] rdata; wire [1:0] rresp; wire rvalid; reg rready = 0;
    wire start; reg npu_busy = 0; reg npu_done = 0;
    reg [7:0] npu_error = 0; reg npu_error_valid = 0;

    npu_ctrl #(.INSTR_COUNT(32'd42)) dut (
        .s_axi_aclk(clk), .s_axi_aresetn(rst_n),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .start(start), .npu_busy(npu_busy), .npu_done(npu_done),
        .npu_error(npu_error), .npu_error_valid(npu_error_valid)
    );

    task automatic axi_write(input [7:0] addr, input [31:0] data, input integer aw_first);
        begin
            if (aw_first != 0) begin
                @(negedge clk); awaddr=addr; awvalid=1;
                @(posedge clk);
                while (!awready) @(posedge clk);
                @(negedge clk); awvalid=0; wdata=data; wvalid=1;
                @(posedge clk);
                while (!wready) @(posedge clk);
                @(negedge clk); wvalid=0;
            end else begin
                @(negedge clk); wdata=data; wvalid=1;
                @(posedge clk);
                while (!wready) @(posedge clk);
                @(negedge clk); wvalid=0; awaddr=addr; awvalid=1;
                @(posedge clk);
                while (!awready) @(posedge clk);
                @(negedge clk); awvalid=0;
            end
            // Hold BREADY low first: response must remain asserted.
            repeat (2) @(posedge clk);
            if (!bvalid || bresp != 2'b00) $fatal(1, "WRITE response missing/invalid");
            @(negedge clk); bready=1;
            @(posedge clk);
            while (!bvalid) @(posedge clk);
            @(negedge clk); bready=0;
        end
    endtask

    task automatic axi_read(input [7:0] addr, output [31:0] data);
        begin
            @(negedge clk); araddr=addr; arvalid=1;
            @(posedge clk);
            while (!arready) @(posedge clk);
            @(negedge clk); arvalid=0;
            repeat (2) @(posedge clk);
            if (!rvalid || rresp != 2'b00) $fatal(1, "READ response missing/invalid");
            data = rdata;
            @(negedge clk); rready=1;
            @(posedge clk);
            while (!rvalid) @(posedge clk);
            @(negedge clk); rready=0;
        end
    endtask

    reg [31:0] value;
    integer start_count = 0;
    always @(posedge clk) if (rst_n && start) start_count = start_count + 1;
    initial begin
        repeat (3) @(negedge clk); rst_n=1;

        axi_read(8'h00, value);
        if (value !== 32'h4E50_5531) $fatal(1, "ID incorrect: %h", value);
        axi_read(8'h04, value);
        if (value !== 32'h0001_0000) $fatal(1, "VERSION incorrect: %h", value);
        axi_read(8'h08, value);
        if (value !== 32'd42) $fatal(1, "INSTR_COUNT incorrect: %h", value);

        // AW then W in separate cycles; START must pulse for one cycle.
        axi_write(8'h0C, 32'h1, 1);
        if (start_count != 1) $fatal(1, "START pulse count incorrect: %0d", start_count);
        @(posedge clk); #1;
        if (start !== 1'b0) $fatal(1, "START should be a one-cycle pulse");

        // A start while busy is rejected and reported as ERROR=1.
        npu_busy=1;
        axi_write(8'h0C, 32'h1, 0); // W before AW
        if (start_count != 1) $fatal(1, "START was incorrectly generated while BUSY");
        axi_read(8'h14, value);
        if (value[7:0] !== 8'h01) $fatal(1, "START while BUSY not reported");
        axi_read(8'h10, value);
        if (value[0] !== 1'b1) $fatal(1, "BUSY status incorrect");

        // DONE is sticky until software clears it (W1C bit 1).
        npu_busy=0; npu_done=1; @(posedge clk); #1; npu_done=0;
        axi_read(8'h10, value);
        if (value[1] !== 1'b1) $fatal(1, "DONE was not latched");
        axi_write(8'h0C, 32'h2, 1);
        axi_read(8'h10, value);
        if (value[1] !== 1'b0) $fatal(1, "DONE W1C clear failed");

        // External NPU error input is latched and software-clearable.
        npu_error=8'hA5; npu_error_valid=1; @(posedge clk); #1; npu_error_valid=0;
        axi_read(8'h14, value);
        if (value[7:0] !== 8'hA5) $fatal(1, "NPU error not captured");
        axi_write(8'h0C, 32'h4, 0);
        axi_read(8'h14, value);
        if (value[7:0] !== 8'h00) $fatal(1, "ERROR W1C clear failed");

        $display("PASS: AXI4-Lite NPU Control tests completed.");
        $finish;
    end
endmodule
