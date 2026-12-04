`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// sched_disp.v  -  Scheduler/Dispatcher (versao 2)
//
// Recebe instrucoes do fetch/decoder (handshake valid/ready), uma por vez,
// confere se sao validas e despacha cada uma para a unidade certa:
//   unidade 0 = LOAD    (futuro: data mover - traz dados/pesos da memoria)
//   unidade 1 = COMPUTE (futuro: PEs - fazem as contas da CNN)
//   unidade 2 = STORE   (futuro: data mover - devolve o resultado)
// So aceita a proxima instrucao depois que a anterior terminou (em ordem).
//
// Formato da instrucao v1 (igual ao instruction_decoder), 16 bits:
//   [15:14] unit_id   0=LOAD 1=COMPUTE 2=STORE (3 = invalido)
//   [13:12] reservado (deve ser 0)
//   [11:8]  opcode    LOAD: 1=pesos 2=entrada
//                     COMPUTE: 1=CONV 2=POOL+ReLU 3=FC 4=ARGMAX
//                     STORE: 1=resultado
//   [7:0]   arg       indice do descritor
//
// Parte "scheduler" : WAIT_INSTR, CHECK, NEXT  (decide)
// Parte "dispatcher": ISSUE, WAIT_DONE + modulo dispatch.v  (entrega)
//
// Convencoes: clock unico; reset sincrono ativo em 0 (rst_n).
// start, done e u_start sao pulsos de 1 ciclo. A contagem vai de 1 a
// 2**PROGRAM_ADDR_WIDTH e usa a mesma largura do program_length do fetch.
// Ligue fetch_start e fetch_abort ao start e abort do fetch no mesmo clock.
// -----------------------------------------------------------------------------
module sched_disp #(
    parameter [15:0] TIMEOUT_CYCLES = 16'd16384,
    parameter integer PROGRAM_ADDR_WIDTH = 8,
    parameter integer TILE_ONLY = 0
)(
    input  wire        clk,
    input  wire        rst_n,

    // Controle (futuramente: registradores AXI4-Lite)
    input  wire        start,
    input  wire [PROGRAM_ADDR_WIDTH:0] num_tasks,
    output wire        busy,
    output wire        done,
    output wire        error,
    output reg  [3:0]  err_code,

    // Entrada de instrucoes (vindo do fetch/decoder)
    input  wire        instr_valid,   // "tenho uma instrucao para voce"
    output wire        instr_ready,   // "pode mandar, estou esperando"
    input  wire [15:0] instr_data,

    // Unidades de execucao (bit 0 = LOAD, bit 1 = COMPUTE, bit 2 = STORE)
    input  wire [2:0]  u_ready,
    output wire [2:0]  u_start,
    output wire [3:0]  u_op,          // compartilhado: so a unidade com start le
    output wire [7:0]  u_arg,         // compartilhado
    input  wire [2:0]  u_done,

    // Pulsos de inicio aceito e de cancelamento do programa no fetch.
    output wire        fetch_start,
    output reg         fetch_abort,
    // In TILE_ONLY mode, u_failed qualifies the completion from the tile.
    input  wire        u_failed
);

    // ---------------- Estados ----------------
    localparam [2:0] S_IDLE       = 3'd0,
                     S_WAIT_INSTR = 3'd1,
                     S_CHECK      = 3'd2,
                     S_ISSUE      = 3'd3,
                     S_WAIT_DONE  = 3'd4,
                     S_NEXT       = 3'd5,
                     S_DONE       = 3'd6,
                     S_ERROR      = 3'd7;

    // ---------------- Codigos de erro ----------------
    localparam [3:0] E_NONE            = 4'd0,
                     E_ZERO_TASKS      = 4'd1,  // start com num_tasks == 0
                     E_BAD_UNIT        = 4'd2,  // unit_id == 3
                     E_RSVD_BITS       = 4'd3,  // bits reservados != 0
                     E_BAD_OPCODE      = 4'd4,  // opcode invalido para a unidade
                     E_TIMEOUT_DONE    = 4'd5,  // unidade nao terminou
                     E_SPURIOUS_DONE   = 4'd6,  // done sem ninguem esperar
                     E_TIMEOUT_READY   = 4'd7,  // unidade nunca ficou livre
                     E_TIMEOUT_INSTR   = 4'd8,  // fetch nao entregou instrucao
                     E_WRONG_UNIT_DONE = 4'd9,  // done de unidade nao despachada
                     E_TASK_COUNT_RANGE = 4'd10,
                     E_UNSUPPORTED_INSTR = 4'd11,
                     E_EXECUTION_FAILED = 4'd12;

    localparam [PROGRAM_ADDR_WIDTH:0] MAX_TASKS = {1'b1, {PROGRAM_ADDR_WIDTH{1'b0}}};

    localparam [1:0] U_LOAD = 2'd0, U_COMPUTE = 2'd1, U_STORE = 2'd2;

    reg [2:0]  state;
    reg [PROGRAM_ADDR_WIDTH:0] idx;       // quantas instrucoes ja terminaram
    reg [PROGRAM_ADDR_WIDTH:0] n_tasks;   // copia de num_tasks feita no start
    reg [15:0] instr_reg;  // instrucao atual (guardada)
    reg [15:0] timer;      // contador de espera (timeout)

    // Campos da instrucao atual
    wire [1:0] i_unit = instr_reg[15:14];
    wire [1:0] i_rsvd = instr_reg[13:12];
    wire [3:0] i_op   = instr_reg[11:8];

    // Opcode valido para a unidade escolhida?
    reg i_op_ok;
    always @(*) begin
        case (i_unit)
            U_LOAD:    i_op_ok = (i_op == 4'd1) || (i_op == 4'd2);
            U_COMPUTE: i_op_ok = (i_op >= 4'd1) && (i_op <= 4'd4);
            U_STORE:   i_op_ok = (i_op == 4'd1);
            default:   i_op_ok = 1'b0;
        endcase
    end

    // ---------------- Dispatcher (entrega) ----------------
    wire sel_ready, sel_done, other_done;
    dispatch u_dispatch (
        .sel(i_unit),
        .issue(state == S_ISSUE),
        .u_ready(u_ready),
        .u_done(u_done),
        .u_start(u_start),
        .sel_ready(sel_ready),
        .sel_done(sel_done),
        .other_done(other_done)
    );

    // ---------------- Saidas e inicio do programa ----------------
    wire any_done = |u_done;
    wire accept_start = rst_n && start &&
                        ((state == S_IDLE && !any_done) ||
                         (state == S_ERROR && !fetch_abort));
    wire task_count_in_range = (num_tasks <= MAX_TASKS) &&
                               ((TILE_ONLY == 0) || (num_tasks == 1));

    // Busy cobre o pulso de DONE e o ciclo em que o fetch recebe abort.
    assign busy        = ((state != S_IDLE) && (state != S_ERROR)) || fetch_abort;
    assign done        = (state == S_DONE);
    assign error       = (state == S_ERROR);
    assign instr_ready = (state == S_WAIT_INSTR);
    assign u_op        = instr_reg[11:8];
    assign u_arg       = instr_reg[7:0];

    assign fetch_start = accept_start && (num_tasks != 0) && task_count_in_range;
    // Each rejected command or execution fault raises a pulse, including a
    // second rejection while STATUS is still in ERROR.
    task fail_with(input [3:0] code);
        begin
            state       <= S_ERROR;
            err_code    <= code;
            fetch_abort <= 1'b1;
        end
    endtask

    // ---------------- Logica sequencial ----------------
    always @(posedge clk) begin
        fetch_abort <= 1'b0;
        if (!rst_n) begin
            state     <= S_IDLE;
            idx       <= 0;
            n_tasks   <= 0;
            instr_reg <= 16'd0;
            timer     <= 16'd0;
            err_code  <= E_NONE;
        end else if (any_done && (state != S_WAIT_DONE) && (state != S_ERROR)) begin
            // Prioridade maxima: done que ninguem pediu (inclui done duplicado)
            fail_with(E_SPURIOUS_DONE);
        end else begin
            case (state)
                // Em ERROR, o fetch precisa receber abort antes de um novo start.
                S_IDLE, S_ERROR: begin
                    if (accept_start) begin
                        if (num_tasks == 0) begin
                            fail_with(E_ZERO_TASKS);
                        end else if (!task_count_in_range) begin
                            fail_with(E_TASK_COUNT_RANGE);
                        end else begin
                            n_tasks  <= num_tasks;
                            idx      <= 0;
                            timer    <= 16'd0;
                            err_code <= E_NONE;
                            state    <= S_WAIT_INSTR;
                        end
                    end
                end

                // ---- scheduler: recebe a instrucao ----
                S_WAIT_INSTR: begin
                    if (instr_valid) begin          // instr_ready = 1 aqui
                        instr_reg <= instr_data;
                        timer     <= 16'd0;
                        state     <= S_CHECK;
                    end else if (timer == TIMEOUT_CYCLES - 1) begin
                        fail_with(E_TIMEOUT_INSTR);
                    end else begin
                        timer <= timer + 1'b1;
                    end
                end

                // ---- scheduler: valida a instrucao uma vez ----
                S_CHECK: begin
                    if (i_unit == 2'd3) begin
                        fail_with(E_BAD_UNIT);
                    end else if (i_rsvd != 2'd0) begin
                        fail_with(E_RSVD_BITS);
                    end else if (!i_op_ok) begin
                        fail_with(E_BAD_OPCODE);
                    end else if (TILE_ONLY != 0 && instr_reg != 16'h4100) begin
                        fail_with(E_UNSUPPORTED_INSTR);
                    end else begin
                        state <= S_ISSUE;
                    end
                end

                // ---- dispatcher: espera e conta cada ciclo ate o despacho ----
                S_ISSUE: begin
                    if (sel_ready) begin
                        // ready confirmado no mesmo ciclo: u_start foi enviado
                        timer <= 16'd0;
                        state <= S_WAIT_DONE;
                    end else if (timer == TIMEOUT_CYCLES - 1) begin
                        fail_with(E_TIMEOUT_READY);
                    end else begin
                        timer <= timer + 1'b1;
                    end
                end

                // ---- dispatcher: espera a unidade escolhida terminar ----
                S_WAIT_DONE: begin
                    if (other_done) begin
                        fail_with(E_WRONG_UNIT_DONE);
                    end else if (sel_done) begin
                        if (TILE_ONLY != 0 && u_failed) begin
                            fail_with(E_EXECUTION_FAILED);
                        end else begin
                            state <= S_NEXT;
                        end
                    end else if (timer == TIMEOUT_CYCLES - 1) begin
                        fail_with(E_TIMEOUT_DONE);
                    end else begin
                        timer <= timer + 1'b1;
                    end
                end

                // ---- scheduler: proxima instrucao ou fim ----
                S_NEXT: begin
                    if (idx == n_tasks - 1'b1) begin
                        state <= S_DONE;
                    end else begin
                        idx   <= idx + 1'b1;
                        timer <= 16'd0;
                        state <= S_WAIT_INSTR;
                    end
                end

                S_DONE: state <= S_IDLE;   // done = 1 neste ciclo

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
