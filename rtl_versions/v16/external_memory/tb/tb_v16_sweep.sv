`timescale 1ns/1ps

module tb_v16_sweep;

    reg aclk;
    reg aresetn;

    // AXI4-Stream input
    reg [7:0] s_axis_tdata;
    reg s_axis_tvalid;
    wire s_axis_tready;
    reg s_axis_tlast;

    // AXI4-Stream output
    wire [7:0] m_axis_tdata;
    wire m_axis_tvalid;
    reg m_axis_tready;
    wire m_axis_tlast;

    // AXI4-Lite write address
    reg [7:0] s_axi_awaddr;
    reg s_axi_awvalid;
    wire s_axi_awready;

    // AXI4-Lite write data
    reg [31:0] s_axi_wdata;
    reg [3:0] s_axi_wstrb;
    reg s_axi_wvalid;
    wire s_axi_wready;

    // AXI4-Lite write response
    wire [1:0] s_axi_bresp;
    wire s_axi_bvalid;
    reg s_axi_bready;

    // AXI4-Lite read address
    reg [7:0] s_axi_araddr;
    reg s_axi_arvalid;
    wire s_axi_arready;

    // AXI4-Lite read data
    wire [31:0] s_axi_rdata;
    wire [1:0] s_axi_rresp;
    wire s_axi_rvalid;
    reg s_axi_rready;

    integer i;
    integer output_beats;
    integer error_count;
    integer timeout_count;
    reg [31:0] status_value;
reg [7:0] llr_vector [0:26111];
reg expected_bits [0:26111];
    // AXI output backpressure stability checker
    reg stall_previous;
    reg [7:0] stalled_data;
    reg stalled_last;
    integer backpressure_checks;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    wire clk = aclk;
    wire rst_n = aresetn;

    wire mem_valid;
    wire [1:0] mem_phase;
    wire [7:0] mem_tx;
    wire [7:0] mem_rx;
    wire mem_ack;

    ldpc_5g_axi_top #(
        .EXTERNAL_MEMORY(1)
    ) dut (
        .aclk(aclk),
        .aresetn(aresetn),

        .s_axis_tdata(s_axis_tdata),
        .s_axis_tvalid(s_axis_tvalid),
        .s_axis_tready(s_axis_tready),
        .s_axis_tlast(s_axis_tlast),

        .m_axis_tdata(m_axis_tdata),
        .m_axis_tvalid(m_axis_tvalid),
        .m_axis_tready(m_axis_tready),
        .m_axis_tlast(m_axis_tlast),

        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),

        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),

        .s_axi_bresp(s_axi_bresp),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),

        .s_axi_araddr(s_axi_araddr),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),

        .s_axi_rdata(s_axi_rdata),
        .s_axi_rresp(s_axi_rresp),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready),

        .mem_valid(mem_valid),
        .mem_phase(mem_phase),
        .mem_tx(mem_tx),
        .mem_rx(mem_rx),
        .mem_ack(mem_ack)
    );

    // ------------------------------------------------
    // GTKWave waveform recording
    

    // Clock
    // ------------------------------------------------

    initial begin
        aclk = 1'b0;
        forever #5 aclk = ~aclk;
    end

    // ------------------------------------------------
    // AXI4-Lite write task
    // AW and W are deliberately sent independently.
    // ------------------------------------------------

    task axi_write;
        input [7:0] address;
        input [31:0] data;
        begin

            // Address channel
            @(negedge aclk);
            s_axi_awaddr = address;
            s_axi_awvalid = 1'b1;

            do @(posedge aclk);
            while (!s_axi_awready);

            @(negedge aclk);
            s_axi_awvalid = 1'b0;

            // Write data channel, sent separately
            repeat (2) @(negedge aclk);

            s_axi_wdata = data;
            s_axi_wstrb = 4'b1111;
            s_axi_wvalid = 1'b1;

            do @(posedge aclk);
            while (!s_axi_wready);

            @(negedge aclk);
            s_axi_wvalid = 1'b0;

            // Write response
            s_axi_bready = 1'b1;

            timeout_count = 0;
            while (!s_axi_bvalid && timeout_count < 20) begin
                @(posedge aclk);
                timeout_count = timeout_count + 1;
            end

            if (!s_axi_bvalid) begin
                $display("FAIL: AXI write response timeout at address %h",
                         address);
                $fatal;
            end

            if (s_axi_bresp != 2'b00) begin
                $display("FAIL: AXI write response error");
                $fatal;
            end

            @(posedge aclk);
            @(negedge aclk);
            s_axi_bready = 1'b0;

        end
    endtask

    // ------------------------------------------------
    // AXI4-Lite W-before-AW test with delayed response
    // ------------------------------------------------

    task axi_write_w_first_stall;
        input [7:0] address;
        input [31:0] data;
        begin
            s_axi_bready = 1'b0;

            // Send write data before write address.
            @(negedge aclk);
            s_axi_wdata = data;
            s_axi_wstrb = 4'b1111;
            s_axi_wvalid = 1'b1;

            do @(posedge aclk);
            while (!s_axi_wready);

            @(negedge aclk);
            s_axi_wvalid = 1'b0;

            // Deliberately delay the address channel.
            repeat (2) @(negedge aclk);

            s_axi_awaddr = address;
            s_axi_awvalid = 1'b1;

            do @(posedge aclk);
            while (!s_axi_awready);

            @(negedge aclk);
            s_axi_awvalid = 1'b0;

            // Wait for response without accepting it.
            timeout_count = 0;
            while (!s_axi_bvalid && timeout_count < 20) begin
                @(posedge aclk);
                timeout_count = timeout_count + 1;
            end

            if (!s_axi_bvalid) begin
                $display("FAIL: W-before-AW response timeout");
                $fatal;
            end

            if (s_axi_bresp !== 2'b00) begin
                $display("FAIL: W-before-AW response error");
                $fatal;
            end

            // BVALID and BRESP must remain stable while BREADY is low.
            repeat (3) begin
                @(posedge aclk);
                if (!s_axi_bvalid || s_axi_bresp !== 2'b00) begin
                    $display("FAIL: AXI-Lite response changed while stalled");
                    $fatal;
                end
            end

            @(negedge aclk);
            s_axi_bready = 1'b1;

            do @(posedge aclk);
            while (!s_axi_bvalid);

            @(negedge aclk);
            s_axi_bready = 1'b0;
        end
    endtask

    // ------------------------------------------------
    // AXI4-Lite read task
    // ------------------------------------------------

    task axi_read;
        input [7:0] address;
        output [31:0] data;
        begin

            @(negedge aclk);
            s_axi_araddr = address;
            s_axi_arvalid = 1'b1;

            do @(posedge aclk);
            while (!s_axi_arready);

            @(negedge aclk);
            s_axi_arvalid = 1'b0;
            s_axi_rready = 1'b1;

            timeout_count = 0;
            while (!s_axi_rvalid && timeout_count < 20) begin
                @(posedge aclk);
                timeout_count = timeout_count + 1;
            end

            if (!s_axi_rvalid) begin
                $display("FAIL: AXI read response timeout at address %h",
                         address);
                $fatal;
            end

            data = s_axi_rdata;

            if (s_axi_rresp != 2'b00) begin
                $display("FAIL: AXI read response error");
                $fatal;
            end

            @(posedge aclk);
            @(negedge aclk);
            s_axi_rready = 1'b0;

        end
    endtask

    // ------------------------------------------------
    // AXI4-Stream input task
    // ------------------------------------------------

    task send_input_beat;
        input [7:0] data;
        input last;
        begin

            @(negedge aclk);

            s_axis_tdata = data;
            s_axis_tlast = last;
            s_axis_tvalid = 1'b1;

            do @(posedge aclk);
            while (!s_axis_tready);

            @(negedge aclk);
            s_axis_tvalid = 1'b0;
            s_axis_tlast = 1'b0;

        end
    endtask

    // ------------------------------------------------
    
    string base_path;

    integer bg;
    integer zc;
    integer max_iter;
    integer expected_success;
    integer expected_iter;
    integer n;
    integer polls;
    integer tick;

    initial begin

        if (!$value$plusargs("CASE=%s",base_path) ||
            !$value$plusargs("BG=%d",bg) ||
            !$value$plusargs("ZC=%d",zc) ||
            !$value$plusargs("LIMIT=%d",max_iter) ||
            !$value$plusargs("SUCCESS=%d",expected_success) ||
            !$value$plusargs("ITER=%d",expected_iter) ||
            !$value$plusargs("N=%d",n))
            $fatal(1,"Missing regression arguments");

        if (n <= 0 || n > 26112)
            $fatal(1,"Invalid vector length");

        $readmemh(
            $sformatf("%s.llr",base_path),
            llr_vector,0,n-1
        );

        $readmemh(
            $sformatf("%s.expected",base_path),
            expected_bits,0,n-1
        );

        aresetn = 0;

        s_axis_tdata = 0;
        s_axis_tvalid = 0;
        s_axis_tlast = 0;

        m_axis_tready = 0;

        s_axi_awaddr = 0;
        s_axi_awvalid = 0;
        s_axi_wdata = 0;
        s_axi_wstrb = 0;
        s_axi_wvalid = 0;
        s_axi_bready = 0;
        s_axi_araddr = 0;
        s_axi_arvalid = 0;
        s_axi_rready = 0;

        output_beats = 0;
        error_count = 0;
        backpressure_checks = 0;
        stall_previous = 0;

        repeat (5) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1;
        repeat (5) @(posedge aclk);

        $display("======================================");
        $display("BG=%0d Zc=%0d LIMIT=%0d N=%0d",
                 bg,zc,max_iter,n);
        $display("======================================");

        // Configure decoder.

        axi_write(8'h08,bg-1);
        axi_write(8'h0C,zc);
        axi_write(8'h10,max_iter);

        axi_read(8'h08,status_value);

        if (status_value !== (bg-1))
            $fatal(1,"BG configuration mismatch");

        axi_read(8'h0C,status_value);

        if (status_value !== zc)
            $fatal(1,"Zc configuration mismatch");

        axi_read(8'h10,status_value);

        if (status_value !== max_iter)
            $fatal(1,"Iteration configuration mismatch");

        axi_write(8'h00,1);

        // Send LLRs with intermittent input gaps.

        for (i=0;i<n;i=i+1) begin

            if (i%5 == 0)
                repeat (2) @(negedge aclk);

            send_input_beat(
                llr_vector[i],
                i == n-1
            );

        end

        // Wait for decoder completion.

        polls = 0;
        status_value = 0;

        while (status_value[1] !== 1'b1 &&
               polls < 100000000) begin

            axi_read(8'h04,status_value);

            polls = polls + 1;

        end

        if (status_value[1] !== 1'b1)
            $fatal(1,"Decoder completion timeout");

        if (status_value[3] !== 1'b0)
            $fatal(1,"Unexpected decoder error");

        if (status_value[2] !== (expected_success != 0))
            $fatal(1,
                   "Syndrome mismatch: expected=%0d got=%0d",
                   expected_success,status_value[2]);

        if (status_value[4] !== (expected_success == 0))
            $fatal(1,"Iteration-limit status mismatch");

        $display("STATUS = %08h",status_value);

        // Check iteration count.

        axi_read(8'h18,status_value);

        if (status_value !== expected_iter)
            $fatal(1,
                   "Iteration mismatch: expected=%0d got=%0d",
                   expected_iter,status_value);

        $display("Iteration count: %0d",status_value);

        axi_read(8'h14,status_value);

        if (status_value !== n)
            $fatal(1,"Loaded LLR count mismatch");

        // Check every output with AXI backpressure.

        output_beats = 0;
        tick = 0;

        while (output_beats < n &&
               tick < 80*n+1000) begin

            @(negedge aclk);

            m_axis_tready = (tick%7)<4;

            @(posedge aclk);

            if (stall_previous) begin

                if (m_axis_tvalid !== 1'b1 ||
                    m_axis_tdata !== stalled_data ||
                    m_axis_tlast !== stalled_last)

                    $fatal(1,"AXI backpressure violation");

            end

            stall_previous =
                m_axis_tvalid && !m_axis_tready;

            if (stall_previous) begin

                stalled_data = m_axis_tdata;
                stalled_last = m_axis_tlast;

                backpressure_checks =
                    backpressure_checks+1;

            end

            if (m_axis_tvalid && m_axis_tready) begin

                if (m_axis_tdata !==
                    {7'd0,expected_bits[output_beats]})

                    $fatal(1,
                           "BIT MISMATCH index=%0d expected=%0d got=%0d",
                           output_beats,
                           expected_bits[output_beats],
                           m_axis_tdata);

                if (m_axis_tlast !==
                    (output_beats == n-1))

                    $fatal(1,"TLAST mismatch");

                output_beats = output_beats+1;

            end

            tick = tick+1;

        end

        @(negedge aclk);
        m_axis_tready = 0;

        if (output_beats != n)
            $fatal(1,"Incomplete output stream");

        axi_read(8'h1C,status_value);

        if (status_value !== n)
            $fatal(1,"Output count register mismatch");

        repeat (10) begin
            @(posedge aclk);

            if (m_axis_tvalid !== 1'b0)
                $fatal(1,"Unexpected extra output");
        end

        $display("Output bits checked: %0d",output_beats);
        $display("Backpressure checks: %0d",backpressure_checks);
        $display("Output errors: 0");

        if (transactions !=
            (2*n + ((bg == 1) ? 316 : 197)
            * zc * (1 + 7*expected_iter)))
            $fatal(1,
                "FULL DECODER TRANSACTION COUNT MISMATCH");

        if (stalled_cycles == 0)
            $fatal(1, "MEMORY STALLS NOT EXERCISED");

        $display("Memory transactions: %0d",
                 transactions);

        $display("Memory ACK stall cycles: %0d",
                 stalled_cycles);

        $display("Decoder test cycles: %0d", cycles);

        $display("PASS: V16 EXTERNAL MEMORY TRANSACTIONS");

        $display("PASS: END-TO-END BG=%0d ZC=%0d",
                 bg,zc);

        $finish;

    end

    initial begin

        wait (n > 0 && zc > 0 && bg > 0);

        #(64'd1000000 + 64'd300 *
            (2*n + ((bg == 1) ? 316 : 197)
            * zc * (1 + 7*max_iter)));

        $fatal(1,"Regression watchdog timeout");

    end

function integer reference_ils(input integer z);
begin
case (z)
    2,4,8,16,32,64,128,256: reference_ils = 0;
    3,6,12,24,48,96,192,384: reference_ils = 1;
    5,10,20,40,80,160,320: reference_ils = 2;
    7,14,28,56,112,224: reference_ils = 3;
    9,18,36,72,144,288: reference_ils = 4;
    11,22,44,88,176,352: reference_ils = 5;
    13,26,52,104,208: reference_ils = 6;
    15,30,60,120,240: reference_ils = 7;
    default: reference_ils = -1;
endcase
end
endfunction



reg [86:0] rom_reference [0:512];

reg [86:0] reference_word;
reg [8:0] reference_coefficient;

reg [5:0] requested_row;
reg requested_last;

integer requested_address;
integer expected_shift;

integer rom_checks = 0;
integer rom_idle_checks = 0;

string rom_reference_path;

initial begin

    if (!$value$plusargs(
        "ROMREF=%s",rom_reference_path
    ))
        $fatal(1,"Missing ROM reference file");

    $readmemh(rom_reference_path,rom_reference);

end

always @(posedge aclk) begin

    if (aresetn === 1'b1) begin

        if ((dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_req !== 1'b0 &&
             dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_req !== 1'b1) ||
            (dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_req !== 1'b0 &&
             dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_req !== 1'b1))

            $fatal(1,"Unknown ROM request");

        if (dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_ready !== 1'b1 ||
            dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_ready !== !dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_req)

            $fatal(1,"ROM ready arbitration mismatch");

        if (dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_req ||
            dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_req) begin

            if (dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_req) begin

                requested_address = dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_addr;
                requested_row = dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_row;
                requested_last = dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_last;

                if (dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_valid !== 1'b1 ||
                    dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_valid !== 1'b0)

                    $fatal(1,"Layer arbitration mismatch");

            end else begin

                requested_address = dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_addr;
                requested_row = dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_row;
                requested_last = dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_last;

                if (dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_valid !== 1'b1 ||
                    dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_valid !== 1'b0)

                    $fatal(1,"Syndrome arbitration mismatch");

            end

            if ((^requested_address === 1'bx) ||
                requested_address < 0 ||
                requested_address > 512)

                $fatal(1,"Illegal ROM address");

            reference_word =
                rom_reference[requested_address];

            if (dut.decoder_engine.U_SHARED_GRAPH_ROM.bg !== reference_word[86] ||
                requested_last !== reference_word[85] ||
                requested_row !== reference_word[84:79])

                $fatal(1,
                    "Malformed upstream metadata: address=%0d row=%0d last=%0d",
                    requested_address,
                    requested_row,
                    requested_last
                );

            if (reference_ils(dut.decoder_engine.U_SHARED_GRAPH_ROM.zc) < 0 ||
                reference_ils(dut.decoder_engine.U_SHARED_GRAPH_ROM.zc) !== dut.decoder_engine.U_SHARED_GRAPH_ROM.i_ls)

                $fatal(1,"Invalid upstream Zc/iLS pair");

            reference_coefficient =
                reference_word[9*dut.decoder_engine.U_SHARED_GRAPH_ROM.i_ls +: 9];

            expected_shift =
                reference_coefficient % dut.decoder_engine.U_SHARED_GRAPH_ROM.zc;

            if (dut.decoder_engine.U_SHARED_GRAPH_ROM.edge_addr !==
                    requested_address[9:0] ||
                dut.decoder_engine.U_SHARED_GRAPH_ROM.col !== reference_word[78:72] ||
                dut.decoder_engine.U_SHARED_GRAPH_ROM.shift !== expected_shift[8:0])

                $fatal(1,
                    "ROM reference mismatch at address %0d",
                    requested_address
                );

            rom_checks = rom_checks+1;

        end else begin

            if (dut.decoder_engine.U_SHARED_GRAPH_ROM.layer_valid !== 1'b0 ||
                dut.decoder_engine.U_SHARED_GRAPH_ROM.syndrome_valid !== 1'b0)

                $fatal(1,"Unexpected idle ROM response");

            rom_idle_checks = rom_idle_checks+1;

        end

    end

end

final begin

    $display("ROM CONTRACT MONITOR:");
    $display("Active metadata checks: %0d",rom_checks);
    $display("Idle response checks: %0d",rom_idle_checks);

end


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

                        if (!model_write &&
                            (^mem_rx === 1'bx))
                            $fatal(1,
                                "UNINITIALIZED MEMORY READ");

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

    
endmodule
