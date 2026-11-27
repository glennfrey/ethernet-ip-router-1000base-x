`timescale 1ns/1ps

// Simulation wrapper: synthesizable PCS + replaceable behavioural PMA.
// For FPGA hardware, instantiate pcs_1000base_x and connect pma_* to a vendor
// transceiver in 10-bit, LSB-first mode. Do not enable the transceiver's own
// 8b/10b codec when using the external PCS codec.
module phy_1000base_x_behavioral #(
    parameter real TX_UI_NS = 0.8,
    parameter real TX_AMPLITUDE = 0.8
) (
    input             gmii_clk,
    input             os_ref_clk,
    input             reset,
    input             link_enable,
    input             error_inject,
    input      [7:0]  gmii_txd,
    input             gmii_tx_en,
    input             gmii_tx_er,
    output     [7:0]  gmii_rxd,
    output            gmii_rx_dv,
    output            gmii_rx_er,
    output            gmii_crs,
    output            gmii_col,
    output     [63:0] tx_analog,
    input      [63:0] rx_analog,
    output            link_up,
    output            rx_aligned,
    output            cdr_lock,
    output            receiving,
    output            transmitting,
    output     [15:0] rx_error_count,
    output            rx_fifo_overflow
);
    wire       pma_tx_load;
    wire [9:0] pma_tx_code;
    wire       pma_tx_busy;
    wire       pma_rx_bit_clk;
    wire       pma_rx_bit;
    wire [9:0] unused_rx_parallel;
    wire       unused_rx_word_valid;

    pcs_1000base_x u_pcs (
        .gmii_clk(gmii_clk), .reset(reset), .link_enable(link_enable),
        .gmii_txd(gmii_txd), .gmii_tx_en(gmii_tx_en), .gmii_tx_er(gmii_tx_er),
        .gmii_rxd(gmii_rxd), .gmii_rx_dv(gmii_rx_dv), .gmii_rx_er(gmii_rx_er),
        .gmii_crs(gmii_crs), .gmii_col(gmii_col),
        .pma_tx_load(pma_tx_load), .pma_tx_code(pma_tx_code),
        .pma_tx_busy(pma_tx_busy), .pma_rx_bit_clk(pma_rx_bit_clk),
        .pma_rx_bit(pma_rx_bit), .pma_cdr_lock(cdr_lock),
        .link_up(link_up), .rx_aligned(rx_aligned), .receiving(receiving),
        .transmitting(transmitting), .rx_error_count(rx_error_count),
        .rx_fifo_overflow(rx_fifo_overflow)
    );

    router_pma_behavioral #(
        .DATA_WIDTH(10), .TX_UI_NS(TX_UI_NS), .NOMINAL_OVERSAMPLE(8),
        .TX_AMPLITUDE(TX_AMPLITUDE), .CTLE_POLE(0.20), .CTLE_BOOST(0.60),
        .CDR_PHASE_GAIN(0.020), .CDR_FREQUENCY_GAIN(0.000002),
        .CDR_LOCK_TRANSITIONS(16)
    ) u_pma (
        .reset(reset), .os_ref_clk(os_ref_clk), .tx_load(pma_tx_load),
        .tx_parallel(pma_tx_code), .error_inject(error_inject),
        .tx_serial(), .tx_busy(pma_tx_busy), .tx_analog(tx_analog),
        .rx_analog(rx_analog), .rx_recovered_bit(pma_rx_bit),
        .rx_bit_clock(pma_rx_bit_clk), .cdr_lock(cdr_lock),
        .rx_word_reset(1'b0), .rx_parallel(unused_rx_parallel),
        .rx_word_valid(unused_rx_word_valid)
    );
endmodule
