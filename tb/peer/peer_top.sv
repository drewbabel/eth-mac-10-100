`default_nettype none

module peer_top ();

  logic clk = 1'b0;
  logic hclk = 1'b0;
  logic rst_n = 1'b0;
  logic hrst_n = 1'b0;
  logic wen = 1'b0;
  logic ren = 1'b0;
  logic [31:0] addr = '0;
  logic [31:0] wdata = '0;
  logic [3:0] strobe = '0;
  logic [31:0] rdata;
  logic error;
  logic request_stall;
  logic rx_trigger;
  logic irq_rx_done;
  logic irq_tx_done;
  logic irq_drop;
  logic phy_tx_en;
  logic [1:0] phy_txd;
  logic phy_crs_dv;
  logic [1:0] phy_rxd;

  int hclk_half;

  initial if (!$value$plusargs("hclk_half=%d", hclk_half)) hclk_half = 7;

  always #10 clk = !clk;
  always #(hclk_half) hclk = !hclk;

  eth_mac dut (.*);

  logic tx_valid = 1'b0;
  logic tx_ready;
  logic tx_last = 1'b0;
  logic [7:0] tx_data = '0;
  logic rx_valid;
  logic rx_last;
  logic rx_error;
  logic [7:0] rx_data;
  logic [31:0] crc_errors;
  logic [31:0] preamble_errors;

  // Line driven by Python
  logic liteeth_on = 1'b0;
  logic line_crs_dv = 1'b0;
  logic [1:0] line_dibit = '0;
  logic liteeth_tx_en;
  logic [1:0] liteeth_txd;

  // PHY raises carrier early
  localparam int EarlyPairs = 3;
  localparam int PairClks10 = 10;

  logic speed_100 = 1'b1;
  logic settled = 1'b0;
  logic [EarlyPairs*PairClks10-1:0][2:0] wire_q = '0;
  logic [2:0] wire_pins;
  logic [1:0] wire_late;
  logic carrier_late;

  initial begin
    repeat (10) @(posedge clk);
    settled = 1'b1;
  end

  assign wire_pins = settled ? {phy_tx_en, phy_txd} : '0;
  assign wire_late = speed_100 ? wire_q[EarlyPairs-1][1:0] : wire_q[$high(wire_q)][1:0];

  // LiteEth ends late at 10
  assign carrier_late = speed_100 ? wire_q[EarlyPairs-1][2] : wire_q[$high(wire_q)-PairClks10][2];
  always_ff @(posedge clk) wire_q <= {wire_q[$high(wire_q)-1:0], wire_pins};

  assign phy_crs_dv = liteeth_on ? liteeth_tx_en : line_crs_dv;
  assign phy_rxd = liteeth_on ? liteeth_txd : line_dibit;

  liteeth_mac peer (
      .ref_clk(clk),
      .rst(!rst_n),
      .crs_dv(wire_pins[2] || carrier_late),
      .line_rxd(wire_late),
      .tx_en(liteeth_tx_en),
      .line_txd(liteeth_txd),
      .*
  );

endmodule

`default_nettype wire
