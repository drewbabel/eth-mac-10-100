`default_nettype none

// RMII 1.2 and IEEE 802.3
module rmii_checker #(
    parameter int PREAMBLE_BYTES = 7,
    parameter int MIN_FRAME_BYTES = 64,
    parameter int MAX_FRAME_BYTES = 1518,
    parameter int MAX_TAGGED_FRAME_BYTES = 1522,
    parameter int GAP_BITS = 96,
    parameter int RX_GAP_BITS = 46,  // Whole pairs in 47
    parameter bit SILENT = 1'b0
) (
    input wire clk,
    input wire clk_en,
    input wire rst_n,

    // Transmit pins
    input wire [7:0] tx_pair_clks,
    input wire tx_en,
    input wire [1:0] txd,
    input wire tx_long,  // Software wrote too much
    input wire tx_cut,  // Stream ran dry

    // Receive pins
    input wire [7:0] rx_pair_clks,
    input wire crs_dv,
    input wire [1:0] rxd,
    input wire [8:0] rx_off  // Rules broken on purpose
);

  localparam int PairsPerByte = 4;
  localparam int HeadPairs = PairsPerByte * (PREAMBLE_BYTES + 1);
  localparam int TagByte = 12;
  localparam logic [15:0] TagType = 16'h8100;
  localparam logic [31:0] CrcPoly = 32'hEDB8_8320;  // Reflected
  localparam logic [31:0] GoodCrc = 32'hDEBB_20E3;
  localparam real Rounding = 0.1;

  // MAC rules
  localparam int TxKnown = 0;  // RMII 5.4 5.5
  localparam int TxIdleZero = 1;  // RMII 5.5
  localparam int TxPairHeld = 2;  // RMII 5.5.2
  localparam int TxWholeBytes = 3;  // 802.3 3.4
  localparam int TxPreamble = 4;  // 802.3 3.2.1
  localparam int TxStart = 5;  // 802.3 3.2.2
  localparam int TxShortest = 6;  // 802.3 4.4.2
  localparam int TxLongest = 7;  // 802.3 3.2.7 4.4.2
  localparam int TxGap = 8;  // 802.3 4.4.2
  localparam int TxChecksum = 9;  // 802.3 3.2.9
  localparam int NumTxRules = 10;

  // PHY rules
  localparam int RxKnown = 0;  // RMII 5.2 5.3
  localparam int RxIdleZero = 1;  // RMII 5.3
  localparam int RxPairHeld = 2;  // RMII 5.3.2
  localparam int RxFirstPair = 3;  // RMII 5.3.1 5.3.2
  localparam int RxPreamble = 4;  // RMII 5.3.1
  localparam int RxFalseCarrier = 5;  // RMII 5.3.1
  localparam int RxNibbleEnd = 6;  // RMII 5.2
  localparam int RxToggle = 7;  // RMII 5.2
  localparam int RxGap = 8;  // 802.3 4.4.2 note 1
  localparam int NumRxRules = 9;

  localparam logic [1:0] StartPair = 2'b11;
  localparam logic [1:0] PreamblePair = 2'b01;
  localparam logic [1:0] FalsePair = 2'b10;

  typedef enum logic [2:0] {
    UNSYNCED,
    WAITING,
    PREAMBLE,
    DATA,
    FALSE_CARRIER
  } rx_state_t;

  string broken = "";  // First since cleared
  int tx_errors = 0;
  int rx_errors = 0;
  int tx_frames = 0;
  int rx_frames = 0;
  int tx_fires[NumTxRules];
  int rx_fires[NumRxRules];
  int rx_allowed[NumRxRules];

  logic tx_open = 1'b0;
  logic tx_long_q;
  logic tx_cut_q;
  logic tx_tagged;
  logic [1:0] txd_q;
  logic [7:0] tx_byte;
  logic [7:0] tx_byte_q;
  logic [31:0] tx_crc;
  int tx_clk = 0;
  int tx_pair = 0;
  int tx_bytes = 0;
  int tx_limit;
  real tx_gap = GAP_BITS;

  rx_state_t rx_state = UNSYNCED;
  logic started = 1'b0;
  logic crs_dv_q = 1'b0;
  logic [1:0] rxd_q = 2'b00;
  logic [1:0] rx_low_bits = 2'b00;
  logic rx_gone;
  logic rx_pair_end;
  logic rx_odd_pair = 1'b0;
  logic rx_toggling = 1'b0;
  int rx_clk = 0;
  int rx_low = 0;
  int rx_high = 0;
  int rx_held = 1000;
  real rx_gap = GAP_BITS;

  initial begin
    for (int i = 0; i < NumTxRules; i++) tx_fires[i] = 0;
    for (int i = 0; i < NumRxRules; i++) begin
      rx_fires[i]   = 0;
      rx_allowed[i] = 0;
    end
  end

  task automatic tx_rule(input int index, input string name, input logic ok);
    if (ok !== 1'b1) begin
      tx_errors++;
      tx_fires[index]++;
      if (broken == "") broken = name;
      if (!SILENT) $error("t=%0t %m MAC broke %s", $time, name);
    end
  endtask  // Automatic

  task automatic rx_rule(input int index, input string name, input logic ok);
    if (ok !== 1'b1 && rx_off[index] === 1'b1) begin
      rx_allowed[index]++;
    end else if (ok !== 1'b1) begin
      rx_errors++;
      rx_fires[index]++;
      if (broken == "") broken = name;
      if (!SILENT) $error("t=%0t %m bench broke %s", $time, name);
    end
  endtask  // Automatic

  function automatic logic [31:0] next_crc(input logic [31:0] crc, input logic [7:0] data);
    next_crc = crc ^ 32'(data);
    repeat (8) next_crc = next_crc[0] ? (next_crc >> 1) ^ CrcPoly : next_crc >> 1;
  endfunction

  task automatic start_frame();
    tx_rule(TxGap, "gap", tx_gap >= GAP_BITS - Rounding);
    tx_open = 1'b1;
    tx_long_q = tx_long;
    tx_cut_q = tx_cut;
    tx_tagged = 1'b0;
    tx_crc = '1;
    tx_clk = 0;
    tx_pair = 0;
    tx_bytes = 0;
  endtask  // Automatic

  task automatic take_tx_pair();
    if (tx_pair < HeadPairs - PairsPerByte) begin
      tx_rule(TxPreamble, "preamble", txd == PreamblePair);
    end else if (tx_pair < HeadPairs) begin
      tx_rule(TxStart, "start byte", txd == (tx_pair == HeadPairs - 1 ? StartPair : PreamblePair));
    end else begin
      tx_byte = {txd, tx_byte[7:2]};
      if (tx_pair % PairsPerByte == PairsPerByte - 1) begin
        tx_crc = next_crc(tx_crc, tx_byte);
        if (tx_bytes == TagByte + 1) tx_tagged = ({tx_byte_q, tx_byte} == TagType);
        tx_byte_q = tx_byte;
        tx_bytes++;
        tx_limit = tx_tagged ? MAX_TAGGED_FRAME_BYTES : MAX_FRAME_BYTES;
        if (tx_bytes == tx_limit + 1 && !tx_long_q) tx_rule(TxLongest, "longest frame", 1'b0);
      end
    end
    tx_pair++;
  endtask  // Automatic

  task automatic end_frame();
    tx_rule(TxWholeBytes, "whole bytes", tx_clk == 0 && tx_pair % PairsPerByte == 0);
    tx_rule(TxShortest, "shortest frame", tx_bytes >= MIN_FRAME_BYTES);
    tx_rule(TxChecksum, "checksum", (tx_crc == GoodCrc) != tx_cut_q);
    tx_open = 1'b0;
    tx_frames++;
  endtask  // Automatic

  // Gap runs through reset
  always @(posedge clk) begin
    if (clk_en) begin
      if (rst_n !== 1'b1) begin
        tx_open = 1'b0;
      end else begin
        tx_rule(TxKnown, "known pins", (^{tx_en, txd}) !== 1'bx);
        if (tx_en === 1'b1) begin
          if (!tx_open) start_frame();
          if (tx_clk != 0) tx_rule(TxPairHeld, "pair held", txd == txd_q);
          else take_tx_pair();
          tx_clk = (tx_clk >= int'(tx_pair_clks) - 1) ? 0 : tx_clk + 1;
        end else begin
          tx_rule(TxIdleZero, "idle zero", txd == 2'b00);
          if (tx_open) end_frame();
        end
      end
      tx_gap = (tx_en === 1'b1) ? 0.0 : tx_gap + 2.0 / real'(tx_pair_clks);
      txd_q  = txd;
    end
  end

  task automatic follow_carrier();
    rx_pair_end = (rx_clk >= int'(rx_pair_clks) - 1);
    if (rx_state == DATA && crs_dv_q && !crs_dv) begin
      rx_rule(RxNibbleEnd, "carrier lost on nibble", rx_clk == 0 && !rx_odd_pair);
    end
    if (rx_toggling && crs_dv && !crs_dv_q) begin
      rx_rule(RxToggle, "carrier toggles", rx_low == int'(rx_pair_clks));
    end
    if (rx_toggling && crs_dv && rx_high == int'(rx_pair_clks) + 1) begin
      rx_rule(RxToggle, "carrier toggles", 1'b0);
    end
    if (rx_state == WAITING && rxd == 2'b00) rx_clk = 0;
    else rx_clk = rx_pair_end ? 0 : rx_clk + 1;

    case (rx_state)
      WAITING: begin
        rx_gap = rx_gap + 2.0 / real'(rx_pair_clks);
        if (crs_dv && rxd != 2'b00) begin
          rx_rule(RxFirstPair, "first pair",
                  rxd == PreamblePair || (rx_pair_clks == 8'd1 && rxd == FalsePair));
          if (rxd == PreamblePair) begin
            rx_rule(RxGap, "receive gap", rx_gap >= RX_GAP_BITS - Rounding);
            rx_state = PREAMBLE;
            rx_gap   = 0.0;
          end else if (rxd == FalsePair) rx_state = FALSE_CARRIER;
        end
      end
      PREAMBLE: begin
        if (crs_dv) rx_rule(RxPreamble, "receive preamble", rxd[0]);
        if (rxd == StartPair && rx_pair_end) begin
          rx_state = DATA;
          rx_odd_pair = 1'b0;
        end
      end
      DATA: begin
        if (rx_pair_end) rx_odd_pair = !rx_odd_pair;
        if (!crs_dv) rx_toggling = 1'b1;
      end
      FALSE_CARRIER: if (crs_dv) rx_rule(RxFalseCarrier, "false carrier", rxd == FalsePair);
      default: begin
      end
    endcase
  endtask  // Automatic

  // PHY ignores our reset
  always @(posedge clk) begin
    if (rst_n === 1'b1) started = 1'b1;
    if (clk_en && started) begin
      rx_rule(RxKnown, "known receive pins", (^{crs_dv, rxd}) !== 1'bx);
      if (rxd != rxd_q) begin
        rx_rule(RxPairHeld, "receive pair held", rx_held >= int'(rx_pair_clks));
        rx_held = 0;
      end
      rx_held++;

      if (crs_dv) begin
        if (!crs_dv_q) rx_high = 0;
        rx_high++;
      end else begin
        if (crs_dv_q) begin
          rx_low = 0;
          rx_low_bits = 2'b00;
        end
        rx_low++;
      end
      rx_gone = !crs_dv && rx_low > int'(rx_pair_clks);

      if (rx_gone) begin
        rx_rule(RxIdleZero, "receive idle zero", rxd == 2'b00 && rx_low_bits == 2'b00);
        rx_low_bits = 2'b00;
        if (rx_state == WAITING) rx_gap = rx_gap + 2.0 / real'(rx_pair_clks);
        else if (rx_state != UNSYNCED && rx_state != FALSE_CARRIER) begin
          rx_gap = 2.0 + 2.0 / real'(rx_pair_clks);
        end
        if (rx_state == DATA) rx_frames++;
        rx_state = WAITING;
        rx_clk = 0;
        rx_odd_pair = 1'b0;
        rx_toggling = 1'b0;
      end else begin
        follow_carrier();
        if (!crs_dv) rx_low_bits |= rxd;
      end
      crs_dv_q = crs_dv;
      rxd_q = rxd;
    end
  end

  final begin
    $write("RULES %m: %0d frames sent, %0d received, %0d MAC and %0d bench errors, allowed",
           tx_frames, rx_frames, tx_errors, rx_errors);
    for (int i = 0; i < NumRxRules; i++) $write(" %0d", rx_allowed[i]);
    $write("\n");
  end

endmodule

`default_nettype wire
