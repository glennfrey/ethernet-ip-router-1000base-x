`timescale 1ns/1ps

// Directed recovered-bit tests for PCS synchronization. These tests bypass the
// behavioural PMA so the exact running-disparity condition is deterministic.
module tb_pcs_sync_hardening;
    reg clk = 1'b0;
    reg reset = 1'b1;
    reg link_enable = 1'b0;
    reg pma_rx_bit = 1'b0;
    integer errors = 0;
    integer bit_index;
    integer good_index;
    reg model_rd_negative = 1'b1;

    wire link_up;
    wire rx_aligned;
    wire [15:0] rx_error_count;

    always #4 clk = ~clk;

    pcs_1000base_x #(
        .FIFO_ADDR_WIDTH(2), .COMMAS_FOR_SYNC(3), .ERROR_THRESHOLD(3)
    ) dut (
        .gmii_clk(clk), .reset(reset), .link_enable(link_enable),
        .gmii_txd(8'h00), .gmii_tx_en(1'b0), .gmii_tx_er(1'b0),
        .gmii_rxd(), .gmii_rx_dv(), .gmii_rx_er(), .gmii_crs(), .gmii_col(),
        .pma_tx_load(), .pma_tx_code(), .pma_tx_busy(1'b1),
        .pma_rx_bit_clk(clk), .pma_rx_bit(pma_rx_bit), .pma_cdr_lock(1'b1),
        .link_up(link_up), .rx_aligned(rx_aligned), .receiving(),
        .transmitting(), .rx_error_count(rx_error_count), .rx_fifo_overflow()
    );

    // Serializer bit order is code[0] first, matching the PCS/PMA integration.
    task send_code;
        input [9:0] code;
        begin
            for (bit_index = 0; bit_index < 10; bit_index = bit_index + 1) begin
                @(negedge clk);
                pma_rx_bit = code[bit_index];
            end
            @(posedge clk);
            #1;
        end
    endtask

    // K28.5 is not disparity-neutral. Track its RD effect even for a
    // disparity-invalid code so every directed condition is unambiguous.
    task send_comma;
        input valid_disparity;
        reg [9:0] code;
        begin
            if (model_rd_negative)
                code = valid_disparity ? 10'h17c : 10'h283;
            else
                code = valid_disparity ? 10'h283 : 10'h17c;
            send_code(code);
            // The decoder updates RD from the transmitted code's disparity,
            // including when that code was invalid for the preceding RD.
            model_rd_negative = (code == 10'h283);
        end
    endtask

    task check_value;
        input integer actual;
        input integer expected;
        input [8*80-1:0] label_text;
        begin
            if (actual !== expected) begin
                $display("ERROR: %0s got=%0d expected=%0d",
                         label_text, actual, expected);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 1'b0;
        link_enable = 1'b1;

        // K28.5 10'h283 is the positive-RD encoding. Starting from the reset
        // negative RD it is a valid code with a disparity violation, not an
        // invalid code. It must not count as a synchronization comma.
        send_comma(1'b0);
        check_value(dut.comma_count, 0,
                    "disparity-invalid COM synchronization count");
        check_value(dut.link_up_rx, 0,
                    "link state after disparity-invalid COM");

        // Three correctly encoded K28.5 code groups acquire synchronization.
        // send_comma returns just after each final bit is sampled, allowing the
        // next call to drive the following bit at the very next falling edge.
        for (good_index = 0; good_index < 3; good_index = good_index + 1)
            send_comma(1'b1);
        check_value(dut.comma_count, 3, "valid COM synchronization count");
        check_value(dut.link_up_rx, 1, "link state after valid COM acquisition");

        // Once synchronized, consecutive disparity violations on otherwise
        // valid COM code groups must be counted and must force reacquisition.
        for (good_index = 0; good_index < 3; good_index = good_index + 1)
            send_comma(1'b0);
        check_value(rx_error_count, 3, "post-sync COM disparity error count");
        check_value(dut.link_up_rx, 0, "link loss after COM error burst");
        check_value(rx_aligned, 0, "alignment loss after COM error burst");

        for (good_index = 0; good_index < 3; good_index = good_index + 1)
            send_comma(1'b1);
        check_value(dut.link_up_rx, 1, "recovered internal link state");
        repeat (4) @(posedge clk);
        #1;
        check_value(link_up, 1, "link recovery with valid COM code groups");

        if (errors == 0) begin
            $display("PASS: disparity-invalid COM cannot advance synchronization");
            $display("PASS: COM error burst causes reacquisition and recovery");
            $display("ALL PCS SYNCHRONIZATION HARDENING TESTS PASSED");
            $finish;
        end else begin
            $fatal(1, "FAIL: %0d PCS synchronization error(s)", errors);
        end
    end

    initial begin
        #20000;
        $fatal(1, "FAIL: PCS synchronization test timeout");
    end
endmodule
