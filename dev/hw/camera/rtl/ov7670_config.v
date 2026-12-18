// -----------------------------------------------------------------------------
// ov7670_config.v
// Sequenciador que escreve a tabela de registradores da OV7670 via SCCB.
// Configuração: VGA 640x480, RGB565, PCLK = XCLK / 2 (CLKRC = 0x01)
// Entradas especiais da ROM:
//   16'hFFF0 -> espera de cerca de 10 ms após o reset por software
//   16'hFFFF -> fim da tabela
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps
module ov7670_config #(
    parameter integer CLK_HZ  = 200_000_000,
    parameter integer SCCB_HZ = 100_000
)(
    input  wire clk,
    input  wire rst,
    input  wire restart,        // pulso: reexecuta a configuração
    output reg  config_done,
    output wire sioc,
    output wire siod_drive_low
);
    localparam integer PWRUP_CYCLES = CLK_HZ / 1000 * 5;   // 5 ms após reset
    localparam integer DELAY_CYCLES = CLK_HZ / 100;        // 10 ms

    // ---------------- Tabela de registradores ----------------
    function [15:0] rom;
        input [7:0] idx;
        begin
            case (idx)
            8'd0:  rom = 16'h1280;  // COM7 reinicia o sensor por software
            8'd1:  rom = 16'hFFF0;  // espera 10 ms
            8'd2:  rom = 16'h1204;  // COM7: VGA, saída RGB
            8'd3:  rom = 16'h1101;  // CLKRC: PCLK usa XCLK dividido por 2
            8'd4:  rom = 16'h0C00;  // COM3
            8'd5:  rom = 16'h3E00;  // COM14: sem escala de PCLK
            8'd6:  rom = 16'h0400;  // COM1
            8'd7:  rom = 16'h40D0;  // COM15: RGB565, faixa completa 00-FF
            8'd8:  rom = 16'h3A04;  // TSLB
            8'd9:  rom = 16'h1418;  // COM9: AGC máx 4x
            8'd10: rom = 16'h4FB3;  // MTX1 (matriz de cor)
            8'd11: rom = 16'h50B3;  // MTX2
            8'd12: rom = 16'h5100;  // MTX3
            8'd13: rom = 16'h523D;  // MTX4
            8'd14: rom = 16'h53A7;  // MTX5
            8'd15: rom = 16'h54E4;  // MTX6
            8'd16: rom = 16'h589E;  // MTXS
            8'd17: rom = 16'h3DC0;  // COM13: gama, saturação UV automática
            8'd18: rom = 16'h1714;  // HSTART
            8'd19: rom = 16'h1802;  // HSTOP
            8'd20: rom = 16'h3280;  // HREF
            8'd21: rom = 16'h1903;  // VSTART
            8'd22: rom = 16'h1A7B;  // VSTOP
            8'd23: rom = 16'h030A;  // VREF
            8'd24: rom = 16'h0F41;  // COM6
            8'd25: rom = 16'h1E00;  // MVFP (0x30 = espelhar + inverter)
            8'd26: rom = 16'h330B;  // CHLF
            8'd27: rom = 16'h3C78;  // COM12: sem HREF durante VSYNC
            8'd28: rom = 16'h6900;  // GFIX
            8'd29: rom = 16'h7400;  // REG74
            8'd30: rom = 16'hB084;  // RSVD — necessário para cores corretas
            8'd31: rom = 16'hB10C;  // ABLC1
            8'd32: rom = 16'hB20E;  // RSVD
            8'd33: rom = 16'hB380;  // THL_ST
            8'd34: rom = 16'h703A;  // SCALING_XSC
            8'd35: rom = 16'h7135;  // SCALING_YSC
            8'd36: rom = 16'h7211;  // SCALING_DCWCTR
            8'd37: rom = 16'h73F0;  // SCALING_PCLK_DIV
            8'd38: rom = 16'hA202;  // SCALING_PCLK_DELAY
            8'd39: rom = 16'h7A20;  // curva de gama
            8'd40: rom = 16'h7B10;
            8'd41: rom = 16'h7C1E;
            8'd42: rom = 16'h7D35;
            8'd43: rom = 16'h7E5A;
            8'd44: rom = 16'h7F69;
            8'd45: rom = 16'h8076;
            8'd46: rom = 16'h8180;
            8'd47: rom = 16'h8288;
            8'd48: rom = 16'h838F;
            8'd49: rom = 16'h8496;
            8'd50: rom = 16'h85A3;
            8'd51: rom = 16'h86AF;
            8'd52: rom = 16'h87C4;
            8'd53: rom = 16'h88D7;
            8'd54: rom = 16'h89E8;
            8'd55: rom = 16'h13E0;  // COM8: desliga AGC/AEC enquanto ajusta
            8'd56: rom = 16'h0000;  // GAIN
            8'd57: rom = 16'h1000;  // AECH
            8'd58: rom = 16'h0D40;  // COM4
            8'd59: rom = 16'hA505;  // BD50MAX
            8'd60: rom = 16'hAB07;  // BD60MAX
            8'd61: rom = 16'h2495;  // AEW
            8'd62: rom = 16'h2533;  // AEB
            8'd63: rom = 16'h26E3;  // VPT
            8'd64: rom = 16'h9F78;  // HAECC1
            8'd65: rom = 16'hA068;  // HAECC2
            8'd66: rom = 16'hA103;
            8'd67: rom = 16'hA6D8;  // HAECC3
            8'd68: rom = 16'hA7D8;  // HAECC4
            8'd69: rom = 16'hA8F0;  // HAECC5
            8'd70: rom = 16'hA990;  // HAECC6
            8'd71: rom = 16'hAA94;  // HAECC7
            8'd72: rom = 16'h13E7;  // COM8: liga AGC, AWB e AEC
            8'd73: rom = 16'h1500;  // COM10: VSYNC/HREF ativos em alto
            default: rom = 16'hFFFF;
            endcase
        end
    endfunction

    // ---------------- Sequenciador ----------------
    localparam S_PWRUP = 3'd0, S_FETCH = 3'd1, S_SEND = 3'd2,
               S_WAIT  = 3'd3, S_DELAY = 3'd4, S_DONE = 3'd5;

    reg [2:0]  state;
    reg [7:0]  idx;
    reg [31:0] timer;
    reg [15:0] entry;
    reg        sccb_start;
    wire       sccb_done;

    sccb_master #(.CLK_HZ(CLK_HZ), .SCCB_HZ(SCCB_HZ)) u_sccb (
        .clk(clk), .rst(rst), .start(sccb_start),
        .dev_addr(8'h42), .reg_addr(entry[15:8]), .wr_data(entry[7:0]),
        .busy(), .done(sccb_done),
        .sioc(sioc), .siod_drive_low(siod_drive_low)
    );

    always @(posedge clk) begin
        sccb_start <= 1'b0;
        if (rst) begin
            state       <= S_PWRUP;
            idx         <= 8'd0;
            timer       <= 0;
            entry       <= 16'hFFFF;
            config_done <= 1'b0;
        end else begin
            case (state)
            S_PWRUP: begin
                if (timer == PWRUP_CYCLES) begin timer <= 0; idx <= 0; state <= S_FETCH; end
                else timer <= timer + 1;
            end
            S_FETCH: begin
                entry <= rom(idx);
                if (rom(idx) == 16'hFFFF)      state <= S_DONE;
                else if (rom(idx) == 16'hFFF0) begin timer <= 0; state <= S_DELAY; end
                else                           begin sccb_start <= 1'b1; state <= S_SEND; end
            end
            S_SEND:  state <= S_WAIT;                       // Aguarda um ciclo para a ativação de busy.
            S_WAIT:  if (sccb_done) begin idx <= idx + 1; timer <= 0; state <= S_DELAY; end
            S_DELAY: begin                                   // pausa entre escritas
                if ((entry == 16'hFFF0 && timer == DELAY_CYCLES) ||
                    (entry != 16'hFFF0 && timer == CLK_HZ / 10000)) begin   // 100 us
                    if (entry == 16'hFFF0) idx <= idx + 1;
                    state <= S_FETCH;
                end else timer <= timer + 1;
            end
            S_DONE: begin
                config_done <= 1'b1;
                if (restart) begin config_done <= 1'b0; timer <= 0; state <= S_PWRUP; end
            end
            default: state <= S_PWRUP;
            endcase
        end
    end
endmodule
