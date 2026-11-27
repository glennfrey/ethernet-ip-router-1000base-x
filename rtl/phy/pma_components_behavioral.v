`timescale 1ns/1ps

// Educational, non-synthesizable PMA model.
//
// Important boundaries:
//   * This is a discrete-time functional model, not an analogue circuit model.
//   * Analogue voltages are passed as IEEE-754 bits using $realtobits/$bitstoreal.
//   * The CTLE is a first-order high-shelf approximation.
//   * The CDR is an oversampled phase/frequency tracking loop, not a transistor-
//     level PLL, phase interpolator, or bang-bang CDR implementation.
//   * The deserializer performs bit-to-word conversion only. Comma detection,
//     8b/10b decoding, block alignment, and protocol elastic buffering belong
//     to the PCS and are intentionally outside this module.

// ---------------------------------------------------------------------------
// TX serializer: parallel data -> LSB-first serial NRZ bits.
// A new tx_load pulse is accepted only while tx_busy is low.
// ---------------------------------------------------------------------------
module pma_tx_serializer_behavioral #(
    parameter integer DATA_WIDTH = 10,
    parameter real    TX_UI_NS   = 0.8
) (
    input  wire                  reset,
    input  wire                  tx_load,
    input  wire [DATA_WIDTH-1:0] tx_parallel,
    output reg                   tx_serial,
    output reg                   tx_busy
);
    reg [DATA_WIDTH-1:0] tx_shift;
    integer bit_index;

    initial begin
        tx_serial = 1'b0;
        tx_busy   = 1'b0;
        tx_shift  = {DATA_WIDTH{1'b0}};
    end

    always @(posedge tx_load) begin
        if (!reset && !tx_busy) begin
            tx_shift = tx_parallel;
            tx_busy  = 1'b1;

            for (bit_index = 0; bit_index < DATA_WIDTH; bit_index = bit_index + 1) begin
                tx_serial = tx_shift[bit_index];
                #(TX_UI_NS);
            end

            tx_busy = 1'b0;
        end
    end
endmodule

// ---------------------------------------------------------------------------
// Ideal NRZ output driver. No TX FFE, impedance, or jitter model is included.
// ---------------------------------------------------------------------------
module pma_tx_driver_behavioral #(
    parameter real TX_AMPLITUDE = 0.8
) (
    input  wire        tx_serial,
    output reg  [63:0] tx_analog
);
    initial tx_analog = $realtobits(-TX_AMPLITUDE);

    always @(tx_serial) begin
        if (tx_serial)
            tx_analog = $realtobits(TX_AMPLITUDE);
        else
            tx_analog = $realtobits(-TX_AMPLITUDE);
    end
endmodule

// ---------------------------------------------------------------------------
// CTLE: discrete-time first-order high-shelf approximation.
//
// low_pass[n] = low_pass[n-1] + POLE * (input[n] - low_pass[n-1])
// output[n]   = (1 + BOOST) * input[n] - BOOST * low_pass[n]
//
// BOOST = 0 bypasses the equalizer. Larger BOOST emphasizes transitions.
// This is not a continuous-time pole/zero or transistor-level CTLE model.
// ---------------------------------------------------------------------------
module pma_ctle_behavioral #(
    parameter real CTLE_POLE  = 0.20,
    parameter real CTLE_BOOST = 0.60
) (
    input  wire        os_ref_clk,
    input  wire        reset,
    input  wire [63:0] analog_in,
    output reg  [63:0] analog_out
);
    real input_voltage;
    real low_pass;
    real output_voltage;

    initial begin
        input_voltage = 0.0;
        low_pass      = 0.0;
        output_voltage = 0.0;
        analog_out    = $realtobits(0.0);
    end

    always @(posedge os_ref_clk) begin
        input_voltage = $bitstoreal(analog_in);

        if (reset) begin
            low_pass       = input_voltage;
            output_voltage = input_voltage;
        end else begin
            low_pass = low_pass + CTLE_POLE * (input_voltage - low_pass);
            output_voltage = (1.0 + CTLE_BOOST) * input_voltage
                             - CTLE_BOOST * low_pass;
        end

        analog_out <= $realtobits(output_voltage);
    end
endmodule

// ---------------------------------------------------------------------------
// CDR: oversampled sampler + early/late detector + loop filter + phase NCO.
//
// os_ref_clk supplies NOMINAL_OVERSAMPLE samples per nominal UI. The phase NCO
// generates an edge event near phase 0/1 and a data event near phase 0.5.
// The loop adjusts both sampling phase and phase increment to track modest
// frequency offset. cdr_lock is only a transition-history indication for this
// functional model; it is not a hardware-quality lock detector.
// ---------------------------------------------------------------------------
module pma_cdr_behavioral #(
    parameter integer NOMINAL_OVERSAMPLE = 8,
    parameter real    PHASE_GAIN         = 0.020,
    parameter real    FREQUENCY_GAIN     = 0.000002,
    parameter integer LOCK_TRANSITIONS   = 16
) (
    input  wire        os_ref_clk,
    input  wire        reset,
    input  wire [63:0] equalized_sample,
    output reg         recovered_bit,
    output reg         bit_sample_strobe,
    output reg         cdr_lock
);
    real phase;
    real next_phase;
    real phase_step;
    real new_phase_step;
    real sampled_voltage;
    reg  sampled_bit;
    reg  previous_data_bit;
    reg  previous_edge_bit;
    reg  have_previous_data;
    reg  edge_event;
    reg  data_event;
    integer transition_count;
    integer sample_cooldown;

    initial begin
        phase               = 0.0;
        phase_step          = 1.0 / NOMINAL_OVERSAMPLE;
        recovered_bit       = 1'b0;
        bit_sample_strobe   = 1'b0;
        cdr_lock            = 1'b0;
        previous_data_bit   = 1'b0;
        previous_edge_bit   = 1'b0;
        have_previous_data  = 1'b0;
        transition_count    = 0;
        sample_cooldown     = 0;
    end

    always @(posedge os_ref_clk) begin
        if (reset) begin
            phase              = 0.0;
            phase_step         = 1.0 / NOMINAL_OVERSAMPLE;
            recovered_bit      <= 1'b0;
            bit_sample_strobe  <= 1'b0;
            cdr_lock           <= 1'b0;
            previous_data_bit  <= 1'b0;
            previous_edge_bit  <= 1'b0;
            have_previous_data <= 1'b0;
            transition_count   = 0;
            sample_cooldown    = 0;
        end else begin
            // Drive the strobe before the recovered-bit NBA update. The PCS
            // therefore samples the previous, stable recovered bit (a one-UI
            // observation delay), rather than racing data and clock updates
            // that originate in the same behavioural process.
            bit_sample_strobe = 1'b0;
            if (sample_cooldown > 0)
                sample_cooldown = sample_cooldown - 1;
            sampled_voltage = $bitstoreal(equalized_sample);
            sampled_bit     = (sampled_voltage >= 0.0);

            next_phase = phase + phase_step;
            edge_event = 1'b0;
            data_event = 1'b0;

            // Data sampling near the centre of the recovered UI. A half-UI
            // guard prevents a corrected NCO phase from producing duplicate
            // data samples during transition-rich training patterns.
            if ((phase < 0.5) && (next_phase >= 0.5) &&
                (sample_cooldown == 0))
                data_event = 1'b1;

            // Edge sampling near the recovered UI boundary.
            if (next_phase >= 1.0) begin
                next_phase = next_phase - 1.0;
                edge_event = 1'b1;
            end

            if (edge_event)
                previous_edge_bit <= sampled_bit;

            if (data_event) begin
                bit_sample_strobe  = 1'b1;
                recovered_bit      <= sampled_bit;
                sample_cooldown     = (NOMINAL_OVERSAMPLE / 2);

                // Alexander-style early/late decision using two data samples
                // and the intervening edge sample.
                if (have_previous_data && (previous_data_bit != sampled_bit)) begin
                    if (previous_edge_bit == previous_data_bit) begin
                        // The edge sampler was early: delay the recovered phase.
                        next_phase = next_phase - PHASE_GAIN;
                        new_phase_step = phase_step - FREQUENCY_GAIN;
                    end else begin
                        // The edge sampler was late: advance the recovered phase.
                        next_phase = next_phase + PHASE_GAIN;
                        new_phase_step = phase_step + FREQUENCY_GAIN;
                    end

                    // Limit acquisition range to +/-5 percent of nominal rate.
                    if (new_phase_step > (1.05 / NOMINAL_OVERSAMPLE))
                        new_phase_step = 1.05 / NOMINAL_OVERSAMPLE;
                    if (new_phase_step < (0.95 / NOMINAL_OVERSAMPLE))
                        new_phase_step = 0.95 / NOMINAL_OVERSAMPLE;
                    phase_step = new_phase_step;

                    if (transition_count < LOCK_TRANSITIONS)
                        transition_count = transition_count + 1;
                    if (transition_count >= LOCK_TRANSITIONS)
                        cdr_lock <= 1'b1;
                end

                previous_data_bit  <= sampled_bit;
                have_previous_data <= 1'b1;

                // A correction must not move the NCO back across the data
                // threshold and create a duplicate sample in the same UI.
                if (next_phase < 0.5)
                    next_phase = 0.5;
            end

            if (next_phase < 0.0)
                next_phase = next_phase + 1.0;
            if (next_phase >= 1.0)
                next_phase = next_phase - 1.0;
            phase = next_phase;
        end
    end
endmodule

// ---------------------------------------------------------------------------
// RX deserializer: recovered bits -> LSB-first parallel words.
// rx_word_reset establishes word alignment for this standalone model. In a
// real receiver, the PCS normally obtains alignment from commas/block headers.
// ---------------------------------------------------------------------------
module pma_rx_deserializer_behavioral #(
    parameter integer DATA_WIDTH = 10
) (
    input  wire                  os_ref_clk,
    input  wire                  reset,
    input  wire                  rx_word_reset,
    input  wire                  recovered_bit,
    input  wire                  bit_sample_strobe,
    output reg  [DATA_WIDTH-1:0] rx_parallel,
    output reg                   rx_valid,
    output wire                  rx_bit_clock
);
    reg [DATA_WIDTH-1:0] rx_shift;
    integer bit_count;

    // Simulation-friendly recovered sampling enable, not a 50%-duty PHY clock.
    assign rx_bit_clock = bit_sample_strobe;

    initial begin
        rx_parallel = {DATA_WIDTH{1'b0}};
        rx_valid    = 1'b0;
        rx_shift    = {DATA_WIDTH{1'b0}};
        bit_count   = 0;
    end

    always @(posedge os_ref_clk) begin
        if (reset || rx_word_reset) begin
            rx_shift   <= {DATA_WIDTH{1'b0}};
            rx_parallel <= {DATA_WIDTH{1'b0}};
            rx_valid   <= 1'b0;
            bit_count  <= 0;
        end else begin
            rx_valid <= 1'b0;

            if (bit_sample_strobe) begin
                if (bit_count == DATA_WIDTH-1) begin
                    rx_parallel <= {recovered_bit, rx_shift[DATA_WIDTH-1:1]};
                    rx_valid    <= 1'b1;
                    rx_shift    <= {DATA_WIDTH{1'b0}};
                    bit_count   <= 0;
                end else begin
                    rx_shift  <= {recovered_bit, rx_shift[DATA_WIDTH-1:1]};
                    bit_count <= bit_count + 1;
                end
            end
        end
    end
endmodule

// ---------------------------------------------------------------------------
// PMA top level.
//
// TX: tx_parallel -> serializer -> ideal NRZ driver -> tx_analog
// RX: rx_analog -> CTLE -> CDR/sampler -> deserializer -> rx_parallel
// ---------------------------------------------------------------------------
module pma_behavioral #(
    parameter integer DATA_WIDTH          = 10,
    parameter real    TX_UI_NS            = 0.8,
    parameter integer NOMINAL_OVERSAMPLE  = 8,
    parameter real    TX_AMPLITUDE        = 0.8,
    parameter real    CTLE_POLE           = 0.20,
    parameter real    CTLE_BOOST          = 0.60,
    parameter real    CDR_PHASE_GAIN      = 0.020,
    parameter real    CDR_FREQUENCY_GAIN  = 0.000002,
    parameter integer CDR_LOCK_TRANSITIONS = 16
) (
    input  wire                  reset,
    input  wire                  os_ref_clk,

    input  wire                  tx_load,
    input  wire [DATA_WIDTH-1:0] tx_parallel,
    output wire                  tx_serial,
    output wire                  tx_busy,
    output wire [63:0]           tx_analog,

    input  wire [63:0]           rx_analog,
    input  wire                  rx_word_reset,
    output wire [DATA_WIDTH-1:0] rx_parallel,
    output wire                  rx_valid,
    output wire                  rx_bit_clock,
    output wire                  cdr_lock
);
    wire [63:0] ctle_output;
    wire        recovered_bit;
    wire        bit_sample_strobe;

    pma_tx_serializer_behavioral #(
        .DATA_WIDTH (DATA_WIDTH),
        .TX_UI_NS   (TX_UI_NS)
    ) u_tx_serializer (
        .reset       (reset),
        .tx_load     (tx_load),
        .tx_parallel (tx_parallel),
        .tx_serial   (tx_serial),
        .tx_busy     (tx_busy)
    );

    pma_tx_driver_behavioral #(
        .TX_AMPLITUDE (TX_AMPLITUDE)
    ) u_tx_driver (
        .tx_serial (tx_serial),
        .tx_analog (tx_analog)
    );

    pma_ctle_behavioral #(
        .CTLE_POLE  (CTLE_POLE),
        .CTLE_BOOST (CTLE_BOOST)
    ) u_ctle (
        .os_ref_clk  (os_ref_clk),
        .reset       (reset),
        .analog_in   (rx_analog),
        .analog_out  (ctle_output)
    );

    pma_cdr_behavioral #(
        .NOMINAL_OVERSAMPLE (NOMINAL_OVERSAMPLE),
        .PHASE_GAIN         (CDR_PHASE_GAIN),
        .FREQUENCY_GAIN     (CDR_FREQUENCY_GAIN),
        .LOCK_TRANSITIONS   (CDR_LOCK_TRANSITIONS)
    ) u_cdr (
        .os_ref_clk        (os_ref_clk),
        .reset             (reset),
        .equalized_sample  (ctle_output),
        .recovered_bit     (recovered_bit),
        .bit_sample_strobe (bit_sample_strobe),
        .cdr_lock          (cdr_lock)
    );

    pma_rx_deserializer_behavioral #(
        .DATA_WIDTH (DATA_WIDTH)
    ) u_rx_deserializer (
        .os_ref_clk        (os_ref_clk),
        .reset             (reset),
        .rx_word_reset     (rx_word_reset),
        .recovered_bit     (recovered_bit),
        .bit_sample_strobe (bit_sample_strobe),
        .rx_parallel       (rx_parallel),
        .rx_valid          (rx_valid),
        .rx_bit_clock      (rx_bit_clock)
    );
endmodule
