`timescale 1ns/1ps

// Register-based asynchronous FIFO with first-word-fall-through read data.
// Gray pointers cross clock domains through two-stage synchronizers.
// r_data is combinational from the current read address and is valid whenever
// empty is low. This is intended for logic/register inference, not a single-
// clock synchronous SRAM macro. Reset assertion is asynchronous so a link
// failure can invalidate buffered data immediately; each parent clock domain
// must deassert its reset synchronously.
module router_async_fifo_fwft #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 6
) (
    input                       wr_clk,
    input                       wr_reset,
    input                       w_en,
    input      [DATA_WIDTH-1:0] w_data,
    output                      full,

    input                       rd_clk,
    input                       rd_reset,
    input                       r_en,
    output     [DATA_WIDTH-1:0] r_data,
    output                      empty
);
    localparam DEPTH = (1 << ADDR_WIDTH);
    localparam PTR_WIDTH = ADDR_WIDTH + 1;

    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    reg [PTR_WIDTH-1:0] wr_bin;
    reg [PTR_WIDTH-1:0] wr_gray;
    reg [PTR_WIDTH-1:0] rd_bin;
    reg [PTR_WIDTH-1:0] rd_gray;

    reg [PTR_WIDTH-1:0] rd_gray_wr_sync1;
    reg [PTR_WIDTH-1:0] rd_gray_wr_sync2;
    reg [PTR_WIDTH-1:0] wr_gray_rd_sync1;
    reg [PTR_WIDTH-1:0] wr_gray_rd_sync2;

    wire write_fire = w_en && !full;
    wire read_fire  = r_en && !empty;

    wire [PTR_WIDTH-1:0] wr_bin_next =
        wr_bin + {{(PTR_WIDTH-1){1'b0}}, write_fire};
    wire [PTR_WIDTH-1:0] rd_bin_next =
        rd_bin + {{(PTR_WIDTH-1){1'b0}}, read_fire};
    wire [PTR_WIDTH-1:0] wr_gray_next = (wr_bin_next >> 1) ^ wr_bin_next;
    wire [PTR_WIDTH-1:0] rd_gray_next = (rd_bin_next >> 1) ^ rd_bin_next;

    wire [PTR_WIDTH-1:0] full_compare = {
        ~rd_gray_wr_sync2[PTR_WIDTH-1:PTR_WIDTH-2],
         rd_gray_wr_sync2[PTR_WIDTH-3:0]
    };

    assign full  = (wr_gray == full_compare);
    assign empty = (rd_gray == wr_gray_rd_sync2);
    assign r_data = mem[rd_bin[ADDR_WIDTH-1:0]];

    always @(posedge wr_clk or posedge wr_reset) begin
        if (wr_reset) begin
            wr_bin          <= {PTR_WIDTH{1'b0}};
            wr_gray         <= {PTR_WIDTH{1'b0}};
            rd_gray_wr_sync1 <= {PTR_WIDTH{1'b0}};
            rd_gray_wr_sync2 <= {PTR_WIDTH{1'b0}};
        end else begin
            rd_gray_wr_sync1 <= rd_gray;
            rd_gray_wr_sync2 <= rd_gray_wr_sync1;
            wr_bin           <= wr_bin_next;
            wr_gray          <= wr_gray_next;
            if (write_fire)
                mem[wr_bin[ADDR_WIDTH-1:0]] <= w_data;
        end
    end

    always @(posedge rd_clk or posedge rd_reset) begin
        if (rd_reset) begin
            rd_bin          <= {PTR_WIDTH{1'b0}};
            rd_gray         <= {PTR_WIDTH{1'b0}};
            wr_gray_rd_sync1 <= {PTR_WIDTH{1'b0}};
            wr_gray_rd_sync2 <= {PTR_WIDTH{1'b0}};
        end else begin
            wr_gray_rd_sync1 <= wr_gray;
            wr_gray_rd_sync2 <= wr_gray_rd_sync1;
            rd_bin           <= rd_bin_next;
            rd_gray          <= rd_gray_next;
        end
    end
endmodule
