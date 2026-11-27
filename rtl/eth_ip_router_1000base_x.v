`timescale 1ns/1ps

// One serial Ethernet ingress and three serial Ethernet egress ports.
// Each port contains MAC + 1000BASE-X-oriented PCS + behavioural PMA.
// The IPv4 core accepts one ingress frame and selects exactly one egress.
module eth_ip_router_1000base_x (
    input               clk,
    input               os_ref_clk,
    input               reset,
    input               link_enable,
    input      [63:0]   ingress_rx_analog,
    output     [191:0]  egress_tx_analog,
    output              ingress_link_up,
    output     [15:0]   ingress_pcs_errors,
    output     [31:0]   ingress_good_frames,
    output     [31:0]   ingress_bad_frames,
    output     [31:0]   routed_frames,
    output     [31:0]   dropped_frames,
    output     [31:0]   checksum_errors,
    output     [31:0]   ttl_errors,
    output     [31:0]   no_route_errors
);
    wire [7:0] ingress_gmii_rxd;
    wire ingress_gmii_rx_dv;
    wire ingress_gmii_rx_er;
    wire [7:0] ingress_mac_txd;
    wire ingress_mac_tx_en;
    wire ingress_mac_tx_er;
    wire [7:0] ingress_frame_data;
    wire ingress_frame_valid;
    wire ingress_frame_last;
    wire ingress_frame_ready;

    wire [7:0] router_tx_data;
    wire [2:0] router_tx_valid;
    wire router_tx_last;
    wire [2:0] router_tx_ready;

    phy_1000base_x_behavioral ingress_phy (
        .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
        .link_enable(link_enable), .error_inject(1'b0),
        .gmii_txd(ingress_mac_txd), .gmii_tx_en(ingress_mac_tx_en),
        .gmii_tx_er(ingress_mac_tx_er), .gmii_rxd(ingress_gmii_rxd),
        .gmii_rx_dv(ingress_gmii_rx_dv), .gmii_rx_er(ingress_gmii_rx_er),
        .gmii_crs(), .gmii_col(), .tx_analog(),
        .rx_analog(ingress_rx_analog), .link_up(ingress_link_up),
        .rx_aligned(), .cdr_lock(), .receiving(), .transmitting(),
        .rx_error_count(ingress_pcs_errors), .rx_fifo_overflow()
    );

    eth_mac_1000base_x ingress_mac (
        .clk(clk), .reset(reset), .gmii_txd(ingress_mac_txd),
        .gmii_tx_en(ingress_mac_tx_en), .gmii_tx_er(ingress_mac_tx_er),
        .gmii_rxd(ingress_gmii_rxd), .gmii_rx_dv(ingress_gmii_rx_dv),
        .gmii_rx_er(ingress_gmii_rx_er), .s_tx_data(8'h00),
        .s_tx_valid(1'b0), .s_tx_last(1'b0), .s_tx_ready(),
        .m_rx_data(ingress_frame_data), .m_rx_valid(ingress_frame_valid),
        .m_rx_last(ingress_frame_last), .m_rx_ready(ingress_frame_ready),
        .tx_frame_count(), .rx_good_frame_count(ingress_good_frames),
        .rx_bad_frame_count(ingress_bad_frames), .rx_overflow_count()
    );

    ipv4_router_1x3 router_core (
        .clk(clk), .reset(reset), .s_rx_data(ingress_frame_data),
        .s_rx_valid(ingress_frame_valid), .s_rx_last(ingress_frame_last),
        .s_rx_ready(ingress_frame_ready), .m_tx_data(router_tx_data),
        .m_tx_valid(router_tx_valid), .m_tx_last(router_tx_last),
        .m_tx_ready(router_tx_ready), .routed_frame_count(routed_frames),
        .dropped_frame_count(dropped_frames),
        .checksum_error_count(checksum_errors), .ttl_error_count(ttl_errors),
        .no_route_count(no_route_errors)
    );

    genvar port_index;
    generate
        for (port_index = 0; port_index < 3; port_index = port_index + 1) begin : egress
            wire [7:0] phy_rxd;
            wire phy_rx_dv;
            wire phy_rx_er;
            wire [7:0] mac_txd;
            wire mac_tx_en;
            wire mac_tx_er;
            wire [7:0] unused_frame_data;
            wire unused_frame_valid;
            wire unused_frame_last;

            eth_mac_1000base_x mac (
                .clk(clk), .reset(reset), .gmii_txd(mac_txd),
                .gmii_tx_en(mac_tx_en), .gmii_tx_er(mac_tx_er),
                .gmii_rxd(phy_rxd), .gmii_rx_dv(phy_rx_dv),
                .gmii_rx_er(phy_rx_er), .s_tx_data(router_tx_data),
                .s_tx_valid(router_tx_valid[port_index]),
                .s_tx_last(router_tx_last), .s_tx_ready(router_tx_ready[port_index]),
                .m_rx_data(unused_frame_data), .m_rx_valid(unused_frame_valid),
                .m_rx_last(unused_frame_last), .m_rx_ready(1'b0),
                .tx_frame_count(), .rx_good_frame_count(),
                .rx_bad_frame_count(), .rx_overflow_count()
            );

            phy_1000base_x_behavioral phy (
                .gmii_clk(clk), .os_ref_clk(os_ref_clk), .reset(reset),
                .link_enable(link_enable), .error_inject(1'b0),
                .gmii_txd(mac_txd), .gmii_tx_en(mac_tx_en),
                .gmii_tx_er(mac_tx_er), .gmii_rxd(phy_rxd),
                .gmii_rx_dv(phy_rx_dv), .gmii_rx_er(phy_rx_er),
                .gmii_crs(), .gmii_col(),
                .tx_analog(egress_tx_analog[port_index*64 +: 64]),
                .rx_analog(64'h0000000000000000), .link_up(),
                .rx_aligned(), .cdr_lock(), .receiving(), .transmitting(),
                .rx_error_count(), .rx_fifo_overflow()
            );
        end
    endgenerate
endmodule
