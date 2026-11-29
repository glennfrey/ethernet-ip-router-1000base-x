`timescale 1ns/1ps

// One-ingress, three-egress IPv4 router for Ethernet frames without FCS.
// Supports IPv4, IHL=5, no fragmentation/reassembly, and three static routes.
// The complete frame is buffered before routing; output backpressure is safe.
module ipv4_router_1x3 #(
    parameter MAX_FRAME = 2048,
    parameter [31:0] ROUTE0_NETWORK = 32'hC0A80000, // 192.168.0.0/16
    parameter [31:0] ROUTE0_MASK    = 32'hFFFF0000,
    parameter [5:0]  ROUTE0_PREFIX  = 6'd16,
    parameter [31:0] ROUTE1_NETWORK = 32'hC0A80200, // 192.168.2.0/24
    parameter [31:0] ROUTE1_MASK    = 32'hFFFFFF00,
    parameter [5:0]  ROUTE1_PREFIX  = 6'd24,
    parameter [31:0] ROUTE2_NETWORK = 32'h0A000000, // 10.0.0.0/8
    parameter [31:0] ROUTE2_MASK    = 32'hFF000000,
    parameter [5:0]  ROUTE2_PREFIX  = 6'd8,
    parameter [47:0] NEXT_HOP0_MAC  = 48'h020000000010,
    parameter [47:0] NEXT_HOP1_MAC  = 48'h020000000011,
    parameter [47:0] NEXT_HOP2_MAC  = 48'h020000000012,
    parameter [47:0] PORT0_MAC      = 48'h020000000020,
    parameter [47:0] PORT1_MAC      = 48'h020000000021,
    parameter [47:0] PORT2_MAC      = 48'h020000000022
) (
    input             clk,
    input             reset,

    input      [7:0]  s_rx_data,
    input             s_rx_valid,
    input             s_rx_last,
    output            s_rx_ready,

    output     [7:0]  m_tx_data,
    output reg [2:0]  m_tx_valid,
    output            m_tx_last,
    input      [2:0]  m_tx_ready,

    output reg [31:0] routed_frame_count,
    output reg [31:0] dropped_frame_count,
    output reg [31:0] checksum_error_count,
    output reg [31:0] ttl_error_count,
    output reg [31:0] no_route_count
);
    localparam [3:0] ST_COLLECT     = 4'd0;
    localparam [3:0] ST_VALIDATE    = 4'd1;
    localparam [3:0] ST_CHECK_SUM   = 4'd2;
    localparam [3:0] ST_CHECK_FOLD  = 4'd3;
    localparam [3:0] ST_ROUTE       = 4'd4;
    localparam [3:0] ST_REWRITE     = 4'd5;
    localparam [3:0] ST_TTL_CLEAR   = 4'd6;
    localparam [3:0] ST_NEW_SUM     = 4'd7;
    localparam [3:0] ST_NEW_FOLD    = 4'd8;
    localparam [3:0] ST_WRITE_SUM0  = 4'd9;
    localparam [3:0] ST_WRITE_SUM1  = 4'd10;
    localparam [3:0] ST_OUTPUT      = 4'd11;

    reg [3:0] state;
    reg [7:0] frame_mem [0:MAX_FRAME-1];
    reg [15:0] write_count;
    reg [15:0] input_frame_length;
    reg [15:0] output_frame_length;
    reg [15:0] output_count;
    reg [3:0] sum_index;
    reg [19:0] checksum_sum;
    reg [15:0] new_checksum;
    reg [3:0] rewrite_index;
    reg [1:0] selected_port;
    reg [47:0] selected_destination_mac;
    reg [47:0] selected_source_mac;
    reg input_too_long;

    wire [15:0] ip_total_length = {frame_mem[16], frame_mem[17]};
    wire [31:0] destination_ip = {
        frame_mem[30], frame_mem[31], frame_mem[32], frame_mem[33]
    };
    wire route0_match = ((destination_ip & ROUTE0_MASK) ==
                         (ROUTE0_NETWORK & ROUTE0_MASK));
    wire route1_match = ((destination_ip & ROUTE1_MASK) ==
                         (ROUTE1_NETWORK & ROUTE1_MASK));
    wire route2_match = ((destination_ip & ROUTE2_MASK) ==
                         (ROUTE2_NETWORK & ROUTE2_MASK));

    reg route_found;
    reg [1:0] route_choice;
    reg [5:0] best_prefix;
    always @(*) begin
        route_found = 1'b0;
        route_choice = 2'd0;
        best_prefix = 6'd0;
        if (route0_match && (ROUTE0_PREFIX >= best_prefix)) begin
            route_found = 1'b1;
            route_choice = 2'd0;
            best_prefix = ROUTE0_PREFIX;
        end
        if (route1_match && (ROUTE1_PREFIX >= best_prefix)) begin
            route_found = 1'b1;
            route_choice = 2'd1;
            best_prefix = ROUTE1_PREFIX;
        end
        if (route2_match && (ROUTE2_PREFIX >= best_prefix)) begin
            route_found = 1'b1;
            route_choice = 2'd2;
            best_prefix = ROUTE2_PREFIX;
        end
    end

    function [15:0] fold_checksum;
        input [19:0] sum_in;
        reg [19:0] work;
        begin
            work = {4'd0, sum_in[15:0]} + {16'd0, sum_in[19:16]};
            work = {4'd0, work[15:0]} + {16'd0, work[19:16]};
            fold_checksum = work[15:0];
        end
    endfunction

    function [7:0] mac_byte;
        input [47:0] mac_address;
        input [3:0] byte_index;
        begin
            case (byte_index)
                0: mac_byte = mac_address[47:40];
                1: mac_byte = mac_address[39:32];
                2: mac_byte = mac_address[31:24];
                3: mac_byte = mac_address[23:16];
                4: mac_byte = mac_address[15:8];
                default: mac_byte = mac_address[7:0];
            endcase
        end
    endfunction

    assign s_rx_ready = (state == ST_COLLECT);
    assign m_tx_data = frame_mem[output_count[$clog2(MAX_FRAME)-1:0]];
    assign m_tx_last = (state == ST_OUTPUT) &&
                       (output_count == (output_frame_length - 1'b1));

    always @(*) begin
        m_tx_valid = 3'b000;
        if (state == ST_OUTPUT)
            m_tx_valid[selected_port] = 1'b1;
    end

    always @(posedge clk) begin
        if (reset) begin
            state                <= ST_COLLECT;
            write_count          <= 16'd0;
            input_frame_length   <= 16'd0;
            output_frame_length  <= 16'd0;
            output_count         <= 16'd0;
            sum_index            <= 4'd0;
            checksum_sum         <= 20'd0;
            new_checksum         <= 16'd0;
            rewrite_index        <= 4'd0;
            selected_port        <= 2'd0;
            selected_destination_mac <= 48'd0;
            selected_source_mac      <= 48'd0;
            input_too_long       <= 1'b0;
            routed_frame_count   <= 32'd0;
            dropped_frame_count  <= 32'd0;
            checksum_error_count <= 32'd0;
            ttl_error_count      <= 32'd0;
            no_route_count       <= 32'd0;
        end else begin
            case (state)
                ST_COLLECT: begin
                    if (s_rx_valid && s_rx_ready) begin
                        if (write_count < MAX_FRAME)
                            frame_mem[write_count[$clog2(MAX_FRAME)-1:0]] <= s_rx_data;
                        else
                            input_too_long <= 1'b1;
                        write_count <= write_count + 1'b1;
                        if (s_rx_last) begin
                            input_frame_length <= write_count + 1'b1;
                            state <= ST_VALIDATE;
                        end
                    end
                end
                ST_VALIDATE: begin
                    if (input_too_long || (input_frame_length < 16'd34) ||
                        ({frame_mem[12], frame_mem[13]} != 16'h0800) ||
                        (frame_mem[14] != 8'h45) ||
                        (ip_total_length < 16'd20) ||
                        (ip_total_length > (input_frame_length - 16'd14))) begin
                        dropped_frame_count <= dropped_frame_count + 1'b1;
                        write_count   <= 16'd0;
                        input_too_long <= 1'b0;
                        state         <= ST_COLLECT;
                    end else begin
                        output_frame_length <= 16'd14 + ip_total_length;
                        checksum_sum <= 20'd0;
                        sum_index    <= 4'd0;
                        state        <= ST_CHECK_SUM;
                    end
                end
                ST_CHECK_SUM: begin
                    checksum_sum <= checksum_sum +
                        {4'd0, frame_mem[14 + (sum_index * 2)],
                         frame_mem[15 + (sum_index * 2)]};
                    if (sum_index == 4'd9)
                        state <= ST_CHECK_FOLD;
                    else
                        sum_index <= sum_index + 1'b1;
                end
                ST_CHECK_FOLD: begin
                    if (fold_checksum(checksum_sum) != 16'hFFFF) begin
                        checksum_error_count <= checksum_error_count + 1'b1;
                        dropped_frame_count  <= dropped_frame_count + 1'b1;
                        write_count          <= 16'd0;
                        state                <= ST_COLLECT;
                    end else begin
                        state <= ST_ROUTE;
                    end
                end
                ST_ROUTE: begin
                    if (frame_mem[22] <= 8'd1) begin
                        ttl_error_count     <= ttl_error_count + 1'b1;
                        dropped_frame_count <= dropped_frame_count + 1'b1;
                        write_count         <= 16'd0;
                        state               <= ST_COLLECT;
                    end else if (!route_found) begin
                        no_route_count      <= no_route_count + 1'b1;
                        dropped_frame_count <= dropped_frame_count + 1'b1;
                        write_count         <= 16'd0;
                        state               <= ST_COLLECT;
                    end else begin
                        selected_port <= route_choice;
                        case (route_choice)
                            0: begin
                                selected_destination_mac <= NEXT_HOP0_MAC;
                                selected_source_mac      <= PORT0_MAC;
                            end
                            1: begin
                                selected_destination_mac <= NEXT_HOP1_MAC;
                                selected_source_mac      <= PORT1_MAC;
                            end
                            default: begin
                                selected_destination_mac <= NEXT_HOP2_MAC;
                                selected_source_mac      <= PORT2_MAC;
                            end
                        endcase
                        rewrite_index <= 4'd0;
                        state         <= ST_REWRITE;
                    end
                end
                ST_REWRITE: begin
                    if (rewrite_index < 4'd6)
                        frame_mem[{{($clog2(MAX_FRAME)-4){1'b0}}, rewrite_index}] <=
                            mac_byte(selected_destination_mac, rewrite_index);
                    else
                        frame_mem[{{($clog2(MAX_FRAME)-4){1'b0}}, rewrite_index}] <=
                            mac_byte(selected_source_mac, rewrite_index - 4'd6);
                    if (rewrite_index == 4'd11)
                        state <= ST_TTL_CLEAR;
                    else
                        rewrite_index <= rewrite_index + 1'b1;
                end
                ST_TTL_CLEAR: begin
                    frame_mem[22] <= frame_mem[22] - 1'b1;
                    frame_mem[24] <= 8'h00;
                    frame_mem[25] <= 8'h00;
                    checksum_sum  <= 20'd0;
                    sum_index     <= 4'd0;
                    state         <= ST_NEW_SUM;
                end
                ST_NEW_SUM: begin
                    checksum_sum <= checksum_sum +
                        {4'd0, frame_mem[14 + (sum_index * 2)],
                         frame_mem[15 + (sum_index * 2)]};
                    if (sum_index == 4'd9)
                        state <= ST_NEW_FOLD;
                    else
                        sum_index <= sum_index + 1'b1;
                end
                ST_NEW_FOLD: begin
                    new_checksum <= ~fold_checksum(checksum_sum);
                    state        <= ST_WRITE_SUM0;
                end
                ST_WRITE_SUM0: begin
                    frame_mem[24] <= new_checksum[15:8];
                    state         <= ST_WRITE_SUM1;
                end
                ST_WRITE_SUM1: begin
                    frame_mem[25] <= new_checksum[7:0];
                    output_count  <= 16'd0;
                    state         <= ST_OUTPUT;
                end
                ST_OUTPUT: begin
                    if (m_tx_ready[selected_port]) begin
                        if (output_count == (output_frame_length - 1'b1)) begin
                            routed_frame_count <= routed_frame_count + 1'b1;
                            write_count        <= 16'd0;
                            input_too_long     <= 1'b0;
                            state              <= ST_COLLECT;
                        end else begin
                            output_count <= output_count + 1'b1;
                        end
                    end
                end
                default: state <= ST_COLLECT;
            endcase
        end
    end
endmodule
