`timescale 1ns/1ps

module tb_ldpc_external_memory_adapter;

    reg clk = 0;
    always #5 clk = ~clk;

    reg rst_n = 0;

    reg llr_en_a = 0;
    reg llr_we_a = 0;
    reg [14:0] llr_addr_a = 0;
    reg [7:0] llr_din_a = 0;
    wire [7:0] llr_dout_a;

    reg edge_en_a = 0;
    reg edge_we_a = 0;
    reg [17:0] edge_addr_a = 0;
    reg [7:0] edge_din_a = 0;
    wire [7:0] edge_dout_a;

    reg llr_en_b = 0;
    reg [14:0] llr_addr_b = 0;
    wire [7:0] llr_dout_b;

    wire batch_busy;
    wire batch_done;

    wire mem_valid;
    wire [1:0] mem_phase;
    wire [7:0] mem_tx;
    wire [7:0] mem_rx;
    wire mem_ack;

    ldpc_external_memory_adapter DUT (.*);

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

    task automatic run_batch(
        input [2:0] mask,
        input a_write,
        input [14:0] a_addr,
        input [7:0] a_data,
        input e_write,
        input [17:0] e_addr,
        input [7:0] e_data,
        input [14:0] b_addr
    );

        integer before_count;
        integer expected_count;
        integer timeout;

        begin
            before_count = transactions;

            expected_count =
                (mask[0] ? 1 : 0) +
                (mask[1] ? 1 : 0) +
                (mask[2] ? 1 : 0);

            llr_en_a = mask[0];
            edge_en_a = mask[1];
            llr_en_b = mask[2];

            llr_we_a = a_write;
            llr_addr_a = a_addr;
            llr_din_a = a_data;

            edge_we_a = e_write;
            edge_addr_a = e_addr;
            edge_din_a = e_data;

            llr_addr_b = b_addr;

            timeout = 0;

            while (batch_done !== 1'b1) begin
                @(negedge clk);

                timeout = timeout + 1;

                if (timeout > 200)
                    $fatal(1, "BATCH TIMEOUT");
            end

            if (batch_busy !== 1'b1)
                $fatal(1, "INVALID BUSY STATUS");

            if ((transactions - before_count)
                != expected_count)
                $fatal(1, "TRANSACTION COUNT MISMATCH");

            batches = batches + 1;

            $display(
                "PASS: BATCH %0d | REQUESTS=%0d",
                batches, expected_count
            );

            @(negedge clk);

            if (batch_done !== 1'b0 ||
                batch_busy !== 1'b0)
                $fatal(1, "COMPLETION DID NOT CLEAR");

            llr_en_a = 0;
            edge_en_a = 0;
            llr_en_b = 0;
        end
    endtask

    initial begin

        repeat (5) @(negedge clk);
        rst_n = 1;

        // Test 1: Concurrent writes at maximum addresses
        run_batch(
            3'b011,
            1'b1, 15'd26111, 8'hA5,
            1'b1, 18'd196991, 8'h5A,
            15'd0
        );

        if (llr_memory[26111] !== 8'hA5 ||
            edge_memory[196991] !== 8'h5A)
            $fatal(1, "MAX ADDRESS WRITE FAILED");

        // Test 2: Concurrent reads
        run_batch(
            3'b011,
            1'b0, 15'd26111, 8'd0,
            1'b0, 18'd196991, 8'd0,
            15'd0
        );

        if (llr_dout_a !== 8'hA5 ||
            edge_dout_a !== 8'h5A)
            $fatal(1, "CONCURRENT READ FAILED");

        // Test 3: All three ports simultaneously
        // Port B must read old data before Port A writes.
        run_batch(
            3'b111,
            1'b1, 15'd26111, 8'hBC,
            1'b0, 18'd196991, 8'd0,
            15'd26111
        );

        if (llr_dout_b !== 8'hA5 ||
            edge_dout_a !== 8'h5A ||
            llr_memory[26111] !== 8'hBC)
            $fatal(1, "THREE PORT OR READ-FIRST FAILED");

        // Test 4: Verify updated LLR through Port B
        run_batch(
            3'b100,
            1'b0, 15'd0, 8'd0,
            1'b0, 18'd0, 8'd0,
            15'd26111
        );

        if (llr_dout_b !== 8'hBC)
            $fatal(1, "READBACK FAILED");

        // Test 5: Identical address, different regions
        run_batch(
            3'b011,
            1'b1, 15'd7, 8'h11,
            1'b1, 18'd7, 8'h22,
            15'd0
        );

        // Test 6: Verify region isolation
        run_batch(
            3'b111,
            1'b0, 15'd7, 8'd0,
            1'b0, 18'd7, 8'd0,
            15'd26111
        );

        if (llr_dout_a !== 8'h11 ||
            edge_dout_a !== 8'h22 ||
            llr_dout_b !== 8'hBC)
            $fatal(1, "REGION ISOLATION FAILED");

        // Ensure no extra transactions while idle.
        repeat (10) @(negedge clk);

        if (transactions != 13)
            $fatal(1, "UNEXPECTED EXTRA TRANSACTIONS");

        if (stalled_cycles == 0)
            $fatal(1, "ACK STALLS NOT EXERCISED");

        $display("====================================");
        $display("TOTAL BATCHES: %0d", batches);
        $display("TOTAL TRANSACTIONS: %0d", transactions);
        $display("ACK STALL CYCLES: %0d", stalled_cycles);
        $display("PASS: V16 MEMORY ADAPTER");
        $display("====================================");

        $finish;
    end

    initial begin
        #200000;
        $fatal(1, "GLOBAL SIMULATION TIMEOUT");
    end

endmodule
