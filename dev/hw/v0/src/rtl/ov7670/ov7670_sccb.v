`timescale 1ns / 1ps

// Inicializacao da OV7670 pelo barramento SCCB (compativel com I2C, endereco 0x42/0x43).
// Sequencia: RESET fisico -> reset por software -> registradores -> leitura do PID -> espera
// de estabilizacao da exposicao. SDA e SCL usam dreno aberto no modulo superior.
module ov7670_sccb #(
    parameter integer QUARTER_CYCLES = 250,      // 1/4 de bit: 250 ciclos a 100 MHz = 100 kHz
    parameter integer RESET_CYCLES   = 1000000,  // 10 ms
    parameter integer SETTLE_CYCLES  = 30000000  // 300 ms (tS:REG do datasheet)
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       mirror,      // espelha na horizontal (MVFP[5])
    input  wire       flip,        // inverte na vertical (MVFP[4])
    output reg        cam_rst_n,
    output reg        scl,
    output reg        sda_low,     // 1: puxa SDA para 0; 0: solta a linha
    input  wire       sda_in,
    output reg        done,        // configuracao enviada e tempo de estabilizacao cumprido
    output reg        id_ok,       // PID lido = 0x76: a camera respondeu
    output reg        nack         // algum byte nao recebeu ACK
);
    localparam [5:0] LAST = 6'd25;
    reg [5:0] index;
    reg [15:0] entry;

    // VGA 640x480, YUYV, sem PLL: PCLK = XCLK.
    always @* begin
        case (index)
            6'd0:  entry = 16'h12_80; // COM7: reset dos registradores
            6'd1:  entry = 16'h11_40; // CLKRC: usa o clock externo diretamente
            6'd2:  entry = 16'h6B_0A; // DBLV: PLL em bypass
            6'd3:  entry = 16'h12_00; // COM7: VGA, YUV
            6'd4:  entry = 16'h8C_00; // RGB444 desligado
            6'd5:  entry = 16'h04_00; // COM1: sem CCIR656
            6'd6:  entry = 16'h40_C0; // COM15: faixa completa 00-FF
            6'd7:  entry = 16'h3A_04; // TSLB: ordem YUYV (com COM13[0]=0)
            6'd8:  entry = 16'h3D_C0; // COM13: gama, ordem YUYV
            6'd9:  entry = 16'h15_00; // COM10: HREF, VSYNC positivo, PCLK livre
            6'd10: entry = 16'h0C_00; // COM3: sem escala
            6'd11: entry = 16'h3E_00; // COM14: sem divisor de PCLK
            6'd12: entry = 16'h17_13; // HSTART
            6'd13: entry = 16'h18_01; // HSTOP
            6'd14: entry = 16'h32_B6; // HREF
            6'd15: entry = 16'h19_02; // VSTART
            6'd16: entry = 16'h1A_7A; // VSTOP
            6'd17: entry = 16'h03_0A; // VREF
            6'd18: entry = 16'h14_38; // COM9: teto de ganho 16x
            6'd19: entry = 16'h3B_12; // COM11: deteccao 50/60 Hz
            6'd20: entry = 16'h24_95; // AEW
            6'd21: entry = 16'h25_33; // AEB
            6'd22: entry = 16'h26_E3; // VPT
            6'd23: entry = {8'h1E, 2'b00, mirror, flip, 4'h7}; // MVFP
            6'd24: entry = 16'h13_E7; // COM8: AGC, AEC e AWB automaticos
            default: entry = 16'h0A_00; // LAST: PID (somente leitura)
        endcase
    end

    localparam [3:0] S_RESET = 0, S_BOOT = 1, S_LOAD = 2, S_START = 3, S_BITS = 4,
                     S_STOP = 5, S_GAP = 6, S_SETTLE = 7, S_DONE = 8;
    reg [3:0]  state;
    reg [31:0] wait_count;
    reg [15:0] quarter_count;
    reg [1:0]  phase;
    reg [4:0]  bits_left;
    reg [26:0] shift_out;
    reg [26:0] shift_in;
    reg        reading;            // segunda transacao da leitura (0x43)
    (* ASYNC_REG = "TRUE" *) reg sda_meta, sda_sync;
    wire       tick = (quarter_count == QUARTER_CYCLES - 1);
    wire       id_read = (index == LAST);

    always @(posedge clk) begin
        sda_meta <= sda_in;
        sda_sync <= sda_meta;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= S_RESET; wait_count <= 0; quarter_count <= 0; phase <= 0;
            index <= 0; reading <= 0; bits_left <= 0; shift_out <= {27{1'b1}}; shift_in <= 0;
            cam_rst_n <= 0; scl <= 1; sda_low <= 0; done <= 0; id_ok <= 0; nack <= 0;
        end else begin
            quarter_count <= tick ? 16'd0 : quarter_count + 1'b1;
            case (state)
                S_RESET, S_BOOT: begin
                    cam_rst_n <= (state == S_BOOT);
                    if (wait_count == RESET_CYCLES - 1) begin
                        wait_count <= 0;
                        state <= (state == S_RESET) ? S_BOOT : S_LOAD;
                    end else
                        wait_count <= wait_count + 1'b1;
                end
                S_LOAD: begin
                    // Um bit 1 significa "linha solta": ACKs e dados lidos usam 1.
                    if (id_read && reading) begin
                        shift_out <= {8'h43, 1'b1, 8'hFF, 1'b1, 9'h1FF}; bits_left <= 5'd18;
                    end else if (id_read) begin
                        shift_out <= {8'h42, 1'b1, entry[15:8], 1'b1, 9'h1FF}; bits_left <= 5'd18;
                    end else begin
                        shift_out <= {8'h42, 1'b1, entry[15:8], 1'b1, entry[7:0], 1'b1}; bits_left <= 5'd27;
                    end
                    quarter_count <= 0; phase <= 0; state <= S_START;
                end
                S_START: if (tick) begin
                    phase <= phase + 1'b1;
                    case (phase)
                        2'd0: begin scl <= 1; sda_low <= 0; end
                        2'd1: sda_low <= 1;
                        2'd2: scl <= 0;
                        default: state <= S_BITS;
                    endcase
                end
                S_BITS: if (tick) begin
                    phase <= phase + 1'b1;
                    case (phase)
                        2'd0: sda_low <= ~shift_out[26];
                        2'd1: scl <= 1;
                        2'd2: shift_in <= {shift_in[25:0], sda_sync};
                        default: begin
                            scl <= 0;
                            shift_out <= {shift_out[25:0], 1'b1};
                            bits_left <= bits_left - 1'b1;
                            if (bits_left == 5'd1) state <= S_STOP;
                        end
                    endcase
                end
                S_STOP: if (tick) begin
                    phase <= phase + 1'b1;
                    case (phase)
                        2'd0: sda_low <= 1;
                        2'd1: scl <= 1;
                        2'd2: sda_low <= 0;
                        default: begin
                            state <= S_GAP; wait_count <= 0;
                            if (id_read && reading) begin
                                id_ok <= (shift_in[8:1] == 8'h76);
                                if (shift_in[9]) nack <= 1;
                            end else if (id_read) begin
                                if (shift_in[9] | shift_in[0]) nack <= 1;
                            end else if (shift_in[18] | shift_in[9] | shift_in[0])
                                nack <= 1;
                        end
                    endcase
                end
                S_GAP: begin
                    // Apos o reset por software a camera precisa de alguns ms.
                    if (wait_count >= ((index == 0) ? RESET_CYCLES : 4 * QUARTER_CYCLES)) begin
                        wait_count <= 0;
                        if (id_read && reading) state <= S_SETTLE;
                        else begin
                            state <= S_LOAD;
                            if (id_read) reading <= 1;
                            else index <= index + 1'b1;
                        end
                    end else
                        wait_count <= wait_count + 1'b1;
                end
                S_SETTLE:
                    if (wait_count >= SETTLE_CYCLES) state <= S_DONE;
                    else wait_count <= wait_count + 1'b1;
                S_DONE: done <= 1;
                default: state <= S_RESET;
            endcase
        end
    end
endmodule
