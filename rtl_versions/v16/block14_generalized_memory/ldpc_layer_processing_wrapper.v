`timescale 1ns/1ps

module ldpc_layer_processing_wrapper #(
    parameter DATA_WIDTH = 8,
    parameter MAX_DEGREE = 19,
    parameter DEGREE_WIDTH = 5,
    parameter LLR_ADDR_WIDTH = 15,
    parameter EDGE_ADDR_WIDTH = 18,
    parameter EXTERNAL_MEMORY = 0
)(
    input wire clk,
    input wire rst_n,
    input wire memory_batch_done,
    input wire start,
    input wire bg_select,
    input wire [9:0] zc,

    input wire edge_valid,
    output wire edge_ready,
    input wire edge_last,
    input wire [5:0] row_index,
    input wire [6:0] col_index,
    input wire [8:0] shift_value,
    input wire [9:0] current_edge_addr,

    output wire llr_en,
    output wire llr_we,
    output wire [LLR_ADDR_WIDTH-1:0] llr_addr,
    output wire [DATA_WIDTH-1:0] llr_din,
    input wire signed [DATA_WIDTH-1:0] llr_dout,

    output wire edge_mem_en,
    output wire edge_mem_we,
    output wire [EDGE_ADDR_WIDTH-1:0] edge_mem_addr,
    output wire [DATA_WIDTH-1:0] edge_mem_din,
    input wire signed [DATA_WIDTH-1:0] edge_mem_dout,

    output wire replay_req,
    output wire [5:0] replay_row,
    output wire replay_last,
    output wire [9:0] replay_addr,

    input wire replay_rsp_valid,
    input wire [6:0] replay_rsp_col,
    input wire [8:0] replay_rsp_shift,

    output wire busy,
    output reg layer_done,
    output reg error,
    output reg [DEGREE_WIDTH-1:0] degree,
    output reg [8:0] lifted_index,
    input wire [LLR_ADDR_WIDTH-1:0] shared_ag_llr_addr,
    input wire [EDGE_ADDR_WIDTH-1:0] shared_ag_edge_addr,
    input wire [8:0] shared_ag_source_index,
    input wire shared_ag_valid,
    input wire shared_ag_error
);

localparam IDLE         = 3'd0;
localparam CAPTURE_META = 3'd1;
localparam READ_REQ     = 3'd2;
localparam READ_WAIT    = 3'd3;
localparam CAPTURE_Q    = 3'd4;
localparam WRITEBACK    = 4'd5;
localparam RELOAD_REQ   = 4'd6;
localparam RELOAD_WAIT  = 4'd7;
localparam RELOAD_Q     = 4'd8;

reg [3:0] state;

wire memory_step =
    !EXTERNAL_MEMORY || memory_batch_done;

// Latched configuration
reg bg_reg;
reg [9:0] zc_reg;
reg [5:0] row_reg;

reg [DEGREE_WIDTH-1:0] edge_ptr;

// Metadata retained only for simulation checks.
`ifndef SYNTHESIS
reg [6:0] col_table [0:MAX_DEGREE-1];
reg [8:0] shift_table [0:MAX_DEGREE-1];
`endif

// Row edges are consecutive.
reg [9:0] first_edge_addr;

// Store only Q = saturate(L - R_old)
reg [7:0] q_recomputed;

// Running Min-Sum statistics
reg [7:0] min1;
reg [7:0] min2;

reg [DEGREE_WIDTH-1:0] min_index;

reg sign_parity;

// Metadata handshake

assign busy = (state != IDLE);

assign edge_ready =
    (state == CAPTURE_META) &&
    (degree < MAX_DEGREE);

wire [10:0] expected_metadata_addr =
    {1'b0, first_edge_addr} + degree;

wire [9:0] active_edge_addr =
    first_edge_addr + edge_ptr;

// Shared address generator

assign replay_req =
    (state == READ_REQ) ||
    (state == RELOAD_REQ) ||
    (state == WRITEBACK);

assign replay_row = row_reg;

assign replay_last =
    (edge_ptr == degree - 1'b1);

assign replay_addr = active_edge_addr;

wire replay_address_valid;

wire address_valid =
    replay_req &&
    replay_rsp_valid &&
    replay_address_valid;
wire address_error;
wire [8:0] source_index;


assign llr_addr = shared_ag_llr_addr;
assign edge_mem_addr = shared_ag_edge_addr;
assign source_index = shared_ag_source_index;
assign replay_address_valid = shared_ag_valid;
assign address_error = shared_ag_error;

`ifndef SYNTHESIS

wire [LLR_ADDR_WIDTH-1:0] ref_llr_addr;
wire [EDGE_ADDR_WIDTH-1:0] ref_edge_addr;
wire [8:0] ref_source_index;
wire ref_address_valid;
wire ref_address_error;

ldpc_edge_address_generator #(
    .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
    .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH),
    .INDEX_WIDTH(9)
) ADDRESS_GENERATOR (
    .bg_select(bg_reg),
    .row_index(row_reg),
    .col_index(replay_rsp_col),
    .shift_value(replay_rsp_shift),
    .current_edge_addr(active_edge_addr),
    .zc(zc_reg),
    .lifted_index(lifted_index),

    .llr_addr(ref_llr_addr),
    .edge_addr(ref_edge_addr),
    .source_index(ref_source_index),

    .address_valid(ref_address_valid),
    .address_error(ref_address_error)
);

integer address_checks = 0;

always @(posedge clk) begin

    if (rst_n && replay_req) begin

        if ({llr_addr, edge_mem_addr, source_index,
             replay_address_valid, address_error} !==
            {ref_llr_addr, ref_edge_addr, ref_source_index,
             ref_address_valid, ref_address_error})

            $fatal(1, "SHARED ADDRESS GENERATOR MISMATCH");

        address_checks = address_checks + 1;

    end
end

final begin
    $display("SHARED ADDRESS CHECKS %m: %0d", address_checks);
end

`endif


// One shared arithmetic unit

wire writing = (state == WRITEBACK);

wire [7:0] q_current = q_recomputed;

wire [7:0] selected_magnitude =
    (edge_ptr == min_index) ? min2 : min1;

wire outgoing_sign =
    sign_parity ^ q_current[7];

wire [7:0] r_new =
    outgoing_sign ?
        ((~selected_magnitude) + 8'd1) :
        ((selected_magnitude == 8'd128) ?
            8'd127 : selected_magnitude);

wire [7:0] arithmetic_result;

sat_addsub SHARED_ALU (
    .A(writing ? q_current : llr_dout),
    .B(writing ? r_new : edge_mem_dout),
    .sub(!writing),
    .Y(arithmetic_result),
    .overflow(),
    .cout()
);

wire [7:0] q_magnitude =
    arithmetic_result[7] ?
    ((~arithmetic_result) + 8'd1) :
    arithmetic_result;

// Shared memory interface

assign llr_en =
    ((state == READ_REQ) || (state == RELOAD_REQ) || writing)
    && address_valid;

assign edge_mem_en = llr_en;

assign llr_we =
    writing && address_valid;

assign edge_mem_we = llr_we;

assign llr_din = arithmetic_result;
assign edge_mem_din = r_new;

// Main FSM

always @(posedge clk) begin

    if (!rst_n) begin

        state <= IDLE;
        bg_reg <= 0;
        zc_reg <= 0;
        row_reg <= 0;

        degree <= 0;
        lifted_index <= 0;
        edge_ptr <= 0;
        first_edge_addr <= 0;

        min1 <= 8'hFF;
        min2 <= 8'hFF;
        min_index <= 0;
        sign_parity <= 0;

        error <= 0;
        layer_done <= 0;

    end else begin

        layer_done <= 0;

        case (state)

            IDLE: begin

                if (start) begin

                    error <= 0;

                    if (zc >= 2 && zc <= 384) begin

                        bg_reg <= bg_select;
                        zc_reg <= zc;
                        degree <= 0;
                        edge_ptr <= 0;
                        lifted_index <= 0;

                        state <= CAPTURE_META;

                    end else
                        error <= 1;

                end

            end

            CAPTURE_META: begin

                if (edge_valid) begin

                    if (
                        !edge_ready ||

                        ((degree != 0) &&
                         (row_index != row_reg ||
                          {1'b0,current_edge_addr} !=
                          expected_metadata_addr)) ||

                        (edge_last && degree == 0) ||

                        (!edge_last &&
                         degree == MAX_DEGREE-1)

                    ) begin

                        error <= 1;
                        state <= IDLE;

                    end else begin

                        if (degree == 0) begin

                            row_reg <= row_index;

                            first_edge_addr <=
                                current_edge_addr;

                        end

`ifndef SYNTHESIS
                        col_table[degree] <= col_index;
                        shift_table[degree] <= shift_value;
`endif

                        degree <= degree + 1'b1;

                        if (edge_last) begin

                            edge_ptr <= 0;

                            min1 <= 8'hFF;
                            min2 <= 8'hFF;
                            min_index <= 0;
                            sign_parity <= 0;

                            state <= READ_REQ;

                        end

                    end

                end

            end

            READ_REQ: begin

                if (address_valid) begin
                    if (memory_step)
                        state <= READ_WAIT;
                end else begin
                    error <= 1;
                    state <= IDLE;
                end

            end

            READ_WAIT: begin

                state <= CAPTURE_Q;

            end

            CAPTURE_Q: begin

                sign_parity <=
                    sign_parity ^ arithmetic_result[7];

                if (q_magnitude < min1) begin

                    min2 <= min1;

                    min1 <= q_magnitude;

                    min_index <= edge_ptr;

                end else if (q_magnitude < min2) begin

                    min2 <= q_magnitude;

                end

                if (edge_ptr == degree - 1'b1) begin

                    edge_ptr <= 0;

                    state <= RELOAD_REQ;

                end else begin

                    edge_ptr <= edge_ptr + 1'b1;

                    state <= READ_REQ;

                end

            end

            RELOAD_REQ: begin
                if (address_valid) begin
                    if (memory_step)
                        state <= RELOAD_WAIT;
                end else begin
                    error <= 1;
                    state <= IDLE;
                end
            end

            RELOAD_WAIT: begin
                state <= RELOAD_Q;
            end

            RELOAD_Q: begin
                q_recomputed <= arithmetic_result;
                state <= WRITEBACK;
            end

            WRITEBACK: begin

                if (!address_valid) begin

                    error <= 1;
                    state <= IDLE;

                end else if (!memory_step) begin
                    // Hold address, data and counters
                    // until all writes complete.
                end else if (
                    edge_ptr == degree - 1'b1
                ) begin

                    edge_ptr <= 0;

                    if (lifted_index == zc_reg - 1'b1) begin

                        layer_done <= 1;

                        state <= IDLE;

                    end else begin

                        lifted_index <=
                            lifted_index + 1'b1;

                        min1 <= 8'hFF;
                        min2 <= 8'hFF;
                        min_index <= 0;
                        sign_parity <= 0;

                        state <= READ_REQ;

                    end

                end else begin

                    edge_ptr <= edge_ptr + 1'b1;
                    state <= RELOAD_REQ;

                end

            end

            default: begin

                error <= 1;
                state <= IDLE;

            end

        endcase

    end

end

// ==================================================
// Simulation-only parallel arithmetic reference.
// Not included in SCL synthesis.
// ==================================================

`ifndef SYNTHESIS

// Existing arithmetic module is specifically 8-bit.

initial begin

    if (DATA_WIDTH != 8)
        $fatal(1, "Serial datapath requires DATA_WIDTH=8");

end

reg [MAX_DEGREE*DATA_WIDTH-1:0] ref_L;
reg [MAX_DEGREE*DATA_WIDTH-1:0] ref_R_old;

wire [MAX_DEGREE*DATA_WIDTH-1:0] ref_Q;
wire [MAX_DEGREE*DATA_WIDTH-1:0] ref_R_new;
wire [MAX_DEGREE*DATA_WIDTH-1:0] ref_L_new;

wire [7:0] ref_min1;
wire [7:0] ref_min2;

integer checked_writes = 0;
integer checked_replays = 0;
integer processing_cycles = 0;

always @(posedge clk)
    if (rst_n && busy)
        processing_cycles = processing_cycles + 1;

generalized_cnu_vnu_layer #(
    .DATA_WIDTH(DATA_WIDTH),
    .MAX_DEGREE(MAX_DEGREE),
    .DEGREE_WIDTH(DEGREE_WIDTH)
) U_PARALLEL_REFERENCE (
    .degree(degree),

    .L_values(ref_L),
    .R_old_values(ref_R_old),

    .Q_values(ref_Q),
    .R_new_values(ref_R_new),
    .L_new_values(ref_L_new),

    .min1(ref_min1),
    .min2(ref_min2)
);

always @(posedge clk) begin

    if (rst_n) begin

        if (replay_req) begin

            if (
                replay_rsp_valid !== 1'b1 ||
                replay_address_valid !== 1'b1 ||
                replay_rsp_col !== col_table[edge_ptr] ||
                replay_rsp_shift !== shift_table[edge_ptr]
            )

                $fatal(1,
                    "METADATA REPLAY MISMATCH ROW=%0d POS=%0d EDGE=%0d",
                    row_reg, lifted_index, edge_ptr);

            checked_replays = checked_replays + 1;

        end

        if (state == CAPTURE_Q) begin

            ref_L[
                edge_ptr*DATA_WIDTH +: DATA_WIDTH
            ] <= llr_dout;

            ref_R_old[
                edge_ptr*DATA_WIDTH +: DATA_WIDTH
            ] <= edge_mem_dout;

        end

        if (writing && address_valid &&
            memory_step) begin

            if (
                q_current !==
                    ref_Q[edge_ptr*DATA_WIDTH +: DATA_WIDTH] ||

                r_new !==
                    ref_R_new[edge_ptr*DATA_WIDTH +: DATA_WIDTH] ||

                arithmetic_result !==
                    ref_L_new[edge_ptr*DATA_WIDTH +: DATA_WIDTH] ||

                min1 !== ref_min1 ||
                min2 !== ref_min2
            )

                $fatal(1,
                    "SERIAL MISMATCH ROW=%0d POS=%0d EDGE=%0d",
                    row_reg, lifted_index, edge_ptr);

            checked_writes = checked_writes + 1;

        end

    end

end

final begin

    $display("METADATA REPLAY MONITOR:");
    $display("Reference-checked replays: %0d", checked_replays);

    $display("V11 LATENCY MONITOR:");
    $display("Layer processing cycles: %0d", processing_cycles);
    $display("SERIAL DATAPATH MONITOR:");
    $display("Reference-checked writes: %0d", checked_writes);

end

`endif

endmodule
