`timescale 1ns/1ps

module stack_test_channel (
    input wire [63:0] channel_input,
    output reg [63:0] channel_output
);
    real vin;
    real state;
    initial begin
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
    localparam MAX_TEST_FRAME = 128;

    reg clk = 1'b0;
    reg os_ref_clk = 1'b0;
    reg reset = 1'b1;
    reg link_enable = 1'b0;
    reg source_corrupt_data = 1'b0;

    reg [7:0] frame [0:MAX_TEST_FRAME-1];
    reg [7:0] received [0:2][0:MAX_TEST_FRAME-1];
    integer frame_length;
    integer rx_counts [0:2];
    integer completed_length [0:2];
    integer frame_done [0:2];
    integer errors = 0;
    integer checksum_work;
    integer i;
    integer port_index;
    integer old_pcs_errors;

    reg [7:0] source_data = 0;
    reg source_valid = 1'b0;
    reg source_last = 1'b0;
    wire source_ready;
    wire [7:0] source_mac_txd;
    wire source_mac_tx_en;
    wire source_mac_tx_er;
    wire [7:0] source_phy_txd = (source_corrupt_data &&
                                  (source_mac_txd == 8'h11)) ?
                                 (source_mac_txd ^ 8'h01) : source_mac_txd;
    wire [63:0] source_serial;
    wire [63:0] ingress_serial;
    wire [191:0] egress_serial;
    wire [191:0] destination_serial;

    wire [23:0] destination_rxd;
    wire [2:0] destination_rx_dv;
    wire [2:0] destination_rx_er;
    wire [2:0] destination_link_up;
    wire [23:0] destination_frame_data;
    wire [2:0] destination_frame_valid;
    wire [2:0] destination_frame_last;
    wire [95:0] destination_good_frames;
    wire [95:0] destination_bad_frames;

    wire ingress_link_up;
    wire [15:0] ingress_pcs_errors;
    wire [31:0] ingress_good_frames;
    wire [31:0] ingress_bad_frames;
    wire [31:0] routed_frames;
    wire [31:0] dropped_frames;
    wire [31:0] checksum_errors;
    wire [31:0] ttl_errors;
    wire [31:0] no_route_errors;

    always #4 clk = ~clk;
    always #0.05 os_ref_clk = ~os_ref_clk;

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
        .gmii_txd(source_phy_txd), .gmii_tx_en(source_mac_tx_en),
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
        .ingress_pcs_errors(ingress_pcs_errors),
        .ingress_good_frames(ingress_good_frames),
        .ingress_bad_frames(ingress_bad_frames),
        .routed_frames(routed_frames), .dropped_frames(dropped_frames),
        .checksum_errors(checksum_errors), .ttl_errors(ttl_errors),
        .no_route_errors(no_route_errors)
    );

    genvar destination_index;
    generate
        for (destination_index = 0; destination_index < 3;
             destination_index = destination_index + 1) begin : destinations
            stack_test_channel channel (
                .channel_input(egress_serial[destination_index*64 +: 64]),
                .channel_output(destination_serial[destination_index*64 +: 64])
            );

            phy_1000base_x_behavioral phy (
                .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
                .link_enable(link_enable), .error_inject(1'b0),
                .gmii_txd(8'h00), .gmii_tx_en(1'b0), .gmii_tx_er(1'b0),
                .gmii_rxd(destination_rxd[destination_index*8 +: 8]),
                .gmii_rx_dv(destination_rx_dv[destination_index]),
                .gmii_rx_er(destination_rx_er[destination_index]),
                .gmii_crs(), .gmii_col(), .tx_analog(),
                .rx_analog(destination_serial[destination_index*64 +: 64]),
                .link_up(destination_link_up[destination_index]),
                .rx_aligned(), .cdr_lock(), .receiving(), .transmitting(),
                .rx_error_count(), .rx_fifo_overflow()
            );

            eth_mac_1000base_x mac (
                .clk(clk), .reset(reset), .gmii_txd(), .gmii_tx_en(), .gmii_tx_er(),
                .gmii_rxd(destination_rxd[destination_index*8 +: 8]),
                .gmii_rx_dv(destination_rx_dv[destination_index]),
                .gmii_rx_er(destination_rx_er[destination_index]),
                .s_tx_data(8'h00), .s_tx_valid(1'b0), .s_tx_last(1'b0),
                .s_tx_ready(),
                .m_rx_data(destination_frame_data[destination_index*8 +: 8]),
                .m_rx_valid(destination_frame_valid[destination_index]),
                .m_rx_last(destination_frame_last[destination_index]),
                .m_rx_ready(1'b1), .tx_frame_count(),
                .rx_good_frame_count(destination_good_frames[destination_index*32 +: 32]),
                .rx_bad_frame_count(destination_bad_frames[destination_index*32 +: 32]),
                .rx_overflow_count()
            );

            always @(posedge clk) begin
                if (reset) begin
                    rx_counts[destination_index] = 0;
                    completed_length[destination_index] = 0;
                    frame_done[destination_index] = 0;
                end else if (destination_frame_valid[destination_index]) begin
                    if (rx_counts[destination_index] < MAX_TEST_FRAME)
                        received[destination_index][rx_counts[destination_index]] =
                            destination_frame_data[destination_index*8 +: 8];
                    if (destination_frame_last[destination_index]) begin
                        completed_length[destination_index] =
                            rx_counts[destination_index] + 1;
                        frame_done[destination_index] = frame_done[destination_index] + 1;
                        rx_counts[destination_index] = 0;
                    end else begin
                        rx_counts[destination_index] = rx_counts[destination_index] + 1;
                    end
                end
            end
        end
    endgenerate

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

    task update_checksum;
        integer word_index;
        reg [15:0] checksum_value;
        begin
            frame[24] = 0;
            frame[25] = 0;
            checksum_work = 0;
            for (word_index = 0; word_index < 10; word_index = word_index + 1)
                checksum_work = checksum_work +
                    {frame[14+word_index*2], frame[15+word_index*2]};
            while (checksum_work > 16'hFFFF)
                checksum_work = (checksum_work & 16'hFFFF) +
                                (checksum_work >> 16);
            checksum_value = ~checksum_work[15:0];
            frame[24] = checksum_value[15:8];
            frame[25] = checksum_value[7:0];
        end
    endtask

    task build_frame;
        input [31:0] destination_ip;
        input integer ttl;
        input integer length;
        input integer payload_pattern;
        begin
            frame_length = length;
            for (i = 0; i < frame_length; i = i + 1)
                frame[i] = 8'h00;
            for (i = 0; i < 6; i = i + 1) begin
                frame[i] = 8'haa;
                frame[6+i] = 8'hbb;
            end
            frame[12] = 8'h08;
            frame[13] = 8'h00;
            frame[14] = 8'h45;
            frame[16] = 8'h00;
            frame[17] = frame_length - 14;
            frame[18] = 8'h12;
            frame[19] = 8'h34;
            frame[22] = ttl;
            frame[23] = 8'd17;
            {frame[30], frame[31], frame[32], frame[33]} = destination_ip;
            for (i = 34; i < frame_length; i = i + 1)
                frame[i] = (i * 8'h25) ^ payload_pattern;
            if (frame_length > 20)
                frame[20] = 8'h11;
            update_checksum;
        end
    endtask

    task send_frame;
        integer send_index;
        begin
            for (send_index = 0; send_index < frame_length;
                 send_index = send_index + 1) begin
                @(negedge clk);
                source_data  = frame[send_index];
                source_valid = 1'b1;
                source_last  = (send_index == frame_length-1);
                @(posedge clk);
                while (!source_ready)
                    @(posedge clk);
            end
            @(negedge clk);
            source_valid = 1'b0;
            source_last = 1'b0;
            source_data = 8'h00;
        end
    endtask

    task send_and_check;
        input integer expected_port;
        integer old_routed;
        integer old_dropped;
        integer old_done [0:2];
        integer check_index;
        integer expected_length;
        reg [47:0] expected_destination;
        reg [47:0] expected_source;
        begin
            old_routed = routed_frames;
            old_dropped = dropped_frames;
            for (check_index = 0; check_index < 3; check_index = check_index + 1)
                old_done[check_index] = frame_done[check_index];
            send_frame;
            wait (frame_done[expected_port] == old_done[expected_port]+1);
            #100;
            case (expected_port)
                0: begin
                    expected_destination = 48'h020000000010;
                    expected_source = 48'h020000000020;
                end
                1: begin
                    expected_destination = 48'h020000000011;
                    expected_source = 48'h020000000021;
                end
                default: begin
                    expected_destination = 48'h020000000012;
                    expected_source = 48'h020000000022;
                end
            endcase
            expected_length = (frame_length < 60) ? 60 : frame_length;
            check_value(routed_frames, old_routed+1, "full-stack routed counter");
            check_value(dropped_frames, old_dropped, "full-stack dropped counter");
            check_value(completed_length[expected_port], expected_length,
                        "full-stack destination frame length");
            for (check_index = 0; check_index < 3; check_index = check_index + 1)
                if (check_index != expected_port)
                    check_value(frame_done[check_index], old_done[check_index],
                                "frame emitted only on selected egress");
            for (check_index = 0; check_index < 6; check_index = check_index + 1) begin
                if (received[expected_port][check_index] !==
                    expected_destination[47-check_index*8 -: 8]) begin
                    $display("ERROR: port %0d destination MAC byte %0d",
                             expected_port, check_index);
                    errors = errors + 1;
                end
                if (received[expected_port][6+check_index] !==
                    expected_source[47-check_index*8 -: 8]) begin
                    $display("ERROR: port %0d source MAC byte %0d",
                             expected_port, check_index);
                    errors = errors + 1;
                end
            end
            for (check_index = 12; check_index < frame_length;
                 check_index = check_index + 1) begin
                if ((check_index != 22) && (check_index != 24) &&
                    (check_index != 25) &&
                    (received[expected_port][check_index] !== frame[check_index])) begin
                    $display("ERROR: port %0d byte %0d got=%02x expected=%02x",
                             expected_port, check_index,
                             received[expected_port][check_index], frame[check_index]);
                    errors = errors + 1;
                end
            end
            check_value(received[expected_port][22], frame[22]-1,
                        "full-stack decremented TTL");
            for (check_index = frame_length; check_index < expected_length;
                 check_index = check_index + 1)
                check_value(received[expected_port][check_index], 0,
                            "full-stack minimum-frame padding");
            checksum_work = 0;
            for (check_index = 0; check_index < 10; check_index = check_index + 1)
                checksum_work = checksum_work +
                    {received[expected_port][14+check_index*2],
                     received[expected_port][15+check_index*2]};
            while (checksum_work > 16'hFFFF)
                checksum_work = (checksum_work & 16'hFFFF) +
                                (checksum_work >> 16);
            check_value(checksum_work, 16'hffff, "full-stack output IPv4 checksum");
        end
    endtask

    task send_and_expect_router_drop;
        input integer kind;
        integer old_dropped;
        integer old_routed;
        integer old_checksum;
        integer old_ttl;
        integer old_no_route;
        integer old_done [0:2];
        begin
            old_dropped = dropped_frames;
            old_routed = routed_frames;
            old_checksum = checksum_errors;
            old_ttl = ttl_errors;
            old_no_route = no_route_errors;
            for (i = 0; i < 3; i = i + 1)
                old_done[i] = frame_done[i];
            send_frame;
            wait (dropped_frames == old_dropped+1);
            repeat (20) @(posedge clk);
            #1;
            check_value(routed_frames, old_routed, "routed counter after full-stack drop");
            for (i = 0; i < 3; i = i + 1)
                check_value(frame_done[i], old_done[i], "no destination frame after drop");
            if (kind == 1)
                check_value(checksum_errors, old_checksum+1, "full-stack checksum errors");
            if (kind == 2)
                check_value(ttl_errors, old_ttl+1, "full-stack TTL errors");
            if (kind == 3)
                check_value(no_route_errors, old_no_route+1, "full-stack no-route errors");
        end
    endtask

    task wait_link_state;
        input expected_state;
        integer wait_count;
        begin
            wait_count = 0;
            while ((ingress_link_up !== expected_state) && (wait_count < 2000)) begin
                @(posedge clk);
                wait_count = wait_count + 1;
            end
            if (ingress_link_up !== expected_state) begin
                $display("ERROR: link recovery wait expected=%b actual=%b pcs_errors=%0d cdr=%b aligned=%b commas=%0d",
                         expected_state, ingress_link_up, ingress_pcs_errors,
                         dut.ingress_phy.cdr_lock, dut.ingress_phy.u_pcs.rx_aligned,
                         dut.ingress_phy.u_pcs.comma_count);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        for (port_index = 0; port_index < 3; port_index = port_index + 1) begin
            rx_counts[port_index] = 0;
            completed_length[port_index] = 0;
            frame_done[port_index] = 0;
        end

        #12;
        reset = 1'b0;
        link_enable = 1'b1;
        wait (ingress_link_up && (destination_link_up == 3'b111));
        $display("PASS: ingress and all three serial egress links synchronized");

        build_frame(32'hc0a80214, 64, FRAME_LEN, 8'ha6);
        send_and_check(1);
        $display("PASS: serial routed frame through port 1");

        build_frame(32'hc0a80120, 64, FRAME_LEN, 8'h52);
        send_and_check(0);
        $display("PASS: serial routed frame through port 0");

        build_frame(32'h0a050607, 64, 64, 8'h91);
        send_and_check(2);
        $display("PASS: unpadded serial routed frame through port 2");

        build_frame(32'hc0a80214, 64, FRAME_LEN, 8'h13);
        frame[24] = frame[24] ^ 8'h01;
        send_and_expect_router_drop(1);
        $display("PASS: full-stack bad-checksum drop without egress frame");

        build_frame(32'hc0a80214, 1, FRAME_LEN, 8'h11);
        send_and_expect_router_drop(2);
        $display("PASS: full-stack TTL-exhaustion drop without egress frame");

        build_frame(32'hcb007109, 64, FRAME_LEN, 8'h12);
        send_and_expect_router_drop(3);
        $display("PASS: full-stack no-route drop without egress frame");

        // Corrupt one GMII data octet after source FCS generation. The serial
        // link remains healthy, but the ingress MAC must reject the bad FCS.
        old_pcs_errors = ingress_bad_frames;
        source_corrupt_data = 1'b1;
        build_frame(32'hc0a80214, 64, FRAME_LEN, 8'ha5);
        send_frame;
        wait (ingress_bad_frames == old_pcs_errors+1);
        source_corrupt_data = 1'b0;
        repeat (20) @(posedge clk);
        check_value(routed_frames, 3, "bad-FCS frame excluded from routing");
        check_value(dropped_frames, 3, "bad FCS is a MAC drop, not router drop");
        $display("PASS: serial-integrated bad-FCS rejection at ingress MAC");

        build_frame(32'hc0a80214, 64, FRAME_LEN, 8'h27);
        send_and_check(1);
        $display("PASS: valid routed traffic after all protocol/MAC drops");

        // Exercise complete link disable/re-enable at the integrated level.
        // Directed recovered-bit disparity faults and error-burst recovery are
        // covered independently in tb_pcs_sync_hardening; continuous serial
        // inversion is not assumed to be an error under every RD/channel state.
        @(negedge clk);
        link_enable = 1'b0;
        wait_link_state(1'b0);
        repeat (20) @(posedge clk);
        check_value(destination_link_up, 0, "all destination links disabled");
        @(negedge clk);
        link_enable = 1'b1;
        wait_link_state(1'b1);
        wait (destination_link_up == 3'b111);
        $display("PASS: link disable/re-enable and COM reacquisition on all ports");

        build_frame(32'h0a050607, 64, FRAME_LEN, 8'h38);
        send_and_check(2);
        $display("PASS: valid routed traffic after serial-link recovery");

        if (errors == 0) begin
            $display("ALL 1000BASE-X ETHERNET/IP FULL-STACK TESTS PASSED");
            $finish;
        end else begin
            $fatal(1, "FAIL: %0d full-stack error(s)", errors);
        end
    end

    initial begin
        #500000;
        $fatal(1, "FAIL: full-stack timeout ingress=%b destinations=%b routed=%0d dropped=%0d pcs_errors=%0d",
               ingress_link_up, destination_link_up, routed_frames,
               dropped_frames, ingress_pcs_errors);
    end
endmodule
