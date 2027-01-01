`default_nettype none

module frame_fifo #(
    parameter int WIDTH = 8,
    parameter int DEPTH = 2048,
    parameter int LEN_ENTRIES = 0
) (
    input wire wr_clk,
    input wire wr_rst_n,

    input  wire              wr_en,
    input  wire  [WIDTH-1:0] wr_data,
    input  wire              wr_last,
    input  wire              wr_bad,
    input  wire  [     10:0] wr_len,
    output logic             full,
    output logic             tx_fits,
    output logic             tx_drained,
    output logic             count_frame,
    output logic             drop_full,
    output logic             drop_bad,

    input wire rd_clk,
    input wire rd_rst_n,

    input  wire              rd_en,
    output logic [WIDTH-1:0] rd_data,
    output logic             rd_last,
    output logic             empty
);

  localparam int LenBits = $bits(wr_len);
  localparam int MaxLenBytes = 1518;
  localparam int MinLenBytes = (LEN_ENTRIES == 0) ? 1 : 60;  // Good frames only

  (* anyseq *) logic f_full;
  (* anyseq *) logic f_fits;
  (* anyseq *) logic f_drained;
  (* anyseq *) logic f_empty;
  (* anyseq *) logic f_last;
  (* anyseq *) logic [WIDTH-1:0] f_data;

  logic f_lost;
  logic f_stored;
  logic f_open;
  logic [LenBits-1:0] f_left;
  logic f_cleared = 1'b0;

  assign full = f_full;
  assign tx_fits = f_fits;
  assign tx_drained = f_drained;
  assign empty = f_cleared || (f_empty && !f_open);  // Whole frames only

  // Same events as frame_fifo
  assign drop_full = wr_en && wr_last && !wr_bad && (f_lost || full);
  assign drop_bad = wr_en && wr_last && wr_bad;
  assign count_frame = f_stored;

  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      f_lost   <= 1'b0;
      f_stored <= 1'b0;
    end else begin
      f_stored <= wr_en && wr_last && !wr_bad && !f_lost && !full;
      if (wr_en) f_lost <= (f_lost || full) && !wr_last;
    end
  end

  // Any words in whole frames
  always_ff @(posedge rd_clk) begin
    f_cleared <= !rd_rst_n;
    if (rd_en && !empty) begin
      rd_data <= f_data;
      rd_last <= f_last;
    end
    if (!rd_rst_n) begin
      f_open <= 1'b0;
      f_left <= '0;
    end else if (rd_en && !empty) begin
      f_open  <= !f_last;
      f_left  <= f_open ? f_left - LenBits'(4) : f_data[LenBits-1:0];
    end
  end

  // From mm_to_stream and bytes_to_word
  always_comb begin
    if (!f_open) begin
      assume (!f_last);
      assume (f_data >= WIDTH'(MinLenBytes) && f_data <= WIDTH'(MaxLenBytes));
    end else begin
      assume (f_last == (f_left <= LenBits'(4)));
    end
  end

endmodule

module rmii_phy_if (
    input wire clk,
    input wire rst_n,

    input wire speed_100,
    input wire loopback,

    input wire tx_valid,
    output logic tx_ready,
    input wire [7:0] tx_data,
    input wire tx_last,

    output logic [7:0] rx_data,
    output logic rx_valid,
    output logic rx_last,
    output logic rx_bad,

    output logic phy_tx_en,
    output logic [1:0] phy_txd,

    input wire phy_crs_dv,
    input wire [1:0] phy_rxd
);

  (* anyseq *) logic f_ready;
  (* anyseq *) logic f_valid;
  (* anyseq *) logic f_last;
  (* anyseq *) logic f_bad;
  (* anyseq *) logic [7:0] f_data;
  (* anyseq *) logic f_en;
  (* anyseq *) logic [1:0] f_txd;

  localparam int MinEndClks = 23;
  localparam int MinGapClks = 48;
  localparam int MinLenBytes = 60;
  localparam int MaxLenBytes = 1518;
  localparam int CntBits = 12;

  logic f_cleared = 1'b0;
  logic f_ended = 1'b0;
  logic f_en_q = 1'b0;
  logic [5:0] f_end_cnt;
  logic [5:0] f_low_cnt;
  logic [CntBits-1:0] f_cnt;
  logic f_len_ok;

  // Timing and length from rmii_rx
  assign f_len_ok = f_cnt >= CntBits'(MinLenBytes - 1) && f_cnt < CntBits'(MaxLenBytes);
  assign rx_valid = !f_cleared && f_valid && !f_ended;
  assign rx_last = rx_valid && f_last && f_end_cnt >= 6'(MinEndClks);
  assign rx_bad = rx_last && (f_bad || !f_len_ok);
  assign rx_data = f_data;
  assign tx_ready = f_ready;

  // Gap from rmii_tx
  assign phy_tx_en = !f_cleared && f_en && (f_en_q || f_low_cnt >= 6'(MinGapClks));
  assign phy_txd = f_txd;

  always_ff @(posedge clk) begin
    f_cleared <= !rst_n;
    f_ended <= rx_last;
    f_en_q <= phy_tx_en && rst_n;
    if (!rst_n || phy_tx_en) f_low_cnt <= '0;
    else if (f_low_cnt != '1) f_low_cnt <= f_low_cnt + 1'b1;
    if (!rst_n) f_end_cnt <= '1;
    else if (rx_last) f_end_cnt <= 6'd1;
    else if (f_end_cnt != '1) f_end_cnt <= f_end_cnt + 1'b1;
    if (!rst_n || rx_last) f_cnt <= '0;
    else if (rx_valid && f_cnt != '1) f_cnt <= f_cnt + 1'b1;
  end

endmodule

`default_nettype wire
