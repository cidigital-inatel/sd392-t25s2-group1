`timescale 1ns / 1ps

module tb_ov7670_frame_dma;
    reg clk = 0;
    always #5 clk = !clk;
    reg resetn = 0;
    reg [1:0] control = 0;
    reg pclk = 0, vsync = 0, href = 0;
    reg [7:0] data = 0;
    reg ready = 1;
    wire [3:0] status, keep;
    wire valid, last, xclk, sensor_resetn, pwdn, fifo_resetn;
    wire [31:0] stream;
    tri1 sioc, siod;
    integer beats = 0;

    ov7670_frame_dma #(.CLK_HZ(1_000_000), .WIDTH(4), .HEIGHT(2)) dut (
        .aclk(clk), .aresetn(resetn), .control(control), .status(status),
        .fifo_aresetn(fifo_resetn), .cam_reset(sensor_resetn), .cam_pwdn(pwdn),
        .cam_xclk(xclk), .cam_sioc(sioc), .cam_siod(siod),
        .cam_pclk(pclk), .cam_vsync(vsync), .cam_href(href), .cam_d(data),
        .m_axis_tvalid(valid), .m_axis_tready(ready), .m_axis_tlast(last),
        .m_axis_tdata(stream), .m_axis_tkeep(keep)
    );

    always @(posedge clk) begin
        if (valid && ready) begin
            case (beats)
                0: if (stream !== 32'h07e0f800) $fatal(1, "red/green word %h", stream);
                1: if (stream !== 32'hffff001f) $fatal(1, "blue/white word %h", stream);
                2: if (stream !== 32'hf800ffff) $fatal(1, "white/red word %h", stream);
                3: if (stream !== 32'h001f07e0) $fatal(1, "green/blue word %h", stream);
                default: $fatal(1, "unexpected beat %d", beats);
            endcase
            if (last !== (beats == 3) || keep !== 4'b1111) $fatal(1, "invalid packet framing");
            beats <= beats + 1;
        end
    end

    task send_byte(input [7:0] value);
        begin
            data = value;
            #40 pclk = 1;
            #40 pclk = 0;
        end
    endtask

    task send_pixel(input [15:0] value);
        begin
            send_byte(value[15:8]);
            send_byte(value[7:0]);
        end
    endtask

    task frame_sync;
        begin
            #101 vsync = 1;
            #100 vsync = 0;
            #100;
        end
    endtask

    task arm;
        begin
            @(negedge clk) control = 1;
            @(negedge clk) control = 0;
        end
    endtask

    task cancel;
        begin
            @(negedge clk) control = 2;
            @(posedge clk);
            #1;
            if (fifo_resetn !== 0) $fatal(1, "FIFO reset did not assert");
            repeat (32) @(negedge clk);
            control = 0;
        end
    endtask

    // Sem sensor, as linhas sobem pelos resistores de elevação. SIOD deve ficar livre
    // no nono bit de cada byte. Confere o modo e o divisor diretamente nos pinos.
    reg [26:0] sccb_packet;
    reg [7:0] registers [0:255];
    integer bit_index, writes = 0;
    initial begin
        wait (sensor_resetn);
        forever begin
            @(negedge siod);
            if (sioc !== 1) $fatal(1, "missing SCCB START");
            for (bit_index=26; bit_index>=0; bit_index=bit_index-1) begin
                @(posedge sioc);
                sccb_packet[bit_index] = siod;
            end
            if (sccb_packet[26:19] !== 8'h42 ||
                {sccb_packet[18], sccb_packet[9], sccb_packet[0]} !== 3'b111)
                $fatal(1, "invalid SCCB address/turnaround: %h", sccb_packet);
            if (!writes && sccb_packet !== {8'h42, 1'b1, 8'h12, 1'b1, 8'h80, 1'b1})
                $fatal(1, "expected soft reset, got %h", sccb_packet);
            registers[sccb_packet[17:10]] = sccb_packet[8:1];
            @(posedge siod);
            if (sioc !== 1) $fatal(1, "missing SCCB STOP");
            writes = writes + 1;
        end
    end

    initial begin
        repeat (5) @(negedge clk);
        resetn = 1;
        wait (status == 4'b0001);
        if (writes != 73 || registers[8'h12] !== 8'h04 || registers[8'h11] !== 8'h01 ||
            registers[8'h40] !== 8'hd0 || registers[8'h15] !== 8'h00)
            $fatal(1, "missing RGB565 mode or incorrect clock after %d writes", writes);
        frame_sync();
        href = 1;
        send_pixel(16'h1111);
        send_pixel(16'h2222);
        #100 href = 0;
        if (valid || beats != 0) $fatal(1, "capture without arm");

        arm();
        frame_sync();
        href = 1;
        send_pixel(16'hf800);
        send_pixel(16'h07e0);
        send_pixel(16'h001f);
        send_pixel(16'hffff);
        #100 href = 0;
        #100 href = 1;
        send_pixel(16'hffff);
        send_pixel(16'hf800);
        send_pixel(16'h07e0);
        send_pixel(16'h001f);
        #100 href = 0;
        #100;
        if (status !== 4'b1001 || beats != 4) $fatal(1, "clean frame failed: %b, %d", status, beats);

        arm();
        frame_sync();
        href = 1;
        send_pixel(16'h07e0);
        #100 href = 0;
        #100;
        if (status !== 4'b0101) $fatal(1, "short line not flagged: %b", status);

        ready = 0;
        arm();
        frame_sync();
        href = 1;
        send_pixel(16'h0001);
        send_pixel(16'h0002);
        send_pixel(16'h0003);
        send_pixel(16'h0004);
        #100 href = 0;
        if (!valid || stream !== 32'h00020001 || last || status !== 4'b0101)
            $fatal(1, "stalled AXI beat changed or overflow not flagged");
        cancel();
        if (valid || status !== 4'b0001) $fatal(1, "cancel did not clear stream");
        $display("PASS: 73 SCCB writes, RGB565 order, TLAST, short line, backpressure and cancel");
        $finish;
    end

    initial begin
        #10_000_000;
        $fatal(1, "camera test timed out");
    end
endmodule
