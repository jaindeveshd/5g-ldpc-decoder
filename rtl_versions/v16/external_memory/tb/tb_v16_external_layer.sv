`timescale 1ns/1ps

module tb_v16_external_layer;

    reg clk = 0;
    always #5 clk = ~clk;

    reg rst_n = 0;
    reg start = 0;
    reg bg_select = 0;
    reg [9:0] zc = 2;

    reg edge_valid = 0;
    wire edge_ready;
    reg edge_last = 0;

    reg [5:0] row_index = 0;
    reg [6:0] col_index = 0;
    reg [8:0] shift_value = 0;
    reg [9:0] current_edge_addr = 0;

    wire llr_en_a, llr_we_a;
    wire [14:0] llr_addr_a;
    wire [7:0] llr_din_a, llr_dout_a;

    wire edge_en_a, edge_we_a;
    wire [17:0] edge_addr_a;
    wire [7:0] edge_din_a, edge_dout_a;

    wire llr_en_b = 0;
    wire [14:0] llr_addr_b = 0;
    wire [7:0] llr_dout_b;

    wire busy, layer_done, error;

    wire [4:0] degree;
    wire [8:0] lifted_index;

    wire replay_req;
    wire [5:0] replay_row;
    wire replay_last;
    wire [9:0] replay_addr;

    wire replay_rsp_valid = replay_req;

    wire [6:0] replay_rsp_col =
        replay_addr - (bg_select ? 316 : 0);

    wire [8:0] replay_rsp_shift =
        replay_rsp_col % zc;

    wire [14:0] shared_ag_llr_addr;
    wire [17:0] shared_ag_edge_addr;
    wire [8:0] shared_ag_source_index;
    wire shared_ag_valid, shared_ag_error;

    wire batch_busy, batch_done;

    wire mem_valid;
    wire [1:0] mem_phase;
    wire [7:0] mem_tx, mem_rx;
    wire mem_ack;

    ldpc_layer_processing_wrapper #(
        .EXTERNAL_MEMORY(1)
    ) LAYER (
        .clk(clk),
        .rst_n(rst_n),
        .memory_batch_done(batch_done),
        .start(start),
        .bg_select(bg_select),
        .zc(zc),

        .edge_valid(edge_valid),
        .edge_ready(edge_ready),
        .edge_last(edge_last),
        .row_index(row_index),
        .col_index(col_index),
        .shift_value(shift_value),
        .current_edge_addr(current_edge_addr),

        .llr_en(llr_en_a),
        .llr_we(llr_we_a),
        .llr_addr(llr_addr_a),
        .llr_din(llr_din_a),
        .llr_dout(llr_dout_a),

        .edge_mem_en(edge_en_a),
        .edge_mem_we(edge_we_a),
        .edge_mem_addr(edge_addr_a),
        .edge_mem_din(edge_din_a),
        .edge_mem_dout(edge_dout_a),

        .replay_req(replay_req),
        .replay_row(replay_row),
        .replay_last(replay_last),
        .replay_addr(replay_addr),
        .replay_rsp_valid(replay_rsp_valid),
        .replay_rsp_col(replay_rsp_col),
        .replay_rsp_shift(replay_rsp_shift),

        .busy(busy),
        .layer_done(layer_done),
        .error(error),
        .degree(degree),
        .lifted_index(lifted_index),

        .shared_ag_llr_addr(shared_ag_llr_addr),
        .shared_ag_edge_addr(shared_ag_edge_addr),
        .shared_ag_source_index(
            shared_ag_source_index
        ),
        .shared_ag_valid(shared_ag_valid),
        .shared_ag_error(shared_ag_error)
    );

    ldpc_edge_address_generator AG (
        .bg_select(bg_select),
        .row_index(replay_row),
        .col_index(replay_rsp_col),
        .shift_value(replay_rsp_shift),
        .current_edge_addr(replay_addr),
        .zc(zc),
        .lifted_index(lifted_index),

        .llr_addr(shared_ag_llr_addr),
        .edge_addr(shared_ag_edge_addr),
        .source_index(shared_ag_source_index),
        .address_valid(shared_ag_valid),
        .address_error(shared_ag_error)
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


    integer q [0:2];
    integer expected_l [0:8];
    integer expected_r [0:8];

    integer l_address [0:8];
    integer r_address [0:8];

    function automatic integer sat(input integer x);
        if (x > 127)
            sat = 127;
        else if (x < -128)
            sat = -128;
        else
            sat = x;
    endfunction

    function automatic integer magnitude(
        input integer x
    );
        magnitude = (x < 0) ? -x : x;
    endfunction

    task automatic test_layer(
        input bg,
        input integer lifting_size
    );

        integer p, i, j, k;
        integer base;
        integer low;
        integer old_l, old_r;
        integer new_r;
        integer sign_bit;
        integer before_count;

        begin
            @(negedge clk);

            bg_select = bg;
            zc = lifting_size;
            base = bg ? 316 : 0;
            before_count = transactions;

            // Prepare inputs and independent
            // mathematical Min-Sum reference.
            for (p = 0; p < lifting_size; p = p+1)
            begin

                for (i = 0; i < 3; i = i+1) begin

                    if (p == 0) begin
                        case (i)
                            0: begin
                                old_l = -128;
                                old_r = 127;
                            end
                            1: begin
                                old_l = 127;
                                old_r = -128;
                            end
                            2: begin
                                old_l = -30;
                                old_r = 5;
                            end
                        endcase
                    end else if (p == 1) begin
                        case (i)
                            0: begin
                                old_l = 20;
                                old_r = 7;
                            end
                            1: begin
                                old_l = -18;
                                old_r = -5;
                            end
                            2: begin
                                old_l = 0;
                                old_r = 0;
                            end
                        endcase
                    end else begin
                        old_l = -128;
                        old_r = 0;
                    end

                    k = p*3+i;

                    l_address[k] =
                        i*384 +
                        ((p+(i%lifting_size))
                        %lifting_size);

                    r_address[k] =
                        (base+i)*384+p;

                    llr_memory[l_address[k]] = old_l;
                    edge_memory[r_address[k]] = old_r;

                    q[i] = sat(old_l-old_r);
                end

                for (i = 0; i < 3; i = i+1) begin

                    low = 255;
                    sign_bit = 0;

                    for (j = 0; j < 3; j = j+1)
                        if (j != i) begin

                            if (magnitude(q[j]) < low)
                                low = magnitude(q[j]);

                            sign_bit =
                                sign_bit ^ (q[j] < 0);
                        end

                    new_r =
                        sat(sign_bit ? -low : low);

                    expected_r[p*3+i] = new_r;

                    expected_l[p*3+i] =
                        sat(q[i]+new_r);
                end
            end

            // Start layer
            start = 1;

            @(negedge clk);
            start = 0;

            // Deliver three consecutive metadata edges
            for (i = 0; i < 3; i = i+1) begin

                edge_valid = 1;
                edge_last = (i == 2);
                col_index = i;
                shift_value = i % lifting_size;
                current_edge_addr = base+i;

                do @(posedge clk);
                while (edge_ready !== 1'b1);

                @(negedge clk);
            end

            edge_valid = 0;
            edge_last = 0;

            while (layer_done !== 1'b1) begin
                @(negedge clk);

                if (error)
                    $fatal(1, "LAYER PROCESSOR ERROR");
            end

            // Compare updated external memory contents.
            for (k = 0; k < 3*lifting_size; k = k+1)
            begin

                if (llr_memory[l_address[k]]
                    !== expected_l[k][7:0])
                    $fatal(
                        1, "LLR RESULT MISMATCH K=%0d", k
                    );

                if (edge_memory[r_address[k]]
                    !== expected_r[k][7:0])
                    $fatal(
                        1, "EDGE RESULT MISMATCH K=%0d", k
                    );
            end

            // Two initial reads, two reload reads
            // and two writes per lifted edge.
            if (transactions-before_count
                != 6*3*lifting_size)
                $fatal(1, "TRANSACTION COUNT MISMATCH");

            $display(
                "PASS: BG%0d Zc=%0d DEGREE=3 TXN=%0d",
                bg+1, lifting_size,
                transactions-before_count
            );

        end
    endtask

    initial begin

        repeat (5) @(negedge clk);
        rst_n = 1;

        test_layer(0, 2);
        test_layer(1, 3);

        if (transactions != 90)
            $fatal(1, "TOTAL TRANSACTION COUNT MISMATCH");

        if (stalled_cycles == 0)
            $fatal(1, "ACK STALLS NOT EXERCISED");

        $display("====================================");
        $display("TOTAL TRANSACTIONS: %0d", transactions);
        $display("ACK STALL CYCLES: %0d", stalled_cycles);
        $display("PASS: V16 EXTERNAL LAYER");
        $display("====================================");

        $finish;
    end

    initial begin
        #2000000;
        $fatal(1, "LAYER TEST TIMEOUT");
    end

endmodule
