# Hardening Bug Log

## B01 — Wrong-RD COM could advance PCS synchronization

**Severity:** functional synchronization defect.

**Original behavior:** `good_comma` rejected invalid codes but did not reject `decoded_disparity_error`. A K28.5 encoded for the opposite current running disparity could increment `comma_count`.

**Reproduction:** The directed recovered-bit test sent `283h` from reset negative RD. The original RTL produced `comma_count=1`; the required result was zero. Stimulus was corrected to use contiguous ten-bit groups and to model K28.5 running-disparity updates before using the result as evidence.

**Fix:** `good_comma` now requires `!decoded_error`.

**Verification:** The same test passes, valid COM acquisition still works, three wrong-RD COMs cause link loss, and valid COMs reacquire the link.

## B02 — Unsynchronized link status participated in FIFO read reset

**Severity:** clock-domain/reset-structure defect found by source review.

**Original behavior:** FIFO `rd_reset` included both `link_up_rx` and its synchronized copy. The direct signal is generated in the recovered-bit domain and is not safe as a GMII-domain reset control.

**Fix:** Read reset now uses global reset/link enable and `link_up_sync2` only. Write reset remains in the recovered domain.

**Verification:** Standalone FIFO full/empty/wrap/simultaneous/reset tests pass; PCS and full-stack link/reacquisition tests pass. This is structural and simulation evidence, not formal CDC sign-off.

## B03 — MAC counted overflow every GMII cycle

**Severity:** counter semantics and overlap-handling defect.

**Original behavior:** `RX_OUT` incremented `rx_overflow_count` on every cycle with `gmii_rx_dv` high. One directed overlapping frame produced 72 counts instead of one.

**Fix:** Added per-frame overlap detection, pending-drop tracking, and `RX_DROP_OVERFLOW`. Each newly observed overlapping frame increments once; the input drains before reacquisition and is not also counted as bad FCS.

**Verification:** The directed test checks one overflow, unchanged bad-FCS count, exactly one good buffered frame, and successful subsequent traffic.

## B04 — Backpressure was not verified by the original monitors

**Severity:** verification gap.

**Original behavior:** The IPv4 testbench sampled output whenever valid was high and always drove ready high. The MAC testbench tied receive ready high. Passing tests therefore did not demonstrate transfer-only scoreboarding or output stability.

**Fix:** Both monitors now sample only ready/valid handshakes. Directed stalls check valid/data/last stability and zero accepted transfers while stalled.

**Verification:** Six-cycle MAC RX and IPv4 output stalls pass, followed by complete exact-frame checks.

## B05 — PCS reset expression prevented generic synthesis

**Severity:** synthesis-structure issue.

**Original behavior:** `link_up_rx` appeared in the reset branch of another register clocked in the same domain, producing Yosys “Multiple edge sensitive events” during `proc_dff`.

**Fix:** Introduced explicit `rx_pcs_reset` for true recovered-domain asynchronous reset conditions and made link-down packet/overflow clearing synchronous.

**Verification:** PCS regressions pass and generic Yosys synthesis completes with `check -assert`.

## B06 — Full-stack scoreboard retained prior-frame byte counts

**Severity:** testbench defect.

**Original behavior:** The expanded multi-frame test used a cumulative receive index. The second frame on a port appended at byte 60 and reported length 120.

**Fix:** Save `completed_length` at each accepted last byte and reset only the active frame write index.

**Verification:** Repeated traffic on ports 1 and 2 reports exact 60-byte lengths and correct current-frame payload.

## B07 — Continuous serial inversion was an invalid recovery assumption

**Severity:** withdrawn test assumption, not a demonstrated RTL failure.

**Observation:** Holding the behavioral source PMA inversion control did not guarantee three consecutive PCS errors or link loss. Continuous polarity inversion is not equivalent to a directed code/disparity fault under every RD/channel state.

**Resolution:** Do not claim autonomous link loss from that stimulus. Test exact wrong-RD COM bursts in `tb_pcs_sync_hardening`; use link disable/re-enable for deterministic full-stack reacquisition and require a valid routed frame afterward.

## B08 — Lint width/index cleanup

**Severity:** hygiene, with no intended functional change.

**Changes:** Explicitly extended checksum/pointer/one-count arithmetic, sized frame-memory indices, removed unused RX shift history, and connected the TX encoder RD output instead of hierarchical access.

**Verification:** Seven regressions pass and Verilator lint completes with only documented `PINCONNECTEMPTY` and `SYNCASYNCNET` suppressions.
