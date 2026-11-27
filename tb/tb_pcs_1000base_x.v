`timescale 1ns/1ps

module pcs_test_channel (
    input wire [63:0] channel_input,
    output reg [63:0] channel_output
);
    real vin;
    real state;
    initial begin
        vin = $bitstoreal(channel_input);
        state = vin;
        channel_output = $realtobits(vin);
        forever begin
            #0.025;
            vin = $bitstoreal(channel_input);
            state = state + 0.30 * (vin - state);
            channel_output = $realtobits(0.75 * state);
        end
    end
endmodule

module tb_pcs_1000base_x;
    localparam PAYLOAD_LEN = 20;
    reg clk = 0;
    reg os_ref_clk = 0;
    reg reset = 1;
    reg link_enable = 0;
    reg a_tx_en = 0;
    reg a_tx_er = 0;
    reg [7:0] a_txd = 0;
    reg [7:0] expected [0:PAYLOAD_LEN-1];
    reg [7:0] received [0:PAYLOAD_LEN-1];
    integer i;
    integer rx_count = 0;
    integer errors = 0;
    integer seen_sfd = 0;
    integer saw_rx_er = 0;
    wire [63:0] a_tx_analog;
    wire [63:0] b_tx_analog;
    wire [63:0] a_rx_analog;
    wire [63:0] b_rx_analog;
    wire a_link_up;
    wire b_link_up;
    wire [7:0] b_rxd;
    wire b_rx_dv;
    wire b_rx_er;

    always #4 clk = ~clk;
    always #0.05 os_ref_clk = ~os_ref_clk;

    phy_1000base_x_behavioral phy_a (
        .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
        .link_enable(link_enable), .error_inject(1'b0),
        .gmii_txd(a_txd), .gmii_tx_en(a_tx_en), .gmii_tx_er(a_tx_er),
        .gmii_rxd(), .gmii_rx_dv(), .gmii_rx_er(), .gmii_crs(), .gmii_col(),
        .tx_analog(a_tx_analog), .rx_analog(a_rx_analog), .link_up(a_link_up),
        .rx_aligned(), .cdr_lock(), .receiving(), .transmitting(),
        .rx_error_count(), .rx_fifo_overflow()
    );

    phy_1000base_x_behavioral phy_b (
        .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
        .link_enable(link_enable), .error_inject(1'b0),
        .gmii_txd(8'h00), .gmii_tx_en(1'b0), .gmii_tx_er(1'b0),
        .gmii_rxd(b_rxd), .gmii_rx_dv(b_rx_dv), .gmii_rx_er(b_rx_er),
        .gmii_crs(), .gmii_col(), .tx_analog(b_tx_analog),
        .rx_analog(b_rx_analog), .link_up(b_link_up), .rx_aligned(),
        .cdr_lock(), .receiving(), .transmitting(), .rx_error_count(),
        .rx_fifo_overflow()
    );

    pcs_test_channel a_to_b(.channel_input(a_tx_analog), .channel_output(b_rx_analog));
    pcs_test_channel b_to_a(.channel_input(b_tx_analog), .channel_output(a_rx_analog));

    task send_payload;
        input inject_v;
        begin
            @(negedge clk);
            a_tx_en = 1'b1;
            a_tx_er = 1'b0;
            a_txd = 8'h55;
            repeat (6) @(negedge clk);
            a_txd = 8'hD5;
            @(negedge clk);
            for (i = 0; i < PAYLOAD_LEN; i = i + 1) begin
                a_txd = expected[i];
                a_tx_er = inject_v && (i == 5);
                @(negedge clk);
            end
            a_tx_en = 1'b0;
            a_tx_er = 1'b0;
            a_txd = 8'h00;
        end
    endtask

    always @(posedge clk) begin
        if (!reset && b_rx_dv) begin
            if (!seen_sfd) begin
                if (b_rxd == 8'hD5)
                    seen_sfd = 1;
            end else if (rx_count < PAYLOAD_LEN) begin
                received[rx_count] = b_rxd;
                if (b_rx_er)
                    saw_rx_er = 1;
                rx_count = rx_count + 1;
            end
        end
    end

    initial begin
        for (i = 0; i < PAYLOAD_LEN; i = i + 1)
            expected[i] = (i * 8'h25) ^ 8'hA6;
        expected[0] = 8'h00;
        expected[1] = 8'hBC;
        expected[2] = 8'hFF;

        #12;
        reset = 0;
        link_enable = 1;
        wait (a_link_up && b_link_up);
        $display("1000BASE-X-oriented PCS links synchronized at %0t", $time);

        send_payload(1'b0);
        wait (rx_count == PAYLOAD_LEN);
        for (i = 0; i < PAYLOAD_LEN; i = i + 1) begin
            if (received[i] !== expected[i]) begin
                $display("ERROR: PCS byte %0d got %02x expected %02x",
                         i, received[i], expected[i]);
                errors = errors + 1;
            end
        end
        if (saw_rx_er) begin
            $display("ERROR: unexpected RX_ER on normal frame");
            errors = errors + 1;
        end
        $display("PCS /I/-/S/-/T/-/R/ normal packet path checked at %0t", $time);

        // Return to idle and verify that /V/ maps to GMII RX_ER.
        repeat (20) @(negedge clk);
        rx_count = 0;
        seen_sfd = 0;
        saw_rx_er = 0;
        send_payload(1'b1);
        wait (rx_count == PAYLOAD_LEN);
        if (!saw_rx_er) begin
            $display("ERROR: /V/ did not produce GMII RX_ER");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("ALL 1000BASE-X-ORIENTED PCS TESTS PASSED");
        else
            $display("FAIL: %0d PCS error(s)", errors);
        $finish;
    end

    initial begin
        #30000;
        $display("FAIL: PCS timeout link A=%b B=%b cdr A=%b B=%b align B=%b rx_count=%0d",
                 a_link_up, b_link_up, phy_a.cdr_lock, phy_b.cdr_lock,
                 phy_b.u_pcs.rx_aligned, rx_count);
        $finish;
    end
endmodule
