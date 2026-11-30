# Block-level clock intent for VC SpyGlass CDC analysis of pcs_1000base_x.
# These are analysis constraints, not implementation timing-closure evidence.

# GMII: 125 MHz nominal.
create_clock -name gmii_clk -period 8.000 [get_ports gmii_clk]

# Recovered serial bit clock: 1.25 Gb/s nominal.
create_clock -name pma_rx_bit_clk -period 0.800 [get_ports pma_rx_bit_clk]

# The recovered clock has no deterministic phase relationship to gmii_clk.
set_clock_groups -asynchronous \
    -group [get_clocks gmii_clk] \
    -group [get_clocks pma_rx_bit_clk]

# Reset intent is deliberately documented here rather than expressed with an
# unverified release-specific create_reset command:
#   - reset is the parent-controlled global reset;
#   - link_enable and pma_cdr_lock qualify operation/reset in the PCS;
#   - link_up_rx crosses into gmii_clk through link_up_sync1/link_up_sync2;
#   - only synchronized link_up_sync2 participates in the FIFO read reset;
#   - the parent is responsible for synchronous reset deassertion per domain.
#
# Review check_cdc -type setup and the installed release's reset-constraint
# documentation before adding reset declarations. Do not hide setup findings
# with false paths or waivers.
