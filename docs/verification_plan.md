# Verification Plan and Evidence

## Pass criteria

Run `make test`. Every suite must compile, exit with status zero, print its required pass marker, and contain no `FAIL:` text. The hardening testbenches use `$fatal` for failures and timeouts. A test that prints an `ERROR:` accumulates a failure and exits nonzero rather than being treated as informational.

Run `make lint` and `make synth` separately. Lint must complete without unsuppressed warnings. Generic synthesis must complete hierarchy/process/memory/flatten/techmap checks and `check -assert` for all three synthesizable tops.

## Test matrix

| Area | Directed evidence | Suite |
|---|---|---|
| Codec completeness | Standard directed codes; all data/control symbols in both RD states; invalid K/code and disparity detection | `codec_8b10b` |
| FIFO empty/full | Reset empty, fill exactly to depth, full assertion, rejected write while full, drain to empty | `async_fifo` |
| FIFO ordering | FWFT data checked before every accepted read | `async_fifo`, `pcs_1000base_x` |
| FIFO wrap/CDC activity | 40 simultaneous independent-clock transfers crossing pointer wrap more than once | `async_fifo` |
| FIFO reset | Reset with buffered data, stale-data invalidation, post-reset reuse | `async_fifo` |
| Wrong-RD COM | Original defect reproduced as count 1 versus expected 0; fixed logic must leave count at zero | `pcs_sync_hardening` |
| PCS error recovery | Three consecutive wrong-RD COMs cause error count/link loss; three valid COMs reacquire | `pcs_sync_hardening` |
| PCS ordered sets | Bidirectional link acquisition, normal `/I/-/S/-/T/-/R/` packet, `/V/` to RX_ER | `pcs_1000base_x` |
| MAC normal TX/RX | Preamble, SFD, minimum padding, CRC/FCS residue, IFG, exact output bytes | `ethernet_mac` |
| MAC backpressure | Six-cycle output stall with stable valid/data/last and no accepted transfers | `ethernet_mac` |
| MAC errors | Bad FCS, malformed preamble, and source underrun rejected without output | `ethernet_mac` |
| MAC overlap | Second frame during stalled `RX_OUT`; exactly one overflow, no extra good/bad frame, valid recovery | `ethernet_mac` |
| MAC boundaries/reset | Maximum accepted frame, one-byte oversize, reset during output stall, post-reset frame | `ethernet_mac` |
| IPv4 routing | Longest-prefix port 1 plus routes to ports 0 and 2; exact MAC/TTL/checksum/payload checks | `ipv4_router` |
| IPv4 backpressure | Six-cycle port 0 stall with stable selected valid/data/last | `ipv4_router` |
| IPv4 lengths | Minimum 34-byte header-only frame, 2048-byte buffer maximum, 2049-byte oversize, padding removal | `ipv4_router` |
| IPv4 drops | TTL=1, no route, bad checksum, total length below 20, unsupported IHL; exact counters/no output | `ipv4_router` |
| IPv4 recovery | Consecutive valid frames, valid frame after every drop class, reset while output stalled | `ipv4_router` |
| Serial integration | One ingress to each of three destination serial PHY/MAC paths | `full_stack` |
| Integrated frame formats | Padded 42-byte frames and an unpadded 64-byte frame; exact destination bytes | `full_stack` |
| Integrated drops | Bad checksum, TTL=1, no route, and source-data/FCS corruption produce no egress frame | `full_stack` |
| Integrated recovery | Valid routing after protocol/MAC drops; link disable/re-enable reacquires all ports; valid post-recovery frame | `full_stack` |

## Regression inventory

1. `codec_8b10b`
2. `async_fifo`
3. `pcs_sync_hardening`
4. `pcs_1000base_x`
5. `ethernet_mac`
6. `ipv4_router`
7. `full_stack`

## Negative-test history

The original PCS synchronization test failed only the wrong-RD COM count check after its stimulus was made contiguous and RD-aware. The original MAC overlap test reported 72 overflow counts for one overlapping frame. These failures were used to verify that the new tests detect the intended defects before the RTL fixes.

The full-stack scoreboard initially accumulated byte counts across frames. It was corrected to save each completed frame length and reset only the active write index. A continuous serial-inversion experiment was removed as a link-loss assumption because inversion does not guarantee the required consecutive PCS errors. Exact wrong-RD fault injection remains in the PCS suite; integrated recovery uses deterministic link disable/re-enable.

## Remaining verification gaps

- No complete Clause 36/37 state-machine compliance suite or interoperability testing.
- No constrained CDC/RDC, reset-recovery, FPGA timing, or hardware transceiver validation.
- No randomized traffic, functional coverage closure, formal property proof, or line-rate throughput testing.
- No exhaustive analog fault model. Behavioral PMA tests do not establish analog robustness.
- No ARP/ICMP/IP-option/fragment-specific feature tests because those features are outside the implemented scope.

Icarus may print informational `@* is sensitive to all words in array` messages for testbench arrays. These are sensitivity notes, not RTL failures. Build logs remain under `build/`.
