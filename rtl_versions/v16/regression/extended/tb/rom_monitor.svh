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

