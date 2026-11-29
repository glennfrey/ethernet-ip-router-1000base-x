# Functional Specification

## 1. Scope

The design is an educational, directional Ethernet/IPv4 datapath with one serial ingress and three serial transmit egresses. It contains synthesizable MAC, IPv4, codec, PCS, and FIFO RTL plus non-synthesizable behavioral PMA/channel components.

The word “1000BASE-X-oriented” is deliberate. The design implements selected Clause 36 datapath behavior but does not implement or claim the complete IEEE synchronization/receive state machines, Clause 37 auto-negotiation, electrical physical layer, or interoperability.

## 2. Top-level interface

`eth_ip_router_1000base_x` accepts:

- `clk`: GMII and router datapath clock.
- `os_ref_clk`: behavioral PMA oversampling reference clock.
- `reset`: global reset.
- `link_enable`: enables PCS operation.
- `ingress_rx_analog[63:0]`: IEEE-754 real sample transported with `$bitstoreal` semantics.
- `egress_tx_analog[191:0]`: three packed 64-bit real-valued serial outputs.

Status outputs include ingress link/PCS/MAC counters and IPv4 routed/dropped/checksum/TTL/no-route counters. Egress receive data is not connected to the router core.

## 3. Ethernet frame and stream contracts

### 3.1 TX frame input

The MAC accepts an Ethernet frame from destination MAC through the final payload byte, excluding preamble, SFD, padding, and FCS.

- `s_tx_data`, `s_tx_valid`, and `s_tx_last` are sampled when `s_tx_ready` is high.
- The source starts a frame by presenting valid while the MAC is idle; ready first asserts in the data state after preamble/SFD transmission.
- Valid must not be removed in the middle of a frame. Doing so drives GMII `tx_er` and produces an intentionally erroneous frame.
- Frames shorter than 60 bytes are zero-padded to 60 bytes before FCS.
- FCS uses reflected Ethernet CRC-32 with polynomial `EDB88320h`, initial value `FFFFFFFFh`, and complemented final value.
- Twelve GMII idle cycles follow FCS.

### 3.2 RX frame output

The RX path validates preamble/SFD, buffers the complete frame including received FCS, and checks CRC residue `DEBB20E3h`.

- A valid minimum received frame is 64 bytes including FCS.
- The output excludes FCS but retains any Ethernet padding.
- `m_rx_data`, `m_rx_valid`, and `m_rx_last` remain stable under backpressure.
- Only `m_rx_valid && m_rx_ready` advances the output.
- Bad preamble, GMII error, bad FCS, short frame, and oversized frame produce no output frame.
- `MAX_FRAME` is the RX buffer size and includes the four FCS bytes.

Only one validated frame is held for output. If another GMII frame arrives while `RX_OUT` is active, it cannot be accepted. Each newly observed overlapping frame increments `rx_overflow_count` once and is drained through its ending DV edge. Such a drop is an overflow event, not an additional CRC-failure event.

## 4. IPv4 router

The router accepts one complete frame without FCS before processing it. Input ready is low until the frame is dropped or the selected output completes.

Validation requires:

- At least 34 Ethernet bytes.
- EtherType `0800h`.
- IPv4 version 4 and IHL 5, encoded as byte `45h`.
- IPv4 total length of at least 20 bytes.
- IPv4 total length no greater than the received bytes after the 14-byte Ethernet header.
- Input length no greater than `MAX_FRAME`.
- Valid 20-byte IPv4 header checksum.

For a routable frame:

1. Drop if TTL is zero or one.
2. Select the matching static route with the greatest prefix length.
3. Drop if no route matches.
4. Rewrite destination MAC to the selected next hop and source MAC to the selected egress MAC.
5. Decrement TTL.
6. Clear and regenerate the IPv4 header checksum.
7. Output exactly `14 + ip_total_length` bytes, removing any Ethernet padding.

Only the selected `m_tx_valid` bit asserts. Output data, last, and selected valid remain stable while that port's ready is low. `routed_frame_count` increments after the final accepted output byte.

Malformed and oversized frames increment only the general dropped counter. Checksum, TTL, and no-route failures increment both the general dropped counter and their specific counter. No ICMP message is generated.

## 5. PCS

### 5.1 Transmit

The PCS maps GMII traffic to `/I/`, `/S/`, data, `/V/`, `/T/`, and `/R/` code groups with even/odd ordered-set tracking and EPD parity. `pma_tx_code[0]` is the first transmitted serial bit.

### 5.2 Receive and synchronization

The receiver searches every recovered-bit position for either K28.5 encoding while unlocked. Once aligned, code groups are decoded every ten bits.

A synchronization COM must be all of the following:

- A valid decoded K28.5.
- Correct for the current running disparity.
- Free of code/disparity errors.

A wrong-RD but otherwise valid K28.5 does not increment `comma_count`. While synchronized, consecutive decoded errors increment `rx_error_count`; reaching `ERROR_THRESHOLD` clears link/alignment and starts reacquisition. A valid symbol clears the error-burst counter. The implementation is intentionally simpler than the complete IEEE state machine.

`/S/` is returned as the first GMII preamble octet. `/T/` terminates RX_DV. `/V/` and decoded errors within a packet assert GMII RX_ER.

### 5.3 Elastic FIFO and resets

The asynchronous FIFO uses binary/Gray pointers, two-stage pointer synchronizers, and combinational first-word-fall-through read data.

- Write reset uses recovered-domain link/reset controls.
- Read reset uses only GMII-domain reset/enable and the two-flop synchronized `link_up_sync2`.
- The unsynchronized `link_up_rx` does not directly reset the read pointer.
- Full writes are rejected and set a sticky PCS overflow indication until link reset.
- Parent domains must deassert asynchronous reset controls synchronously.

## 6. Behavioral PMA/channel

The PMA contains timed serializer/deserializer behavior, real-valued NRZ driver, discrete-time CTLE/channel examples, slicer/CDR, and optional inversion injection. These models are for architectural simulation. They are not synthesizable, do not model analog standards compliance, and do not justify electrical, jitter, equalization, or interoperability claims.

Continuous inversion of the serial stream is not assumed to cause an error under every running-disparity/channel condition. Directed PCS fault tests therefore inject exact wrong-RD COM code groups, while the integrated test uses link disable/re-enable for deterministic reacquisition.

## 7. Explicit non-goals

- Full IEEE 1000BASE-X compliance or auto-negotiation.
- Hardware transceiver wrappers or electrical models for implementation sign-off.
- Back-to-back/line-rate routing throughput.
- ARP, ICMP, IPv4 options, dynamic routing, multicast, or a full bidirectional router.
- Constrained FPGA/ASIC synthesis, timing closure, formal CDC sign-off, or coverage closure.
