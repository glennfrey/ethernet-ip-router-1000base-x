`timescale 1ns/1ps

// Toggle-strobe serializer used by router_pcs. tx_load accepts either edge.
// tx_busy deasserts and the timed process completes just before the word
// boundary. The serial level is held until the next word, while the next PCS
// toggle cannot race with completion of the previous serializer process.
module router_pma_tx_serializer_behavioral #(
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

    always @(tx_load) begin
        if (!reset && !tx_busy) begin
            tx_shift = tx_parallel;
            tx_busy  = 1'b1;
            for (bit_index = 0; bit_index < DATA_WIDTH-1; bit_index = bit_index + 1) begin
                tx_serial = tx_shift[bit_index];
                #(TX_UI_NS);
            end
            tx_serial = tx_shift[DATA_WIDTH-1];
            // Complete the internal process before the next word boundary.
            // The serial bit itself remains driven until the next accepted word.
            // The margin also covers per-delay rounding for non-integer-ps UI.
            #(TX_UI_NS-0.010);
            tx_busy = 1'b0;
            #0.001;
        end
    end
endmodule

// Non-synthesizable PMA/RNM-style model for the router PHY.
// Analogue samples are IEEE-754 real values transported on 64-bit ports using
// $realtobits/$bitstoreal. This is ordinary Verilog RNM-style modelling, not
// SystemVerilog wreal, Verilog-AMS electrical, or a continuous-time solver.
module router_pma_behavioral #(
    parameter integer DATA_WIDTH = 10,
    parameter real    TX_UI_NS = 0.8,
    parameter integer NOMINAL_OVERSAMPLE = 8,
    parameter real    TX_AMPLITUDE = 0.8,
    parameter real    CTLE_POLE = 0.20,
    parameter real    CTLE_BOOST = 0.60,
    parameter real    CDR_PHASE_GAIN = 0.020,
    parameter real    CDR_FREQUENCY_GAIN = 0.000002,
    parameter integer CDR_LOCK_TRANSITIONS = 16
) (
    input  wire                  reset,
    input  wire                  os_ref_clk,

    input  wire                  tx_load,
    input  wire [DATA_WIDTH-1:0] tx_parallel,
    input  wire                  error_inject,
    output wire                  tx_serial,
    output wire                  tx_busy,
    output wire [63:0]           tx_analog,

    input  wire [63:0]           rx_analog,
    output wire                  rx_recovered_bit,
    output wire                  rx_bit_clock,
    output wire                  cdr_lock,

    // Optional free-running deserializer observation interface. The router PCS
    // uses rx_recovered_bit/rx_bit_clock so comma alignment remains in the PCS.
    input  wire                  rx_word_reset,
    output wire [DATA_WIDTH-1:0] rx_parallel,
    output wire                  rx_word_valid
);
    wire [63:0] ctle_output;
    wire        tx_serial_with_error;

    assign tx_serial_with_error = tx_serial ^ error_inject;

    router_pma_tx_serializer_behavioral #(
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
        .tx_serial (tx_serial_with_error),
        .tx_analog (tx_analog)
    );

    pma_ctle_behavioral #(
        .CTLE_POLE  (CTLE_POLE),
        .CTLE_BOOST (CTLE_BOOST)
    ) u_ctle (
        .os_ref_clk (os_ref_clk),
        .reset      (reset),
        .analog_in  (rx_analog),
        .analog_out (ctle_output)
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
        .recovered_bit     (rx_recovered_bit),
        .bit_sample_strobe (rx_bit_clock),
        .cdr_lock          (cdr_lock)
    );

    pma_rx_deserializer_behavioral #(
        .DATA_WIDTH (DATA_WIDTH)
    ) u_rx_deserializer (
        .os_ref_clk       (os_ref_clk),
        .reset            (reset),
        .rx_word_reset    (rx_word_reset),
        .recovered_bit    (rx_recovered_bit),
        .bit_sample_strobe(rx_bit_clock),
        .rx_parallel      (rx_parallel),
        .rx_valid         (rx_word_valid),
        .rx_bit_clock     ()
    );
endmodule
