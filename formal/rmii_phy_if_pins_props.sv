`default_nettype none

// One copy with its registers
module rmii_phy_if_view (
    input wire clk,
    input wire rst_n,
    input wire speed_100,
    input wire loopback,
    input wire tx_valid,
    input wire [7:0] tx_data,
    input wire tx_last,
    input wire [2:0] line,
    output logic [125:0] rx,
    output logic [57:0] tx
);

  logic [7:0] rx_data;
  logic rx_valid;
  logic rx_last;
  logic rx_bad;
  logic [4:0] cnt;
  logic tick;
  logic [2:0] pins;
  logic [2:0] ff;
  logic crs_low;
  logic [1:0] rxd;
  logic [2:0] last;
  logic idle_seen;
  logic in_frame;
  logic [1:0] rx_pair_cnt;
  logic [10:0] rx_byte_cnt;
  logic has_tag;
  logic [31:0] rx_crc;
  logic crc_good;
  logic [7:0] new_byte;
  logic [39:0] held_bytes;

  logic tx_ready;
  logic [2:0] tx_pins;
  logic [2:0] state;
  logic [1:0] tx_pair_cnt;
  logic [6:0] tx_byte_cnt;
  logic [7:0] data_byte;
  logic data_last;
  logic is_underrun;
  logic [31:0] tx_crc;

  // Order of rx_t, tx_t
  assign rx = {
    tick,
    pins,
    !ff[2],
    ff[1:0],
    !crs_low,
    rxd,
    last,
    idle_seen,
    in_frame,
    rx_pair_cnt,
    rx_byte_cnt,
    has_tag,
    rx_crc,
    crc_good,
    new_byte,
    held_bytes,
    cnt,
    rx_valid,
    rx_last,
    rx_bad,
    rx_data
  };
  assign tx = {
    state,
    tx_pair_cnt,
    tx_byte_cnt,
    data_byte,
    data_last,
    is_underrun,
    tx_crc,
    tx_ready,
    tx_pins
  };

  rmii_phy_if dut (
      .clk(clk),
      .rst_n(rst_n),
      .speed_100(speed_100),
      .loopback(loopback),
      .tx_valid(tx_valid),
      .tx_ready(tx_ready),
      .tx_data(tx_data),
      .tx_last(tx_last),
      .rx_data(rx_data),
      .rx_valid(rx_valid),
      .rx_last(rx_last),
      .rx_bad(rx_bad),
      .phy_tx_en(tx_pins[2]),
      .phy_txd(tx_pins[1:0]),
      .phy_crs_dv(line[2]),
      .phy_rxd(line[1:0])
`ifdef FORMAL,
      .\u_tick_gen.cnt (cnt),
      .\u_rx.tick (tick),
      .\u_rx.phy_crs_dv (pins[2]),
      .\u_rx.phy_rxd (pins[1:0]),
      .\u_rx.u_sync.ff (ff),
      .\u_rx.crs_low (crs_low),
      .\u_rx.rxd (rxd),
      .\u_rx.crs_dv_last (last[2]),
      .\u_rx.rxd_last (last[1:0]),
      .\u_rx.idle_seen (idle_seen),
      .\u_rx.in_frame (in_frame),
      .\u_rx.pair_cnt (rx_pair_cnt),
      .\u_rx.byte_cnt (rx_byte_cnt),
      .\u_rx.has_tag (has_tag),
      .\u_rx.crc_out (rx_crc),
      .\u_rx.crc_good (crc_good),
      .\u_rx.new_byte (new_byte),
      .\u_rx.held_bytes (held_bytes),
      .\u_tx.state (state),
      .\u_tx.pair_cnt (tx_pair_cnt),
      .\u_tx.byte_cnt (tx_byte_cnt),
      .\u_tx.data_byte (data_byte),
      .\u_tx.data_last (data_last),
      .\u_tx.underrun (is_underrun),
      .\u_tx.crc_out (tx_crc)
`endif
  );

endmodule

module rmii_phy_if_pins_props (
    input wire clk,
    input wire rst_n,
    input wire speed_100,
    input wire loopback,
    input wire tx_valid,
    input wire [7:0] tx_data,
    input wire tx_last,
    input wire [2:0] line,

    // Same line, other frames
    input wire host_tx_valid,
    input wire [7:0] host_tx_data,
    input wire host_tx_last,

    // Same frames, other line
    input wire line_loopback,
    input wire [2:0] line_line
);

  localparam int SlowDivisor = 10;
  localparam int HeldBytes = 5;

  typedef struct packed {
    logic tick;
    logic [2:0] pins;  // Carrier, then data
    logic [2:0] mid;
    logic [2:0] sync;
    logic [2:0] last;
    logic idle_seen;
    logic in_frame;
    logic [1:0] pair_cnt;
    logic [10:0] byte_cnt;
    logic has_tag;
    logic [31:0] crc;
    logic crc_good;
    logic [7:0] new_byte;
    logic [39:0] held_bytes;
    logic [4:0] cnt;
    logic valid;
    logic eof;
    logic bad;
    logic [7:0] data;
  } rx_t;

  typedef struct packed {
    logic [2:0] state;
    logic [1:0] pair_cnt;
    logic [6:0] byte_cnt;
    logic [7:0] data_byte;
    logic data_last;
    logic is_underrun;
    logic [31:0] crc;
    logic ready;
    logic [2:0] pins;
  } tx_t;

  rx_t rx;
  tx_t tx;
  rx_t host_rx;
  tx_t host_tx;
  rx_t line_rx;
  tx_t line_tx;

  rmii_phy_if_view u_dut (
      .clk(clk),
      .rst_n(rst_n),
      .speed_100(speed_100),
      .loopback(loopback),
      .tx_valid(tx_valid),
      .tx_data(tx_data),
      .tx_last(tx_last),
      .line(line),
      .rx(rx),
      .tx(tx)
  );

  rmii_phy_if_view u_host (
      .clk(clk),
      .rst_n(rst_n),
      .speed_100(speed_100),
      .loopback(loopback),
      .tx_valid(host_tx_valid),
      .tx_data(host_tx_data),
      .tx_last(host_tx_last),
      .line(line),
      .rx(host_rx),
      .tx(host_tx)
  );

  rmii_phy_if_view u_line (
      .clk(clk),
      .rst_n(rst_n),
      .speed_100(speed_100),
      .loopback(line_loopback),
      .tx_valid(tx_valid),
      .tx_data(tx_data),
      .tx_last(tx_last),
      .line(line_line),
      .rx(line_rx),
      .tx(line_tx)
  );

  logic f_past_valid = 1'b0;
  logic [3:0] f_cnt;  // Clocks since tick
  logic f_tick;
  logic f_tick_q;
  logic f_slow_q;
  logic [1:0] f_age;  // Clocks out of reset
  logic [2:0] f_on_line;  // Newest clock lowest
  logic [2:0][2:0] f_line;
  logic f_line_only;  // Since reset
  logic f_loop_only;
  logic f_both_loop;
  logic f_fast_only;
  logic f_slow_only;
  logic [2:0] f_pairs;  // Since line went idle

  assign f_tick = speed_100 || (f_cnt == 4'(SlowDivisor - 1));

  // Power up in reset
  initial assume (!rst_n);
  initial assume (tx == line_tx);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    f_tick_q <= f_tick;
    f_slow_q <= !speed_100;
    f_on_line <= {f_on_line[1:0], !loopback};
    f_line <= {f_line[1:0], line};
    if (!rst_n) begin
      f_cnt <= '0;
      f_age <= '0;
      f_line_only <= 1'b1;
      f_loop_only <= 1'b1;
      f_both_loop <= 1'b1;
      f_fast_only <= 1'b1;
      f_slow_only <= 1'b1;
      f_pairs <= '0;
    end else begin
      f_cnt <= (f_cnt == 4'(SlowDivisor - 1)) ? '0 : f_cnt + 1'b1;
      if (f_age != '1) f_age <= f_age + 1'b1;
      f_line_only <= f_line_only && !loopback;
      f_loop_only <= f_loop_only && loopback;
      f_both_loop <= f_both_loop && loopback && line_loopback;
      f_fast_only <= f_fast_only && speed_100;
      f_slow_only <= f_slow_only && !speed_100;
      if (rx.tick) begin
        if (!rx.last[2] && !rx.sync[2]) f_pairs <= '0;
        else if (f_pairs != 3'd4) f_pairs <= f_pairs + 1'b1;
      end
    end
  end

  // Receiver takes the line
  always_comb begin
    if (f_past_valid && rst_n) begin
      if (!loopback) a_line_pins: assert (rx.pins == line);
      if (f_age >= 2'd2 && f_on_line[1]) a_line_sync: assert (rx.sync == f_line[1]);
      if (speed_100) a_tick_100: assert (rx.tick);
      else a_tick_10: assert (rx.tick == (f_cnt == 4'(SlowDivisor - 1)));
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && $past(rst_n) && rst_n) begin
      if (f_age == 2'd3 && f_on_line[2] && f_tick_q) begin
        if (f_slow_q) a_line_take_10: assert (rx.last == f_line[2]);
        else a_line_take_100: assert (rx.last == f_line[2]);
      end
      if (!f_tick_q) a_line_hold_10: assert (rx.last == $past(rx.last));
    end
  end

  // Receive output
  function automatic logic same_out(input rx_t a, input rx_t b);
    same_out = {a.valid, a.eof, a.bad} == {b.valid, b.eof, b.bad} && (!a.valid || a.data == b.data);
  endfunction

  always_comb begin
    if (f_past_valid && rst_n) begin
      // Sent data stays out
      if (f_line_only) b_no_loop: assert (same_out(rx, host_rx));

      // Loopback takes the transmitter
      if (loopback) c_loop_pins: assert (rx.pins == tx.pins);
      if (f_both_loop) c_no_line: assert (same_out(rx, line_rx));

      // Transmitter ignores the setting
      c_tx_pins: assert (tx.pins == line_tx.pins && tx.ready == line_tx.ready);
    end
  end

  // Induction helpers
  function automatic logic same_rx(input rx_t a, input rx_t b, input logic [2:0] pairs);
    same_rx = a.mid == b.mid && a.sync == b.sync && a.last == b.last &&
        a.idle_seen == b.idle_seen && a.in_frame == b.in_frame && a.pair_cnt == b.pair_cnt &&
        a.byte_cnt == b.byte_cnt && a.has_tag == b.has_tag && a.crc == b.crc;
    for (int i = 0; i < 4; i++) begin
      if (3'(i) < pairs && a.new_byte[7-2*i-:2] != b.new_byte[7-2*i-:2]) same_rx = 1'b0;
    end
    if (a.in_frame) begin
      if (a.pair_cnt != '0 && a.crc_good != b.crc_good) same_rx = 1'b0;
      for (int i = 0; i < HeldBytes; i++) begin
        if (11'(i) < a.byte_cnt && a.held_bytes[39-8*i-:8] != b.held_bytes[39-8*i-:8]) begin
          same_rx = 1'b0;
        end
      end
    end
  endfunction

  always_comb begin
    if (f_past_valid) begin
      h_tx_same: assert (tx == line_tx);
      if (rst_n) begin
        h_cnt: assert (rx.cnt == 5'(f_cnt) && host_rx.cnt == rx.cnt && line_rx.cnt == rx.cnt);
        h_cnt_max: assert (f_cnt < 4'(SlowDivisor));
        if (f_age >= 2'd1 && f_on_line[0]) h_mid: assert (rx.mid == f_line[0]);
        if (f_line_only) h_host_same: assert (same_rx(rx, host_rx, f_pairs));
        if (f_both_loop) h_line_same: assert (same_rx(rx, line_rx, f_pairs));

        // First pair reads zero
        h_pairs: assert (f_pairs <= 3'd4);
        if (rx.in_frame) h_frame: assert (f_pairs == 3'd4);
        if (rx.idle_seen) begin
          if (f_pairs == 3'd0) h_idle: assert (!rx.last[2]);
          if (f_pairs == 3'd1) h_first: assert (rx.new_byte[7:6] == '0);
          if (f_pairs == 3'd2) h_second: assert (rx.new_byte[5:4] == '0);
          if (f_pairs == 3'd3) h_third: assert (rx.new_byte[3:2] == '0);
        end
      end
    end
  end

  // Shorter search only
`ifdef COVER_10
`define RMII_PHY_IF_PINS_COVER
  always_comb assume (!speed_100);
`elsif COVER_100
`define RMII_PHY_IF_PINS_COVER
  always_comb assume (speed_100);
`endif
`ifdef RMII_PHY_IF_PINS_COVER
  logic [1:0] f_sent;  // Bytes of this frame
  always_ff @(posedge clk) begin
    if (!rst_n) f_sent <= '0;
    else if (tx.ready) f_sent <= tx_last ? '0 : f_sent + 1'b1;
    if (f_age == 2'd3) assume ($stable(loopback));
  end
  always_comb begin
    assume (rst_n == f_past_valid);
    assume (line == (host_tx.pins ^ {3{loopback}}));  // Other pins in loopback
    assume (tx_valid && tx_data == 8'hA5 && tx_last == (f_sent == 2'd2));
    assume (host_tx_valid && host_tx_data == tx_data && host_tx_last == tx_last);
  end
`endif

  logic f_good;  // Whole frame received
  logic f_changed;
  assign f_good = rx.eof && !rx.bad;
  assign f_changed = f_age == 2'd3 && !f_line_only && !f_loop_only && !loopback;

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
`ifndef COVER_10
      v_line_100: cover (f_fast_only && f_line_only && f_good && rx.data == 8'hA5);
      v_loop_100: cover (f_fast_only && f_loop_only && f_good && line[2]);
      v_change_100: cover (f_fast_only && f_changed);
`endif
`ifndef COVER_100
      v_line_10: cover (f_slow_only && f_line_only && f_good && rx.data == 8'hA5);
      v_loop_10: cover (f_slow_only && f_loop_only && f_good && line[2]);
      v_change_10: cover (f_slow_only && f_changed);
`endif
    end
  end

endmodule

`default_nettype wire
