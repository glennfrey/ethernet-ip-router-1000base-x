`timescale 1ns/1ps

module stack_test_channel (
    input wire [63:0] channel_input,
    output reg [63:0] channel_output
);
    real vin;
    real state;
    initial begin
        // Avoid sampling a possibly undriven net at time zero. A negative NRZ
        // level is a defined, benign idle starting point for this test channel.
        vin = -0.8;
        state = -0.8;
        channel_output = $realtobits(-0.6);
        forever begin
            #0.025;
            vin = $bitstoreal(channel_input);
            state = state + 0.30 * (vin - state);
            channel_output = $realtobits(0.75 * state);
        end
    end
endmodule

module tb_eth_ip_router_full_stack;
    localparam FRAME_LEN = 42;
    localparam PADDED_LEN = 60;
    reg clk = 0;
    reg os_ref_clk = 0;
    reg reset = 1;
    reg link_enable = 0;
    reg [7:0] frame [0:FRAME_LEN-1];
    reg [7:0] received [0:PADDED_LEN-1];
    reg [47:0] expected_destination = 48'h020000000011;
    reg [47:0] expected_source = 48'h020000000021;
    reg [7:0] source_data = 0;
    reg source_valid = 0;
    reg source_last = 0;
    wire source_ready;
    wire [7:0] source_mac_txd;
    wire source_mac_tx_en;
    wire source_mac_tx_er;
    wire [63:0] source_serial;
    wire [63:0] ingress_serial;
    wire [191:0] egress_serial;
    wire [63:0] destination_serial;
    wire [7:0] destination_rxd;
    wire destination_rx_dv;
    wire destination_rx_er;
    wire destination_link_up;
    wire [7:0] destination_frame_data;
    wire destination_frame_valid;
    wire destination_frame_last;
    wire ingress_link_up;
    wire [31:0] routed_frames;
    wire [31:0] dropped_frames;
    wire [31:0] destination_good_frames;
    wire [31:0] destination_bad_frames;
    integer i;
    integer rx_count = 0;
    integer errors = 0;
    integer checksum_work;

    always #4 clk = ~clk;
    always #0.05 os_ref_clk = ~os_ref_clk;

    // Source Ethernet MAC and 1000BASE-X-oriented serial PHY.
    eth_mac_1000base_x source_mac (
        .clk(clk), .reset(reset), .gmii_txd(source_mac_txd),
        .gmii_tx_en(source_mac_tx_en), .gmii_tx_er(source_mac_tx_er),
        .gmii_rxd(8'h00), .gmii_rx_dv(1'b0), .gmii_rx_er(1'b0),
        .s_tx_data(source_data), .s_tx_valid(source_valid),
        .s_tx_last(source_last), .s_tx_ready(source_ready),
        .m_rx_data(), .m_rx_valid(), .m_rx_last(), .m_rx_ready(1'b0),
        .tx_frame_count(), .rx_good_frame_count(), .rx_bad_frame_count(),
        .rx_overflow_count()
    );

    phy_1000base_x_behavioral source_phy (
        .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
        .link_enable(link_enable), .error_inject(1'b0),
        .gmii_txd(source_mac_txd), .gmii_tx_en(source_mac_tx_en),
        .gmii_tx_er(source_mac_tx_er), .gmii_rxd(), .gmii_rx_dv(),
        .gmii_rx_er(), .gmii_crs(), .gmii_col(), .tx_analog(source_serial),
        .rx_analog(64'h0), .link_up(), .rx_aligned(), .cdr_lock(),
        .receiving(), .transmitting(), .rx_error_count(), .rx_fifo_overflow()
    );

    stack_test_channel source_to_router(
        .channel_input(source_serial), .channel_output(ingress_serial)
    );

    eth_ip_router_1000base_x dut (
        .clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
        .link_enable(link_enable), .ingress_rx_analog(ingress_serial),
        .egress_tx_analog(egress_serial), .ingress_link_up(ingress_link_up),
        .ingress_pcs_errors(), .ingress_good_frames(), .ingress_bad_frames(),
        .routed_frames(routed_frames), .dropped_frames(dropped_frames),
        .checksum_errors(), .ttl_errors(), .no_route_errors()
    );

    // Observe routed port 1 through a second serial link and destination MAC.
    stack_test_channel router_to_destination(
        .channel_input(egress_serial[127:64]), .channel_output(destination_serial)
    );

    phy_1000base_x_behavioral destination_phy (
        .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
        .link_enable(link_enable), .error_inject(1'b0),
        .gmii_txd(8'h00), .gmii_tx_en(1'b0), .gmii_tx_er(1'b0),
        .gmii_rxd(destination_rxd), .gmii_rx_dv(destination_rx_dv),
        .gmii_rx_er(destination_rx_er), .gmii_crs(), .gmii_col(),
        .tx_analog(), .rx_analog(destination_serial), .link_up(destination_link_up),
        .rx_aligned(), .cdr_lock(), .receiving(), .transmitting(),
        .rx_error_count(), .rx_fifo_overflow()
    );

    eth_mac_1000base_x destination_mac (
        .clk(clk), .reset(reset), .gmii_txd(), .gmii_tx_en(), .gmii_tx_er(),
        .gmii_rxd(destination_rxd), .gmii_rx_dv(destination_rx_dv),
        .gmii_rx_er(destination_rx_er), .s_tx_data(8'h00),
        .s_tx_valid(1'b0), .s_tx_last(1'b0), .s_tx_ready(),
        .m_rx_data(destination_frame_data), .m_rx_valid(destination_frame_valid),
        .m_rx_last(destination_frame_last), .m_rx_ready(1'b1),
        .tx_frame_count(), .rx_good_frame_count(destination_good_frames),
        .rx_bad_frame_count(destination_bad_frames), .rx_overflow_count()
    );

    always @(posedge clk) begin
        if (!reset && destination_frame_valid) begin
            if (rx_count < PADDED_LEN)
                received[rx_count] = destination_frame_data;
            rx_count = rx_count + 1;
        end
    end

    initial begin
        for (i = 0; i < FRAME_LEN; i = i + 1)
            frame[i] = 8'h00;
        for (i = 0; i < 6; i = i + 1) begin
            frame[i] = 8'hAA;
            frame[6+i] = 8'hBB;
        end
        frame[12] = 8'h08;
        frame[13] = 8'h00;
        frame[14] = 8'h45;
        frame[16] = 8'h00;
        frame[17] = 8'd28;
        frame[18] = 8'h12;
        frame[19] = 8'h34;
        frame[22] = 8'd64;
        frame[23] = 8'd17;
        frame[26] = 8'd192;
        frame[27] = 8'd168;
        frame[28] = 8'd10;
        frame[29] = 8'd10;
        frame[30] = 8'd192;
        frame[31] = 8'd168;
        frame[32] = 8'd2;
        frame[33] = 8'd20;
        for (i = 34; i < FRAME_LEN; i = i + 1)
            frame[i] = 8'h80 + i;

        frame[24] = 0;
        frame[25] = 0;
        checksum_work = 0;
        for (i = 0; i < 10; i = i + 1)
            checksum_work = checksum_work + {frame[14+i*2], frame[15+i*2]};
        while (checksum_work > 16'hFFFF)
            checksum_work = (checksum_work & 16'hFFFF) + (checksum_work >> 16);
        {frame[24], frame[25]} = ~checksum_work[15:0];

        #12;
        reset = 0;
        link_enable = 1;
        wait (ingress_link_up && destination_link_up);
        $display("Full-stack serial links synchronized at %0t", $time);

        for (i = 0; i < FRAME_LEN; i = i + 1) begin
            @(negedge clk);
            source_data  = frame[i];
            source_valid = 1'b1;
            source_last  = (i == FRAME_LEN-1);
            @(posedge clk);
            while (!source_ready)
                @(posedge clk);
        end
        @(negedge clk);
        source_valid = 0;
        source_last = 0;
        source_data = 0;

        wait (rx_count == PADDED_LEN);
        #100;
        if ((routed_frames != 1) || (dropped_frames != 0) ||
            (destination_good_frames != 1) || (destination_bad_frames != 0)) begin
            $display("ERROR: full-stack counters routed=%0d dropped=%0d good=%0d bad=%0d",
                     routed_frames, dropped_frames,
                     destination_good_frames, destination_bad_frames);
            errors = errors + 1;
        end

        for (i = 0; i < 6; i = i + 1) begin
            if (received[i] !== expected_destination[47-i*8 -: 8]) begin
                $display("ERROR: full-stack destination MAC byte %0d", i);
                errors = errors + 1;
            end
            if (received[6+i] !== expected_source[47-i*8 -: 8]) begin
                $display("ERROR: full-stack source MAC byte %0d", i);
                errors = errors + 1;
            end
        end
        if (received[22] !== 8'd63) begin
            $display("ERROR: full-stack TTL %0d", received[22]);
            errors = errors + 1;
        end
        for (i = 34; i < FRAME_LEN; i = i + 1) begin
            if (received[i] !== frame[i]) begin
                $display("ERROR: full-stack payload byte %0d got %02x expected %02x",
                         i, received[i], frame[i]);
                errors = errors + 1;
            end
        end
        for (i = FRAME_LEN; i < PADDED_LEN; i = i + 1) begin
            if (received[i] !== 8'h00) begin
                $display("ERROR: full-stack padding byte %0d", i);
                errors = errors + 1;
            end
        end

        checksum_work = 0;
        for (i = 0; i < 10; i = i + 1)
            checksum_work = checksum_work + {received[14+i*2], received[15+i*2]};
        while (checksum_work > 16'hFFFF)
            checksum_work = (checksum_work & 16'hFFFF) + (checksum_work >> 16);
        if (checksum_work != 16'hFFFF) begin
            $display("ERROR: full-stack output IPv4 checksum");
            errors = errors + 1;
        end

        if (errors == 0)
            $display("ALL 1000BASE-X ETHERNET/IP FULL-STACK TESTS PASSED");
        else
            $display("FAIL: %0d full-stack error(s)", errors);
        $finish;
    end

    initial begin
        #50000;
        $display("FAIL: full-stack timeout ingress=%b destination=%b dest_cdr=%b dest_align=%b dest_commas=%0d routed=%0d rx=%0d good=%0d bad=%0d",
                 ingress_link_up, destination_link_up, destination_phy.cdr_lock,
                 destination_phy.u_pcs.rx_aligned, destination_phy.u_pcs.comma_count,
                 routed_frames, rx_count, destination_good_frames,
                 destination_bad_frames);
        $finish;
    end
endmodule
