`timescale 1ns / 1ps

// Cada transferência traz quatro valores de A e quatro de B para os 16 PEs.
// A resposta contém uma palavra de estado e as 16 somas em ordem de linhas.
module npu_tile_axis (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXIS:M_AXIS, ASSOCIATED_RESET aresetn" *)
    input  wire        aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        aresetn,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 S_AXIS TDATA" *)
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
    localparam [1:0] RECEIVE = 0, DRAIN_PRODUCTS = 1, SEND = 2;
    localparam [1:0] OK = 0, BAD_KEEP = 1, TOO_LONG = 2;
    localparam [12:0] MAX_K = 13'd4096;
    localparam [4:0] LAST_WORD = 5'd16;

    reg [1:0] state;
    reg [1:0] status;
    reg [12:0] beats;
    reg [4:0] word_index;
    wire signed [31:0] accumulators [0:15];

    wire accept = s_axis_tvalid && s_axis_tready;
    wire valid_keep = s_axis_tkeep == 8'hff;
    wire can_multiply = accept && status == OK && valid_keep && beats < MAX_K;
    // O aceite da última soma libera os acumuladores para o pacote seguinte.
    wire response_done = m_axis_tvalid && m_axis_tready && m_axis_tlast;

    assign s_axis_tready = aresetn && state == RECEIVE;
    assign m_axis_tvalid = aresetn && state == SEND;
    assign m_axis_tlast = m_axis_tvalid && word_index == LAST_WORD;
    assign m_axis_tkeep = 4'hf;
    assign m_axis_tdata = word_index == 0 ? {30'b0, status} :
                          status == OK ? accumulators[word_index[3:0] - 4'd1] : 32'd0;

    always @(posedge aclk) begin
        if (!aresetn) begin
            state <= RECEIVE;
            status <= OK;
            beats <= 0;
            word_index <= 0;
        end else begin
            case (state)
                RECEIVE: if (accept) begin
                    if (beats < MAX_K)
                        beats <= beats + 1'b1;
                    if (status == OK) begin
                        if (!valid_keep)
                            status <= BAD_KEEP;
                        else if (beats == MAX_K)
                            status <= TOO_LONG;
                    end
                    if (s_axis_tlast)
                        state <= DRAIN_PRODUCTS;
                end
                // Separa o último termo aceito da emissão da palavra de estado.
                DRAIN_PRODUCTS: state <= SEND;
                SEND: if (response_done) begin
                    state <= RECEIVE;
                    status <= OK;
                    beats <= 0;
                    word_index <= 0;
                end else if (m_axis_tvalid && m_axis_tready) begin
                    word_index <= word_index + 1'b1;
                end
                default: state <= RECEIVE;
            endcase
        end
    end

    genvar row, column;
    generate
        for (row = 0; row < 4; row = row + 1) begin : gen_row
            for (column = 0; column < 4; column = column + 1) begin : gen_column
                wire signed [7:0] left = s_axis_tdata[8 * row +: 8];
                wire signed [7:0] right = s_axis_tdata[32 + 8 * column +: 8];
                processing_element pe (
                    .clk(aclk), .rst(!aresetn), .clear(response_done),
                    .in_valid(can_multiply), .in_ready(),
                    .data_in(left), .weight_in(right),
                    .out_valid(), .acc_out(accumulators[4 * row + column])
                );
            end
        end
    endgenerate
endmodule
