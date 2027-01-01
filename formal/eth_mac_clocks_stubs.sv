`default_nettype none

module synchronizer #(
    parameter int WIDTH = 1
) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire  [WIDTH-1:0] d,
    output logic [WIDTH-1:0] q
);

  (* gclk *) logic f_gclk;
  (* anyseq *) logic [WIDTH-1:0] f_late;  // Limited in eth_mac_clocks_props

`ifdef LATE_IDLE
  localparam int LateClks = (WIDTH == 1) ? 2 : 0;  // Path too slow
`else
  localparam int LateClks = 0;
`endif

  logic [WIDTH-1:0] ff;
  logic [WIDTH-1:0] f_path[LateClks+1];
  logic [WIDTH-1:0] f_d_q;
  logic [WIDTH-1:0] f_old;
  logic [WIDTH-1:0] f_old_q;

  assign f_path[0] = d;
  for (genvar i = 0; i < LateClks; i++) begin : gen_late
    always_ff @(posedge clk) f_path[i+1] <= f_path[i];
  end

  // Value before last change
  assign f_old = (f_path[LateClks] != f_d_q) ? f_d_q : f_old_q;

  always_ff @(posedge f_gclk) begin
    f_d_q   <= f_path[LateClks];
    f_old_q <= f_old;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) {q, ff} <= '0;
    else {q, ff} <= {ff, (f_late & f_old) | (~f_late & f_path[LateClks])};
  end

endmodule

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

  (* gclk *) logic f_gclk;
  (* anyseq *) logic f_full;
  (* anyseq *) logic f_fits;
  (* anyseq *) logic f_drained;
  (* anyseq *) logic f_empty;
  (* anyseq *) logic f_last;
  (* anyseq *) logic f_pick;
  (* anyseq *) logic f_early;
  (* anyseq *) logic [WIDTH-1:0] f_data;

  logic f_lost;
  logic f_wr_open;
  logic f_store;
  logic f_open;
  logic f_first;
  logic f_open_chosen;
  logic [LenBits-1:0] f_left;

  // One chosen frame
  logic f_stored;
  logic f_seen_ff;
  logic f_seen;
  logic f_read;
  logic f_read_q;
  logic f_wr_clk_q = 1'b1;
  logic f_rd_clk_q = 1'b1;
  logic f_same;
  logic f_same_q = 1'b0;
  logic f_read_ff;
  logic f_read_seen;

  assign full = f_full;
  assign tx_fits = f_fits;
  assign tx_drained = f_drained && !f_wr_open && !(f_stored && !f_read_seen);
  assign empty = f_empty && !f_open && !(f_seen && !f_read);
  assign drop_full = wr_en && wr_last && !wr_bad && (f_lost || full);
  assign drop_bad = wr_en && wr_last && wr_bad;
  assign count_frame = f_store;
  assign f_store = wr_en && wr_last && !wr_bad && !f_lost && !full;

  // New value at edge
  assign f_same = f_early && f_read && !f_read_q && wr_clk && !f_wr_clk_q && rd_clk && !f_rd_clk_q;

  always_ff @(posedge f_gclk) begin
    f_wr_clk_q <= wr_clk;
    f_rd_clk_q <= rd_clk;
    f_read_q <= f_read;
    f_same_q <= wr_rst_n && (f_same || f_same_q);
  end

  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      f_lost <= 1'b0;
      f_wr_open <= 1'b0;
      f_stored <= 1'b0;
      {f_read_seen, f_read_ff} <= '0;
    end else begin
      if (wr_en) begin
        f_lost <= (f_lost || full) && !wr_last;
        f_wr_open <= !f_lost && !full && !wr_last;
      end
      if (f_store && f_pick) f_stored <= 1'b1;
      {f_read_seen, f_read_ff} <= {f_read_ff || f_same_q, f_read};
    end
  end

  always_ff @(posedge rd_clk) begin
    if (!rd_rst_n) begin
      {f_seen, f_seen_ff} <= '0;
      f_read <= 1'b0;
      f_open <= 1'b0;
      f_first <= 1'b0;
      f_open_chosen <= 1'b0;
      f_left <= '0;
    end else begin
      {f_seen, f_seen_ff} <= {f_seen_ff, f_stored && !f_early};
      if (rd_en && !empty) begin
        rd_data <= f_data;
        rd_last <= f_last;
        f_open  <= !f_last;
        f_first <= !f_open;
        f_left  <= f_open ? f_left - LenBits'(4) : f_data[LenBits-1:0];
        if (!f_open) f_open_chosen <= f_seen && !f_read && f_pick;
        if (f_open && f_open_chosen && f_last) f_read <= 1'b1;
      end
    end
  end

  // Length then data words
  always_comb begin
    if (!f_open) begin
      assume (!f_last);
      assume (f_data != '0 && f_data <= WIDTH'(MaxLenBytes));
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
  (* anyseq *) logic f_en;
  (* anyseq *) logic [1:0] f_txd;
  (* anyseq *) logic [10:0] f_rx;

  logic f_open;
  logic f_open_q;

  // Enable covers the frame
  assign phy_tx_en = f_en || f_open || f_open_q;
  assign tx_ready = f_ready && phy_tx_en;
  assign phy_txd = f_txd;
  assign {rx_bad, rx_last, rx_valid, rx_data} = f_rx;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      f_open   <= 1'b0;
      f_open_q <= 1'b0;
    end else begin
      f_open_q <= tx_valid && tx_ready;
      if (tx_valid && tx_ready) f_open <= !tx_last;
    end
  end

endmodule

`default_nettype wire
