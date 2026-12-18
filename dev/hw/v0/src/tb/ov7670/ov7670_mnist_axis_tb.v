`timescale 1ns / 1ps

// Modelo simplificado da OV7670: escravo SCCB e video VGA YUYV gerado a partir de XCLK.
// A cena tem um digito escuro sobre papel claro, com iluminacao desigual e croma variavel.
module ov7670_model (
    input  wire       xclk, reset_n, pwdn, scl,
    inout  wire       sda,
    output reg        pclk, href, vsync,
    output reg  [7:0] d
);
    reg [7:0] regs [0:255];
    reg [7:0] digit [0:783];
    reg       uyvy = 0;
    reg       blank = 0;            // 1: papel em branco
    reg       short_frame = 0;      // 1: proximo quadro termina antes da hora
    integer   writes = 0, i;
    reg       sda_low = 0;
    assign sda = sda_low ? 1'b0 : 1'bz;

    // ---- SCCB
    reg [7:0] shifter, address;
    integer   bitn = 0, byten = 0;
    reg       busy = 0, read = 0;
    initial begin
        for (i = 0; i < 256; i = i + 1) regs[i] = 8'h00;
        regs[8'h0A] = 8'h76; regs[8'h0B] = 8'h73;
        pclk = 0; href = 0; vsync = 1; d = 0;
    end
    always @(negedge sda) if (scl && reset_n) begin busy = 1; bitn = 0; byten = 0; read = 0; end
    always @(posedge sda) if (scl) begin busy = 0; sda_low = 0; end
    always @(posedge scl) if (busy) begin
        if (bitn < 8) shifter = {shifter[6:0], sda};
        bitn = bitn + 1;
    end
    always @(negedge scl) if (busy && bitn > 0) begin
        #300;
        if (bitn == 8) begin
            if (byten == 0) begin read = shifter[0]; sda_low = (shifter[7:1] == 7'h21); end
            else if (read) sda_low = 0;
            else begin
                sda_low = 1;
                if (byten == 1) address = shifter;
                else begin regs[address] = shifter; writes = writes + 1; end
            end
        end else if (bitn == 9) begin
            bitn = 0; byten = byten + 1; sda_low = 0;
            if (read && byten == 1) sda_low = ~regs[address][7];
        end else if (read && byten == 1) sda_low = ~regs[address][7 - bitn];
    end

    // ---- video: PCLK = XCLK com atraso; dados mudam 5 ns apos a descida de PCLK
    localparam LINE = 1288, LINES = 486;
    integer px = 0, ln = 0, bx, by, level;
    reg [7:0] value;
    always @(xclk) pclk <= #13.7 (reset_n && !pwdn) ? xclk : 1'b0;
    always @(negedge pclk) if (reset_n) begin
        px = px + 1;
        if (px == LINE) begin px = 0; ln = ln + 1; end
        if (ln == LINES || (short_frame && ln == 200)) begin ln = 0; short_frame = 0; end
        vsync <= #5 (ln < 2);
        href  <= #5 (ln >= 4 && ln < 484 && px < 1280);
        if (px[0] != uyvy) value = 8'h60 + px[7:1];              // croma: deve ser ignorado
        else begin
            bx = (px / 2 - 96); by = (ln - 4 - 16);
            level = 205 - (px / 2) / 32 - (ln / 32) + (px[3:1] ^ ln[2:0]);   // gradiente + ruido
            if (!blank && bx >= 0 && bx < 448 && by >= 0 && by < 448)
                level = level - (digit[(by / 16) * 28 + bx / 16] * 150) / 255;
            value = level;
        end
        d <= #5 value;
    end
endmodule

module ov7670_mnist_axis_tb;
    reg aclk = 0;
    always #5 aclk = ~aclk;
    reg aresetn = 0, cam_aresetn = 0;
    reg  [31:0] ctrl = 32'h0028_0704;
    wire [31:0] status;
    reg  [7:0] s_tdata = 0;
    reg        s_tlast = 0, s_tvalid = 0, m_tready = 0;
    wire       s_tready, m_tvalid, m_tlast;
    wire [7:0] m_tdata, c_tdata, r_tdata;
    wire [0:0] c_tkeep;
    wire       c_tlast, c_tvalid, c_tready, r_tlast, r_tvalid, r_tready;
    wire       xclk, pclk, href, vsync, rst_cam, pwdn, scl_o, scl_t, sda_o, sda_t;
    wire [7:0] cam_d;
    wire       sda, scl;
    pullup (sda);
    pullup (scl);
    assign scl = scl_t ? 1'bz : scl_o;
    assign sda = sda_t ? 1'bz : sda_o;

    ov7670_mnist_axis #(.SCCB_QUARTER_CYCLES(50), .CAM_RESET_CYCLES(500), .CAM_SETTLE_CYCLES(1000)) dut (
        .aclk(aclk), .aresetn(aresetn), .cam_aresetn(cam_aresetn), .ctrl(ctrl), .status(status),
        .s_axis_tdata(s_tdata), .s_axis_tkeep(1'b1), .s_axis_tlast(s_tlast),
        .s_axis_tvalid(s_tvalid), .s_axis_tready(s_tready),
        .m_cnn_tdata(c_tdata), .m_cnn_tkeep(c_tkeep), .m_cnn_tlast(c_tlast),
        .m_cnn_tvalid(c_tvalid), .m_cnn_tready(c_tready),
        .s_res_tdata(r_tdata), .s_res_tlast(r_tlast), .s_res_tvalid(r_tvalid), .s_res_tready(r_tready),
        .m_axis_tdata(m_tdata), .m_axis_tlast(m_tlast), .m_axis_tvalid(m_tvalid), .m_axis_tready(m_tready),
        .cam_xclk(xclk), .cam_pclk(pclk), .cam_href(href), .cam_vsync(vsync), .cam_d(cam_d),
        .cam_reset_n(rst_cam), .cam_pwdn(pwdn),
        .sccb_scl_i(scl), .sccb_scl_o(scl_o), .sccb_scl_t(scl_t),
        .sccb_sda_i(sda), .sccb_sda_o(sda_o), .sccb_sda_t(sda_t)
    );
    zcu102_cnn_mnist_axis cnn (
        .aclk(aclk), .aresetn(aresetn), .s_axis_tdata(c_tdata), .s_axis_tkeep(c_tkeep),
        .s_axis_tlast(c_tlast), .s_axis_tvalid(c_tvalid), .s_axis_tready(c_tready),
        .m_axis_tdata(r_tdata), .m_axis_tlast(r_tlast), .m_axis_tvalid(r_tvalid), .m_axis_tready(r_tready)
    );
    ov7670_model cam (
        .xclk(xclk), .reset_n(rst_cam), .pwdn(pwdn), .scl(scl), .sda(sda),
        .pclk(pclk), .href(href), .vsync(vsync), .d(cam_d)
    );

    reg [7:0] image1 [0:783];
    reg [7:0] image3 [0:783];
    reg [7:0] packet [0:1023];
    reg [7:0] to_cnn [0:1023];
    integer i, received, sent, worst, delta;

    // Registra o que a CNN recebeu, para comparar com o que o PS recebe.
    always @(posedge aclk) if (c_tvalid && c_tready) begin
        if (c_tkeep !== 1'b1) $fatal(1, "TKEEP invalido");
        if (sent < 784) to_cnn[sent] = c_tdata;
        sent = sent + 1;
    end

    // Mantenha dados e TLAST estaveis enquanto o receptor segura TREADY.
    reg stalled = 0;
    reg [8:0] held;
    always @(posedge aclk) begin
        if (aresetn && stalled && (!m_tvalid || {m_tlast, m_tdata} !== held))
            $fatal(1, "AXI alterado durante backpressure");
        stalled <= aresetn && m_tvalid && !m_tready;
        held <= {m_tlast, m_tdata};
    end

    task dma_image(input integer which);
        for (i = 0; i < 784; i = i + 1) begin
            @(negedge aclk);
            s_tdata = which == 1 ? image1[i] : image3[i];
            s_tlast = (i == 783); s_tvalid = 1;
            @(posedge aclk);
            while (!s_tready) @(posedge aclk);
            @(negedge aclk); s_tvalid = 0; s_tlast = 0;
        end
    endtask

    // Recebe um pacote com pausas de TREADY, como um DMA ocupado.
    task receive_packet(input integer length);
        reg finished;
        begin
            received = 0; finished = 0;
            while (!finished) begin
                @(negedge aclk); m_tready = ($random % 4 != 0);
                @(posedge aclk);
                if (m_tvalid && m_tready) begin
                    if (m_tlast !== (received == length-1)) $fatal(1, "TLAST em byte incorreto");
                    packet[received] = m_tdata;
                    received = received + 1;
                    finished = m_tlast;
                end
            end
            @(negedge aclk); m_tready = 0;
            if (received != length) $fatal(1, "Pacote com %0d bytes; esperado %0d", received, length);
        end
    endtask

    task load_digit(input integer which);
        for (i = 0; i < 784; i = i + 1) cam.digit[i] = which == 1 ? image1[i] : image3[i];
    endtask

    task trigger;
        begin @(negedge aclk); sent = 0; ctrl[1] = 1; repeat (4) @(negedge aclk); ctrl[1] = 0; end
    endtask

    task camera_digit(input integer which);
        begin
            load_digit(which);
            trigger; receive_packet(785);
            if (sent != 784) $fatal(1, "Comprimento incorreto na CNN");
            for (i = 0; i < 784; i = i + 1)
                if (packet[i] !== to_cnn[i]) $fatal(1, "Pixel %0d do PS difere do enviado a CNN", i);
            // Fundo deve ser 0 e o traco cheio, 255, na mesma posicao da cena.
            for (i = 0; i < 784; i = i + 1) begin
                if (cam.digit[i] == 0 && packet[i] !== 0) $fatal(1, "Fundo %0d = %0d", i, packet[i]);
                if (cam.digit[i] >= 250 && packet[i] < 230) $fatal(1, "Traco %0d = %0d", i, packet[i]);
            end
            $display("CAMERA: esperado=%0d obtido=%0d min=%0d max=%0d", which, packet[784],
                     status[23:16], status[31:24]);
            if (packet[784] !== which) $fatal(1, "Classe errada pela camera");
        end
    endtask

    initial begin #700_000_000; $fatal(1, "Timeout"); end

    initial begin
        $readmemh("1_0.mem", image1);
        $readmemh("3_0.mem", image3);
        load_digit(1); sent = 0;
        repeat (10) @(negedge aclk); cam_aresetn = 1; aresetn = 1;

        // Caminho da v0: funciona mesmo durante a configuracao da camera.
        dma_image(3); receive_packet(1);
        if (packet[0] !== 3) $fatal(1, "DMA: classe errada");
        $display("DMA: esperado=3 obtido=%0d", packet[0]);

        wait (status[0]);
        if (status[2:1] !== 2'b01) $fatal(1, "SCCB: status=%b", status[2:0]);
        if (cam.writes != 25) $fatal(1, "SCCB: %0d escritas", cam.writes);
        if (cam.regs[8'h11] !== 8'h40 || cam.regs[8'h32] !== 8'hB6 || cam.regs[8'h13] !== 8'hE7)
            $fatal(1, "SCCB: valores errados");
        $display("SCCB: 25 registradores gravados, PID=0x76 lido");

        ctrl[0] = 1;
        camera_digit(1);
        camera_digit(3);

        // Reset do fluxo durante uma captura: nao reconfigura a camera e o proximo disparo funciona.
        trigger; repeat (200000) @(negedge aclk);
        aresetn = 0; repeat (5) @(negedge aclk); aresetn = 1;
        if (!status[0] || status[3]) $fatal(1, "Reset do fluxo: status=%h", status);

        // Quadro truncado e descartado; o seguinte e usado.
        wait (cam.ln == 20); cam.short_frame = 1;
        wait (cam.ln == 1); load_digit(3);
        cam.short_frame = 1; trigger;
        wait (status[5]); $display("Quadro truncado detectado");
        receive_packet(785);
        if (packet[784] !== 3 || status[5]) $fatal(1, "Recuperacao do quadro truncado falhou");

        cam.blank = 1; trigger; receive_packet(785);
        if (packet[784][7] !== 1 || !status[4]) $fatal(1, "Papel em branco nao sinalizado");
        $display("Papel em branco: baixo contraste sinalizado");

        ctrl[0] = 0; dma_image(1); receive_packet(1);
        if (packet[0] !== 1) $fatal(1, "DMA apos a camera: classe errada");
        $display("DMA apos a camera: esperado=1 obtido=%0d", packet[0]);

        // Quadro curto do DMA (descartado pela CNN) nao pode travar a camera.
        @(negedge aclk); s_tdata = 9; s_tlast = 1; s_tvalid = 1; @(negedge aclk); s_tvalid = 0; s_tlast = 0;
        cam.blank = 0; ctrl[0] = 1; camera_digit(1);
        // A ordem UYVY deve extrair a mesma luminancia.
        cam.uyvy = 1; ctrl[3] = 1; camera_digit(3);
        $display("UYVY: classe correta");

        // Concluir a sequencia SCCB nao implica identificacao do sensor.
        ctrl[6] = 1;
        repeat (10) @(negedge aclk);
        if (status[0]) $fatal(1, "Reinicio SCCB nao limpou READY");
        cam.regs[8'h0A] = 8'h00;
        ctrl[6] = 0;
        wait (status[0]);
        if (status[1] !== 1'b0) $fatal(1, "PID incorreto aceito");
        $display("PID incorreto detectado");
        $display("PASS");
        $finish;
    end
endmodule
