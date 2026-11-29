`timescale 1ns/1ps

module tb_eth_mac_1000base_x;
    localparam MAX_FRAME = 128;
    localparam MAX_TEST_FRAME = 160;

    reg clk = 1'b0;
    reg reset = 1'b1;
    reg [7:0] s_tx_data = 0;
    reg s_tx_valid = 1'b0;
    reg s_tx_last = 1'b0;
    wire s_tx_ready;
    wire [7:0] gmii_txd;
    wire gmii_tx_en;
    wire gmii_tx_er;
    wire [7:0] m_rx_data;
    wire m_rx_valid;
    wire m_rx_last;
    reg m_rx_ready = 1'b1;

    reg corrupt_data = 1'b0;
    reg corrupt_preamble = 1'b0;
    reg [7:0] frame [0:MAX_TEST_FRAME-1];
    reg [7:0] saved_frame [0:MAX_TEST_FRAME-1];
    reg [7:0] received [0:MAX_TEST_FRAME-1];
    integer frame_length;
    integer output_count = 0;
    integer output_done = 0;
    integer errors = 0;
    integer i;
    integer old_good;
    integer old_bad;
    integer old_overflow;
    integer saw_tx_er = 0;
    reg [7:0] stalled_data;
    reg stalled_last;

    wire [31:0] tx_frame_count;
    wire [31:0] rx_good_frame_count;
    wire [31:0] rx_bad_frame_count;
    wire [31:0] rx_overflow_count;

    always #4 clk = ~clk;

    wire [7:0] loopback_data = corrupt_preamble && (gmii_txd == 8'h55) ? 8'h54 :
                               (corrupt_data && (gmii_txd == 8'h11)) ?
                               (gmii_txd ^ 8'h01) : gmii_txd;

    eth_mac_1000base_x #(.MAX_FRAME(MAX_FRAME)) dut (
        .clk(clk), .reset(reset), .gmii_txd(gmii_txd),
        .gmii_tx_en(gmii_tx_en), .gmii_tx_er(gmii_tx_er),
        .gmii_rxd(loopback_data), .gmii_rx_dv(gmii_tx_en),
        .gmii_rx_er(gmii_tx_er), .s_tx_data(s_tx_data),
        .s_tx_valid(s_tx_valid), .s_tx_last(s_tx_last),
        .s_tx_ready(s_tx_ready), .m_rx_data(m_rx_data),
        .m_rx_valid(m_rx_valid), .m_rx_last(m_rx_last),
        .m_rx_ready(m_rx_ready), .tx_frame_count(tx_frame_count),
        .rx_good_frame_count(rx_good_frame_count),
        .rx_bad_frame_count(rx_bad_frame_count),
        .rx_overflow_count(rx_overflow_count)
    );

    task check_value;
        input integer actual;
        input integer expected;
        input [8*88-1:0] label_text;
        begin
            if (actual !== expected) begin
                $display("ERROR: %0s got=%0d expected=%0d",
                         label_text, actual, expected);
                errors = errors + 1;
            end
        end
    endtask

    task build_frame;
        input integer length;
        input integer pattern;
        begin
            frame_length = length;
            for (i = 0; i < frame_length; i = i + 1)
                frame[i] = (i * 8'h25) ^ pattern;
            if (frame_length > 20)
                frame[20] = 8'h11;
        end
    endtask

    task clear_output;
        begin
            output_count = 0;
            output_done = 0;
        end
    endtask

    task send_frame;
        integer send_index;
        begin
            for (send_index = 0; send_index < frame_length;
                 send_index = send_index + 1) begin
                @(negedge clk);
                s_tx_data  = frame[send_index];
                s_tx_valid = 1'b1;
                s_tx_last  = (send_index == frame_length-1);
                @(posedge clk);
                while (!s_tx_ready)
                    @(posedge clk);
            end
            @(negedge clk);
            s_tx_valid = 1'b0;
            s_tx_last  = 1'b0;
            s_tx_data  = 8'h00;
        end
    endtask

    task check_received;
        integer check_index;
        integer expected_length;
        begin
            wait (output_done != 0);
            #1;
            expected_length = (frame_length < 60) ? 60 : frame_length;
            check_value(output_count, expected_length, "MAC output frame length");
            for (check_index = 0; check_index < frame_length;
                 check_index = check_index + 1) begin
                if (received[check_index] !== frame[check_index]) begin
                    $display("ERROR: MAC byte %0d got=%02x expected=%02x",
                             check_index, received[check_index], frame[check_index]);
                    errors = errors + 1;
                end
            end
            for (check_index = frame_length; check_index < expected_length;
                 check_index = check_index + 1)
                check_value(received[check_index], 0, "MAC minimum-frame padding");
        end
    endtask

    task send_and_check;
        begin
            clear_output;
            send_frame;
            check_received;
        end
    endtask

    // Count only accepted output bytes, not every cycle for which valid is high.
    always @(posedge clk) begin
        if (reset) begin
            output_count = 0;
            output_done = 0;
        end else begin
            if (gmii_tx_en && gmii_tx_er)
                saw_tx_er = 1;
            if (m_rx_valid && m_rx_ready) begin
                if (output_count < MAX_TEST_FRAME)
                    received[output_count] = m_rx_data;
                output_count = output_count + 1;
                if (m_rx_last)
                    output_done = 1;
            end
        end
    end

    initial begin
        repeat (3) @(negedge clk);
        reset = 1'b0;

        build_frame(38, 8'ha5);
        send_and_check;
        check_value(tx_frame_count, 1, "normal TX frame counter");
        check_value(rx_good_frame_count, 1, "normal RX good-frame counter");
        $display("PASS: preamble, minimum padding, CRC-32 FCS, and IFG");

        // Stop the receiver before its first output transfer and check stability.
        build_frame(60, 8'h5a);
        clear_output;
        m_rx_ready = 1'b0;
        send_frame;
        wait (m_rx_valid);
        @(negedge clk);
        stalled_data = m_rx_data;
        stalled_last = m_rx_last;
        repeat (6) begin
            @(posedge clk);
            #1;
            check_value(m_rx_valid, 1, "RX valid during backpressure");
            check_value(m_rx_data, stalled_data, "RX data stability during backpressure");
            check_value(m_rx_last, stalled_last, "RX last stability during backpressure");
            check_value(output_count, 0, "RX transfers while ready is low");
        end
        @(negedge clk);
        m_rx_ready = 1'b1;
        check_received;
        $display("PASS: RX backpressure and output stability");

        build_frame(42, 8'h33);
        send_and_check;
        build_frame(64, 8'h71);
        send_and_check;
        $display("PASS: consecutive frames and independent padding/CRC");

        old_good = rx_good_frame_count;
        old_bad = rx_bad_frame_count;
        corrupt_data = 1'b1;
        build_frame(38, 8'ha5);
        clear_output;
        send_frame;
        wait (rx_bad_frame_count == old_bad+1);
        corrupt_data = 1'b0;
        repeat (3) @(posedge clk);
        check_value(output_done, 0, "corrupted-FCS output suppression");
        check_value(rx_good_frame_count, old_good, "good counter after bad FCS");
        $display("PASS: corrupted-FCS rejection");

        old_bad = rx_bad_frame_count;
        corrupt_preamble = 1'b1;
        build_frame(38, 8'h81);
        clear_output;
        send_frame;
        wait (rx_bad_frame_count == old_bad+1);
        corrupt_preamble = 1'b0;
        check_value(output_done, 0, "bad-preamble output suppression");
        $display("PASS: malformed-preamble rejection");

        // Removing source valid mid-frame must emit GMII TX_ER and reject the
        // resulting looped-back frame; TX_DATA is not a stallable stream state.
        old_bad = rx_bad_frame_count;
        build_frame(60, 8'h29);
        clear_output;
        saw_tx_er = 0;
        for (i = 0; i < 10; i = i + 1) begin
            @(negedge clk);
            s_tx_data = frame[i];
            s_tx_valid = 1'b1;
            s_tx_last = 1'b0;
            @(posedge clk);
            while (!s_tx_ready)
                @(posedge clk);
        end
        @(negedge clk);
        s_tx_valid = 1'b0;
        repeat (2) @(negedge clk);
        for (i = 10; i < frame_length; i = i + 1) begin
            s_tx_data = frame[i];
            s_tx_valid = 1'b1;
            s_tx_last = (i == frame_length-1);
            @(posedge clk);
            while (!s_tx_ready)
                @(posedge clk);
            @(negedge clk);
        end
        s_tx_valid = 1'b0;
        s_tx_last = 1'b0;
        wait (rx_bad_frame_count == old_bad+1);
        check_value(saw_tx_er, 1, "TX underrun propagated as GMII error");
        check_value(output_done, 0, "TX-underrun frame output suppression");
        $display("PASS: TX underrun error propagation and RX rejection");

        // A new GMII frame arriving while a validated frame is stalled in RX_OUT
        // cannot be backpressured. It must be counted once and drained as a drop.
        old_good = rx_good_frame_count;
        old_bad = rx_bad_frame_count;
        old_overflow = rx_overflow_count;
        build_frame(60, 8'h44);
        for (i = 0; i < frame_length; i = i + 1)
            saved_frame[i] = frame[i];
        clear_output;
        m_rx_ready = 1'b0;
        send_frame;
        wait (m_rx_valid);
        build_frame(60, 8'h92);
        send_frame;
        wait (dut.tx_state == dut.TX_IDLE);
        #1;
        check_value(rx_overflow_count, old_overflow+1,
                    "one overflow event per overlapping frame");
        @(negedge clk);
        m_rx_ready = 1'b1;
        for (i = 0; i < frame_length; i = i + 1)
            frame[i] = saved_frame[i];
        check_received;
        repeat (5) @(posedge clk);
        check_value(rx_good_frame_count, old_good+1,
                    "overlapping frame excluded from good counter");
        check_value(rx_bad_frame_count, old_bad,
                    "overlap counted as overflow rather than CRC failure");
        $display("PASS: overlapping-frame overflow accounting and safe drain");

        build_frame(38, 8'he3);
        send_and_check;
        $display("PASS: valid frame after overflow recovery");

        // MAX_FRAME includes the four received FCS bytes.
        build_frame(MAX_FRAME-4, 8'h1c);
        send_and_check;
        $display("PASS: maximum accepted received frame");

        old_bad = rx_bad_frame_count;
        build_frame(MAX_FRAME-3, 8'h1d);
        clear_output;
        send_frame;
        wait (rx_bad_frame_count == old_bad+1);
        check_value(output_done, 0, "oversized-frame output suppression");
        $display("PASS: oversized received frame rejection");

        // Reset while output is stalled flushes the buffered frame and counters.
        build_frame(60, 8'h6c);
        clear_output;
        m_rx_ready = 1'b0;
        send_frame;
        wait (m_rx_valid);
        @(negedge clk);
        reset = 1'b1;
        @(posedge clk);
        #1;
        check_value(m_rx_valid, 0, "RX valid cleared by reset");
        check_value(rx_good_frame_count, 0, "good counter cleared by reset");
        check_value(rx_bad_frame_count, 0, "bad counter cleared by reset");
        check_value(rx_overflow_count, 0, "overflow counter cleared by reset");
        @(negedge clk);
        reset = 1'b0;
        m_rx_ready = 1'b1;
        build_frame(38, 8'h7d);
        send_and_check;
        check_value(rx_good_frame_count, 1, "post-reset good counter");
        $display("PASS: reset during RX backpressure and post-reset recovery");

        if (errors == 0) begin
            $display("ALL ETHERNET MAC TESTS PASSED");
            $finish;
        end else begin
            $fatal(1, "FAIL: %0d MAC error(s)", errors);
        end
    end

    initial begin
        #200000;
        $fatal(1, "FAIL: MAC timeout TX=%0d RX=%0d good=%0d bad=%0d overflow=%0d",
               dut.tx_state, dut.rx_state, rx_good_frame_count,
               rx_bad_frame_count, rx_overflow_count);
    end
endmodule
