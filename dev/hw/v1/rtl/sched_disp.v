`timescale 1ns / 1ps
// Escalonador de instruções em ordem. Só aceita a próxima após a conclusão da atual.
// A busca entrega uma palavra de 16 bits quando instr_valid e instr_ready estão ativos.
// Os bits [15:14] escolhem LOAD (0), COMPUTE (1) ou STORE (2). O valor 3 é inválido.
// Os bits [13:12] são reservados e devem valer zero. O código da operação fica
// em [11:8] e o descritor em [7:0]. O decodificador geral também atende aos testes
// das unidades simuladas de carga e armazenamento.
// Na integração AXI, TILE_ONLY exige uma única instrução COMPUTE por programa.
// O descritor 0 seleciona o tile 4 x 4 (0x4100). O descritor 1 seleciona o
// GEMM16 (0x4101) quando ENABLE_GEMM está ativo. O PS controla o DMA.
// O reset é síncrono e ativo em nível baixo. fetch_abort cancela a busca e
// sinaliza o erro ao controlador. Cada despacho gera um pulso em u_start.
module sched_disp #(
    parameter [15:0] TIMEOUT_CYCLES = 16'd16384,
    parameter integer PROGRAM_ADDR_WIDTH = 8,
    parameter integer TILE_ONLY = 0,
    parameter integer ENABLE_GEMM = 0
)(
    input  wire        clk,
    input  wire        rst_n,

    // Controle do programa pelos registradores AXI4-Lite
    input  wire        start,
    input  wire [PROGRAM_ADDR_WIDTH:0] num_tasks,
    output wire        busy,
    output wire        done,
    output wire        error,
    output reg  [3:0]  err_code,

    // Interface com a busca e a decodificação de instruções
    input  wire        instr_valid,   // A busca oferece uma instrução válida
    output wire        instr_ready,   // O escalonador pode aceitar a instrução
    input  wire [15:0] instr_data,

    // Unidades de execução (bit 0 = LOAD, bit 1 = COMPUTE, bit 2 = STORE)
    input  wire [2:0]  u_ready,
    output wire [2:0]  u_start,
    output wire [3:0]  u_op,          // Apenas a unidade acionada lê a operação
    output wire [7:0]  u_arg,         // Descritor da operação em curso
    input  wire [2:0]  u_done,

    // Pulsos de início aceito e de cancelamento do programa na busca.
    output wire        fetch_start,
    output reg         fetch_abort,
    // Em TILE_ONLY, u_failed indica erro na resposta da unidade de cálculo.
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

    // ---------------- Códigos de erro ----------------
    localparam [3:0] E_NONE            = 4'd0,
                     E_ZERO_TASKS      = 4'd1,  // start com num_tasks == 0
                     E_BAD_UNIT        = 4'd2,  // unit_id == 3
                     E_RSVD_BITS       = 4'd3,  // bits reservados != 0
                     E_BAD_OPCODE      = 4'd4,  // opcode inválido para a unidade
                     E_TIMEOUT_DONE    = 4'd5,  // unidade não terminou
                     E_SPURIOUS_DONE   = 4'd6,  // conclusão sem operação em curso
                     E_TIMEOUT_READY   = 4'd7,  // unidade nunca ficou livre
                     E_TIMEOUT_INSTR   = 4'd8,  // a busca não entregou a instrução
                     E_WRONG_UNIT_DONE = 4'd9,  // done de unidade não despachada
                     E_TASK_COUNT_RANGE = 4'd10,
                     E_UNSUPPORTED_INSTR = 4'd11,
                     E_EXECUTION_FAILED = 4'd12;

    localparam [PROGRAM_ADDR_WIDTH:0] MAX_TASKS = {1'b1, {PROGRAM_ADDR_WIDTH{1'b0}}};

    localparam [1:0] U_LOAD = 2'd0, U_COMPUTE = 2'd1, U_STORE = 2'd2;

    reg [2:0]  state;
    reg [PROGRAM_ADDR_WIDTH:0] idx;       // instruções concluídas
    reg [PROGRAM_ADDR_WIDTH:0] n_tasks;   // tamanho do programa capturado no início
    reg [15:0] instr_reg;  // instrução em execução
    reg [22:0] timer;      // ciclos de espera no estado atual

    // Campos da instrução atual
    wire [1:0] i_unit = instr_reg[15:14];
    wire [1:0] i_rsvd = instr_reg[13:12];
    wire [3:0] i_op   = instr_reg[11:8];

    // Verifica se a unidade selecionada aceita o código da operação.
    reg i_op_ok;
    always @(*) begin
        case (i_unit)
            U_LOAD:    i_op_ok = (i_op == 4'd1) || (i_op == 4'd2);
            U_COMPUTE: i_op_ok = (i_op >= 4'd1) && (i_op <= 4'd4);
            U_STORE:   i_op_ok = (i_op == 4'd1);
            default:   i_op_ok = 1'b0;
        endcase
    end

    // Seleção da unidade de execução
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

    // ---------------- Saídas e início do programa ----------------
    wire any_done = |u_done;
    wire accept_start = rst_n && start &&
                        ((state == S_IDLE && !any_done) ||
                         (state == S_ERROR && !fetch_abort));
    wire task_count_in_range = (num_tasks <= MAX_TASKS) &&
                               ((TILE_ONLY == 0) || (num_tasks == 1));

    // busy inclui o pulso de conclusão e o ciclo de cancelamento da busca.
    assign busy        = ((state != S_IDLE) && (state != S_ERROR)) || fetch_abort;
    assign done        = (state == S_DONE);
    assign error       = (state == S_ERROR);
    assign instr_ready = (state == S_WAIT_INSTR);
    assign u_op        = instr_reg[11:8];
    assign u_arg       = instr_reg[7:0];

    assign fetch_start = accept_start && (num_tasks != 0) && task_count_in_range;
    // Cada falha gera um pulso de fetch_abort, inclusive quando um segundo
    // comando é rejeitado antes de o software limpar o erro anterior.
    task fail_with(input [3:0] code);
        begin
            state       <= S_ERROR;
            err_code    <= code;
            fetch_abort <= 1'b1;
        end
    endtask

    // ---------------- Lógica sequencial ----------------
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
            // Uma conclusão fora de S_WAIT_DONE tem prioridade, inclusive se for duplicada.
            fail_with(E_SPURIOUS_DONE);
        end else begin
            case (state)
                // Aguarda o cancelamento da busca antes de aceitar outra partida.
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

                // Recebe uma instrução da busca.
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

                // Valida os campos e as operações habilitadas nesta integração.
                S_CHECK: begin
                    if (i_unit == 2'd3) begin
                        fail_with(E_BAD_UNIT);
                    end else if (i_rsvd != 2'd0) begin
                        fail_with(E_RSVD_BITS);
                    end else if (!i_op_ok) begin
                        fail_with(E_BAD_OPCODE);
                    end else if (TILE_ONLY != 0 && instr_reg != 16'h4100 &&
                                 !(ENABLE_GEMM && instr_reg == 16'h4101)) begin
                        fail_with(E_UNSUPPORTED_INSTR);
                    end else begin
                        state <= S_ISSUE;
                    end
                end

                // Conta os ciclos até a unidade aceitar o despacho.
                S_ISSUE: begin
                    if (sel_ready) begin
                        // A unidade aceitou o pulso de u_start nesta borda.
                        timer <= 16'd0;
                        state <= S_WAIT_DONE;
                    end else if (timer == TIMEOUT_CYCLES - 1) begin
                        fail_with(E_TIMEOUT_READY);
                    end else begin
                        timer <= timer + 1'b1;
                    end
                end

                // O GEMM16 pode devolver até 256 blocos. Seu prazo de conclusão é de
                // 4.194.304 ciclos. As demais operações usam TIMEOUT_CYCLES.
                S_WAIT_DONE: begin
                    if (other_done) begin
                        fail_with(E_WRONG_UNIT_DONE);
                    end else if (sel_done) begin
                        if (TILE_ONLY != 0 && u_failed) begin
                            fail_with(E_EXECUTION_FAILED);
                        end else begin
                            state <= S_NEXT;
                        end
                    end else if (timer == ((ENABLE_GEMM && instr_reg == 16'h4101) ?
                                          23'd4194303 : TIMEOUT_CYCLES - 1)) begin
                        fail_with(E_TIMEOUT_DONE);
                    end else begin
                        timer <= timer + 1'b1;
                    end
                end

                // Avança para a próxima instrução ou encerra o programa.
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
