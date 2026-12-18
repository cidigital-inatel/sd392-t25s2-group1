`timescale 1ns / 1ps

module tb_ov7670_vga;
    localparam FRAME_PIXELS = 640 * 480;
    reg clk = 0;
    always #5 clk = !clk;
    reg resetn = 0, pclk = 0, vsync = 0, href = 0;
    reg [1:0] control = 0;
    reg [7:0] data = 0;
    wire [3:0] status, keep;
    wire [31:0] stream;
    wire valid, last, fifo_resetn, xclk, sensor_resetn, pwdn;
    tri1 sioc, siod;
    integer bytes_out = 0;
    integer cycles = 0;
    wire ready = (cycles % 23) >= 4;

    // Encurta só os tempos de inicialização e configuração. Preserva os períodos de DVP e da PL.
    ov7670_frame_dma #(.CLK_HZ(1_000_000)) dut (
        .aclk(clk), .aresetn(resetn), .control(control), .status(status), .fifo_aresetn(fifo_resetn),
        .cam_xclk(xclk), .cam_reset(sensor_resetn), .cam_pwdn(pwdn),
        .cam_sioc(sioc), .cam_siod(siod), .cam_pclk(pclk), .cam_vsync(vsync),
        .cam_href(href), .cam_d(data), .m_axis_tdata(stream), .m_axis_tkeep(keep),
        .m_axis_tvalid(valid), .m_axis_tready(ready), .m_axis_tlast(last)
    );

`ifdef FRAME_FILE
    reg [15:0] scene [0:FRAME_PIXELS-1];
    integer fout;
    initial begin
        $readmemh("scene.hex", scene);
        fout = $fopen("stream.hex", "w");
        if (!fout) $fatal(1, "could not open stream.hex");
    end
`endif

    function automatic [15:0] pixel(input integer pixel_index);
`ifdef FRAME_FILE
        pixel = scene[pixel_index];
`else
        pixel = (pixel_index * 13) ^ (pixel_index >> 4);
`endif
    endfunction

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (valid && ready) begin
            if (!fifo_resetn) $fatal(1, "beat while FIFO is held in reset");
            if (stream !== {pixel(bytes_out / 2 + 1), pixel(bytes_out / 2)})
                $fatal(1, "pixel error at byte %d: %h", bytes_out, stream);
            if (keep !== 4'hf || last !== (bytes_out == FRAME_PIXELS*2 - 4))
                $fatal(1, "invalid VGA packet framing at byte %d", bytes_out);
`ifdef FRAME_FILE
            $fdisplay(fout, "%08h", stream);
`endif
            bytes_out <= bytes_out + 4;
        end
    end

    task automatic send_byte(input [7:0] value);
        data = value;
        #40 pclk = 1;
        #40 pclk = 0;
    endtask

    initial begin : clock_check
        time previous;
        wait (sensor_resetn);
        @(posedge xclk);
        previous = $time;
        repeat (16) begin
            @(posedge xclk);
            if (($time - previous) != 40 || pwdn !== 0)
                $fatal(1, "expected 25 MHz XCLK with PWDN deasserted");
            previous = $time;
        end
    end

    initial begin : frame
        reg [15:0] sample_pixel;
        repeat (5) @(negedge clk);
        resetn = 1;
        wait (status == 4'b0001);
        @(negedge clk) control = 1;
        @(negedge clk) control = 0;
        #101 vsync = 1;
        #100 vsync = 0;
        #100;
        for (integer y = 0; y < 480; y++) begin
            href = 1;
            for (integer x = 0; x < 640; x++) begin
                sample_pixel = pixel(y * 640 + x);
                send_byte(sample_pixel[15:8]);
                send_byte(sample_pixel[7:0]);
            end
            #100 href = 0;
            #22_940;
        end
        if (bytes_out != FRAME_PIXELS*2 || status !== 4'b1001)
            $fatal(1, "VGA capture incomplete: %d bytes, status %04b", bytes_out, status);
`ifdef FRAME_FILE
        $fclose(fout);
`endif
        $display("PASS: VGA 640x480, %d bytes, RGB565, one TLAST", bytes_out);
        $finish;
    end

    initial begin
        #70_000_000;
        $fatal(1, "VGA frame timed out");
    end
endmodule
