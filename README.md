# Educational 1000BASE-X-Oriented Ethernet / IPv4 Router

A simulation-first RTL project containing one serial Ethernet ingress, three serial transmit egresses, full-duplex GMII MACs, a 1000BASE-X-oriented PCS, behavioral PMA/channel models, and a static one-ingress/three-egress IPv4 router.

This is an **educational and portfolio project**, not an IEEE compliance package and not a production router. The behavioral PMA uses real-valued discrete-time models and is not synthesizable analog hardware.

## Architecture

```text
                 source serial input
                          |
                 +--------v---------+
                 | Behavioral PMA   |
                 | 1000BASE-X PCS   |
                 | Ethernet RX MAC  |
                 +--------+---------+
                          | frame without FCS
                 +--------v---------+
                 | IPv4 router 1x3  |
                 | IHL=5, static    |
                 | longest-prefix   |
                 +--+-------+-------+
                    |       |       |
               +----v--+ +--v----+ +v-------+
               | MAC 0 | | MAC 1 | | MAC 2  |
               | PCS 0 | | PCS 1 | | PCS 2  |
               | PMA 0 | | PMA 1 | | PMA 2  |
               +-------+ +-------+ +--------+
                    |       |       |
               serial TX  serial TX  serial TX
```

The top-level is directional: **one ingress and three transmit-only egress ports**. Egress receive streams are unused in `eth_ip_router_1000base_x.v`; this is not a four-port fully bidirectional switch or router.

## Implemented subset

| Area | Implemented behavior |
|---|---|
| 8b/10b | All 256 data symbols and 12 control symbols, both running-disparity states, invalid-code and disparity-error detection |
| PCS | LSB-first code-group interface, K28.5 alignment, disparity-qualified synchronization, `/I/`, `/S/`, `/T/`, `/R/`, `/V/`, GMII mapping, EPD parity, error-burst reacquisition, asynchronous elastic FIFO |
| Ethernet MAC | Preamble/SFD validation, full-duplex GMII, minimum-frame padding, CRC-32/FCS generation and residue checking, IFG, one-frame RX buffer, output backpressure, error/drop counters |
| IPv4 | Ethernet type `0800`, IPv4/IHL=5 validation, header checksum, total-length bounds, static longest-prefix routing, TTL decrement/drop, destination/source MAC rewrite, checksum regeneration |
| Integration | Serial ingress to selected serial egress, three egress paths, drop/recovery tests, link disable/re-enable and post-recovery routing |

Default routes are:

| Destination | Prefix | Egress | Next-hop MAC | Egress source MAC |
|---|---:|---:|---|---|
| `192.168.0.0/16` | 16 | 0 | `02:00:00:00:00:10` | `02:00:00:00:00:20` |
| `192.168.2.0/24` | 24 | 1 | `02:00:00:00:00:11` | `02:00:00:00:00:21` |
| `10.0.0.0/8` | 8 | 2 | `02:00:00:00:00:12` | `02:00:00:00:00:22` |

Routes and MACs are module parameters. There is no ARP, ICMP, DHCP, routing protocol, or control-plane CPU interface.

## Run

Requirements: Python 3, Icarus Verilog, Verilator, and Yosys.

```sh
make test       # seven simulation regressions
make lint       # synthesizable MAC, IPv4, PCS/FIFO lint
make synth      # generic synthesis checks and statistics
make ci         # all of the above
```

The regression runner also works directly:

```sh
python3 scripts/run_regression.py
```

For nonstandard Icarus installations, `IVERILOG`, `VVP`, `IVERILOG_B`, and `VVP_M` environment overrides are supported. Build products and logs are written under `build/`.

## Verification

| Suite | Main evidence |
|---|---|
| Codec | 797 checked loopback symbols plus directed invalid/disparity cases |
| Asynchronous FIFO | Full/empty, rejected full write, FWFT ordering, pointer wrap, simultaneous independent-clock traffic, reset/reuse |
| PCS synchronization | Wrong-RD COM cannot advance synchronization; COM error bursts cause reacquisition and recovery |
| PCS link | Bidirectional behavioral links synchronize; normal `/I/-/S/-/T/-/R/` traffic and `/V/` to GMII error mapping |
| MAC | Padding/FCS/IFG, backpressure stability, consecutive frames, bad preamble/FCS, TX underrun, overlap accounting/drain, size boundaries, reset recovery |
| IPv4 | All routes, longest prefix, output backpressure, padding removal, min/max frames, all drop classes, oversize, consecutive/post-error/reset recovery |
| Full stack | All three serial egresses, padded/unpadded frames, protocol/FCS drops, post-error routing, link reacquisition on all ports |

A passing test requires the simulator return code to be zero, the suite pass marker to be present, and no `FAIL:` text. New hardening tests use `$fatal` for failure exits.

See `sim/test_results.txt` for the recorded result summary and `docs/verification_plan.md` for the detailed matrix. Generic synthesis statistics are tool/version-dependent elaboration evidence, not FPGA utilization, timing closure, or hardware cost claims.

## Important contracts and limitations

- **MAC TX source:** `s_tx_valid` must remain asserted with stable data/last for every accepted byte throughout a frame. Removing valid in `TX_DATA` emits GMII `TX_ER`; it is not treated as a normal stall.
- **MAC RX:** one complete frame is buffered before output. A new GMII frame arriving during `RX_OUT` cannot be backpressured and is dropped. Each observed overlapping frame increments `rx_overflow_count` once; the input is drained before reacquisition.
- **IPv4 throughput:** one frame is buffered and processed at a time. Input ready remains low during validation, rewrite, and output. No line-rate or back-to-back ingress-throughput claim is made.
- **PCS scope:** synchronization/receive behavior is simplified and standards-oriented, not the complete IEEE Clause 36 state machines. Clause 37 auto-negotiation is absent.
- **PMA scope:** real-number transmitter, CTLE, slicer/CDR, and channel models are simulation models. They do not establish analog performance, jitter tolerance, electrical interoperability, or hardware transceiver operation.
- **No claims of:** IEEE compliance, ARP/ICMP support, IP options, multicast, complete bidirectional multiport routing, constrained synthesis, timing closure, CDC sign-off, FPGA implementation, coverage closure, or production readiness.

## Repository map

- `rtl/mac/` — Ethernet MAC
- `rtl/ipv4/` — static IPv4 router
- `rtl/phy/` — codec, PCS, asynchronous FIFO, behavioral PHY/PMA
- `rtl/eth_ip_router_1000base_x.v` — directional serial integration
- `tb/` — unit and integrated testbenches
- `scripts/run_regression.py` — complete simulation driver
- `docs/specification.md` — interfaces and functional contracts
- `docs/implementation.md` — microarchitecture and reset/CDC notes
- `docs/verification_plan.md` — verification evidence and remaining gaps
- `docs/bug_log.md` — hardening findings and resolutions
