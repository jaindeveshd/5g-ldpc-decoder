
`timescale 1ns/1ps

module ldpc_config_layer (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,

    input  wire       bg_select,
    input  wire [5:0] layer_index,
    input  wire [9:0] zc,
    input  wire       edge_ready,

    output wire       cfg_valid,
    output wire [2:0] i_ls,

    output wire       edge_valid,
    output wire       edge_last,
    output wire       layer_done,
    output wire       busy,
    output wire       start_error,

    output wire [5:0] row_index,
    output wire [6:0] col_index,
    output wire [8:0] shift_value,
    output wire [9:0] current_edge_addr,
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
    input wire frame_cfg_valid,
    input wire [2:0] frame_i_ls
);

    wire layer_start_error;
    reg  invalid_cfg_error;

    // Decode Zc into its standardized lifting-size set.
    assign cfg_valid = frame_cfg_valid;
    assign i_ls = frame_i_ls;

`ifndef SYNTHESIS
    wire ref_cfg_valid;
    wire [2:0] ref_i_ls;

    integer config_checks = 0;

    lifting_size_decoder U_LS_REFERENCE (
        .zc(zc),
        .i_ls(ref_i_ls),
        .valid(ref_cfg_valid)
    );

    always @(posedge clk)
        if (rst_n && start) begin
            if ({cfg_valid, i_ls} !==
                {ref_cfg_valid, ref_i_ls})
                $fatal(1, "SHARED LIFTING CONFIG MISMATCH");

            config_checks = config_checks + 1;
        end

    final
        $display("LIFTING CONFIG CHECKS %m: %0d", config_checks);
`endif

    // Start the layer generator only with a legal Zc.
    layer_address_generator U_LAYER_GENERATOR (
        .clk(clk),
        .rst_n(rst_n),
        .start(start && cfg_valid),
        .bg_select(bg_select),
        .layer_index(layer_index),
        .range_valid(range_valid),
        .range_first(range_first),
        .range_last(range_last),

        .i_ls(i_ls),
        .zc(zc),
        .edge_ready(edge_ready),

        .edge_valid(edge_valid),
        .edge_last(edge_last),
        .layer_done(layer_done),
        .busy(busy),
        .start_error(layer_start_error),

        .row_index(row_index),
        .col_index(col_index),
        .shift_value(shift_value),
        .current_edge_addr(current_edge_addr),
        .rom_req(rom_req),
        .rom_row(rom_row),
        .rom_last(rom_last),
        .rom_addr(rom_addr),
        .rom_rsp_valid(rom_rsp_valid),
        .rom_rsp_col(rom_rsp_col),
        .rom_rsp_shift(rom_rsp_shift)
    );

    // Report an invalid lifting-size configuration.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            invalid_cfg_error <= 1'b0;
        else begin
            invalid_cfg_error <= 1'b0;

            if (start && !cfg_valid && !busy)
                invalid_cfg_error <= 1'b1;
        end
    end

    assign start_error = invalid_cfg_error | layer_start_error;

endmodule
