
`timescale 1ns/1ps

module ldpc_bg_layer_processor #(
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
    input wire [5:0] layer_index,
    input wire [9:0] zc,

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

    output wire cfg_valid,
    output wire [2:0] i_ls,
    output wire start_error,

    output wire busy,
    output reg layer_done,
    output wire error,

    output wire [DEGREE_WIDTH-1:0] degree,
    output wire [8:0] lifted_index,
    output wire rom_req,
    output wire [5:0] rom_row,
    output wire rom_last,
    output wire [9:0] rom_addr,

    input wire rom_rsp_valid,
    input wire [6:0] rom_rsp_col,
    input wire [8:0] rom_rsp_shift,
    input wire range_valid,
    input wire [9:0] range_first,
    input wire [9:0] range_last,
    input wire [LLR_ADDR_WIDTH-1:0] shared_ag_llr_addr,
    input wire [EDGE_ADDR_WIDTH-1:0] shared_ag_edge_addr,
    input wire [8:0] shared_ag_source_index,
    input wire shared_ag_valid,
    input wire shared_ag_error,
    input wire frame_cfg_valid,
    input wire [2:0] frame_i_ls
);

    // Internal signals
    wire edge_ready;

    wire config_rom_req;
    wire [5:0] config_rom_row;
    wire config_rom_last;
    wire [9:0] config_rom_addr;

    wire replay_req;
    wire [5:0] replay_row;
    wire replay_last;
    wire [9:0] replay_addr;

    assign rom_req =
        config_rom_req || replay_req;

    assign rom_row =
        replay_req ? replay_row : config_rom_row;

    assign rom_last =
        replay_req ? replay_last : config_rom_last;

    assign rom_addr =
        replay_req ? replay_addr : config_rom_addr;

`ifndef SYNTHESIS
    always @(posedge clk)
        if (rst_n && config_rom_req && replay_req)
            $fatal(1, "OVERLAPPING METADATA REQUESTS");
`endif

    wire config_edge_valid;
    wire config_edge_last;
    wire config_layer_done;
    wire config_busy;
    wire config_start_error;

    wire [5:0] row_index;
    wire [6:0] col_index;
    wire [8:0] shift_value;
    wire [9:0] current_edge_addr;

    wire processor_busy;
    wire processor_done;
    wire processor_error;

    wire layer_index_valid;
    wire launch;
    wire processor_start;

    // Sticky error register
    reg start_error_latched;

    // Validate the requested layer range
    assign layer_index_valid =
        (bg_select == 1'b0) ?
        (layer_index < 6'd46) :
        (layer_index < 6'd42);

    assign launch = start && !busy;

    assign processor_start =
        launch && cfg_valid && layer_index_valid;

    // Block 12: Configuration and edge generation
    ldpc_config_layer CONFIG (
        .clk(clk),
        .rst_n(rst_n),
        .start(launch),

        .bg_select(bg_select),
        .layer_index(layer_index),
        .frame_cfg_valid(frame_cfg_valid),
        .frame_i_ls(frame_i_ls),
        .range_valid(range_valid),
        .range_first(range_first),
        .range_last(range_last),

        .zc(zc),
        .edge_ready(edge_ready),

        .cfg_valid(cfg_valid),
        .i_ls(i_ls),

        .edge_valid(config_edge_valid),
        .edge_last(config_edge_last),
        .layer_done(config_layer_done),
        .busy(config_busy),
        .start_error(config_start_error),

        .row_index(row_index),
        .col_index(col_index),
        .shift_value(shift_value),
        .current_edge_addr(current_edge_addr),
        .rom_req(config_rom_req),
        .rom_row(config_rom_row),
        .rom_last(config_rom_last),
        .rom_addr(config_rom_addr),
        .rom_rsp_valid(rom_rsp_valid && !replay_req),
        .rom_rsp_col(rom_rsp_col),
        .rom_rsp_shift(rom_rsp_shift)
    );

    // Block 14E: Generalized layer processor
    ldpc_layer_processing_wrapper #(
        .DATA_WIDTH(DATA_WIDTH),
        .MAX_DEGREE(MAX_DEGREE),
        .DEGREE_WIDTH(DEGREE_WIDTH),
        .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
        .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH),
        .EXTERNAL_MEMORY(EXTERNAL_MEMORY)
    ) PROCESSOR (
        .clk(clk),
        .rst_n(rst_n),
        .memory_batch_done(memory_batch_done),
        .start(processor_start),

        .bg_select(bg_select),
        .zc(zc),

        .edge_valid(config_edge_valid),
        .edge_ready(edge_ready),
        .edge_last(config_edge_last),

        .row_index(row_index),
        .col_index(col_index),
        .shift_value(shift_value),
        .current_edge_addr(current_edge_addr),

        .shared_ag_llr_addr(shared_ag_llr_addr),
        .shared_ag_edge_addr(shared_ag_edge_addr),
        .shared_ag_source_index(shared_ag_source_index),
        .shared_ag_valid(shared_ag_valid),
        .shared_ag_error(shared_ag_error),
        .replay_req(replay_req),
        .replay_row(replay_row),
        .replay_last(replay_last),
        .replay_addr(replay_addr),

        .replay_rsp_valid(rom_rsp_valid),
        .replay_rsp_col(rom_rsp_col),
        .replay_rsp_shift(rom_rsp_shift),

        .llr_en(llr_en),
        .llr_we(llr_we),
        .llr_addr(llr_addr),
        .llr_din(llr_din),
        .llr_dout(llr_dout),

        .edge_mem_en(edge_mem_en),
        .edge_mem_we(edge_mem_we),
        .edge_mem_addr(edge_mem_addr),
        .edge_mem_din(edge_mem_din),
        .edge_mem_dout(edge_mem_dout),

        .busy(processor_busy),
        .layer_done(processor_done),
        .error(processor_error),

        .degree(degree),
        .lifted_index(lifted_index)
    );

    // Top-level status
    assign busy = config_busy || processor_busy;

    // Error remains asserted until reset or another start.
    assign start_error = start_error_latched;

    assign error = start_error_latched || processor_error;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            start_error_latched <= 1'b0;
        end
        else begin
            if (launch)
                start_error_latched <= 1'b0;
            else if (config_start_error)
                start_error_latched <= 1'b1;
        end
    end

    // Combined completion handshake
    reg config_done_seen;
    reg processor_done_seen;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            config_done_seen <= 1'b0;
            processor_done_seen <= 1'b0;
            layer_done <= 1'b0;
        end
        else begin
            layer_done <= 1'b0;

            if (launch) begin
                config_done_seen <= 1'b0;
                processor_done_seen <= 1'b0;
            end
            else begin
                if (config_layer_done)
                    config_done_seen <= 1'b1;

                if (processor_done)
                    processor_done_seen <= 1'b1;

                if ((config_done_seen || config_layer_done) &&
                    (processor_done_seen || processor_done)) begin

                    layer_done <= 1'b1;

                    config_done_seen <= 1'b0;
                    processor_done_seen <= 1'b0;
                end
            end
        end
    end

endmodule
