`timescale 1ns/1ps

module tb_external_memory_stress;

    reg clk = 0;
    always #5 clk = ~clk;

    reg rst_n = 0;

    reg req_valid = 0;
    wire req_ready;
    reg req_write = 0;
    reg req_region = 0;
    reg [17:0] req_addr = 0;
    reg [7:0] req_wdata = 0;

    wire resp_valid;
    wire [7:0] resp_rdata;

    wire mem_valid;
    wire [1:0] mem_phase;
    wire [7:0] mem_tx;
    wire [7:0] mem_rx;
    wire mem_ack;

    external_memory_link DUT (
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

    // Behavioural external FPGA memory

    reg [7:0] llr_memory [0:26111];
    reg [7:0] edge_memory [0:196991];

    reg ext_write;
    reg ext_region;
    reg [17:0] ext_addr;

    reg [1:0] expected_phase;
    integer wait_count = 0;
    reg [15:0] delay_lfsr = 16'hACE1;

    always @(posedge clk) begin
        if (!rst_n)
            delay_lfsr <= 16'hACE1;
        else if (mem_valid && mem_ack)
            delay_lfsr <= {
                delay_lfsr[14:0],
                delay_lfsr[15] ^ delay_lfsr[13] ^
                delay_lfsr[12] ^ delay_lfsr[10]
            };
    end
    integer completed = 0;
    integer tests = 0;

    // Introduce different delays for each phase
    assign mem_ack = rst_n && mem_valid &&
                     (wait_count >= delay_lfsr[2:0]);

    // Return old memory contents, including during writes
    assign mem_rx =
        (mem_phase != 3) ? 8'd0 :
        ext_region ? edge_memory[ext_addr] :
                     llr_memory[ext_addr];

    always @(posedge clk) begin

        if (!rst_n) begin
            ext_write      <= 0;
            ext_region     <= 0;
            ext_addr       <= 0;
            expected_phase <= 0;
            wait_count     <= 0;

        end else if (mem_valid) begin

            if (mem_ack) begin

                if (mem_phase !== expected_phase)
                    $fatal(1, "Incorrect transaction phase");

                wait_count <= 0;
                expected_phase <= expected_phase + 1'b1;

                case (mem_phase)

                    0: begin
                        ext_write <= mem_tx[7];
                        ext_region <= mem_tx[6];
                        ext_addr[17:16] <= mem_tx[1:0];
                    end

                    1: ext_addr[15:8] <= mem_tx;

                    2: ext_addr[7:0] <= mem_tx;

                    3: begin

                        if ((!ext_region && ext_addr >= 26112) ||
                            (ext_region && ext_addr >= 196992))
                            $fatal(1, "Address out of range");

                        if (ext_write) begin
                            if (ext_region)
                                edge_memory[ext_addr] <= mem_tx;
                            else
                                llr_memory[ext_addr] <= mem_tx;
                        end

                        completed <= completed + 1;
                    end

                endcase

            end else begin
                wait_count <= wait_count + 1;
            end

        end else begin
            wait_count <= 0;
        end
    end

    // Check that phase and data remain stable while waiting

    reg stalled = 0;
    reg [1:0] saved_phase;
    reg [7:0] saved_tx;

    always @(posedge clk) begin
        if (!rst_n) begin
            stalled <= 0;
        end else begin

            if (stalled) begin
                if (!mem_valid ||
                    mem_phase !== saved_phase ||
                    mem_tx !== saved_tx)
                    $fatal(1, "Signal changed during wait");
            end

            stalled <= mem_valid && !mem_ack;
            saved_phase <= mem_phase;
            saved_tx <= mem_tx;
        end
    end

    task access_memory(
        input bit wr,
        input bit region,
        input [17:0] addr,
        input [7:0] data,
        input bit check_response,
        input [7:0] expected
    );
    begin

        @(negedge clk);

        while (!req_ready)
            @(negedge clk);

        req_valid = 1;
        req_write = wr;
        req_region = region;
        req_addr = addr;
        req_wdata = data;

        @(negedge clk);
        req_valid = 0;

        while (!resp_valid)
            @(negedge clk);

        if (check_response &&
            resp_rdata !== expected)
            $fatal(1,
                "Mismatch: region=%0d addr=%0d expected=%h got=%h",
                region, addr, expected, resp_rdata);

        tests = tests + 1;

        $display("PASS %0d: WR=%0d REGION=%0d ADDR=%0d RESPONSE=%h",
                 tests, wr, region, addr, resp_rdata);
    end
    endtask

    initial begin

        repeat (3) @(negedge clk);
        rst_n = 1;

        // LLR memory checks
        access_memory(1,0,0,8'hA5,0,0);
        access_memory(0,0,0,0,1,8'hA5);

        // Edge memory at the same logical address
        access_memory(1,1,0,8'h5A,0,0);
        access_memory(0,1,0,0,1,8'h5A);

        // Verify independent regions
        access_memory(0,0,0,0,1,8'hA5);

        // LLR upper boundary
        access_memory(1,0,26111,8'hBC,0,0);
        access_memory(0,0,26111,0,1,8'hBC);

        // Edge upper boundary
        access_memory(1,1,196991,8'h37,0,0);
        access_memory(0,1,196991,0,1,8'h37);

        // Read-before-write behaviour
        access_memory(1,0,0,8'hFF,1,8'hA5);
        access_memory(0,0,0,0,1,8'hFF);

        // Reset must preserve memory
        @(negedge clk);
        rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;

        access_memory(0,0,0,0,1,8'hFF);
        access_memory(0,1,0,0,1,8'h5A);


        // Populate both memory regions
        for (integer i = 0; i < 128; i = i + 1) begin
            access_memory(
                1, 0, (i*1543+17)%26112,
                (i*37+91)%256, 0, 0
            );

            access_memory(
                1, 1, (i*7919+123)%196992,
                (i*53+29)%256, 0, 0
            );
        end

        // Read back in reverse order
        for (integer i = 127; i >= 0; i = i - 1) begin
            access_memory(
                0, 0, (i*1543+17)%26112,
                0, 1, (i*37+91)%256
            );

            access_memory(
                0, 1, (i*7919+123)%196992,
                0, 1, (i*53+29)%256
            );
        end

        if (completed != tests)
            $fatal(1, "Transaction count mismatch");

        $display("--------------------------------");
        $display("TOTAL TESTS: %0d", tests);
        $display("COMPLETED TRANSACTIONS: %0d", completed);
        $display("PASS: EXTERNAL MEMORY STRESS TEST");
        $display("--------------------------------");

        $finish;
    end

    initial begin
        #10000000;
        $fatal(1, "Simulation timeout");
    end

endmodule
