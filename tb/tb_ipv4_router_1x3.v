`timescale 1ns/1ps

module tb_ipv4_router_1x3;
    localparam FRAME_LEN = 42;
    reg clk = 0;
    reg reset = 1;
    reg [7:0] s_rx_data = 0;
    reg s_rx_valid = 0;
    reg s_rx_last = 0;
    wire s_rx_ready;
    wire [7:0] m_tx_data;
    wire [2:0] m_tx_valid;
    wire m_tx_last;
    reg [2:0] m_tx_ready = 3'b111;
    reg [7:0] frame [0:FRAME_LEN-1];
    reg [7:0] received [0:FRAME_LEN-1];
    integer i;
    integer out_count = 0;
    integer out_port = -1;
    integer errors = 0;
    integer checksum_work;
    reg [15:0] checksum_value;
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

    task update_checksum;
        integer word_index;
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

    task send_frame;
        begin
            for (i = 0; i < FRAME_LEN; i = i + 1) begin
                @(negedge clk);
                s_rx_data  = frame[i];
                s_rx_valid = 1'b1;
                s_rx_last  = (i == FRAME_LEN-1);
                @(posedge clk);
                while (!s_rx_ready)
                    @(posedge clk);
            end
            @(negedge clk);
            s_rx_valid = 1'b0;
            s_rx_last  = 1'b0;
        end
    endtask

    task wait_and_check_output;
        input integer expected_port;
        input [47:0] expected_destination;
        input [47:0] expected_source;
        integer port_index;
        begin
            out_count = 0;
            out_port = -1;
            wait (m_tx_valid != 3'b000);
            wait (m_tx_last && (m_tx_valid != 3'b000));
            @(posedge clk);
            #1;
            if (out_port != expected_port) begin
                $display("ERROR: routed to port %0d expected %0d",
                         out_port, expected_port);
                errors = errors + 1;
            end
            if (out_count != FRAME_LEN) begin
                $display("ERROR: output length %0d expected %0d",
                         out_count, FRAME_LEN);
                errors = errors + 1;
            end
            for (i = 0; i < 6; i = i + 1) begin
                if (received[i] !== expected_destination[47-i*8 -: 8]) begin
                    $display("ERROR: destination MAC byte %0d", i);
                    errors = errors + 1;
                end
                if (received[6+i] !== expected_source[47-i*8 -: 8]) begin
                    $display("ERROR: source MAC byte %0d", i);
                    errors = errors + 1;
                end
            end
            if (received[22] !== 8'd63) begin
                $display("ERROR: TTL %0d expected 63", received[22]);
                errors = errors + 1;
            end
            checksum_work = 0;
            for (port_index = 0; port_index < 10; port_index = port_index + 1)
                checksum_work = checksum_work +
                    {received[14+port_index*2], received[15+port_index*2]};
            while (checksum_work > 16'hFFFF)
                checksum_work = (checksum_work & 16'hFFFF) +
                                (checksum_work >> 16);
            if (checksum_work != 16'hFFFF) begin
                $display("ERROR: output IPv4 checksum is invalid");
                errors = errors + 1;
            end
        end
    endtask

    always @(posedge clk) begin
        if (!reset && (m_tx_valid != 0)) begin
            if ((m_tx_valid != 3'b001) && (m_tx_valid != 3'b010) &&
                (m_tx_valid != 3'b100)) begin
                $display("ERROR: multiple output valids %b", m_tx_valid);
                errors = errors + 1;
            end
            if (m_tx_valid[0]) out_port = 0;
            if (m_tx_valid[1]) out_port = 1;
            if (m_tx_valid[2]) out_port = 2;
            if (out_count < FRAME_LEN)
                received[out_count] = m_tx_data;
            out_count = out_count + 1;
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
        frame[15] = 8'h00;
        frame[16] = 8'h00;
        frame[17] = 8'd28;
        frame[18] = 8'h12;
        frame[19] = 8'h34;
        frame[20] = 8'h00;
        frame[21] = 8'h00;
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
            frame[i] = i;
        update_checksum;

        #12;
        reset = 0;

        // Matches both the /16 and /24; longest prefix must choose port 1.
        send_frame;
        wait_and_check_output(1, 48'h020000000011, 48'h020000000021);
        $display("IPv4 longest-prefix route and header rewrite to port 1 passed");

        frame[32] = 8'd1;
        update_checksum;
        send_frame;
        wait_and_check_output(0, 48'h020000000010, 48'h020000000020);
        $display("IPv4 route to port 0 passed");

        frame[30] = 8'd10;
        frame[31] = 8'd5;
        frame[32] = 8'd6;
        frame[33] = 8'd7;
        update_checksum;
        send_frame;
        wait_and_check_output(2, 48'h020000000012, 48'h020000000022);
        $display("IPv4 route to port 2 passed");

        // Bad header checksum must be dropped without producing output.
        frame[24] = frame[24] ^ 8'h01;
        send_frame;
        wait (checksum_errors == 1);
        repeat (10) @(posedge clk);
        if ((routed_count != 3) || (dropped_count != 1)) begin
            $display("ERROR: bad-checksum drop counters routed=%0d dropped=%0d",
                     routed_count, dropped_count);
            errors = errors + 1;
        end

        if (errors == 0)
            $display("ALL IPV4 1X3 ROUTER TESTS PASSED");
        else
            $display("FAIL: %0d IPv4 router error(s)", errors);
        $finish;
    end

    initial begin
        #20000;
        $display("FAIL: IPv4 router timeout state=%0d routed=%0d dropped=%0d",
                 dut.state, routed_count, dropped_count);
        $finish;
    end
endmodule
