`timescale 1ns/1ps

// 1000BASE-X-oriented Clause 36 PCS data path.
//
// Implemented: 8b/10b, comma/code-group alignment, /I1/, /I2/, /S/, /T/,
// /R/, /V/, GMII data/error mapping, EPD parity, and RX clock elasticity.
// Not implemented: the complete IEEE synchronization/receive state machines,
// Clause 37 auto-negotiation, carrier extension/burst mode, LPI, MDIO, and
// hardware-specific vendor transceiver adaptation. No compliance is claimed.
module pcs_1000base_x #(
    parameter FIFO_ADDR_WIDTH = 6,
    parameter COMMAS_FOR_SYNC = 3,
    parameter ERROR_THRESHOLD = 3
) (
    input             gmii_clk,
    input             reset,
    input             link_enable,

    input      [7:0]  gmii_txd,
    input             gmii_tx_en,
    input             gmii_tx_er,
    output     [7:0]  gmii_rxd,
    output            gmii_rx_dv,
    output            gmii_rx_er,
    output            gmii_crs,
    output            gmii_col,

    output reg        pma_tx_load,
    output reg [9:0]  pma_tx_code,
    input             pma_tx_busy,
    input             pma_rx_bit_clk,
    input             pma_rx_bit,
    input             pma_cdr_lock,

    output            link_up,
    output reg        rx_aligned,
    output            receiving,
    output            transmitting,
    output reg [15:0] rx_error_count,
    output reg        rx_fifo_overflow
);
    localparam [7:0] K28_5 = 8'hBC;
    localparam [7:0] K27_7 = 8'hFB; // /S/
    localparam [7:0] K29_7 = 8'hFD; // /T/
    localparam [7:0] K23_7 = 8'hF7; // /R/
    localparam [7:0] K30_7 = 8'hFE; // /V/
    localparam [7:0] D5_6  = 8'hC5; // /I1/ second code group
    localparam [7:0] D16_2 = 8'h50; // /I2/ second code group

    localparam [2:0] TX_IDLE_K = 3'd0;
    localparam [2:0] TX_IDLE_D = 3'd1;
    localparam [2:0] TX_START  = 3'd2;
    localparam [2:0] TX_DATA   = 3'd3;
    localparam [2:0] TX_EPD_R1 = 3'd4;
    localparam [2:0] TX_EPD_R2 = 3'd5;

    reg [2:0] tx_state;
    reg       tx_even;
    reg       idle_use_i1;
    reg [7:0] tx_data;
    reg       tx_k;

    wire tx_slot = !pma_tx_busy;
    wire [9:0] encoder_code;
    wire       encoder_rd;
    wire       encoder_invalid_k;

    // /S/ replaces the first preamble octet when idle is even-aligned. If the
    // GMII request arrives during the odd half of /I/, that idle is completed
    // and /S/ replaces the second preamble octet, as permitted by Clause 36.
    always @(*) begin
        tx_data = K28_5;
        tx_k    = 1'b1;
        case (tx_state)
            TX_IDLE_K: begin
                if (gmii_tx_en) begin
                    tx_data = K27_7;
                    tx_k    = 1'b1;
                end
            end
            TX_IDLE_D: begin
                tx_data = idle_use_i1 ? D5_6 : D16_2;
                tx_k    = 1'b0;
            end
            TX_START: begin
                tx_data = K27_7;
                tx_k    = 1'b1;
            end
            TX_DATA: begin
                if (!gmii_tx_en) begin
                    tx_data = K29_7;
                    tx_k    = 1'b1;
                end else if (gmii_tx_er) begin
                    tx_data = K30_7;
                    tx_k    = 1'b1;
                end else begin
                    tx_data = gmii_txd;
                    tx_k    = 1'b0;
                end
            end
            TX_EPD_R1, TX_EPD_R2: begin
                tx_data = K23_7;
                tx_k    = 1'b1;
            end
            default: begin
                tx_data = K28_5;
                tx_k    = 1'b1;
            end
        endcase
    end

    pcs_8b10b_encoder tx_encoder (
        .clk(gmii_clk), .reset(reset || !link_enable),
        .enable(tx_slot && link_enable), .data_in(tx_data), .k_in(tx_k),
        .code_out(encoder_code), .rd_out(encoder_rd), .invalid_k(encoder_invalid_k)
    );

    always @(posedge gmii_clk) begin
        if (reset || !link_enable) begin
            pma_tx_load  <= 1'b0;
            pma_tx_code  <= 10'b0;
            tx_state     <= TX_IDLE_K;
            tx_even      <= 1'b1;
            idle_use_i1  <= 1'b0;
        end else if (tx_slot) begin
            pma_tx_code <= encoder_code;
            pma_tx_load <= ~pma_tx_load;
            tx_even     <= ~tx_even;

            case (tx_state)
                TX_IDLE_K: begin
                    if (gmii_tx_en)
                        tx_state <= TX_DATA;
                    else begin
                        // Idle selection uses RD before its K28.5 is sent.
                        idle_use_i1 <= encoder_rd;
                        tx_state    <= TX_IDLE_D;
                    end
                end
                TX_IDLE_D: begin
                    if (gmii_tx_en)
                        tx_state <= TX_START;
                    else
                        tx_state <= TX_IDLE_K;
                end
                TX_START: tx_state <= TX_DATA;
                TX_DATA: begin
                    if (!gmii_tx_en)
                        tx_state <= TX_EPD_R1;
                end
                TX_EPD_R1: begin
                    // If R1 is even, another /R/ is required so that the
                    // following /I/ starts at an even code-group position.
                    if (tx_even)
                        tx_state <= TX_EPD_R2;
                    else
                        tx_state <= TX_IDLE_K;
                end
                TX_EPD_R2: tx_state <= TX_IDLE_K;
                default:   tx_state <= TX_IDLE_K;
            endcase
        end
    end

    assign transmitting = (tx_state == TX_START) || (tx_state == TX_DATA);

    // Recovered-bit comma alignment and code-group synchronization.
    reg [8:0] rx_shift;
    reg [3:0] rx_bit_count;
    reg [3:0] comma_count;
    reg [7:0] error_burst_count;
    reg       link_up_rx;
    reg       link_up_sync1;
    reg       link_up_sync2;

    wire rx_pcs_reset = reset || !link_enable || !pma_cdr_lock;

    wire [9:0] rx_window = {pma_rx_bit, rx_shift};
    wire comma_match = (rx_window == 10'h17C) || (rx_window == 10'h283);
    wire comma_detected = !rx_aligned && comma_match;
    wire rx_symbol_valid = comma_detected ||
                           (rx_aligned && (rx_bit_count == 4'd9));

    wire [7:0] decoded_data;
    wire       decoded_k;
    wire       decoded_invalid;
    wire       decoded_disparity_error;

    pcs_8b10b_decoder rx_decoder (
        .clk(pma_rx_bit_clk),
        .reset(rx_pcs_reset),
        .enable(rx_symbol_valid), .rx_code(rx_window),
        .data_out(decoded_data), .k_out(decoded_k),
        .code_invalid(decoded_invalid),
        .disparity_error(decoded_disparity_error), .rd_out()
    );

    wire decoded_error = rx_symbol_valid &&
                         (decoded_invalid || decoded_disparity_error);
    // A code-valid K28.5 received for the wrong running disparity is still an
    // error and must not advance synchronization.
    wire good_comma = rx_symbol_valid && !decoded_error && decoded_k &&
                      (decoded_data == K28_5);
    wire idle_second = rx_symbol_valid && !decoded_error && !decoded_k &&
                       ((decoded_data == D5_6) || (decoded_data == D16_2) ||
                        (decoded_data == 8'hB5) || (decoded_data == 8'h42));

    always @(posedge gmii_clk) begin
        if (reset || !link_enable) begin
            link_up_sync1 <= 1'b0;
            link_up_sync2 <= 1'b0;
        end else begin
            link_up_sync1 <= link_up_rx;
            link_up_sync2 <= link_up_sync1;
        end
    end
    assign link_up = link_up_sync2;

    always @(posedge pma_rx_bit_clk or posedge rx_pcs_reset) begin
        if (rx_pcs_reset) begin
            rx_shift          <= 9'b0;
            rx_bit_count      <= 4'd0;
            rx_aligned        <= 1'b0;
            comma_count       <= 4'd0;
            link_up_rx        <= 1'b0;
            error_burst_count <= 8'd0;
            rx_error_count    <= 16'd0;
        end else begin
            rx_shift <= rx_window[9:1];
            if (!rx_aligned) begin
                link_up_rx        <= 1'b0;
                error_burst_count <= 8'd0;
                if (comma_match) begin
                    rx_aligned   <= 1'b1;
                    rx_bit_count <= 4'd0;
                    if (good_comma)
                        comma_count <= 4'd1;
                    else
                        comma_count <= 4'd0;
                end
            end else begin
                if (rx_bit_count == 4'd9)
                    rx_bit_count <= 4'd0;
                else
                    rx_bit_count <= rx_bit_count + 1'b1;

                if (rx_symbol_valid) begin
                    if (!link_up_rx) begin
                        if (good_comma) begin
                            comma_count <= comma_count + 1'b1;
                            if ((comma_count + 1'b1) >= COMMAS_FOR_SYNC)
                                link_up_rx <= 1'b1;
                        end else if (idle_second) begin
                            // /I/ and /C/ place a data code group after each
                            // comma; count ordered sets rather than requiring
                            // physically adjacent K28.5 code groups.
                            comma_count <= comma_count;
                        end else begin
                            comma_count <= 4'd0;
                        end
                    end else if (decoded_error) begin
                        if (rx_error_count != 16'hFFFF)
                            rx_error_count <= rx_error_count + 1'b1;
                        if ((error_burst_count + 1'b1) >= ERROR_THRESHOLD) begin
                            link_up_rx        <= 1'b0;
                            rx_aligned        <= 1'b0;
                            comma_count       <= 4'd0;
                            error_burst_count <= 8'd0;
                        end else begin
                            error_burst_count <= error_burst_count + 1'b1;
                        end
                    end else begin
                        error_burst_count <= 8'd0;
                    end
                end
            end
        end
    end

    // Clause 36 receive packet delineation. /S/ is returned to GMII as the
    // first preamble octet (55h); /T/R/ terminates RX_DV.
    reg rx_packet;
    reg [9:0] rx_fifo_wdata;
    wire rx_fifo_full;
    wire rx_fifo_empty;
    wire [9:0] rx_fifo_rdata;
    wire rx_fifo_write = link_up_rx && rx_symbol_valid;

    always @(*) begin
        rx_fifo_wdata = 10'b0; // {ER,DV,RXD}
        if (rx_packet) begin
            if (!decoded_error && !decoded_k) begin
                rx_fifo_wdata = {2'b01, decoded_data};
            end else if (!decoded_error && decoded_k &&
                         (decoded_data == K29_7)) begin
                rx_fifo_wdata = 10'b0;
            end else begin
                rx_fifo_wdata = {2'b11, 8'h00};
            end
        end else begin
            if (!decoded_error && decoded_k && (decoded_data == K27_7))
                rx_fifo_wdata = {2'b01, 8'h55};
            else if (decoded_error)
                rx_fifo_wdata = {2'b10, 8'h00};
        end
    end

    always @(posedge pma_rx_bit_clk or posedge rx_pcs_reset) begin
        if (rx_pcs_reset) begin
            rx_packet        <= 1'b0;
            rx_fifo_overflow <= 1'b0;
        end else if (!link_up_rx) begin
            // Link loss is synchronous to this domain, not an asynchronous
            // reset control generated by another register in the same domain.
            rx_packet        <= 1'b0;
            rx_fifo_overflow <= 1'b0;
        end else if (rx_symbol_valid) begin
            if (rx_fifo_write && rx_fifo_full)
                rx_fifo_overflow <= 1'b1;
            if (rx_packet) begin
                if (!decoded_error && decoded_k && (decoded_data == K29_7))
                    rx_packet <= 1'b0;
                else if (decoded_error || (decoded_k &&
                         (decoded_data != K30_7)))
                    rx_packet <= 1'b0;
            end else if (!decoded_error && decoded_k &&
                         (decoded_data == K27_7)) begin
                rx_packet <= 1'b1;
            end
        end
    end

    router_async_fifo_fwft #(
        .DATA_WIDTH(10), .ADDR_WIDTH(FIFO_ADDR_WIDTH)
    ) rx_elastic_fifo (
        .wr_clk(pma_rx_bit_clk),
        .wr_reset(reset || !link_enable || !link_up_rx),
        .w_en(rx_fifo_write && !rx_fifo_full), .w_data(rx_fifo_wdata),
        .full(rx_fifo_full), .rd_clk(gmii_clk),
        // Only GMII-domain controls may reset the read pointer. link_up_rx is
        // asynchronous to this domain; link_up_sync2 is its synchronized copy.
        .rd_reset(reset || !link_enable || !link_up_sync2),
        .r_en(!rx_fifo_empty), .r_data(rx_fifo_rdata), .empty(rx_fifo_empty)
    );

    assign gmii_rxd   = (!rx_fifo_empty && link_up_sync2) ? rx_fifo_rdata[7:0] : 8'h00;
    assign gmii_rx_dv = (!rx_fifo_empty && link_up_sync2) ? rx_fifo_rdata[8]   : 1'b0;
    assign gmii_rx_er = (!rx_fifo_empty && link_up_sync2) ? rx_fifo_rdata[9]   : 1'b0;
    assign receiving  = rx_packet;
    assign gmii_crs   = transmitting || receiving;
    assign gmii_col   = 1'b0; // Full-duplex 1000BASE-X

    wire unused_encoder_invalid_k = encoder_invalid_k;
endmodule
