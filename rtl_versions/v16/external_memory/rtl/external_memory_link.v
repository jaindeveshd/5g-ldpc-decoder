`timescale 1ns/1ps

module external_memory_link (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        req_valid,
    output wire        req_ready,
    input  wire        req_write,
    input  wire        req_region,
    input  wire [17:0] req_addr,
    input  wire [7:0]  req_wdata,

    output reg         resp_valid,
    output reg  [7:0]  resp_rdata,

    output wire        mem_valid,
    output wire [1:0]  mem_phase,
    output reg  [7:0]  mem_tx,
    input  wire [7:0]  mem_rx,
    input  wire        mem_ack
);

    reg busy;
    reg [1:0] phase;

    reg write_hold;
    reg region_hold;
    reg [17:0] addr_hold;
    reg [7:0] data_hold;

    assign req_ready = !busy;
    assign mem_valid = busy;
    assign mem_phase = phase;

    always @(*) begin
        case (phase)
            2'd0: mem_tx = {
                write_hold,
                region_hold,
                4'b0000,
                addr_hold[17:16]
            };

            2'd1: mem_tx = addr_hold[15:8];
            2'd2: mem_tx = addr_hold[7:0];
            2'd3: mem_tx = data_hold;

            default: mem_tx = 8'd0;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            busy        <= 1'b0;
            phase       <= 2'd0;
            write_hold  <= 1'b0;
            region_hold <= 1'b0;
            addr_hold   <= 18'd0;
            data_hold   <= 8'd0;
            resp_valid  <= 1'b0;
            resp_rdata  <= 8'd0;
        end else begin

            resp_valid <= 1'b0;

            if (!busy) begin
                if (req_valid) begin
                    busy        <= 1'b1;
                    phase       <= 2'd0;
                    write_hold  <= req_write;
                    region_hold <= req_region;
                    addr_hold   <= req_addr;
                    data_hold   <= req_wdata;
                end
            end else if (mem_ack) begin
                if (phase == 2'd3) begin
                    resp_rdata <= mem_rx;
                    resp_valid <= 1'b1;
                    busy       <= 1'b0;
                    phase      <= 2'd0;
                end else begin
                    phase <= phase + 2'd1;
                end
            end
        end
    end

endmodule
