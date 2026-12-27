module shared_graph_rom #(
    parameter COMPRESSED = 1
)(
    input wire bg,
    input wire [2:0] i_ls,
    input wire [9:0] zc,

    // Layer processor request
    input wire layer_req,
    input wire [5:0] layer_row,
    input wire layer_last,
    input wire [9:0] layer_addr,
    output wire layer_ready,
    output wire layer_valid,

    // Syndrome checker request
    input wire syndrome_req,
    input wire [5:0] syndrome_row,
    input wire syndrome_last,
    input wire [9:0] syndrome_addr,
    output wire syndrome_ready,
    output wire syndrome_valid,

    // Shared metadata response
    output wire [9:0] edge_addr,
    output wire [6:0] col,
    output wire [8:0] shift
);

wire req;
wire [5:0] row;
wire last;
wire [9:0] addr;
wire valid;

// Layer processor has priority
assign req = layer_req || syndrome_req;

assign row = layer_req ?
             layer_row : syndrome_row;

assign last = layer_req ?
              layer_last : syndrome_last;

assign addr = layer_req ?
              layer_addr : syndrome_addr;

assign layer_ready = 1'b1;
assign syndrome_ready = !layer_req;

assign layer_valid = layer_req && valid;

assign syndrome_valid =
    !layer_req && syndrome_req && valid;

generate

    if (COMPRESSED == 1) begin : OPTIMISED

        compressed_bg_rom ROM (
            .req_valid(req),
            .bg(bg),
            .row(row),
            .last(last),
            .logical_addr(addr),
            .i_ls(i_ls),
            .zc(zc),
            .valid(valid),
            .edge_addr(edge_addr),
            .col(col),
            .shift(shift)
        );

    end else begin : BASELINE

        wire rom_valid;
        wire [5:0] reference_row;
        wire [6:0] reference_col;
        wire [8:0] reference_shift;

        bg_rom ROM (
            .bg_select(bg),
            .edge_addr(addr),
            .i_ls(i_ls),
            .zc(zc),
            .edge_valid(rom_valid),
            .row_index(reference_row),
            .col_index(reference_col),
            .shift_value(reference_shift)
        );

        assign valid = req && rom_valid;
        assign edge_addr = addr;

        assign col =
            valid ? reference_col : 7'd0;

        assign shift =
            valid ? reference_shift : 9'd0;

    end

endgenerate

endmodule
