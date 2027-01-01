`default_nettype none

module rmii_rx_line_props (
    input wire clk,
    input wire rst_n,
    input wire tick,
    input wire phy_crs_dv,
    input wire [1:0] phy_rxd
);

  localparam logic [1:0] PreamblePair = 2'b01;
  localparam logic [1:0] StartPair = 2'b11;
  localparam int StartOnes = 3;  // Preamble pairs in start
  localparam int PairsPerByte = 4;

  logic [7:0] rx_data;
  logic rx_valid;
  logic rx_last;
  logic rx_bad;
  logic pair_valid;
  logic line_end;
  logic frame_start;
  logic in_frame;
  logic idle_seen;
  logic crs_low;
  logic crs_dv_last;
  logic [1:0] pair_cnt;
  logic [1:0] rxd;
  logic [1:0] rxd_last;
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
      .pair_valid(pair_valid),
      .line_end(line_end),
      .frame_start(frame_start),
      .in_frame(in_frame),
      .idle_seen(idle_seen),
      .crs_low(crs_low),
      .crs_dv_last(crs_dv_last),
      .pair_cnt(pair_cnt),
      .rxd(rxd),
      .rxd_last(rxd_last),
      .new_byte(new_byte)
`endif
  );

  // Receiver from the pins
  logic f_past_valid = 1'b0;
  logic [1:0] f_crs_q;  // Two input flops
  logic [1:0][1:0] f_rxd_q;
  logic f_crs;  // Held pair
  logic [1:0] f_pair;
  logic f_gone;  // Carrier low twice
  logic f_idle;
  logic f_frame;
  logic f_start;
  logic [1:0] f_ones;  // Preamble pairs in row
  logic [1:0] f_cnt;
  logic [2:0] f_taken;  // Pairs since frame start
  logic [7:0] f_byte;
  logic [7:0] f_mask;  // Pairs of this frame

  assign f_mask = ~(8'hFF >> {f_taken, 1'b0});
  assign f_gone = !f_crs && !f_crs_q[1];
  assign f_start = tick && f_idle && !f_frame && f_crs && f_ones == 2'(StartOnes) &&
      f_pair == StartPair;

  initial assume (!rst_n);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) begin
      f_crs_q <= '1;
      f_rxd_q <= '0;
      f_crs   <= 1'b1;
      f_pair  <= '0;
      f_idle  <= 1'b0;
      f_frame <= 1'b0;
      f_ones  <= '0;
      f_cnt   <= '0;
      f_taken <= '0;
    end else begin
      f_crs_q <= {f_crs_q[0], phy_crs_dv};
      f_rxd_q <= {f_rxd_q[0], phy_rxd};
      if (tick) begin
        f_crs  <= f_crs_q[1];
        f_pair <= f_rxd_q[1];
        if (f_gone) begin
          f_idle  <= 1'b1;
          f_frame <= 1'b0;
          f_ones  <= '0;
          f_cnt   <= '0;
        end else if (f_frame) begin
          f_cnt  <= f_cnt + 1'b1;
          f_byte <= {f_pair, f_byte[7:2]};
          if (f_taken != 3'(PairsPerByte)) f_taken <= f_taken + 1'b1;
        end else if (f_start) begin
          f_frame <= 1'b1;
          f_ones  <= '0;
          f_cnt   <= '0;
          f_taken <= '0;
        end else if (!f_crs || f_pair != PreamblePair) begin
          f_ones <= '0;
        end else if (f_ones != 2'(StartOnes)) begin
          f_ones <= f_ones + 1'b1;
        end
      end
    end
  end

  // Receiver follows the line
  always_comb begin
    if (f_past_valid && rst_n) begin
      a_take: assert (pair_valid == !f_gone);
      a_end: assert (line_end == f_gone);
      a_start: assert (frame_start == f_start);
      a_frame: assert (in_frame == f_frame);
      a_count: assert (pair_cnt == f_cnt);
      a_pair: assert (rxd_last == f_pair);
      if (f_frame) a_byte: assert (((new_byte ^ f_byte) & f_mask) == '0);
    end
  end

  // Induction helpers
  always_comb begin
    if (f_past_valid && rst_n) begin
      h_idle: assert (idle_seen == f_idle);
      h_line: assert (crs_low == !f_crs_q[1] && rxd == f_rxd_q[1]);
      h_held: assert (crs_dv_last == f_crs);
      if (!f_frame) h_outside: assert (f_cnt == '0);
      if (f_idle && !f_frame && f_crs) begin
        h_one: assert ((f_ones >= 2'd1) == (new_byte[7:6] == PreamblePair));
        h_two: assert ((f_ones >= 2'd2) == (new_byte[7:4] == {2{PreamblePair}}));
        h_three: assert ((f_ones == 2'd3) == (new_byte[7:2] == {3{PreamblePair}}));
      end
    end
  end

  // Carrier toggles at frame end
  logic [2:0] f_toggles;

  always_ff @(posedge clk) begin
    if (!rst_n || f_start) f_toggles <= '0;
    else if (tick && f_frame && !f_gone && f_toggles != '1) begin
      if (f_crs != f_cnt[0]) f_toggles <= '0;
      else if (!f_cnt[0]) f_toggles <= f_toggles + 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      v_toggle: cover (rx_last && f_toggles >= 3'd4);
    end
  end

endmodule

`default_nettype wire
