`timescale 1ns/1ps

module tb_ipv4_router_1x3;
    localparam MAX_TEST_FRAME = 2200;

    reg clk = 1'b0;
    reg reset = 1'b1;
    reg [7:0] s_rx_data = 0;
    reg s_rx_valid = 1'b0;
    reg s_rx_last = 1'b0;
    wire s_rx_ready;
    wire [7:0] m_tx_data;
    wire [2:0] m_tx_valid;
    wire m_tx_last;
    reg [2:0] m_tx_ready = 3'b111;

    reg [7:0] frame [0:MAX_TEST_FRAME-1];
    reg [7:0] received [0:MAX_TEST_FRAME-1];
    integer frame_length;
    integer output_count = 0;
    integer output_port = -1;
    integer output_done = 0;
    integer errors = 0;
    integer checksum_work;
    integer i;
    integer expected_length;
    integer expected_dropped;
    integer expected_routed;
    reg [7:0] stalled_data;
    reg stalled_last;
    reg [2:0] stalled_valid;

    wire [31:0] routed_count;
    wire [31:0] dropped_count;
    wire [31:0] checksum_errors;
    wire [31:0] ttl_errors;
    wire [31:0] no_routes;

    always #4 clk = ~clk;

    ipv4_router_1x3 dut (
        .clk(clk), .reset(reset), .s_rx_data(s_rx_data),
        .s_rx_valid(s_rx_valid), .s_rx_last(s_rx_last),
        .s_rx_ready(s_rx_ready), .m_tx_data(m_tx_data),
        .m_tx_valid(m_tx_valid), .m_tx_last(m_tx_last),
        .m_tx_ready(m_tx_ready), .routed_frame_count(routed_count),
        .dropped_frame_count(dropped_count),
        .checksum_error_count(checksum_errors), .ttl_error_count(ttl_errors),
        .no_route_count(no_routes)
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

    task update_checksum;
        integer word_index;
        reg [15:0] checksum_value;
        begin
            frame[24] = 8'h00;
            frame[25] = 8'h00;
            checksum_work = 0;
            for (word_index = 0; word_index < 10; word_index = word_index + 1)
                checksum_work = checksum_work +
                    {frame[14 + word_index*2], frame[15 + word_index*2]};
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
        input integer ip_total_length;
        input integer ethernet_length;
        input integer payload_pattern;
        begin
            frame_length = ethernet_length;
            for (i = 0; i < frame_length; i = i + 1)
                frame[i] = 8'h00;
            for (i = 0; i < 6; i = i + 1) begin
                frame[i] = 8'haa;
                frame[6+i] = 8'hbb;
            end
            frame[12] = 8'h08;
            frame[13] = 8'h00;
            frame[14] = 8'h45;
            frame[16] = (ip_total_length >> 8) & 8'hff;
            frame[17] = ip_total_length & 8'hff;
            frame[18] = 8'h12;
            frame[19] = 8'h34;
            frame[22] = ttl;
            frame[23] = 8'd17;
            {frame[30], frame[31], frame[32], frame[33]} = destination_ip;
            for (i = 34; i < frame_length; i = i + 1)
                frame[i] = (i * 8'h25) ^ payload_pattern;
            update_checksum;
        end
    endtask

    task clear_output;
        begin
            output_count = 0;
            output_port = -1;
            output_done = 0;
        end
    endtask

    task send_frame;
        integer send_index;
        begin
            clear_output;
            for (send_index = 0; send_index < frame_length;
                 send_index = send_index + 1) begin
                @(negedge clk);
                s_rx_data  = frame[send_index];
                s_rx_valid = 1'b1;
                s_rx_last  = (send_index == frame_length-1);
                @(posedge clk);
                while (!s_rx_ready)
                    @(posedge clk);
            end
            @(negedge clk);
            s_rx_valid = 1'b0;
            s_rx_last  = 1'b0;
            s_rx_data  = 8'h00;
        end
    endtask

    task check_output;
        input integer expected_port;
        reg [47:0] expected_destination;
        reg [47:0] expected_source;
        integer check_index;
        begin
            wait (output_done != 0);
            #1;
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
            expected_length = 14 + {frame[16], frame[17]};
            check_value(output_port, expected_port, "selected output port");
            check_value(output_count, expected_length, "routed frame length");
            for (check_index = 0; check_index < 6; check_index = check_index + 1) begin
                if (received[check_index] !==
                    expected_destination[47-check_index*8 -: 8]) begin
                    $display("ERROR: destination MAC byte %0d", check_index);
                    errors = errors + 1;
                end
                if (received[6+check_index] !==
                    expected_source[47-check_index*8 -: 8]) begin
                    $display("ERROR: source MAC byte %0d", check_index);
                    errors = errors + 1;
                end
            end
            for (check_index = 12; check_index < expected_length;
                 check_index = check_index + 1) begin
                if ((check_index != 22) && (check_index != 24) &&
                    (check_index != 25) &&
                    (received[check_index] !== frame[check_index])) begin
                    $display("ERROR: routed byte %0d got=%02x expected=%02x",
                             check_index, received[check_index], frame[check_index]);
                    errors = errors + 1;
                end
            end
            check_value(received[22], frame[22]-1, "decremented IPv4 TTL");
            checksum_work = 0;
            for (check_index = 0; check_index < 10; check_index = check_index + 1)
                checksum_work = checksum_work +
                    {received[14+check_index*2], received[15+check_index*2]};
            while (checksum_work > 16'hFFFF)
                checksum_work = (checksum_work & 16'hFFFF) +
                                (checksum_work >> 16);
            check_value(checksum_work, 16'hffff, "routed IPv4 checksum sum");
        end
    endtask

    task send_and_route;
        input integer expected_port;
        begin
            send_frame;
            check_output(expected_port);
        end
    endtask

    // kind: 0=malformed/oversize, 1=checksum, 2=TTL, 3=no route.
    task send_and_expect_drop;
        input integer kind;
        integer old_dropped;
        integer old_routed;
        integer old_checksum;
        integer old_ttl;
        integer old_no_route;
        begin
            old_dropped = dropped_count;
            old_routed = routed_count;
            old_checksum = checksum_errors;
            old_ttl = ttl_errors;
            old_no_route = no_routes;
            send_frame;
            wait (s_rx_ready);
            repeat (4) @(posedge clk);
            #1;
            check_value(dropped_count, old_dropped+1, "dropped-frame counter");
            check_value(routed_count, old_routed, "routed counter after drop");
            check_value(output_done, 0, "output suppressed for dropped frame");
            if (kind == 1)
                check_value(checksum_errors, old_checksum+1, "checksum error counter");
            if (kind == 2)
                check_value(ttl_errors, old_ttl+1, "TTL error counter");
            if (kind == 3)
                check_value(no_routes, old_no_route+1, "no-route counter");
        end
    endtask

    // Only accepted output transfers enter the scoreboard. Valid data observed
    // while ready is low is deliberately not counted as a transferred byte.
    always @(posedge clk) begin
        if (reset) begin
            output_count = 0;
            output_port = -1;
            output_done = 0;
        end else begin
            if (m_tx_valid != 0) begin
                if ((m_tx_valid != 3'b001) && (m_tx_valid != 3'b010) &&
                    (m_tx_valid != 3'b100)) begin
                    $display("ERROR: multiple output valids %b", m_tx_valid);
                    errors = errors + 1;
                end
            end
            if ((m_tx_valid & m_tx_ready) != 0) begin
                if (m_tx_valid[0] && m_tx_ready[0]) begin
                    if ((output_count != 0) && (output_port != 0)) begin
                        $display("ERROR: output port changed within frame");
                        errors = errors + 1;
                    end
                    output_port = 0;
                end
                if (m_tx_valid[1] && m_tx_ready[1]) begin
                    if ((output_count != 0) && (output_port != 1)) begin
                        $display("ERROR: output port changed within frame");
                        errors = errors + 1;
                    end
                    output_port = 1;
                end
                if (m_tx_valid[2] && m_tx_ready[2]) begin
                    if ((output_count != 0) && (output_port != 2)) begin
                        $display("ERROR: output port changed within frame");
                        errors = errors + 1;
                    end
                    output_port = 2;
                end
                if (output_count < MAX_TEST_FRAME)
                    received[output_count] = m_tx_data;
                output_count = output_count + 1;
                if (m_tx_last)
                    output_done = 1;
            end
        end
    end

    initial begin
        repeat (3) @(negedge clk);
        reset = 1'b0;

        // Matches both the /16 and /24; longest prefix must select port 1.
        build_frame(32'hc0a80214, 64, 28, 42, 8'ha6);
        send_and_route(1);
        $display("PASS: longest-prefix route and header rewrite to port 1");

        // Hold the selected output stalled and check the complete stream bundle.
        build_frame(32'hc0a80120, 64, 28, 42, 8'h52);
        m_tx_ready = 3'b000;
        send_frame;
        wait (m_tx_valid != 0);
        #1;
        stalled_data = m_tx_data;
        stalled_last = m_tx_last;
        stalled_valid = m_tx_valid;
        repeat (6) begin
            @(posedge clk);
            #1;
            check_value(m_tx_valid, stalled_valid, "valid stability during backpressure");
            check_value(m_tx_data, stalled_data, "data stability during backpressure");
            check_value(m_tx_last, stalled_last, "last stability during backpressure");
            check_value(output_count, 0, "no transfers accepted while stalled");
        end
        @(negedge clk);
        m_tx_ready = 3'b001;
        check_output(0);
        @(negedge clk);
        m_tx_ready = 3'b111;
        $display("PASS: port 0 output backpressure and stream stability");

        build_frame(32'h0a050607, 64, 28, 42, 8'h91);
        send_and_route(2);
        $display("PASS: route to port 2 and consecutive-frame reuse");

        // Ethernet padding beyond the IPv4 total length must not be forwarded.
        build_frame(32'hc0a80255, 64, 28, 74, 8'h33);
        send_and_route(1);
        $display("PASS: Ethernet padding removal using IPv4 total length");

        build_frame(32'h0a000001, 64, 20, 34, 8'h00);
        send_and_route(2);
        $display("PASS: minimum IPv4 header-only frame");

        build_frame(32'hc0a801aa, 64, 2034, 2048, 8'h5a);
        send_and_route(0);
        $display("PASS: maximum buffered frame boundary");

        build_frame(32'hc0a80214, 1, 28, 42, 8'h11);
        send_and_expect_drop(2);
        $display("PASS: TTL exhaustion drop");

        build_frame(32'hcb007109, 64, 28, 42, 8'h12);
        send_and_expect_drop(3);
        $display("PASS: no-route drop");

        build_frame(32'hc0a80214, 64, 28, 42, 8'h13);
        frame[24] = frame[24] ^ 8'h01;
        send_and_expect_drop(1);
        $display("PASS: bad-checksum drop");

        build_frame(32'hc0a80214, 64, 19, 42, 8'h14);
        send_and_expect_drop(0);
        $display("PASS: malformed IPv4 total-length drop");

        build_frame(32'hc0a80214, 64, 28, 42, 8'h15);
        frame[14] = 8'h46;
        update_checksum;
        send_and_expect_drop(0);
        $display("PASS: unsupported IPv4 version/IHL drop");

        build_frame(32'hc0a80120, 64, 2035, 2049, 8'h16);
        send_and_expect_drop(0);
        $display("PASS: oversized-frame drop");

        expected_routed = routed_count;
        expected_dropped = dropped_count;
        build_frame(32'hc0a80214, 64, 28, 42, 8'h17);
        send_and_route(1);
        check_value(routed_count, expected_routed+1, "post-error routing recovery");
        check_value(dropped_count, expected_dropped, "post-error dropped counter stability");
        $display("PASS: valid routing after all drop classes");

        // Reset while an output is stalled must flush state and counters.
        build_frame(32'hc0a80120, 64, 28, 42, 8'h18);
        m_tx_ready = 3'b000;
        send_frame;
        wait (m_tx_valid != 0);
        repeat (3) @(posedge clk);
        @(negedge clk);
        reset = 1'b1;
        @(posedge clk);
        #1;
        check_value(m_tx_valid, 0, "output valid cleared by reset");
        check_value(routed_count, 0, "routed counter cleared by reset");
        check_value(dropped_count, 0, "dropped counter cleared by reset");
        @(negedge clk);
        reset = 1'b0;
        m_tx_ready = 3'b111;
        build_frame(32'h0a050607, 64, 28, 42, 8'h19);
        send_and_route(2);
        check_value(routed_count, 1, "post-reset routed counter");
        check_value(dropped_count, 0, "post-reset dropped counter");
        $display("PASS: reset during backpressure and post-reset recovery");

        if (errors == 0) begin
            $display("ALL IPV4 1X3 ROUTER TESTS PASSED");
            $finish;
        end else begin
            $fatal(1, "FAIL: %0d IPv4 router error(s)", errors);
        end
    end

    initial begin
        #300000;
        $fatal(1, "FAIL: IPv4 router timeout state=%0d routed=%0d dropped=%0d",
               dut.state, routed_count, dropped_count);
    end
endmodule
