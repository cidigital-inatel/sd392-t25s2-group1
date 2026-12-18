`timescale 1ns/1ps

module tb_mover_packets_case #(
    parameter integer DATA_WIDTH = 32
) (
    input wire clk,
    input wire resetn,
    output wire done
);
    localparam integer KEEP_WIDTH = DATA_WIDTH / 8;
    localparam integer PACKET_COUNT = 2;
    localparam integer BEAT_COUNT = 2 * PACKET_COUNT;
    localparam integer LAST_STALL_CYCLES = 2;

    integer sent = 0;
    integer received = 0;
    integer last_stall_cycles = 0;
    integer total_last_stalls = 0;

    reg was_stalled = 0;
    reg [DATA_WIDTH-1:0] held_data = 0;
    reg [KEEP_WIDTH-1:0] held_keep = 0;
    reg held_last = 0;

    function automatic [DATA_WIDTH-1:0] expected_data(input integer beat_index);
        return 64'hfedcba98_76543210 + beat_index * 64'h01010101_01000200;
    endfunction

    function automatic [KEEP_WIDTH-1:0] expected_keep(input integer beat_index);
        return beat_index[0] ? ({KEEP_WIDTH{1'b1}} >> ((beat_index + 1) / 2))
                             : {KEEP_WIDTH{1'b1}};
    endfunction

    wire input_ready;
    wire input_valid = resetn && sent < BEAT_COUNT;
    wire output_valid;
    wire output_last;
    wire [DATA_WIDTH-1:0] output_data;
    wire [KEEP_WIDTH-1:0] output_keep;
    wire output_ready = !output_valid || !output_last || last_stall_cycles >= LAST_STALL_CYCLES;

    assign done = sent == BEAT_COUNT && received == BEAT_COUNT &&
                  total_last_stalls == PACKET_COUNT * LAST_STALL_CYCLES;

    // Dois pacotes de duas palavras. Cada TLAST sofre dois ciclos de bloqueio.
    dpu_data_mover #(.DATA_WIDTH(DATA_WIDTH)) mover (
        .aclk(clk), .aresetn(resetn),
        .s_axis_tdata(expected_data(sent)), .s_axis_tkeep(expected_keep(sent)),
        .s_axis_tvalid(input_valid), .s_axis_tready(input_ready), .s_axis_tlast(sent[0]),
        .m_axis_tdata(output_data), .m_axis_tkeep(output_keep), .m_axis_tvalid(output_valid),
        .m_axis_tready(output_ready), .m_axis_tlast(output_last)
    );

    always @(posedge clk) begin
        if (resetn) begin
            if (was_stalled && (output_valid !== 1'b1 || output_data !== held_data ||
                output_keep !== held_keep || output_last !== held_last))
                $fatal(1, "Unstable AXI response at width %0d", DATA_WIDTH);

            was_stalled <= output_valid && !output_ready;
            if (output_valid && !output_ready) begin
                held_data <= output_data;
                held_keep <= output_keep;
                held_last <= output_last;
                last_stall_cycles <= last_stall_cycles + 1;
                total_last_stalls <= total_last_stalls + 1;
            end

            if (input_valid && input_ready)
                sent <= sent + 1;

            if (output_valid && output_ready) begin
                if (received >= BEAT_COUNT || output_data !== expected_data(received) ||
                    output_keep !== expected_keep(received) || output_last !== received[0])
                    $fatal(1, "Wrong output beat %0d at width %0d", received, DATA_WIDTH);
                received <= received + 1;
                last_stall_cycles <= 0;
            end
        end
    end
endmodule

module tb_mover_packets;
    reg clk = 0, resetn = 0;
    wire done32, done64;
    always #5 clk = ~clk;
    tb_mover_packets_case #(.DATA_WIDTH(32)) check32 (.clk(clk), .resetn(resetn), .done(done32));
    tb_mover_packets_case #(.DATA_WIDTH(64)) check64 (.clk(clk), .resetn(resetn), .done(done64));
    initial begin
        repeat (4) @(negedge clk);
        resetn = 1;
        wait (done32 && done64);
        repeat (4) @(negedge clk);
        $display("PASS: AXI4-Stream buffer at 32 and 64 bits; two back-to-back packets, partial TKEEP and two stall cycles on every TLAST");
        $finish;
    end
    initial begin
        #3000;
        $fatal(1, "AXI buffer watchdog");
    end
endmodule
