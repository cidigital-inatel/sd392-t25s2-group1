// -----------------------------------------------------------------------------
// sccb_master.v
// Mestre SCCB para escrita de três bytes na OV7670.
//   [ID do dispositivo (0x42)] [endereço do registrador] [valor]
// Libera SIOD no nono bit de cada byte. O mestre não verifica o ACK.
// A saída opera em dreno aberto. siod_drive_low=1 força nível baixo,
// e siod_drive_low=0 libera a linha para o resistor de elevação.
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps
module sccb_master #(
    parameter integer CLK_HZ  = 200_000_000,
    parameter integer SCCB_HZ = 100_000
)(
    input  wire       clk,
    input  wire       rst,
    input  wire       start,          // pulso: inicia uma escrita
    input  wire [7:0] dev_addr,       // 0x42 para a OV7670 (escrita)
    input  wire [7:0] reg_addr,
    input  wire [7:0] wr_data,
    output reg        busy,
    output reg        done,           // pulso de 1 ciclo ao terminar
    output reg        sioc,
    output reg        siod_drive_low
);
    // 4 fases por bit SCCB
    localparam integer DIV = (CLK_HZ / (SCCB_HZ * 4)) < 1 ? 1 : (CLK_HZ / (SCCB_HZ * 4));

    reg [31:0] cnt;
    wire tick = (cnt == DIV - 1);

    always @(posedge clk) begin
        if (rst || !busy) cnt <= 0;
        else              cnt <= tick ? 0 : cnt + 1;
    end

    localparam S_IDLE = 2'd0, S_START = 2'd1, S_BITS = 2'd2, S_STOP = 2'd3;
    reg [1:0]  state;
    reg [1:0]  ph;
    reg [4:0]  bitn;
    reg [26:0] sh;

    always @(posedge clk) begin
        done <= 1'b0;
        if (rst) begin
            state          <= S_IDLE;
            busy           <= 1'b0;
            sioc           <= 1'b1;
            siod_drive_low <= 1'b0;
            ph             <= 2'd0;
            bitn           <= 5'd0;
            sh             <= 27'd0;
        end else begin
            case (state)
            S_IDLE: begin
                sioc           <= 1'b1;
                siod_drive_low <= 1'b0;
                if (start) begin
                    busy  <= 1'b1;
                    sh    <= {dev_addr, 1'b1, reg_addr, 1'b1, wr_data, 1'b1};
                    ph    <= 2'd0;
                    state <= S_START;
                end
            end
            S_START: if (tick) begin              // SIOD cai com SIOC alto
                ph <= ph + 1'b1;
                case (ph)
                    2'd0: begin sioc <= 1'b1; siod_drive_low <= 1'b0; end
                    2'd1: siod_drive_low <= 1'b1;
                    2'd2: sioc <= 1'b0;
                    2'd3: begin bitn <= 5'd0; state <= S_BITS; end
                endcase
            end
            S_BITS: if (tick) begin
                ph <= ph + 1'b1;
                case (ph)
                    2'd0: siod_drive_low <= ~sh[26];  // dado muda com SIOC baixo
                    2'd1: sioc <= 1'b1;
                    2'd2: ;                           // SIOC alto (amostragem)
                    2'd3: begin
                        sioc <= 1'b0;
                        sh   <= {sh[25:0], 1'b0};
                        if (bitn == 5'd26) state <= S_STOP;
                        else               bitn  <= bitn + 1'b1;
                    end
                endcase
            end
            S_STOP: if (tick) begin               // SIOD sobe com SIOC alto
                ph <= ph + 1'b1;
                case (ph)
                    2'd0: siod_drive_low <= 1'b1;
                    2'd1: sioc <= 1'b1;
                    2'd2: siod_drive_low <= 1'b0;
                    2'd3: begin busy <= 1'b0; done <= 1'b1; state <= S_IDLE; end
                endcase
            end
            endcase
        end
    end
endmodule
