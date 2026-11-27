`timescale 1ns/1ps

module tb_eth_mac_1000base_x;
    localparam ORIGINAL_LEN = 38;
    localparam PADDED_LEN = 60;
    reg clk = 0;
    reg reset = 1;
    reg [7:0] s_tx_data = 0;
    reg s_tx_valid = 0;
    reg s_tx_last = 0;
    wire s_tx_ready;
    wire [7:0] gmii_txd;
    wire gmii_tx_en;
    wire gmii_tx_er;
    wire [7:0] m_rx_data;
    wire m_rx_valid;
    wire m_rx_last;
    wire [31:0] tx_frame_count;
    wire [31:0] rx_good_frame_count;
    wire [31:0] rx_bad_frame_count;
    reg corrupt_enable = 0;
    reg [7:0] frame [0:ORIGINAL_LEN-1];
    reg [7:0] received [0:PADDED_LEN-1];
    integer i;
    integer rx_count = 0;
    integer errors = 0;

    always #4 clk = ~clk;

    wire [7:0] loopback_data = (corrupt_enable && (gmii_txd == 8'h11)) ?
                               (gmii_txd ^ 8'h01) : gmii_txd;

    eth_mac_1000base_x dut (
        .clk(clk), .reset(reset), .gmii_txd(gmii_txd),
        .gmii_tx_en(gmii_tx_en), .gmii_tx_er(gmii_tx_er),
        .gmii_rxd(loopback_data), .gmii_rx_dv(gmii_tx_en),
        .gmii_rx_er(gmii_tx_er), .s_tx_data(s_tx_data),
        .s_tx_valid(s_tx_valid), .s_tx_last(s_tx_last),
        .s_tx_ready(s_tx_ready), .m_rx_data(m_rx_data),
        .m_rx_valid(m_rx_valid), .m_rx_last(m_rx_last),
        .m_rx_ready(1'b1), .tx_frame_count(tx_frame_count),
        .rx_good_frame_count(rx_good_frame_count),
        .rx_bad_frame_count(rx_bad_frame_count), .rx_overflow_count()
    );

    task send_frame;
        begin
            for (i = 0; i < ORIGINAL_LEN; i = i + 1) begin
                @(negedge clk);
                s_tx_data  = frame[i];
                s_tx_valid = 1'b1;
                s_tx_last  = (i == ORIGINAL_LEN-1);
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

    always @(posedge clk) begin
        if (!reset && m_rx_valid) begin
            if (rx_count < PADDED_LEN)
                received[rx_count] = m_rx_data;
            rx_count = rx_count + 1;
            if (m_rx_last && (rx_count != PADDED_LEN)) begin
                $display("ERROR: RX last at byte count %0d", rx_count);
                errors = errors + 1;
            end
        end
    end

    initial begin
        for (i = 0; i < ORIGINAL_LEN; i = i + 1)
            frame[i] = i ^ 8'hA5;
        frame[20] = 8'h11;

        #12;
        reset = 0;
        send_frame;
        wait (rx_count == PADDED_LEN);
        for (i = 0; i < ORIGINAL_LEN; i = i + 1) begin
            if (received[i] !== frame[i]) begin
                $display("ERROR: MAC byte %0d got %02x expected %02x",
                         i, received[i], frame[i]);
                errors = errors + 1;
            end
        end
        for (i = ORIGINAL_LEN; i < PADDED_LEN; i = i + 1) begin
            if (received[i] !== 8'h00) begin
                $display("ERROR: padding byte %0d is %02x", i, received[i]);
                errors = errors + 1;
            end
        end
        if ((tx_frame_count != 1) || (rx_good_frame_count != 1)) begin
            $display("ERROR: normal frame counters TX=%0d good=%0d",
                     tx_frame_count, rx_good_frame_count);
            errors = errors + 1;
        end else begin
            $display("MAC preamble, minimum padding, CRC-32 FCS, and IFG passed");
        end

        wait (dut.tx_state == dut.TX_IDLE);
        corrupt_enable = 1'b1;
        send_frame;
        wait (rx_bad_frame_count == 1);
        corrupt_enable = 1'b0;
        repeat (20) @(posedge clk);
        if ((rx_count != PADDED_LEN) || (rx_good_frame_count != 1)) begin
            $display("ERROR: corrupted FCS frame was not dropped");
            errors = errors + 1;
        end else begin
            $display("MAC rejected the deliberately corrupted frame");
        end

        if (errors == 0)
            $display("ALL ETHERNET MAC TESTS PASSED");
        else
            $display("FAIL: %0d MAC error(s)", errors);
        $finish;
    end

    initial begin
        #20000;
        $display("FAIL: MAC timeout TX=%0d good=%0d bad=%0d rx_count=%0d",
                 tx_frame_count, rx_good_frame_count, rx_bad_frame_count, rx_count);
        $finish;
    end
endmodule
