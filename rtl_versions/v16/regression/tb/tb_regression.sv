`timescale 1ns/1ps

module tb_ldpc_5g_axi_top;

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

    ldpc_5g_axi_top dut (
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
        .s_axi_rready(s_axi_rready)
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
               polls < 5000000) begin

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
               tick < 20*n+1000) begin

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

        $display("PASS: END-TO-END BG=%0d ZC=%0d",
                 bg,zc);

        $finish;

    end

    initial begin

        #200000000;

        $fatal(1,"Regression watchdog timeout");

    end

endmodule
