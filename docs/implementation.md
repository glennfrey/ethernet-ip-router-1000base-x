# Implementation Notes

## Module organization

- `eth_mac_1000base_x.v`: independent TX and RX FSMs, TX CRC/padding/IFG, one-frame RX buffer and output drain.
- `ipv4_router_1x3.v`: collection, validation, checksum, route, rewrite, checksum regeneration, and output states.
- `pcs_1000base_x.v`: GMII-to-code-group TX state, recovered-bit alignment/synchronization, packet delineation, and elastic FIFO.
- `pcs_8b10b_encoder.v` / `pcs_8b10b_decoder.v`: complete educational codec lookup and running-disparity tracking.
- `router_async_fifo_fwft.v`: register-based dual-clock FWFT FIFO.
- `router_pma_behavioral.v` and `pma_components_behavioral.v`: timed/real-valued simulation models.
- `phy_1000base_x_behavioral.v`: PCS plus behavioral PMA wrapper.

## MAC details

The TX FSM emits seven `55h` preamble bytes and one `D5h` SFD, then accepts source data. CRC updates for each source or padding byte. The FCS is emitted least-significant byte first.

The RX FSM validates preamble and SFD before starting its CRC/buffer count. It retains FCS bytes in the buffer long enough to validate residue, then removes them from the presented output length.

`RX_OUT` cannot apply backpressure to a new GMII frame. `rx_overflow_active` identifies the start of each overlapping frame, while `rx_drop_pending` remembers that a drop is required even if that frame ends before the buffered output finishes. `RX_DROP_OVERFLOW` drains the overlapping input without incrementing the bad-FCS counter. Normal malformed-input drops use the separate `RX_DROP` state.

## IPv4 details

Three route matches are evaluated combinationally. The sequential `>=` prefix comparison gives a later route priority on an exact prefix-length tie; users should configure unambiguous routes. The default `/24` correctly overrides the overlapping `/16`.

Header checksum arithmetic uses a 20-bit accumulator and explicit two-step end-around carry folding. Rewriting uses a twelve-byte MAC rewrite sequence followed by TTL decrement, checksum clear, recalculation, and checksum byte writes.

Output reads directly from the held frame buffer. `output_count` advances only on the selected ready/valid handshake, providing stable output during arbitrary egress stalls.

## PCS and codec details

The codec's displayed `abcdeifghj` convention is mapped to RTL bit positions with `code[0]=a`, `code[5]=i`, and `code[9]=j`. COM is K28.5 (`BCh`), with code groups `17Ch` and `283h`.

Only nine receive-history bits are stored; the new serial bit completes the ten-bit `rx_window`. Both COM encodings can establish bit alignment, but only a code-valid, disparity-valid K28.5 advances synchronization count.

The TX idle selection reads encoder running disparity before K28.5 is sent. The RX idle-second allowance permits ordered-set data code groups between synchronization COMs. This remains a simplified acquisition algorithm, not a complete Clause 36 implementation.

## Reset and clock-domain crossing

`rx_pcs_reset` combines global reset, link disable, and CDR unlock for the recovered-bit domain. It is used as an explicit asynchronous reset control for that domain. Packet/overflow state is cleared synchronously when `link_up_rx` is low, avoiding a same-domain register in an asynchronous-reset expression.

`link_up_rx` crosses to GMII through `link_up_sync1` and `link_up_sync2`. Only the synchronized copy participates in the FIFO read reset. Gray read/write pointers cross through separate two-flop synchronizers.

These are sound structural educational patterns, but lint and simulation are not a substitute for constraint-backed CDC/RDC analysis or silicon reset synchronization.

## Behavioral models

The serializer accepts toggle-strobed ten-bit code groups and emits bit zero first. The CDR recovers a sample strobe from real-valued equalized samples. Analog values travel on 64-bit ports using `$realtobits`/`$bitstoreal`.

The synthesis targets intentionally include only `eth_mac_1000base_x`, `ipv4_router_1x3`, and `pcs_1000base_x` with its codec/FIFO dependencies. The real-valued PMA and top-level analog wrapper are excluded.

## Lint and synthesis

Verilator lint uses `-Wall`. Only `PINCONNECTEMPTY` and `SYNCASYNCNET` are suppressed: the decoder RD output is intentionally unused, and the parent reset is intentionally used by both synchronous and explicit asynchronous domain logic. Width, indexing, unused-signal, and other warnings remain enabled and fatal.

Yosys performs generic process/memory/flatten/techmap optimization, `check -assert`, and statistics. No target library, clock constraint, false path, max delay, or FPGA device is specified. Cell counts in logs are not hardware utilization or timing-closure claims.
