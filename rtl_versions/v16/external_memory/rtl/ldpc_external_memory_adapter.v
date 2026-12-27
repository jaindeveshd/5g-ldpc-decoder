`timescale 1ns/1ps

module ldpc_external_memory_adapter (
    input wire clk,
    input wire rst_n,

    // LLR memory Port A
    input wire llr_en_a,
    input wire llr_we_a,
    input wire [14:0] llr_addr_a,
    input wire [7:0] llr_din_a,
    output reg [7:0] llr_dout_a,

    // Edge memory Port A
    input wire edge_en_a,
    input wire edge_we_a,
    input wire [17:0] edge_addr_a,
    input wire [7:0] edge_din_a,
    output reg [7:0] edge_dout_a,

    // LLR memory Port B: read-only
    input wire llr_en_b,
    input wire [14:0] llr_addr_b,
    output reg [7:0] llr_dout_b,

    // Batch status
    output wire batch_busy,
    output wire batch_done,

    // Physical external memory interface
    output wire mem_valid,
    output wire [1:0] mem_phase,
    output wire [7:0] mem_tx,
    input wire [7:0] mem_rx,
    input wire mem_ack
);

    localparam IDLE  = 2'd0;
    localparam ISSUE = 2'd1;
    localparam WAIT_RESPONSE = 2'd2;
    localparam DONE  = 2'd3;

    reg [1:0] state;

    // Bit 0: LLR A
    // Bit 1: Edge A
    // Bit 2: LLR B
    reg [2:0] pending;

    wire [2:0] request_mask = {
        llr_en_b,
        edge_en_a,
        llr_en_a
    };

    // Prioritize readback before LLR A writes,
    // preserving read-before-write behavior.
    wire select_llr_b = pending[2];

    wire select_llr_a =
        !pending[2] && pending[0];

    wire select_edge =
        !pending[2] && !pending[0] && pending[1];

    wire [2:0] selected_mask = {
        select_llr_b,
        select_edge,
        select_llr_a
    };

    wire [2:0] remaining =
        pending & ~selected_mask;

    wire req_ready;
    wire resp_valid;
    wire [7:0] resp_rdata;

    wire req_valid =
        rst_n && (state == ISSUE);

    wire req_region = select_edge;

    wire req_write =
        select_llr_b ? 1'b0 :
        select_llr_a ? llr_we_a :
                       edge_we_a;

    wire [17:0] req_addr =
        select_llr_b ? {3'b000, llr_addr_b} :
        select_llr_a ? {3'b000, llr_addr_a} :
                       edge_addr_a;

    wire [7:0] req_wdata =
        select_llr_b ? 8'd0 :
        select_llr_a ? llr_din_a :
                       edge_din_a;

    assign batch_busy = (state != IDLE);
    assign batch_done = (state == DONE);

    external_memory_link U_EXTERNAL_LINK (
        .clk(clk),
        .rst_n(rst_n),

        .req_valid(req_valid),
        .req_ready(req_ready),
        .req_write(req_write),
        .req_region(req_region),
        .req_addr(req_addr),
        .req_wdata(req_wdata),

        .resp_valid(resp_valid),
        .resp_rdata(resp_rdata),

        .mem_valid(mem_valid),
        .mem_phase(mem_phase),
        .mem_tx(mem_tx),
        .mem_rx(mem_rx),
        .mem_ack(mem_ack)
    );

    always @(posedge clk) begin

        if (!rst_n) begin

            state <= IDLE;
            pending <= 3'b000;

            llr_dout_a <= 8'd0;
            edge_dout_a <= 8'd0;
            llr_dout_b <= 8'd0;

        end else begin

            case (state)

                IDLE: begin
                    if (request_mask != 3'b000) begin
                        pending <= request_mask;
                        state <= ISSUE;
                    end
                end

                ISSUE: begin
                    if (req_valid && req_ready)
                        state <= WAIT_RESPONSE;
                end

                WAIT_RESPONSE: begin
                    if (resp_valid) begin

                        if (!req_write) begin
                            if (select_llr_b)
                                llr_dout_b <= resp_rdata;

                            else if (select_llr_a)
                                llr_dout_a <= resp_rdata;

                            else if (select_edge)
                                edge_dout_a <= resp_rdata;
                        end

                        pending <= remaining;

                        if (remaining == 3'b000)
                            state <= DONE;
                        else
                            state <= ISSUE;
                    end
                end

                DONE: begin
                    state <= IDLE;
                end

                default: begin
                    state <= IDLE;
                    pending <= 3'b000;
                end

            endcase

        end
    end

endmodule
