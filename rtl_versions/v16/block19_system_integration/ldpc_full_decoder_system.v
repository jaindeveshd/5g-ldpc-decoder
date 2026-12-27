`timescale 1ns/1ps

module ldpc_full_decoder_system #(
    parameter DATA_WIDTH = 8,
    parameter LLR_ADDR_WIDTH = 15,
    parameter EDGE_ADDR_WIDTH = 18,
    parameter ITER_WIDTH = 8,
    parameter EXTERNAL_MEMORY = 0
)(
    input wire clk,
    input wire rst_n,

    // Configuration and start
    input wire start,
    input wire bg_select,
    input wire [9:0] zc,
    input wire [ITER_WIDTH-1:0] max_iterations,

    // AXI4-Stream input
    input wire [DATA_WIDTH-1:0] s_axis_tdata,
    input wire s_axis_tvalid,
    output wire s_axis_tready,
    input wire s_axis_tlast,

    // Loader status
    output wire load_done,
    output wire clear_done,
    output wire memory_ready,
    output wire loader_error,
    output wire [14:0] loaded_count,

    // Decoder status
    output wire busy,
    output reg done,
    output reg decoder_success,
    output reg iteration_limit_reached,
    output reg error,

    output wire cfg_valid,
    output wire [2:0] i_ls,
    output wire [5:0] layer_index,
    output wire [ITER_WIDTH-1:0] iteration_count,

    // Processing status
    output wire layer_busy,
    output wire layer_done,
    output wire syndrome_busy,
    output wire syndrome_pass,

    // Verification-only LLR memory readback (Port B)
    input wire llr_readback_en,
    input wire [LLR_ADDR_WIDTH-1:0] llr_readback_addr,
    output wire [DATA_WIDTH-1:0] llr_readback_data,
    output wire llr_readback_done,

    output wire mem_valid,
    output wire [1:0] mem_phase,
    output wire [7:0] mem_tx,
    input wire [7:0] mem_rx,
    input wire mem_ack
);

    // ------------------------------------------------
    // Configuration registers
    // ------------------------------------------------

    reg bg_select_reg;
    reg [9:0] zc_reg;
    reg [ITER_WIDTH-1:0] max_iterations_reg;

    reg start_d;

    wire loader_start;
    wire iteration_start;

    assign loader_start =
        start && !start_d &&
        !loader_busy &&
        !decoder_phase &&
        !controller_busy &&
        !syndrome_busy;

    reg frame_cfg_valid;
    reg [2:0] frame_i_ls;

    assign iteration_start = loader_clear_done;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            start_d            <= 1'b0;
            bg_select_reg      <= 1'b0;
            zc_reg             <= 10'd0;
            frame_cfg_valid    <= 1'b0;
            frame_i_ls         <= 3'd0;
            max_iterations_reg <= {{(ITER_WIDTH-1){1'b0}},1'b1};
        end
        else begin
            start_d <= start;

            if (loader_start) begin
                bg_select_reg      <= bg_select;
                zc_reg             <= zc;
                frame_cfg_valid    <= loader_cfg_valid;
                frame_i_ls         <= loader_i_ls;
                max_iterations_reg <= max_iterations;
            end
        end
    end

    // ------------------------------------------------
    // Loader and memory ownership control
    // ------------------------------------------------

    wire loader_busy;
    wire loader_clear_done;
    wire loader_memory_ready;
    wire loader_load_done;
    wire loader_cfg_valid;
    wire [2:0] loader_i_ls;
    wire [14:0] loader_loaded_count;

    wire loader_llr_en;
    wire loader_llr_we;
    wire [LLR_ADDR_WIDTH-1:0] loader_llr_addr;
    wire signed [DATA_WIDTH-1:0] loader_llr_din;

    wire loader_edge_en;
    wire loader_edge_we;
    wire [EDGE_ADDR_WIDTH-1:0] loader_edge_addr;
    wire signed [DATA_WIDTH-1:0] loader_edge_din;

    reg loader_owner;
    reg decoder_phase;
    reg syndrome_owner;

    wire fatal_syndrome_error;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            loader_owner  <= 1'b0;
            decoder_phase <= 1'b0;
            syndrome_owner <= 1'b0;
        end
        else begin
            if (loader_start)
                loader_owner <= 1'b1;

            else if (loader_clear_done || loader_error)
                loader_owner <= 1'b0;

            if (loader_clear_done)
                decoder_phase <= 1'b1;

            if (controller_done || fatal_syndrome_error ||
                loader_error)
                decoder_phase <= 1'b0;

            if (syndrome_start)
                syndrome_owner <= 1'b1;

            if (syndrome_done || syndrome_error)
                syndrome_owner <= 1'b0;
        end
    end

    // ------------------------------------------------
    // Shared memory Port A signals
    // ------------------------------------------------

    reg memory_llr_en;
    reg memory_llr_we;
    reg [LLR_ADDR_WIDTH-1:0] memory_llr_addr;
    reg [DATA_WIDTH-1:0] memory_llr_din;

    reg memory_edge_en;
    reg memory_edge_we;
    reg [EDGE_ADDR_WIDTH-1:0] memory_edge_addr;
    reg [DATA_WIDTH-1:0] memory_edge_din;

    wire [DATA_WIDTH-1:0] memory_llr_dout;
    wire [DATA_WIDTH-1:0] memory_edge_dout;

    wire memory_llr_valid;
    wire memory_edge_valid;
    wire memory_batch_done;

    assign llr_readback_done = memory_batch_done;

    // ------------------------------------------------
    // Block 16: AXI Stream Loader
    // ------------------------------------------------

    ldpc_axi_stream_loader #(
        .DATA_WIDTH(DATA_WIDTH),
        .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
        .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH),
        .EXTERNAL_MEMORY(EXTERNAL_MEMORY)
    ) U_LOADER (
        .clk(clk),
        .rst_n(rst_n),
        .memory_batch_done(memory_batch_done),

        .start(loader_start),
        .bg_select(bg_select),
        .zc(zc),
	.i_ls(loader_i_ls),
        .s_axis_tdata(s_axis_tdata),
        .s_axis_tvalid(s_axis_tvalid),
        .s_axis_tready(s_axis_tready),
        .s_axis_tlast(s_axis_tlast),

        .llr_en(loader_llr_en),
        .llr_we(loader_llr_we),
        .llr_addr(loader_llr_addr),
        .llr_din(loader_llr_din),

        .edge_en(loader_edge_en),
        .edge_we(loader_edge_we),
        .edge_addr(loader_edge_addr),
        .edge_din(loader_edge_din),

        .busy(loader_busy),
        .load_done(loader_load_done),
        .clear_done(loader_clear_done),
        .memory_ready(loader_memory_ready),
        .error(loader_error),
        .cfg_valid(loader_cfg_valid),
        .loaded_count(loader_loaded_count)
    );

    // ------------------------------------------------
    // Block 19A: Iteration Controller
    // ------------------------------------------------

    wire controller_rst_n;

    assign controller_rst_n = rst_n && !fatal_syndrome_error;

    wire controller_busy;
    wire controller_done;
    wire controller_success;
    wire controller_limit;
    wire controller_error;

    wire layer_start;
    wire syndrome_start;

    wire syndrome_done;
    wire syndrome_error;

    wire layer_error;

    ldpc_iteration_controller #(
        .ITER_WIDTH(ITER_WIDTH)
    ) U_ITERATION_CONTROLLER (
        .clk(clk),
        .rst_n(controller_rst_n),

        .start(iteration_start),
        .bg_select(bg_select_reg),
        .max_iterations(max_iterations_reg),

        .layer_index(layer_index),
        .layer_start(layer_start),
        .layer_done(layer_done),
        .layer_error(layer_error),

        .syndrome_start(syndrome_start),
        .syndrome_done(syndrome_done),
        .syndrome_pass(syndrome_pass),

        .busy(controller_busy),
        .done(controller_done),
        .decoder_success(controller_success),
        .iteration_limit_reached(controller_limit),
        .error(controller_error),
        .iteration_count(iteration_count)
    );

    // ------------------------------------------------
    // Block 15: BG Layer Processor
    // ------------------------------------------------

    wire layer_start_error;
    wire layer_processor_error;

    wire layer_llr_en;
    wire layer_llr_we;
    wire [LLR_ADDR_WIDTH-1:0] layer_llr_addr;
    wire [DATA_WIDTH-1:0] layer_llr_din;

    wire layer_edge_en;
    wire layer_edge_we;
    wire [EDGE_ADDR_WIDTH-1:0] layer_edge_addr;
    wire [DATA_WIDTH-1:0] layer_edge_din;

    wire layer_cfg_valid;
    wire [2:0] layer_i_ls;


    // Shared V12A row-range decoder.

    wire shared_range_valid;
    wire [9:0] shared_range_first;
    wire [9:0] shared_range_last;

    wire syndrome_range_req;
    wire [5:0] syndrome_range_row;

    shared_row_range_decoder U_SHARED_ROW_RANGE (
        .bg_select(bg_select_reg),
        .layer_index(
            syndrome_range_req ?
            syndrome_range_row : layer_index
        ),
        .range_valid(shared_range_valid),
        .range_first(shared_range_first),
        .range_last(shared_range_last)
    );

`ifndef SYNTHESIS
    always @(posedge clk)
        if (rst_n && layer_start && syndrome_range_req)
            $fatal(1, "OVERLAPPING ROW RANGE REQUESTS");
`endif

    // Shared graph metadata ROM: V7A

    wire layer_rom_req;
    wire [5:0] layer_rom_row;
    wire layer_rom_last;
    wire [9:0] layer_rom_addr;
    wire layer_rom_rsp_valid;

    wire syndrome_rom_req;
    wire [5:0] syndrome_rom_row;
    wire syndrome_rom_last;
    wire [9:0] syndrome_rom_addr;
    wire syndrome_rom_rsp_valid;

    wire layer_rom_ready;
    wire syndrome_rom_ready;

    wire [9:0] shared_rom_addr;
    wire [6:0] shared_rom_col;
    wire [8:0] shared_rom_shift;

    shared_graph_rom #(
        .COMPRESSED(1)
    ) U_SHARED_GRAPH_ROM (

        .bg(bg_select_reg),
        .i_ls(layer_i_ls),
        .zc(zc_reg),

        .layer_req(layer_rom_req),
        .layer_row(layer_rom_row),
        .layer_last(layer_rom_last),
        .layer_addr(layer_rom_addr),
        .layer_ready(layer_rom_ready),
        .layer_valid(layer_rom_rsp_valid),

        .syndrome_req(syndrome_rom_req),
        .syndrome_row(syndrome_rom_row),
        .syndrome_last(syndrome_rom_last),
        .syndrome_addr(syndrome_rom_addr),
        .syndrome_ready(syndrome_rom_ready),
        .syndrome_valid(syndrome_rom_rsp_valid),

        .edge_addr(shared_rom_addr),
        .col(shared_rom_col),
        .shift(shared_rom_shift)
    );

    // V12B shared edge-address generator.

    wire [8:0] lifted_index;
    wire [8:0] syndrome_ag_lifted_index;

    wire [LLR_ADDR_WIDTH-1:0] shared_ag_llr_addr;
    wire [EDGE_ADDR_WIDTH-1:0] shared_ag_edge_addr;
    wire [8:0] shared_ag_source_index;
    wire shared_ag_valid;
    wire shared_ag_error;

    ldpc_edge_address_generator #(
        .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
        .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH),
        .INDEX_WIDTH(9)
    ) U_SHARED_ADDRESS_GENERATOR (

        .bg_select(bg_select_reg),
        .zc(zc_reg),

        .row_index(
            syndrome_owner ?
            syndrome_rom_row : layer_rom_row
        ),

        .col_index(shared_rom_col),
        .shift_value(shared_rom_shift),

        .current_edge_addr(
            syndrome_owner ?
            syndrome_rom_addr : layer_rom_addr
        ),

        .lifted_index(
            syndrome_owner ?
            syndrome_ag_lifted_index : lifted_index
        ),

        .llr_addr(shared_ag_llr_addr),
        .edge_addr(shared_ag_edge_addr),
        .source_index(shared_ag_source_index),
        .address_valid(shared_ag_valid),
        .address_error(shared_ag_error)
    );


`ifndef SYNTHESIS

    integer layer_rom_cycles = 0;
    integer syndrome_rom_cycles = 0;

    always @(posedge clk) begin

        if (rst_n) begin

            if (layer_rom_req && syndrome_rom_req)
                $fatal(1,
                    "Unexpected simultaneous ROM requests");

            if ((layer_rom_req || syndrome_rom_req)
                && layer_cfg_valid !== 1'b1)

                $fatal(1,
                    "ROM request with invalid configuration");

            if (layer_rom_req)
                layer_rom_cycles = layer_rom_cycles + 1;

            if (syndrome_rom_req)
                syndrome_rom_cycles = syndrome_rom_cycles + 1;

        end

    end

    final begin

        $display("SHARED ROM MONITOR:");
        $display("Layer request cycles: %0d", layer_rom_cycles);
        $display("Syndrome request cycles: %0d", syndrome_rom_cycles);

    end

`endif

    wire [4:0] layer_degree;


    ldpc_bg_layer_processor #(
        .DATA_WIDTH(DATA_WIDTH),
        .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
        .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH),
        .EXTERNAL_MEMORY(EXTERNAL_MEMORY)
    ) U_LAYER_PROCESSOR (
        .clk(clk),
        .rst_n(rst_n),
        .memory_batch_done(memory_batch_done),
        .start(layer_start),

        .bg_select(bg_select_reg),
        .layer_index(layer_index),
        .zc(zc_reg),

        .llr_en(layer_llr_en),
        .llr_we(layer_llr_we),
        .llr_addr(layer_llr_addr),
        .llr_din(layer_llr_din),
        .llr_dout(memory_llr_dout),

        .edge_mem_en(layer_edge_en),
        .edge_mem_we(layer_edge_we),
        .edge_mem_addr(layer_edge_addr),
        .edge_mem_din(layer_edge_din),
        .edge_mem_dout(memory_edge_dout),

        .cfg_valid(layer_cfg_valid),
        .i_ls(layer_i_ls),
        .start_error(layer_start_error),

        .busy(layer_busy),
        .layer_done(layer_done),
        .error(layer_processor_error),

        .degree(layer_degree),
        .lifted_index(lifted_index),
        .range_valid(shared_range_valid),
        .range_first(shared_range_first),
        .range_last(shared_range_last),
        .shared_ag_llr_addr(shared_ag_llr_addr),
        .shared_ag_edge_addr(shared_ag_edge_addr),
        .shared_ag_source_index(shared_ag_source_index),
        .shared_ag_valid(shared_ag_valid),
        .shared_ag_error(shared_ag_error),
        .frame_cfg_valid(frame_cfg_valid),
        .frame_i_ls(frame_i_ls),
        .rom_req(layer_rom_req),
        .rom_row(layer_rom_row),
        .rom_last(layer_rom_last),
        .rom_addr(layer_rom_addr),
        .rom_rsp_valid(layer_rom_rsp_valid),
        .rom_rsp_col(shared_rom_col),
        .rom_rsp_shift(shared_rom_shift)
    );

    assign layer_error =
        layer_start_error || layer_processor_error;

    // ------------------------------------------------
    // Block 19B: Syndrome Checker
    // ------------------------------------------------

    wire syndrome_llr_en;
    wire syndrome_llr_we;
    wire [14:0] syndrome_llr_addr;

    ldpc_syndrome_checker #(
        .EXTERNAL_MEMORY(EXTERNAL_MEMORY)
    ) U_SYNDROME_CHECKER (
        .clk(clk),
        .rst_n(rst_n),
        .memory_batch_done(memory_batch_done),

        .start(syndrome_start),
        .bg_select(bg_select_reg),
        .zc(zc_reg),

        .llr_en(syndrome_llr_en),
        .llr_we(syndrome_llr_we),
        .llr_addr(syndrome_llr_addr),
        .llr_dout(memory_llr_dout),

        .busy(syndrome_busy),
        .done(syndrome_done),
        .syndrome_pass(syndrome_pass),
        .error(syndrome_error),
        .range_valid(shared_range_valid),
        .range_first(shared_range_first),
        .range_last(shared_range_last),
        .range_lookup_req(syndrome_range_req),
        .range_lookup_row(syndrome_range_row),
        .shared_ag_llr_addr(shared_ag_llr_addr),
        .shared_ag_edge_addr(shared_ag_edge_addr),
        .shared_ag_source_index(shared_ag_source_index),
        .shared_ag_valid(shared_ag_valid),
        .shared_ag_error(shared_ag_error),
        .shared_ag_lifted_index(syndrome_ag_lifted_index),
        .frame_cfg_valid(frame_cfg_valid),
        .frame_i_ls(frame_i_ls),
        .rom_req(syndrome_rom_req),
        .rom_row(syndrome_rom_row),
        .rom_last(syndrome_rom_last),
        .rom_addr(syndrome_rom_addr),
        .rom_rsp_valid(syndrome_rom_rsp_valid),
        .rom_rsp_col(shared_rom_col),
        .rom_rsp_shift(shared_rom_shift)
    );

    // Syndrome errors are fatal. Resetting the iteration
    // controller prevents an erroneous retry or false success.
    reg fatal_syndrome_error_reg;

    assign fatal_syndrome_error = fatal_syndrome_error_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            fatal_syndrome_error_reg <= 1'b0;
        else if (syndrome_error)
            fatal_syndrome_error_reg <= 1'b1;
    end

    // ------------------------------------------------
    // Three-way memory arbitration
    // ------------------------------------------------

    always @* begin
        memory_llr_en   = 1'b0;
        memory_llr_we   = 1'b0;
        memory_llr_addr = {LLR_ADDR_WIDTH{1'b0}};
        memory_llr_din  = {DATA_WIDTH{1'b0}};

        memory_edge_en   = 1'b0;
        memory_edge_we   = 1'b0;
        memory_edge_addr = {EDGE_ADDR_WIDTH{1'b0}};
        memory_edge_din  = {DATA_WIDTH{1'b0}};

        // Priority: loader, syndrome checker, layer processor.
        if (loader_owner) begin
            memory_llr_en   = loader_llr_en;
            memory_llr_we   = loader_llr_we;
            memory_llr_addr = loader_llr_addr;
            memory_llr_din  = loader_llr_din;

            memory_edge_en   = loader_edge_en;
            memory_edge_we   = loader_edge_we;
            memory_edge_addr = loader_edge_addr;
            memory_edge_din  = loader_edge_din;
        end
        else if (syndrome_owner) begin
            memory_llr_en   = syndrome_llr_en;
            memory_llr_we   = syndrome_llr_we;
            memory_llr_addr = syndrome_llr_addr;
        end
        else if (decoder_phase) begin
            memory_llr_en   = layer_llr_en;
            memory_llr_we   = layer_llr_we;
            memory_llr_addr = layer_llr_addr;
            memory_llr_din  = layer_llr_din;

            memory_edge_en   = layer_edge_en;
            memory_edge_we   = layer_edge_we;
            memory_edge_addr = layer_edge_addr;
            memory_edge_din  = layer_edge_din;
        end
    end

    // ------------------------------------------------
    // Block 17: Shared Banked Dual-Port Memory
    // ------------------------------------------------


    generate
        if (EXTERNAL_MEMORY) begin : G_EXTERNAL_MEMORY

            ldpc_external_memory_adapter U_ADAPTER (
                .clk(clk),
                .rst_n(rst_n),

                .llr_en_a(memory_llr_en),
                .llr_we_a(memory_llr_we),
                .llr_addr_a(memory_llr_addr),
                .llr_din_a(memory_llr_din),
                .llr_dout_a(memory_llr_dout),

                .edge_en_a(memory_edge_en),
                .edge_we_a(memory_edge_we),
                .edge_addr_a(memory_edge_addr),
                .edge_din_a(memory_edge_din),
                .edge_dout_a(memory_edge_dout),

                .llr_en_b(llr_readback_en),
                .llr_addr_b(llr_readback_addr),
                .llr_dout_b(llr_readback_data),

                .batch_busy(),
                .batch_done(memory_batch_done),

                .mem_valid(mem_valid),
                .mem_phase(mem_phase),
                .mem_tx(mem_tx),
                .mem_rx(mem_rx),
                .mem_ack(mem_ack)
            );

            assign memory_llr_valid =
                (memory_llr_addr < 26112);

            assign memory_edge_valid =
                (memory_edge_addr < 196992);

        end else begin : G_LEGACY_MEMORY

            assign memory_batch_done = 1'b1;

            assign mem_valid = 1'b0;
            assign mem_phase = 2'd0;
            assign mem_tx = 8'd0;

    ldpc_banked_message_memory #(
        .DATA_WIDTH(DATA_WIDTH),
        .LLR_DEPTH(26112),
        .LLR_ADDR_WIDTH(LLR_ADDR_WIDTH),
        .EDGE_DEPTH(196992),
        .EDGE_ADDR_WIDTH(EDGE_ADDR_WIDTH),
        .BANKS(8),
        .BANK_BITS(3)
    ) U_SHARED_MEMORY (
        .clk(clk),
        .rst_n(rst_n),

        // LLR Port A
        .llr_en_a(memory_llr_en),
        .llr_we_a(memory_llr_we),
        .llr_addr_a(memory_llr_addr),
        .llr_din_a(memory_llr_din),
        .llr_dout_a(memory_llr_dout),
        .llr_valid_a(memory_llr_valid),

        // LLR Port B: verification readback only (read-only)
        .llr_en_b(llr_readback_en),
        .llr_we_b(1'b0),
        .llr_addr_b(llr_readback_addr),
        .llr_din_b({DATA_WIDTH{1'b0}}),
        .llr_dout_b(llr_readback_data),
        .llr_valid_b(),

        // Edge Port A
        .edge_en_a(memory_edge_en),
        .edge_we_a(memory_edge_we),
        .edge_addr_a(memory_edge_addr),
        .edge_din_a(memory_edge_din),
        .edge_dout_a(memory_edge_dout),
        .edge_valid_a(memory_edge_valid),

        // Edge Port B reserved
        .edge_en_b(1'b0),
        .edge_we_b(1'b0),
        .edge_addr_b({EDGE_ADDR_WIDTH{1'b0}}),
        .edge_din_b({DATA_WIDTH{1'b0}}),
        .edge_dout_b(),
        .edge_valid_b()
    );
        end
    endgenerate


    // ------------------------------------------------
    // Configuration and status outputs
    // ------------------------------------------------

    assign cfg_valid = loader_cfg_valid;
    assign i_ls = loader_i_ls;

    assign loaded_count = loader_loaded_count;
    assign load_done = loader_load_done;
    assign clear_done = loader_clear_done;
    assign memory_ready = loader_memory_ready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            done                    <= 1'b0;
            decoder_success         <= 1'b0;
            iteration_limit_reached <= 1'b0;
            error                   <= 1'b0;
        end
        else if (loader_start) begin
            done                    <= 1'b0;
            decoder_success         <= 1'b0;
            iteration_limit_reached <= 1'b0;
            error                   <= 1'b0;
        end
        else begin
            if (loader_error || layer_error ||
                controller_error || syndrome_error)
                error <= 1'b1;

            if (loader_error || fatal_syndrome_error)
                done <= 1'b1;

            if (controller_done) begin
                done <= 1'b1;
                decoder_success <= controller_success;
                iteration_limit_reached <= controller_limit;
            end
        end
    end

    assign busy =
        loader_busy ||
        controller_busy ||
        layer_busy ||
        syndrome_busy ||
        decoder_phase;

endmodule
