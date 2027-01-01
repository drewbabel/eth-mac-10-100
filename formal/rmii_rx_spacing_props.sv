`default_nettype none

module rmii_rx_spacing_props (
    input wire clk,
    input wire rst_n,
    input wire tick,
    input wire phy_crs_dv,
    input wire [1:0] phy_rxd
);

  localparam int MinEventClks = 26;  // Between two frame ends
  localparam int StartPairs = 5;  // Zero pair, then start
  localparam int HoldBytes = 5;

  logic [7:0] rx_data;
  logic rx_valid;
  logic rx_last;
  logic rx_bad;
  logic crs_low;
  logic crs_dv_last;
  logic in_frame;
  logic [1:0] pair_cnt;
  logic [10:0] byte_cnt;
  logic [7:0] new_byte;

  rmii_rx dut (
      .clk(clk),
      .rst_n(rst_n),
      .tick(tick),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd),
      .rx_data(rx_data),
      .rx_valid(rx_valid),
      .rx_last(rx_last),
      .rx_bad(rx_bad)
`ifdef FORMAL,
      .crs_low(crs_low),
      .crs_dv_last(crs_dv_last),
      .in_frame(in_frame),
      .pair_cnt(pair_cnt),
      .byte_cnt(byte_cnt),
      .new_byte(new_byte)
`endif
  );

  logic f_past_valid = 1'b0;
  logic f_line_end;
  logic f_ended;  // One frame end seen
  logic [4:0] f_age;  // Clocks since frame end
  logic [2:0] f_pairs;  // Since line went idle
  logic [12:0] f_pos;  // Pairs into the frame

  assign f_line_end = !crs_dv_last && crs_low;
  assign f_pos = {byte_cnt, pair_cnt};

  initial assume (!rst_n);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) begin
      f_ended <= 1'b0;
      f_age   <= '1;
      f_pairs <= '0;
    end else begin
      if (rx_last) f_ended <= 1'b1;
      if (rx_last) f_age <= 5'd1;
      else if (f_age != '1) f_age <= f_age + 1'b1;
      if (tick) begin
        if (f_line_end) f_pairs <= '0;
        else if (f_pairs != 3'(StartPairs)) f_pairs <= f_pairs + 1'b1;
      end
    end
  end

  always_comb begin
    if (f_past_valid && rst_n && rx_last) a_spacing: assert (f_age >= 5'(MinEventClks));
  end

  // Induction helpers
  always_comb begin
    if (f_past_valid && rst_n) begin
      if (!f_ended) h_first_end: assert (f_age == '1);
      if (rx_last) h_end: assert (!in_frame && !crs_dv_last && f_pairs == '0);
    end
    if (f_past_valid && rst_n && f_ended) begin
      h_pairs: assert (f_pairs <= 3'(StartPairs));
      if (!in_frame && !rx_last) h_age: assert (f_age >= 5'(f_pairs));
      if (in_frame) begin
        h_start: assert (f_pairs == 3'(StartPairs));
        if (f_pos < 13'(4 * HoldBytes)) h_pos: assert (13'(f_age) >= f_pos + 13'(StartPairs));
        else h_held: assert (f_age >= 5'(MinEventClks - 1));
      end

      // First pair reads zero
      if (!in_frame) begin
        if (f_pairs == 3'd0) h_idle: assert (!crs_dv_last);
        if (f_pairs == 3'd1) h_first: assert (new_byte[7:6] == '0);
        if (f_pairs == 3'd2) h_second: assert (new_byte[5:4] == '0);
        if (f_pairs == 3'd3) h_third: assert (new_byte[3:2] == '0);
        if (f_pairs == 3'd4) h_fourth: assert (new_byte[1:0] == '0);
      end
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      v_closest: cover (rx_last && f_ended && f_age == 5'(MinEventClks));
    end
  end

endmodule

`default_nettype wire
