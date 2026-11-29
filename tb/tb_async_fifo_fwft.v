`timescale 1ns/1ps

module tb_async_fifo_fwft;
    localparam DATA_WIDTH = 8;
    localparam ADDR_WIDTH = 3;
    localparam DEPTH = (1 << ADDR_WIDTH);
    localparam STRESS_COUNT = 40;

    reg wr_clk = 1'b0;
    reg rd_clk = 1'b0;
    reg wr_reset = 1'b1;
    reg rd_reset = 1'b1;
    reg w_en = 1'b0;
    reg r_en = 1'b0;
    reg [DATA_WIDTH-1:0] w_data = 0;
    wire full;
    wire empty;
    wire [DATA_WIDTH-1:0] r_data;

    reg [DATA_WIDTH-1:0] expected [0:STRESS_COUNT+DEPTH-1];
    integer write_index = 0;
    integer read_index = 0;
    integer errors = 0;
    integer i;
    integer writer_done = 0;
    integer stress_active = 0;

    always #4 wr_clk = ~wr_clk;
    always #6 rd_clk = ~rd_clk;

    router_async_fifo_fwft #(
        .DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)
    ) dut (
        .wr_clk(wr_clk), .wr_reset(wr_reset), .w_en(w_en), .w_data(w_data),
        .full(full), .rd_clk(rd_clk), .rd_reset(rd_reset), .r_en(r_en),
        .r_data(r_data), .empty(empty)
    );

    task write_byte;
        input [DATA_WIDTH-1:0] value;
        begin
            @(negedge wr_clk);
            while (full)
                @(negedge wr_clk);
            w_data = value;
            w_en = 1'b1;
            @(negedge wr_clk);
            w_en = 1'b0;
        end
    endtask

    task read_and_check;
        input [DATA_WIDTH-1:0] value;
        begin
            @(negedge rd_clk);
            while (empty)
                @(negedge rd_clk);
            if (r_data !== value) begin
                $display("ERROR: FIFO read got=%02x expected=%02x", r_data, value);
                errors = errors + 1;
            end
            r_en = 1'b1;
            @(negedge rd_clk);
            r_en = 1'b0;
        end
    endtask

    // The stress reader checks FWFT data before each accepted read. Data and
    // read index are confined to the read process; the writer uses a disjoint
    // index and prepares each expected value before writing it.
    always @(negedge rd_clk) begin
        if (stress_active && !rd_reset && r_en && !empty) begin
            if (r_data !== expected[read_index]) begin
                $display("ERROR: stress read %0d got=%02x expected=%02x",
                         read_index, r_data, expected[read_index]);
                errors = errors + 1;
            end
            read_index = read_index + 1;
        end
    end

    initial begin
        repeat (3) @(negedge wr_clk);
        wr_reset = 1'b0;
        repeat (2) @(negedge rd_clk);
        rd_reset = 1'b0;
        repeat (3) @(negedge rd_clk);
        if (!empty || full)
            $fatal(1, "FAIL: FIFO reset state empty=%b full=%b", empty, full);

        // Fill exactly to depth and reject an additional write while full.
        for (i = 0; i < DEPTH; i = i + 1)
            write_byte(i);
        @(negedge wr_clk);
        if (!full)
            $fatal(1, "FAIL: FIFO did not assert full at depth");
        w_data = 8'hee;
        w_en = 1'b1;
        @(negedge wr_clk);
        w_en = 1'b0;
        for (i = 0; i < DEPTH; i = i + 1)
            read_and_check(i);
        repeat (3) @(negedge rd_clk);
        if (!empty)
            $fatal(1, "FAIL: FIFO did not return empty after drain");
        $display("PASS: FIFO full, full-write rejection, FWFT order, and empty");

        // Simultaneous independent-clock traffic crosses the pointer wrap more
        // than once. Backpressure and empty waiting are both exercised.
        r_en = 1'b0;
        read_index = 0;
        stress_active = 1;
        fork
            begin : stress_writer
                for (write_index = 0; write_index < STRESS_COUNT;
                     write_index = write_index + 1) begin
                    expected[write_index] = write_index ^ 8'ha5;
                    write_byte(write_index ^ 8'ha5);
                end
                writer_done = 1;
            end
            begin : stress_reader
                @(negedge rd_clk);
                r_en = 1'b1;
                wait (writer_done && (read_index == STRESS_COUNT));
                @(negedge rd_clk);
                r_en = 1'b0;
            end
        join
        stress_active = 0;
        if (read_index != STRESS_COUNT)
            $fatal(1, "FAIL: stress read count %0d", read_index);
        $display("PASS: asynchronous simultaneous traffic and pointer wrap");

        // Reset with buffered data must invalidate that data on both sides.
        write_byte(8'hde);
        write_byte(8'had);
        #2 wr_reset = 1'b1;
        #3 rd_reset = 1'b1;
        #2;
        if (!empty || full)
            $fatal(1, "FAIL: asynchronous reset did not clear flags");
        @(negedge wr_clk);
        wr_reset = 1'b0;
        @(negedge rd_clk);
        rd_reset = 1'b0;
        write_byte(8'h5a);
        read_and_check(8'h5a);
        $display("PASS: reset with buffered data and post-reset reuse");

        if (errors == 0) begin
            $display("ALL ASYNC FIFO FWFT TESTS PASSED");
            $finish;
        end else begin
            $fatal(1, "FAIL: %0d asynchronous FIFO error(s)", errors);
        end
    end

    initial begin
        #50000;
        $fatal(1, "FAIL: asynchronous FIFO timeout read=%0d write=%0d",
               read_index, write_index);
    end
endmodule
