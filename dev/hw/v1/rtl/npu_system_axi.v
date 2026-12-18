`timescale 1ns / 1ps

// O PS programa os dois canais DMA e uma instrução por pacote.
// 0x4100 seleciona o tile 4 x 4. Com ENABLE_GEMM, 0x4101 seleciona o GEMM16.
module npu_system_axi #(parameter integer ENABLE_GEMM = 0) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI:S_AXIS:M_AXIS, ASSOCIATED_RESET aresetn" *)
    input  wire        aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        aresetn,

    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME S_AXI, PROTOCOL AXI4LITE, ADDR_WIDTH 16, DATA_WIDTH 32, HAS_BURST 0, HAS_LOCK 0, HAS_CACHE 0, HAS_QOS 0, HAS_REGION 0, HAS_PROT 0" *)
    input  wire [15:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *)
    input  wire        s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *)
    output wire        s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)
    input  wire [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)
    input  wire [3:0]  s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)
    input  wire        s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)
    output wire        s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)
    output wire [1:0]  s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
    output wire        s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)
    input  wire        s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)
    input  wire [15:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *)
    input  wire        s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *)
    output wire        s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)
    output wire [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
    output wire [1:0]  s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
    output wire        s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
    input  wire        s_axi_rready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TDATA" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME S_AXIS, TDATA_NUM_BYTES 8, HAS_TKEEP 1, HAS_TLAST 1, HAS_TREADY 1" *)
    input  wire [63:0] s_axis_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TKEEP" *)
    input  wire [7:0]  s_axis_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TVALID" *)
    input  wire        s_axis_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TREADY" *)
    output wire        s_axis_tready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TLAST" *)
    input  wire        s_axis_tlast,

    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TDATA" *)
    (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME M_AXIS, TDATA_NUM_BYTES 4, HAS_TKEEP 1, HAS_TLAST 1, HAS_TREADY 1" *)
    output wire [31:0] m_axis_tdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TKEEP" *)
    output wire [3:0]  m_axis_tkeep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TVALID" *)
    output wire        m_axis_tvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TREADY" *)
    input  wire        m_axis_tready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 M_AXIS TLAST" *)
    output wire        m_axis_tlast
);
    wire [7:0] descriptor;
    reg gemm_active;
    wire start, scheduler_busy, scheduler_done;
    wire fetch_start, fetch_abort;
    wire [3:0] error_code;
    wire [8:0] program_length;
    wire instruction_we;
    wire [7:0] instruction_addr;
    wire [15:0] instruction_wdata, instruction;
    wire instr_valid, instr_ready;
    wire [2:0] unit_start;
    wire input_ready;

    reg compute_active;
    reg input_closed;
    reg waiting_status;
    reg tile_failed;
    reg needs_reset;

    wire tile_resetn = aresetn && !fetch_abort;
    wire accept_input = compute_active && !input_closed && tile_resetn;
    // O fim da operação exige o aceite de TLAST na saída externa do buffer.
    wire frame_finished = compute_active && !fetch_abort &&
                          m_axis_tvalid && m_axis_tready && m_axis_tlast;
    wire [63:0] tile_in_data;
    wire [7:0] tile_in_keep;
    wire tile_in_valid, tile_in_ready, tile_in_last;
    wire [31:0] tile_out_data;
    wire [3:0] tile_out_keep;
    wire tile_out_valid, tile_out_ready, tile_out_last;

    npu_ctrl #(
        .NPU_VERSION(ENABLE_GEMM ? 32'h00010001 : 32'h00010000),
        .C_S_AXI_ADDR_WIDTH(16),
        .ENABLE_INSTRUCTION_WRITES(1)
    ) control (
        .s_axi_aclk(aclk), .s_axi_aresetn(aresetn),
        .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .start(start), .npu_busy(scheduler_busy || needs_reset), .npu_done(scheduler_done),
        .npu_error({4'b0, error_code}), .npu_error_valid(fetch_abort),
        .program_length(program_length), .instruction_we(instruction_we),
        .instruction_addr(instruction_addr), .instruction_wdata(instruction_wdata)
    );

    fetch_decoder_top fetch (
        .clk(aclk), .reset(!aresetn), .start(fetch_start), .abort(fetch_abort),
        .mem_we(instruction_we), .mem_addr(instruction_addr), .mem_wdata(instruction_wdata),
        .program_length(program_length), .instr_ready(instr_ready),
        .instruction(instruction), .pc(), .instr_valid(instr_valid), .busy(), .done(),
        .unit_id(), .reserved(), .opcode(), .desc_index(),
        .load_en(), .compute_en(), .store_en(), .invalid_instr(), .instruction_accept()
    );

    // O escalonador valida a instrução antes de liberar a entrada AXI4-Stream.
    sched_disp #(.TILE_ONLY(1), .ENABLE_GEMM(ENABLE_GEMM)) scheduler (
        .clk(aclk), .rst_n(aresetn), .start(start), .num_tasks(program_length),
        .busy(scheduler_busy), .done(scheduler_done), .error(), .err_code(error_code),
        .instr_valid(instr_valid), .instr_ready(instr_ready), .instr_data(instruction),
        .u_ready({1'b0, !compute_active && !needs_reset, 1'b0}),
        .u_start(unit_start), .u_op(), .u_arg(descriptor), .u_done({1'b0, frame_finished, 1'b0}),
        .fetch_start(fetch_start), .fetch_abort(fetch_abort), .u_failed(tile_failed)
    );

    assign s_axis_tready = accept_input && input_ready;

    dpu_data_mover #(.DATA_WIDTH(64)) input_buffer (
        .aclk(aclk), .aresetn(tile_resetn),
        .s_axis_tdata(s_axis_tdata), .s_axis_tkeep(s_axis_tkeep),
        .s_axis_tvalid(s_axis_tvalid && accept_input),
        .s_axis_tready(input_ready), .s_axis_tlast(s_axis_tlast),
        .m_axis_tdata(tile_in_data), .m_axis_tkeep(tile_in_keep), .m_axis_tvalid(tile_in_valid),
        .m_axis_tready(tile_in_ready), .m_axis_tlast(tile_in_last)
    );

    // Mantém o motor selecionado até o fim da operação, mesmo com pausas do DMA.
    always @(posedge aclk) begin
        if (!tile_resetn) gemm_active <= 0;
        else if (unit_start[1]) gemm_active <= ENABLE_GEMM && descriptor == 8'h01;
    end
    wire legacy_ready, legacy_valid, legacy_last;
    wire [31:0] legacy_data;
    wire [3:0] legacy_keep;
    npu_tile_axis tile (
        .aclk(aclk), .aresetn(tile_resetn),
        .s_axis_tdata(tile_in_data), .s_axis_tkeep(tile_in_keep),
        .s_axis_tvalid(tile_in_valid && !gemm_active),
        .s_axis_tready(legacy_ready), .s_axis_tlast(tile_in_last),
        .m_axis_tdata(legacy_data), .m_axis_tkeep(legacy_keep), .m_axis_tvalid(legacy_valid),
        .m_axis_tready(tile_out_ready && !gemm_active), .m_axis_tlast(legacy_last)
    );
    wire gemm_ready, gemm_valid, gemm_last;
    wire [31:0] gemm_data;
    generate if (ENABLE_GEMM) begin: panels
        npu_gemm16 engine (
            .clk(aclk), .resetn(tile_resetn), .din(tile_in_data), .keep(tile_in_keep),
            .valid(tile_in_valid && gemm_active), .last(tile_in_last), .ready(gemm_ready),
            .dout(gemm_data), .out_valid(gemm_valid), .out_last(gemm_last),
            .out_ready(tile_out_ready && gemm_active));
    end else begin: legacy_only
        assign gemm_ready = 0;
        assign gemm_valid = 0;
        assign gemm_last = 0;
        assign gemm_data = 0;
    end endgenerate
    assign tile_in_ready = gemm_active ? gemm_ready : legacy_ready;
    assign tile_out_data = gemm_active ? gemm_data : legacy_data;
    assign tile_out_keep = gemm_active ? 4'hf : legacy_keep;
    assign tile_out_valid = gemm_active ? gemm_valid : legacy_valid;
    assign tile_out_last = gemm_active ? gemm_last : legacy_last;

    // Uma palavra já oferecida ao DMA deve manter TVALID até o aceite ou reset.
    // Por isso, o cancelamento da busca não limpa o buffer de saída.
    dpu_data_mover #(.DATA_WIDTH(32)) output_buffer (
        .aclk(aclk), .aresetn(aresetn),
        .s_axis_tdata(tile_out_data), .s_axis_tkeep(tile_out_keep), .s_axis_tvalid(tile_out_valid),
        .s_axis_tready(tile_out_ready), .s_axis_tlast(tile_out_last),
        .m_axis_tdata(m_axis_tdata), .m_axis_tkeep(m_axis_tkeep), .m_axis_tvalid(m_axis_tvalid),
        .m_axis_tready(m_axis_tready), .m_axis_tlast(m_axis_tlast)
    );

    always @(posedge aclk) begin
        if (!aresetn) begin
            compute_active <= 1'b0;
            input_closed   <= 1'b0;
            waiting_status <= 1'b0;
            tile_failed    <= 1'b0;
            needs_reset    <= 1'b0;
        end else if (fetch_abort) begin
            if (compute_active)
                needs_reset <= 1'b1; // O DMA pode ter recebido apenas parte do pacote.
            compute_active <= 1'b0;
            input_closed   <= 1'b0;
            waiting_status <= 1'b0;
            tile_failed    <= 1'b0;
        end else if (unit_start[1]) begin
            compute_active <= 1'b1;
            input_closed   <= 1'b0;
            waiting_status <= 1'b1;
            tile_failed    <= 1'b0;
        end else if (compute_active) begin
            if (s_axis_tvalid && s_axis_tready && s_axis_tlast)
                input_closed <= 1'b1;
            // A primeira palavra da resposta traz o estado da operação.
            if (waiting_status && tile_out_valid && tile_out_ready) begin
                waiting_status <= 1'b0;
                tile_failed    <= (tile_out_data != 0);
            end
            if (frame_finished)
                compute_active <= 1'b0;
        end
    end
endmodule
