`timescale 1ns/1ps

module tb_v16_external_loader;

    reg clk = 0;
    always #5 clk = ~clk;

    reg rst_n = 0;
    reg start = 0;
    reg bg_select = 0;
    reg [9:0] zc = 0;

    reg [7:0] s_axis_tdata = 0;
    reg s_axis_tvalid = 0;
    wire s_axis_tready;
    reg s_axis_tlast = 0;

    wire llr_en_a, llr_we_a;
    wire [14:0] llr_addr_a;
    wire [7:0] llr_din_a, llr_dout_a;

    wire edge_en_a, edge_we_a;
    wire [17:0] edge_addr_a;
    wire [7:0] edge_din_a, edge_dout_a;

    wire llr_en_b = 1'b0;
    wire [14:0] llr_addr_b = 15'd0;
    wire [7:0] llr_dout_b;

    wire busy, load_done, clear_done;
    wire memory_ready, error, cfg_valid;
    wire [2:0] i_ls;
    wire [14:0] loaded_count;

    wire batch_busy, batch_done;
    wire mem_valid;
    wire [1:0] mem_phase;
    wire [7:0] mem_tx, mem_rx;
    wire mem_ack;

    ldpc_axi_stream_loader #(
        .EXTERNAL_MEMORY(1)
    ) LOADER (
        .clk(clk),
        .rst_n(rst_n),
        .memory_batch_done(batch_done),

        .start(start),
        .bg_select(bg_select),
        .zc(zc),

        .s_axis_tdata(s_axis_tdata),
        .s_axis_tvalid(s_axis_tvalid),
        .s_axis_tready(s_axis_tready),
        .s_axis_tlast(s_axis_tlast),

        .llr_en(llr_en_a),
        .llr_we(llr_we_a),
        .llr_addr(llr_addr_a),
        .llr_din(llr_din_a),

        .edge_en(edge_en_a),
        .edge_we(edge_we_a),
        .edge_addr(edge_addr_a),
        .edge_din(edge_din_a),

        .busy(busy),
        .load_done(load_done),
        .clear_done(clear_done),
        .memory_ready(memory_ready),
        .error(error),
        .cfg_valid(cfg_valid),
        .i_ls(i_ls),
        .loaded_count(loaded_count)
    );

    ldpc_external_memory_adapter ADAPTER (.*);

    // Off-chip memory model
    reg [7:0] llr_memory [0:26111];
    reg [7:0] edge_memory [0:196991];

    reg model_write;
    reg model_region;
    reg [17:0] model_addr;

    integer cycles = 0;
    integer transactions = 0;
    integer batches = 0;
    integer stalled_cycles = 0;

    // Introduce deterministic acknowledgement delays.
    assign mem_ack =
        rst_n && mem_valid && ((cycles % 3) != 0);

    assign mem_rx =
        (mem_valid && mem_phase == 2'd3 &&
         !model_write) ?
        (model_region ?
            edge_memory[model_addr] :
            llr_memory[model_addr]) : 8'd0;

    always @(posedge clk) begin
        if (!rst_n) begin
            cycles <= 0;
            model_write <= 0;
            model_region <= 0;
            model_addr <= 0;
            transactions <= 0;
            stalled_cycles <= 0;
        end else begin

            cycles <= cycles + 1;

            if (mem_valid && !mem_ack)
                stalled_cycles <= stalled_cycles + 1;

            if (mem_valid && mem_ack) begin
                case (mem_phase)

                    2'd0: begin
                        model_write <= mem_tx[7];
                        model_region <= mem_tx[6];
                        model_addr[17:16] <= mem_tx[1:0];
                    end

                    2'd1:
                        model_addr[15:8] <= mem_tx;

                    2'd2:
                        model_addr[7:0] <= mem_tx;

                    2'd3: begin

                        if ((!model_region &&
                             model_addr >= 26112) ||
                            (model_region &&
                             model_addr >= 196992))
                            $fatal(1, "ADDRESS OUT OF RANGE");

                        if (model_write) begin
                            if (model_region)
                                edge_memory[model_addr]
                                    <= mem_tx;
                            else
                                llr_memory[model_addr]
                                    <= mem_tx;
                        end

                        transactions <= transactions + 1;
                    end

                endcase
            end
        end
    end


    function automatic [7:0] data_pattern(
        input integer index
    );
        data_pattern = index * 29 + 7;
    endfunction

    task automatic start_frame(
        input bg,
        input [9:0] lifting_size
    );
        begin
            @(negedge clk);
            bg_select = bg;
            zc = lifting_size;
            start = 1;

            @(negedge clk);
            start = 0;

            if (busy !== 1'b1)
                $fatal(1, "LOADER DID NOT START");
        end
    endtask

    task automatic send_beat(
        input [7:0] data,
        input last
    );
        begin
            @(negedge clk);

            s_axis_tdata = data;
            s_axis_tvalid = 1;
            s_axis_tlast = last;

            do @(posedge clk);
            while (s_axis_tready !== 1'b1);

            @(negedge clk);
            s_axis_tvalid = 0;
            s_axis_tlast = 0;
        end
    endtask

    // Input must not be accepted before memory completion.
    always @(posedge clk) begin
        if (rst_n && s_axis_tvalid && s_axis_tready)
            if (!batch_done)
                $fatal(1, "PREMATURE AXI ACCEPTANCE");
    end

    task automatic valid_frame(
        input bg,
        input integer lifting_size
    );

        integer columns;
        integer first_edge;
        integer edges;
        integer words;
        integer i, j;
        integer address;
        integer before_count;
        integer expected_count;

        begin
            columns = bg ? 52 : 68;
            first_edge = bg ? 316 : 0;
            edges = bg ? 197 : 316;

            words = columns * lifting_size;

            expected_count =
                words + edges * lifting_size;

            before_count = transactions;

            // Initialize active edge memory to nonzero,
            // so the clear operation must actually work.
            for (i = 0; i < edges; i = i + 1)
                for (j = 0; j < lifting_size; j = j + 1)
                    edge_memory[
                        (first_edge+i)*384+j
                    ] = 8'hFF;

            // Locations outside active lifting size
            // must remain unchanged.
            llr_memory[lifting_size] = 8'hC7;
            edge_memory[
                first_edge*384+lifting_size
            ] = 8'hB7;

            start_frame(bg, lifting_size);

            for (i = 0; i < words; i = i + 1) begin

                send_beat(
                    data_pattern(i),
                    i == words-1
                );

                if (loaded_count !== i+1)
                    $fatal(1, "LOADED COUNT MISMATCH");
            end

            if (load_done !== 1'b1)
                $fatal(1, "MISSING LOAD DONE");

            while (memory_ready !== 1'b1)
                @(negedge clk);

            if (error)
                $fatal(1, "UNEXPECTED LOADER ERROR");

            // Verify each LLR address and data value.
            for (i = 0; i < words; i = i + 1) begin

                address =
                    (i/lifting_size)*384 +
                    i%lifting_size;

                if (llr_memory[address] !== data_pattern(i))
                    $fatal(
                        1, "LLR MISMATCH AT %0d", address
                    );
            end

            // Verify every active edge-message clear.
            for (i = 0; i < edges; i = i + 1)
                for (j = 0; j < lifting_size; j = j + 1)
                    if (edge_memory[
                        (first_edge+i)*384+j
                    ] !== 8'd0)
                        $fatal(1, "EDGE CLEAR FAILED");

            if (llr_memory[lifting_size] !== 8'hC7 ||
                edge_memory[
                    first_edge*384+lifting_size
                ] !== 8'hB7)
                $fatal(1, "INACTIVE ADDRESS CORRUPTED");

            if (transactions-before_count != expected_count)
                $fatal(1, "TRANSACTION COUNT MISMATCH");

            $display(
                "PASS: BG%0d Zc=%0d | LLR=%0d EDGE=%0d",
                bg+1, lifting_size,
                words, edges*lifting_size
            );
        end
    endtask

    integer before_error;
    integer i;

    initial begin

        repeat (5) @(negedge clk);
        rst_n = 1;

        valid_frame(0, 2);
        valid_frame(1, 3);

        // Premature TLAST rejection
        before_error = transactions;

        start_frame(0, 2);

        send_beat(8'h11, 0);
        send_beat(8'h22, 0);
        send_beat(8'h33, 1);

        if (error !== 1'b1 ||
            memory_ready !== 1'b0 ||
            busy !== 1'b0)
            $fatal(1, "EARLY TLAST NOT REJECTED");

        repeat (15) @(negedge clk);

        if (transactions-before_error != 3)
            $fatal(1, "EXTRA WRITES AFTER EARLY TLAST");

        $display("PASS: EARLY TLAST REJECTION");

        // Missing TLAST on the final expected beat
        before_error = transactions;

        start_frame(1, 2);

        for (i = 0; i < 104; i = i+1)
            send_beat(data_pattern(i), 0);

        if (error !== 1'b1 ||
            memory_ready !== 1'b0 ||
            busy !== 1'b0)
            $fatal(1, "MISSING TLAST NOT REJECTED");

        repeat (15) @(negedge clk);

        if (transactions-before_error != 104)
            $fatal(1, "EXTRA WRITES AFTER MISSING TLAST");

        $display("PASS: MISSING TLAST REJECTION");

        if (stalled_cycles == 0)
            $fatal(1, "MEMORY STALLS NOT EXERCISED");

        if (transactions != 1622)
            $fatal(1, "TOTAL TRANSACTION COUNT MISMATCH");

        $display("====================================");
        $display("TOTAL TRANSACTIONS: %0d", transactions);
        $display("ACK STALL CYCLES: %0d", stalled_cycles);
        $display("PASS: V16 EXTERNAL LOADER");
        $display("====================================");

        $finish;
    end

    initial begin
        #2000000;
        $fatal(1, "GLOBAL LOADER TEST TIMEOUT");
    end

endmodule
