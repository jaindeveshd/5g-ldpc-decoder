
`timescale 1ns/1ps

// AXI4-Stream codeword loader.
// Memory is external and shared with the decoder.
module ldpc_axi_stream_loader #(
    parameter DATA_WIDTH = 8,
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

    // AXI4-Stream input
    input wire [DATA_WIDTH-1:0] s_axis_tdata,
    input wire s_axis_tvalid,
    output wire s_axis_tready,
    input wire s_axis_tlast,

    // Shared LLR memory Port A
    output wire llr_en,
    output wire llr_we,
    output wire [LLR_ADDR_WIDTH-1:0] llr_addr,
    output wire signed [DATA_WIDTH-1:0] llr_din,

    // Shared edge-message memory Port A
    output wire edge_en,
    output wire edge_we,
    output wire [EDGE_ADDR_WIDTH-1:0] edge_addr,
    output wire signed [DATA_WIDTH-1:0] edge_din,

    // Status
    output reg busy,
    output reg load_done,
    output reg clear_done,
    output reg memory_ready,
    output reg error,
    output wire cfg_valid,
	output wire [2:0] i_ls,
    output reg [14:0] loaded_count
);

    localparam IDLE  = 2'd0;
    localparam LOAD  = 2'd1;
    localparam CLEAR = 2'd2;

    reg [1:0] state;
    reg bg_reg;
    reg [9:0] zc_reg;

    reg [9:0] block_index;
    reg [8:0] lift_pos;

    wire [9:0] edge_first =
        bg_reg ? 10'd316 : 10'd0;

    wire [9:0] edge_last =
        bg_reg ? 10'd512 : 10'd315;

    wire [6:0] num_columns;
    wire final_beat;

    wire [17:0] shared_address_calc =
        ({8'd0, block_index} * 18'd384) +
        {9'd0, lift_pos};

    lifting_size_decoder LS_DECODER (
        .zc(zc),
        .i_ls(i_ls),
        .valid(cfg_valid)
    );

    assign num_columns = bg_reg ? 7'd52 : 7'd68;

    // LLR address = column * 384 + lifted position.


    assign llr_addr = shared_address_calc[LLR_ADDR_WIDTH-1:0];
    assign llr_din  = s_axis_tdata;

    wire memory_step =
        !EXTERNAL_MEMORY || memory_batch_done;

    assign s_axis_tready =
        (state == LOAD) && memory_step;

    // Write only on an accepted AXI transfer.
    assign llr_en =
        (state == LOAD) && s_axis_tvalid;

    assign llr_we = llr_en;

    assign final_beat =
        (block_index == num_columns - 1'b1) &&
        (lift_pos == zc_reg - 1'b1);

    // Edge address = global edge index * 384 + lifted position.


    assign edge_addr = shared_address_calc[EDGE_ADDR_WIDTH-1:0];

    assign edge_en = (state == CLEAR);
    assign edge_we = (state == CLEAR);
    assign edge_din = {DATA_WIDTH{1'b0}};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= IDLE;
            bg_reg         <= 1'b0;
            zc_reg         <= 10'd0;

            block_index   <= 7'd0;
            lift_pos   <= 9'd0;



            loaded_count   <= 15'd0;

            busy           <= 1'b0;
            load_done      <= 1'b0;
            clear_done     <= 1'b0;
            memory_ready   <= 1'b0;
            error          <= 1'b0;
        end
        else begin
            load_done  <= 1'b0;
            clear_done <= 1'b0;

            case (state)

                IDLE: begin
                    busy <= 1'b0;

                    if (start) begin
                        error        <= 1'b0;
                        memory_ready <= 1'b0;
                        loaded_count <= 15'd0;

                        if (cfg_valid) begin
                            bg_reg       <= bg_select;
                            zc_reg       <= zc;

                            block_index <= 7'd0;
                            lift_pos <= 9'd0;



                            busy  <= 1'b1;
                            state <= LOAD;
                        end
                        else begin
                            error        <= 1'b1;
                            memory_ready <= 1'b0;
                        end
                    end
                end

                LOAD: begin
                    busy <= 1'b1;

                    if (s_axis_tvalid && s_axis_tready) begin
                        loaded_count <= loaded_count + 1'b1;

                        // TLAST must coincide with the expected
                        // final LLR of the selected base graph.
                        if (s_axis_tlast != final_beat) begin
                            error        <= 1'b1;
                            busy         <= 1'b0;
                            memory_ready <= 1'b0;
                            state        <= IDLE;
                        end
                        else if (final_beat) begin
                            load_done <= 1'b1;

                            block_index <= edge_first;
                            lift_pos <= 9'd0;

                            state <= CLEAR;
                        end
                        else begin
                            if (lift_pos == zc_reg - 1'b1) begin
                                lift_pos <= 9'd0;
                                block_index <= block_index + 1'b1;
                            end
                            else begin
                                lift_pos <= lift_pos + 1'b1;
                            end
                        end
                    end
                end

                CLEAR: begin
                    busy <= 1'b1;

                    // Advance only after memory completion.
                    if (memory_step) begin

                        if (lift_pos == zc_reg - 1'b1) begin
                            lift_pos <= 9'd0;

                            if (block_index == edge_last) begin
                                clear_done <= 1'b1;
                                memory_ready <= 1'b1;
                                busy <= 1'b0;
                                state <= IDLE;
                            end
                            else begin
                                block_index <= block_index + 1'b1;
                            end
                        end
                        else begin
                            lift_pos <= lift_pos + 1'b1;
                        end

                    end
                end

                default: begin
                    state        <= IDLE;
                    busy         <= 1'b0;
                    error        <= 1'b1;
                    memory_ready <= 1'b0;
                end

            endcase
        end
    end


`ifndef SYNTHESIS

wire ref_ready;
wire ref_llr_en, ref_llr_we;
wire ref_edge_en, ref_edge_we;

wire [LLR_ADDR_WIDTH-1:0] ref_llr_addr;
wire [EDGE_ADDR_WIDTH-1:0] ref_edge_addr;

wire [DATA_WIDTH-1:0] ref_llr_din;
wire [DATA_WIDTH-1:0] ref_edge_din;

wire ref_busy, ref_load_done, ref_clear_done;
wire ref_memory_ready, ref_error, ref_cfg_valid;
wire [2:0] ref_i_ls;
wire [14:0] ref_loaded_count;

integer load_checks = 0;
integer clear_checks = 0;

ldpc_axi_stream_loader_reference #(
    .DATA_WIDTH(DATA_WIDTH),
    .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
    .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH)
) U_LOADER_REFERENCE (
    .clk(clk),
    .rst_n(rst_n),
    .start(start),
    .bg_select(bg_select),
    .zc(zc),

    .s_axis_tdata(s_axis_tdata),
    .s_axis_tvalid(s_axis_tvalid),
    .s_axis_tready(ref_ready),
    .s_axis_tlast(s_axis_tlast),

    .llr_en(ref_llr_en),
    .llr_we(ref_llr_we),
    .llr_addr(ref_llr_addr),
    .llr_din(ref_llr_din),

    .edge_en(ref_edge_en),
    .edge_we(ref_edge_we),
    .edge_addr(ref_edge_addr),
    .edge_din(ref_edge_din),

    .busy(ref_busy),
    .load_done(ref_load_done),
    .clear_done(ref_clear_done),
    .memory_ready(ref_memory_ready),
    .error(ref_error),
    .cfg_valid(ref_cfg_valid),
    .i_ls(ref_i_ls),
    .loaded_count(ref_loaded_count)
);

always @(posedge clk) begin

    if (rst_n && !EXTERNAL_MEMORY) begin

        if ({s_axis_tready, llr_en, llr_we,
             edge_en, edge_we, busy, load_done,
             clear_done, memory_ready, error,
             cfg_valid, i_ls, loaded_count} !==
            {ref_ready, ref_llr_en, ref_llr_we,
             ref_edge_en, ref_edge_we, ref_busy,
             ref_load_done, ref_clear_done,
             ref_memory_ready, ref_error,
             ref_cfg_valid, ref_i_ls, ref_loaded_count})

            $fatal(1, "V14 LOADER CONTROL MISMATCH");

        if (llr_en) begin

            if ({llr_addr, llr_din} !==
                {ref_llr_addr, ref_llr_din})

                $fatal(1, "V14 LLR LOAD MISMATCH");

            load_checks = load_checks + 1;

        end

        if (edge_en) begin

            if ({edge_addr, edge_din} !==
                {ref_edge_addr, ref_edge_din})

                $fatal(1, "V14 EDGE CLEAR MISMATCH");

            clear_checks = clear_checks + 1;

        end
    end
end

final begin
    $display("V14 LOADER REFERENCE MONITOR:");
    $display("LLR write checks: %0d", load_checks);
    $display("Edge clear checks: %0d", clear_checks);
end

`endif

endmodule

`ifndef SYNTHESIS

`timescale 1ns/1ps

// AXI4-Stream codeword loader.
// Memory is external and shared with the decoder.
module ldpc_axi_stream_loader_reference #(
    parameter DATA_WIDTH = 8,
    parameter LLR_ADDR_WIDTH = 15,
    parameter EDGE_ADDR_WIDTH = 18
)(
    input wire clk,
    input wire rst_n,

    input wire start,
    input wire bg_select,
    input wire [9:0] zc,

    // AXI4-Stream input
    input wire [DATA_WIDTH-1:0] s_axis_tdata,
    input wire s_axis_tvalid,
    output wire s_axis_tready,
    input wire s_axis_tlast,

    // Shared LLR memory Port A
    output wire llr_en,
    output wire llr_we,
    output wire [LLR_ADDR_WIDTH-1:0] llr_addr,
    output wire signed [DATA_WIDTH-1:0] llr_din,

    // Shared edge-message memory Port A
    output wire edge_en,
    output wire edge_we,
    output wire [EDGE_ADDR_WIDTH-1:0] edge_addr,
    output wire signed [DATA_WIDTH-1:0] edge_din,

    // Status
    output reg busy,
    output reg load_done,
    output reg clear_done,
    output reg memory_ready,
    output reg error,
    output wire cfg_valid,
	output wire [2:0] i_ls,
    output reg [14:0] loaded_count
);

    localparam IDLE  = 2'd0;
    localparam LOAD  = 2'd1;
    localparam CLEAR = 2'd2;

    reg [1:0] state;
    reg bg_reg;
    reg [9:0] zc_reg;

    reg [6:0] column_count;
    reg [8:0] lifted_count;

    // Ten bits required to represent edge index 512.
    reg [9:0] clear_edge;
    reg [8:0] clear_lift;

    reg [9:0] edge_first_reg;
    reg [9:0] edge_last_reg;

    wire [6:0] num_columns;
    wire final_beat;

    wire [16:0] llr_address_calc;
    wire [17:0] edge_address_calc;

    lifting_size_decoder LS_DECODER (
        .zc(zc),
        .i_ls(i_ls),
        .valid(cfg_valid)
    );

    assign num_columns = bg_reg ? 7'd52 : 7'd68;

    // LLR address = column * 384 + lifted position.
    assign llr_address_calc =
        (column_count * 17'd384) + lifted_count;

    assign llr_addr = llr_address_calc[LLR_ADDR_WIDTH-1:0];
    assign llr_din  = s_axis_tdata;

    assign s_axis_tready = (state == LOAD);

    // Write only on an accepted AXI transfer.
    assign llr_en = (state == LOAD) &&
                    s_axis_tvalid &&
                    s_axis_tready;

    assign llr_we = llr_en;

    assign final_beat =
        (column_count == num_columns - 1'b1) &&
        (lifted_count == zc_reg - 1'b1);

    // Edge address = global edge index * 384 + lifted position.
    assign edge_address_calc =
        ({8'd0, clear_edge} * 18'd384) +
        {9'd0, clear_lift};

    assign edge_addr = edge_address_calc[EDGE_ADDR_WIDTH-1:0];

    assign edge_en = (state == CLEAR);
    assign edge_we = (state == CLEAR);
    assign edge_din = {DATA_WIDTH{1'b0}};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= IDLE;
            bg_reg         <= 1'b0;
            zc_reg         <= 10'd0;

            column_count   <= 7'd0;
            lifted_count   <= 9'd0;

            clear_edge     <= 10'd0;
            clear_lift     <= 9'd0;

            edge_first_reg <= 10'd0;
            edge_last_reg  <= 10'd0;

            loaded_count   <= 15'd0;

            busy           <= 1'b0;
            load_done      <= 1'b0;
            clear_done     <= 1'b0;
            memory_ready   <= 1'b0;
            error          <= 1'b0;
        end
        else begin
            load_done  <= 1'b0;
            clear_done <= 1'b0;

            case (state)

                IDLE: begin
                    busy <= 1'b0;

                    if (start) begin
                        error        <= 1'b0;
                        memory_ready <= 1'b0;
                        loaded_count <= 15'd0;

                        if (cfg_valid) begin
                            bg_reg       <= bg_select;
                            zc_reg       <= zc;

                            column_count <= 7'd0;
                            lifted_count <= 9'd0;

                            if (bg_select == 1'b0) begin
                                // BG1 edge range: 0-315.
                                edge_first_reg <= 10'd0;
                                edge_last_reg  <= 10'd315;
                                clear_edge     <= 10'd0;
                            end
                            else begin
                                // BG2 edge range: 316-512.
                                edge_first_reg <= 10'd316;
                                edge_last_reg  <= 10'd512;
                                clear_edge     <= 10'd316;
                            end

                            clear_lift <= 9'd0;

                            busy  <= 1'b1;
                            state <= LOAD;
                        end
                        else begin
                            error        <= 1'b1;
                            memory_ready <= 1'b0;
                        end
                    end
                end

                LOAD: begin
                    busy <= 1'b1;

                    if (s_axis_tvalid && s_axis_tready) begin
                        loaded_count <= loaded_count + 1'b1;

                        // TLAST must coincide with the expected
                        // final LLR of the selected base graph.
                        if (s_axis_tlast != final_beat) begin
                            error        <= 1'b1;
                            busy         <= 1'b0;
                            memory_ready <= 1'b0;
                            state        <= IDLE;
                        end
                        else if (final_beat) begin
                            load_done <= 1'b1;

                            clear_edge <= edge_first_reg;
                            clear_lift <= 9'd0;

                            state <= CLEAR;
                        end
                        else begin
                            if (lifted_count == zc_reg - 1'b1) begin
                                lifted_count <= 9'd0;
                                column_count <= column_count + 1'b1;
                            end
                            else begin
                                lifted_count <= lifted_count + 1'b1;
                            end
                        end
                    end
                end

                CLEAR: begin
                    busy <= 1'b1;

                    // Clear one edge-memory location per clock.
                    if (clear_lift == zc_reg - 1'b1) begin
                        clear_lift <= 9'd0;

                        if (clear_edge == edge_last_reg) begin
                            clear_done   <= 1'b1;
                            memory_ready <= 1'b1;
                            busy         <= 1'b0;
                            state        <= IDLE;
                        end
                        else begin
                            clear_edge <= clear_edge + 1'b1;
                        end
                    end
                    else begin
                        clear_lift <= clear_lift + 1'b1;
                    end
                end

                default: begin
                    state        <= IDLE;
                    busy         <= 1'b0;
                    error        <= 1'b1;
                    memory_ready <= 1'b0;
                end

            endcase
        end
    end

endmodule

`endif
