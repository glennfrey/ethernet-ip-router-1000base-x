`timescale 1ns/1ps

// Full-duplex Ethernet MAC datapath for a 125 MHz GMII.
// TX accepts a complete Ethernet frame without FCS and adds padding/FCS/IFG.
// RX buffers one frame, checks its FCS, then presents the frame without FCS.
// RX padding is retained because its length belongs to higher-layer parsing.
module eth_mac_1000base_x #(
    parameter MAX_FRAME = 2048
) (
    input             clk,
    input             reset,

    output reg [7:0]  gmii_txd,
    output reg        gmii_tx_en,
    output reg        gmii_tx_er,
    input      [7:0]  gmii_rxd,
    input             gmii_rx_dv,
    input             gmii_rx_er,

    input      [7:0]  s_tx_data,
    input             s_tx_valid,
    input             s_tx_last,
    output            s_tx_ready,

    output     [7:0]  m_rx_data,
    output            m_rx_valid,
    output            m_rx_last,
    input             m_rx_ready,

    output reg [31:0] tx_frame_count,
    output reg [31:0] rx_good_frame_count,
    output reg [31:0] rx_bad_frame_count,
    output reg [31:0] rx_overflow_count
);
    localparam [3:0] TX_IDLE = 4'd0;
    localparam [3:0] TX_PRE  = 4'd1;
    localparam [3:0] TX_DATA = 4'd2;
    localparam [3:0] TX_PAD  = 4'd3;
    localparam [3:0] TX_FCS0 = 4'd4;
    localparam [3:0] TX_FCS1 = 4'd5;
    localparam [3:0] TX_FCS2 = 4'd6;
    localparam [3:0] TX_FCS3 = 4'd7;
    localparam [3:0] TX_IFG  = 4'd8;

    localparam [2:0] RX_IDLE = 3'd0;
    localparam [2:0] RX_PRE  = 3'd1;
    localparam [2:0] RX_DATA = 3'd2;
    localparam [2:0] RX_OUT  = 3'd3;
    localparam [2:0] RX_DROP = 3'd4;
    localparam [2:0] RX_DROP_OVERFLOW = 3'd5;

    reg [3:0] tx_state;
    reg [2:0] rx_state;
    reg [2:0] pre_count;
    reg [3:0] ifg_count;
    reg [15:0] tx_byte_count;
    reg [31:0] tx_crc;
    reg [31:0] tx_fcs;

    reg [7:0] rx_mem [0:MAX_FRAME-1];
    reg [15:0] rx_write_count;
    reg [15:0] rx_output_length;
    reg [15:0] rx_read_count;
    reg [31:0] rx_crc;
    reg rx_error_seen;
    reg rx_too_long;
    reg rx_drop_pending;
    reg rx_overflow_active;

    function [31:0] crc32_byte;
        input [31:0] crc_in;
        input [7:0] data_in;
        integer bit_index;
        reg [31:0] crc_work;
        begin
            crc_work = crc_in;
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                if (crc_work[0] ^ data_in[bit_index])
                    crc_work = (crc_work >> 1) ^ 32'hEDB88320;
                else
                    crc_work = crc_work >> 1;
            end
            crc32_byte = crc_work;
        end
    endfunction

    wire [31:0] tx_data_crc_next = crc32_byte(tx_crc, s_tx_data);
    wire [31:0] tx_pad_crc_next  = crc32_byte(tx_crc, 8'h00);
    wire [31:0] rx_crc_next      = crc32_byte(rx_crc, gmii_rxd);

    assign s_tx_ready = (tx_state == TX_DATA);
    assign m_rx_data  = rx_mem[rx_read_count[$clog2(MAX_FRAME)-1:0]];
    assign m_rx_valid = (rx_state == RX_OUT);
    assign m_rx_last  = (rx_state == RX_OUT) &&
                        (rx_read_count == (rx_output_length - 1'b1));

    always @(posedge clk) begin
        if (reset) begin
            tx_state       <= TX_IDLE;
            gmii_txd       <= 8'h00;
            gmii_tx_en     <= 1'b0;
            gmii_tx_er     <= 1'b0;
            pre_count      <= 3'd0;
            ifg_count      <= 4'd0;
            tx_byte_count  <= 16'd0;
            tx_crc         <= 32'hFFFFFFFF;
            tx_fcs         <= 32'd0;
            tx_frame_count <= 32'd0;
        end else begin
            gmii_tx_er <= 1'b0;
            case (tx_state)
                TX_IDLE: begin
                    gmii_txd   <= 8'h00;
                    gmii_tx_en <= 1'b0;
                    if (s_tx_valid) begin
                        tx_state      <= TX_PRE;
                        pre_count     <= 3'd0;
                        tx_byte_count <= 16'd0;
                        tx_crc        <= 32'hFFFFFFFF;
                        gmii_txd      <= 8'h55;
                        gmii_tx_en    <= 1'b1;
                    end
                end
                TX_PRE: begin
                    gmii_tx_en <= 1'b1;
                    if (pre_count == 3'd6) begin
                        gmii_txd <= 8'hD5;
                        tx_state <= TX_DATA;
                    end else begin
                        pre_count <= pre_count + 1'b1;
                        gmii_txd  <= 8'h55;
                    end
                end
                TX_DATA: begin
                    gmii_tx_en <= 1'b1;
                    if (s_tx_valid) begin
                        gmii_txd      <= s_tx_data;
                        tx_crc        <= tx_data_crc_next;
                        tx_byte_count <= tx_byte_count + 1'b1;
                        if (s_tx_last) begin
                            if (tx_byte_count >= 16'd59) begin
                                tx_fcs   <= ~tx_data_crc_next;
                                tx_state <= TX_FCS0;
                            end else begin
                                tx_state <= TX_PAD;
                            end
                        end
                    end else begin
                        // A source must not remove valid in the middle of a
                        // frame. Propagate an error rather than repeating data.
                        gmii_txd   <= 8'h00;
                        gmii_tx_er <= 1'b1;
                    end
                end
                TX_PAD: begin
                    gmii_txd      <= 8'h00;
                    gmii_tx_en    <= 1'b1;
                    tx_crc        <= tx_pad_crc_next;
                    tx_byte_count <= tx_byte_count + 1'b1;
                    if (tx_byte_count == 16'd59) begin
                        tx_fcs   <= ~tx_pad_crc_next;
                        tx_state <= TX_FCS0;
                    end
                end
                TX_FCS0: begin
                    gmii_txd <= tx_fcs[7:0];
                    tx_state <= TX_FCS1;
                end
                TX_FCS1: begin
                    gmii_txd <= tx_fcs[15:8];
                    tx_state <= TX_FCS2;
                end
                TX_FCS2: begin
                    gmii_txd <= tx_fcs[23:16];
                    tx_state <= TX_FCS3;
                end
                TX_FCS3: begin
                    gmii_txd       <= tx_fcs[31:24];
                    tx_state       <= TX_IFG;
                    ifg_count      <= 4'd0;
                    tx_frame_count <= tx_frame_count + 1'b1;
                end
                TX_IFG: begin
                    gmii_txd   <= 8'h00;
                    gmii_tx_en <= 1'b0;
                    if (ifg_count == 4'd11)
                        tx_state <= TX_IDLE;
                    else
                        ifg_count <= ifg_count + 1'b1;
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

    always @(posedge clk) begin
        if (reset) begin
            rx_state            <= RX_IDLE;
            rx_write_count      <= 16'd0;
            rx_output_length    <= 16'd0;
            rx_read_count       <= 16'd0;
            rx_crc              <= 32'hFFFFFFFF;
            rx_error_seen       <= 1'b0;
            rx_too_long         <= 1'b0;
            rx_drop_pending     <= 1'b0;
            rx_overflow_active  <= 1'b0;
            rx_good_frame_count <= 32'd0;
            rx_bad_frame_count  <= 32'd0;
            rx_overflow_count   <= 32'd0;
        end else begin
            case (rx_state)
                RX_IDLE: begin
                    if (gmii_rx_dv) begin
                        if (gmii_rxd == 8'h55)
                            rx_state <= RX_PRE;
                        else
                            rx_state <= RX_DROP;
                    end
                end
                RX_PRE: begin
                    if (!gmii_rx_dv) begin
                        rx_state <= RX_IDLE;
                    end else if (gmii_rx_er) begin
                        rx_state <= RX_DROP;
                    end else if (gmii_rxd == 8'hD5) begin
                        rx_state       <= RX_DATA;
                        rx_write_count <= 16'd0;
                        rx_crc         <= 32'hFFFFFFFF;
                        rx_error_seen  <= 1'b0;
                        rx_too_long    <= 1'b0;
                    end else if (gmii_rxd != 8'h55) begin
                        rx_state <= RX_DROP;
                    end
                end
                RX_DATA: begin
                    if (gmii_rx_dv) begin
                        if (rx_write_count < MAX_FRAME)
                            rx_mem[rx_write_count[$clog2(MAX_FRAME)-1:0]] <= gmii_rxd;
                        else
                            rx_too_long <= 1'b1;
                        rx_write_count <= rx_write_count + 1'b1;
                        rx_crc         <= rx_crc_next;
                        if (gmii_rx_er)
                            rx_error_seen <= 1'b1;
                    end else begin
                        // With the reflected CRC algorithm, a valid frame plus
                        // its transmitted FCS leaves residue DEBB20E3h.
                        if (!rx_error_seen && !rx_too_long &&
                            (rx_write_count >= 16'd64) &&
                            (rx_crc == 32'hDEBB20E3)) begin
                            rx_output_length    <= rx_write_count - 16'd4;
                            rx_read_count       <= 16'd0;
                            rx_drop_pending     <= 1'b0;
                            rx_overflow_active  <= 1'b0;
                            rx_state            <= RX_OUT;
                            rx_good_frame_count <= rx_good_frame_count + 1'b1;
                        end else begin
                            rx_bad_frame_count <= rx_bad_frame_count + 1'b1;
                            rx_state           <= RX_IDLE;
                        end
                    end
                end
                RX_OUT: begin
                    // GMII cannot be backpressured while the validated frame is
                    // draining. Count each newly observed overlapping frame once,
                    // then discard through its ending DV edge before reacquiring.
                    if (gmii_rx_dv) begin
                        if (!rx_overflow_active)
                            rx_overflow_count <= rx_overflow_count + 1'b1;
                        rx_overflow_active <= 1'b1;
                        rx_drop_pending    <= 1'b1;
                    end else begin
                        rx_overflow_active <= 1'b0;
                    end
                    if (m_rx_ready) begin
                        if (rx_read_count == (rx_output_length - 1'b1)) begin
                            if (rx_drop_pending || gmii_rx_dv)
                                rx_state <= RX_DROP_OVERFLOW;
                            else
                                rx_state <= RX_IDLE;
                            rx_drop_pending    <= 1'b0;
                            rx_overflow_active <= 1'b0;
                        end else begin
                            rx_read_count <= rx_read_count + 1'b1;
                        end
                    end
                end
                RX_DROP_OVERFLOW: begin
                    if (!gmii_rx_dv) begin
                        rx_drop_pending    <= 1'b0;
                        rx_overflow_active <= 1'b0;
                        rx_state           <= RX_IDLE;
                    end
                end
                RX_DROP: begin
                    if (!gmii_rx_dv) begin
                        rx_bad_frame_count <= rx_bad_frame_count + 1'b1;
                        rx_state           <= RX_IDLE;
                    end
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end
endmodule
