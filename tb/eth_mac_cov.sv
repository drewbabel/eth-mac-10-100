`default_nettype none

module eth_mac_cov_bind;

`ifndef __ICARUS__
`ifndef VERILATOR
  bind rmii_rx rmii_rx_cov u_rmii_rx_cov (.*);
  bind rmii_tx rmii_tx_cov u_rmii_tx_cov (
      .state(3'(state)),
      .*
  );
  bind rmii_phy_if rmii_phy_if_cov u_rmii_phy_if_cov (.*);
  bind addr_filter addr_filter_cov u_addr_filter_cov (.*);
  bind frame_fifo frame_fifo_cov #(
      .DEPTH(DEPTH),
      .LEN_ENTRIES(LEN_ENTRIES)
  ) u_frame_fifo_cov (
      .fill(32'(wr_fill_cnt)),
      .wr_ptr(32'(wr_ptr)),
      .stored(32'(wr_frame_cnt)),
      .waiting(32'(wr_frame_cnt - rd_frame_cnt)),
      .rd_gray(32'(rd_gray)),
      .*
  );
  bind mm_to_stream mm_to_stream_cov u_mm_to_stream_cov (.*);
  bind rx_trigger rx_trigger_cov u_rx_trigger_cov (.*);
  bind eth_mac_regs eth_mac_regs_cov u_eth_mac_regs_cov (
      .addr(32'(addr)),
      .*
  );
  bind pulse_sync pulse_sync_cov u_pulse_sync_cov (.*);
  bind eth_mac eth_mac_cov u_eth_mac_cov (
      .tx_state(3'(u_line.u_tx.state)),
      .in_frame(u_line.u_rx.in_frame),
      .rx_fill (32'(u_rx_fifo.wr_fill_cnt)),
      .*
  );
`endif
`endif

endmodule

`ifndef __ICARUS__
`ifndef VERILATOR

module rmii_rx_cov (
    input wire clk,
    input wire rst_n,
    input wire tick,
    input wire phy_crs_dv,
    input wire [1:0] phy_rxd,
    input wire crs_dv,
    input wire crs_dv_last,
    input wire [1:0] rxd_last,
    input wire idle_seen,
    input wire frame_start,
    input wire in_frame,
    input wire [1:0] pair_cnt,
    input wire [7:0] next_data,
    input wire [31:0] crc_out,
    input wire rx_last,
    input wire rx_bad
);

  localparam logic [31:0] Residue = 32'hC704_DD7B;
  localparam int LineChanges = 20;

  typedef enum {
    NONE,
    GOOD,
    BAD
  } verdict_t;

  typedef enum {
    IDLE_LINE,
    CARRIER_END,
    FRAME_END
  } moment_t;

  moment_t moment;
  verdict_t verdict;
  verdict_t last_verdict = NONE;

  // Carrier
  logic pair_valid;
  logic [1:0] pair;
  logic carrying = 1'b0;
  logic opened = 1'b0;
  logic wrong_start = 1'b0;
  logic tail_only = 1'b0;
  logic junk = 1'b0;
  logic [3:0] kinds = '0;
  logic [3:0] idle_done = '0;
  int lead = 0;
  int ones = 0;
  int idle_ticks = 0;

  // Frame
  logic ended = 1'b0;
  logic start_wrong = 1'b0;
  logic start_junk = 1'b0;
  int start_lead = 0;
  int start_ones = 0;
  int gap = 0;
  int bytes = 0;
  int extra = 0;
  int toggles = 0;
  int replaced = 0;
  int wrong_bit = 0;
  logic [31:0] crc_byte = '0;
  logic [31:0] crc_diff = '0;
  logic crc_ok = 1'b0;
  logic [7:0] header[16];
  logic has_tag_type;
  logic near_tag;
  logic moved_tag;

  // Speed
  logic tick_q = 1'b0;
  logic fast = 1'b0;
  logic frame_fast = 1'b0;
  logic last_fast = 1'b0;
  logic went_slow = 1'b0;
  logic went_fast = 1'b0;
  int since_tick = 0;
  int phase = 0;
  logic crs_q = 1'b0;

  // Raw line
  logic [2:0] line_q = '0;
  int line_run = 0;
  int line_min = 0;
  int line_changes = 0;
  logic wrong_speed = 1'b0;

  // Reset and clock
  logic rst_q = 1'b0;
  logic cut_by_reset = 1'b0;
  logic joined = 1'b0;
  logic clock_stopped = 1'b0;
  realtime last_edge = 0;
  realtime period = 0;

  assign pair_valid = crs_dv_last || crs_dv;
  assign pair = crs_dv_last ? rxd_last : 2'b00;
  assign has_tag_type = ({header[12], header[13]} == 16'h8100);
  assign near_tag = ($countones({header[12], header[13]} ^ 16'h8100) == 1);
  assign moved_tag = ({header[11], header[12]} == 16'h8100) ||
      ({header[13], header[14]} == 16'h8100);

  covergroup rmii_rx_cg;
    type_option.merge_instances = 1;

    idle_quiet: coverpoint rxd_last iff (moment == IDLE_LINE) {bins quiet = {0};}
    idle_data: coverpoint rxd_last iff (moment == IDLE_LINE) {bins data[] = {[1 : 3]};}

    false_carrier: coverpoint kinds iff (moment == CARRIER_END && !opened) {
      bins only_10 = {4'b0100, 4'b0101};
    }
    random_carrier: coverpoint $countones(
        kinds
    ) iff (moment == CARRIER_END && !opened) {
      bins mixed = {3, 4};
    }
    start_missing: coverpoint wrong_start iff (moment == CARRIER_END && !opened) {bins hit = {1};}
    start_tail_only: coverpoint tail_only iff (moment == CARRIER_END && !opened) {bins hit = {1};}
    carrier_ends_preamble: coverpoint ones iff (moment == CARRIER_END && !opened &&
                                                (kinds & 4'b1100) == '0) {
      bins hit = {[4 : 31]};
    }

    lead_zeros: coverpoint start_lead iff (moment == FRAME_END && verdict == GOOD) {
      bins pairs[] = {[0 : 6]};
    }
    preamble_7: coverpoint start_ones iff (moment == FRAME_END && verdict == GOOD) {
      bins hit = {31};
    }
    preamble_short: coverpoint start_ones iff (moment == FRAME_END && verdict == GOOD) {
      bins bytes[7] = {3, 7, 11, 15, 19, 23, 27};
    }
    preamble_long: coverpoint start_ones iff (moment == FRAME_END && verdict == GOOD) {
      bins bytes[5] = {35, 39, 43, 47, 51};
    }
    preamble_shifted: coverpoint start_lead % 4 iff (moment == FRAME_END && verdict == GOOD) {
      bins pairs[] = {[1 : 3]};
    }
    start_then_good: coverpoint start_wrong iff (moment == FRAME_END && verdict == GOOD) {
      bins hit = {1};
    }
    start_missing_payload: coverpoint start_wrong iff (moment == FRAME_END && verdict == BAD) {
      bins hit = {1};
    }

    end_0_bytes: coverpoint bytes iff (moment == FRAME_END && verdict == NONE) {bins hit = {0};}
    short_bytes: coverpoint bytes iff (moment == FRAME_END && verdict == NONE) {
      option.weight = 0; type_option.weight = 0; bins num[] = {[1 : 4]};
    }
    short_pairs: coverpoint extra {
      option.weight = 0; type_option.weight = 0; bins num[] = {[0 : 3]};
    }
    end_1_to_4: cross short_bytes, short_pairs;
    end_5_to_22: coverpoint bytes iff (moment == FRAME_END && verdict == BAD) {
      bins num[] = {[5 : 22]};
    }
    end_63_64_65: coverpoint {
      bytes, verdict
    } iff (moment == FRAME_END && crc_ok) {
      bins short_bad = {{32'd63, BAD}};
      bins min_good = {{32'd64, GOOD}};
      bins above_good = {{32'd65, GOOD}};
    }
    end_1518_1519: coverpoint {
      bytes, verdict
    } iff (moment == FRAME_END && crc_ok && !has_tag_type) {
      bins max_good = {{32'd1518, GOOD}}; bins over_bad = {{32'd1519, BAD}};
    }
    end_1522_1523_tagged: coverpoint {
      bytes, verdict
    } iff (moment == FRAME_END && crc_ok && has_tag_type) {
      bins max_good = {{32'd1522, GOOD}}; bins over_bad = {{32'd1523, BAD}};
    }
    random_length: coverpoint bytes iff (moment == FRAME_END && verdict != NONE) {
      bins to_62 = {[23 : 62]};
      bins to_255 = {[66 : 255]};
      bins to_511 = {[256 : 511]};
      bins to_1023 = {[512 : 1023]};
      bins to_1517 = {[1024 : 1517]};
    }
    over_2047: coverpoint bytes iff (moment == FRAME_END && verdict == BAD) {
      bins hit = {[2048 : 100000]};
    }
    tag_wrong: coverpoint {
      near_tag, moved_tag
    } iff (moment == FRAME_END && verdict == BAD && crc_ok && !has_tag_type &&
           bytes inside {[1519 : 1522]}) {
      bins one_bit = {2'b10}; bins moved = {2'b01};
    }

    crc_each_bit: coverpoint wrong_bit iff (moment == FRAME_END && verdict == BAD && $onehot(
        crc_diff
    )) {
      bins num[] = {[0 : 31]};
    }
    extra_dibits_good: coverpoint extra iff (moment == FRAME_END && verdict == GOOD) {
      bins num[] = {[1 : 3]};
    }
    extra_dibits_bad: coverpoint extra iff (moment == FRAME_END && verdict == BAD && !crc_ok) {
      bins num[] = {[1 : 3]};
    }
    nibble_inside: coverpoint extra iff (moment == FRAME_END && verdict == BAD && !crc_ok &&
                                         bytes >= 64) {
      bins hit = {2};
    }
    data_replaced_01: coverpoint frame_fast iff (moment == FRAME_END && verdict == BAD &&
                                                 replaced >= 40) {
      bins at_10 = {0}; bins at_100 = {1};
    }

    crs_toggle_100: coverpoint toggles iff (moment == FRAME_END && verdict == GOOD && frame_fast) {
      bins num[] = {[0 : 4]};
    }
    crs_toggle_10: coverpoint toggles iff (moment == FRAME_END && verdict == GOOD && !frame_fast) {
      bins some = {[1 : 10000]};
    }
    crs_toggle_whole: coverpoint (toggles >= bytes) iff (moment == FRAME_END && verdict == GOOD) {
      bins hit = {1};
    }
    carrier_drop_ends: coverpoint verdict iff (moment == FRAME_END) {bins any[] = {GOOD, BAD};}
    carrier_drop_returns: coverpoint (start_junk && last_verdict == BAD && gap < 48) iff (
        moment == FRAME_END && verdict != GOOD) {
      bins hit = {1};
    }

    gap_48: coverpoint gap iff (moment == FRAME_END && verdict == GOOD && last_verdict == GOOD) {
      bins hit = {48};
    }
    gap_2_to_47: coverpoint gap iff (moment == FRAME_END && verdict == GOOD &&
                                     last_verdict == GOOD) {
      bins least = {2}; bins to_17 = {[3 : 17]}; bins to_47 = {[18 : 47]};
    }

    reset_in_frame: coverpoint cut_by_reset iff (moment == FRAME_END && verdict == GOOD) {
      bins hit = {1};
    }
    joined_midway: coverpoint joined iff (moment == FRAME_END && verdict == GOOD) {bins hit = {1};}
    refclk_stop_rx: coverpoint clock_stopped iff (moment == FRAME_END && verdict == GOOD) {
      bins hit = {1};
    }

    phase_10: coverpoint phase iff (moment == FRAME_END && verdict == GOOD && !frame_fast) {
      bins num[] = {[0 : 9]};
    }
    speed_idle: coverpoint {
      last_fast, frame_fast
    } iff (moment == FRAME_END && verdict == GOOD) {
      bins to_10 = {2'b10}; bins to_100 = {2'b01};
    }
    speed_100_to_10_mid: coverpoint went_slow iff (moment == FRAME_END && verdict != GOOD) {
      bins hit = {1};
    }
    speed_10_to_100_mid: coverpoint went_fast iff (moment == FRAME_END && verdict != GOOD) {
      bins hit = {1};
    }
    set_10_line_100: coverpoint wrong_speed iff (moment == CARRIER_END && !fast) {bins hit = {1};}
    set_100_line_10: coverpoint wrong_speed iff (moment == CARRIER_END && fast) {bins hit = {1};}
  endgroup

  covergroup rx_frame_cg;
    type_option.merge_instances = 1;
    speed: coverpoint frame_fast {bins at_10 = {0}; bins at_100 = {1};}
    toggle: coverpoint toggles iff (verdict == GOOD) {bins no = {0}; bins yes = {[1 : 10000]};}
    crs_toggle: cross speed, toggle;
    data_replaced: coverpoint replaced iff (verdict == BAD) {bins hit = {[40 : 100000]};}
  endgroup

  covergroup crc_cg;
    type_option.merge_instances = 1;
    residue: coverpoint (crc_diff == '0) iff (bytes >= 5) {bins right = {1}; bins wrong = {0};}
  endgroup

  rmii_rx_cg rmii_rx_points = new();
  rx_frame_cg rx_frame_points = new();
  crc_cg crc_points = new();

  function automatic void finish_frame();
    verdict = !rx_last ? NONE : (rx_bad ? BAD : GOOD);
    moment  = FRAME_END;
    rmii_rx_points.sample();
    rx_frame_points.sample();
    crc_points.sample();
    if (verdict == GOOD) begin
      cut_by_reset = 1'b0;
      joined = 1'b0;
      clock_stopped = 1'b0;
    end
    last_verdict = verdict;
    last_fast = frame_fast;
  endfunction

  function automatic void start_carrier();
    if (!in_frame) gap = idle_ticks + 1;
    opened = 1'b0;
    wrong_start = 1'b0;
    tail_only = 1'b0;
    junk = 1'b0;
    kinds = '0;
    lead = -1;
    ones = 0;
  endfunction

  function automatic void search_pair();
    if (frame_start) begin
      opened = 1'b1;
      start_wrong = wrong_start;
      start_junk = junk;
      start_lead = lead;
      start_ones = ones;
      frame_fast = fast;
      went_slow = 1'b0;
      went_fast = 1'b0;
      bytes = 0;
      toggles = 0;
      replaced = 0;
      crc_byte = '1;
      for (int i = 0; i < 16; i++) header[i] = '0;
    end else if (pair == 2'b01) begin
      ones++;
    end else if (pair != '0 || ones > 0) begin
      if (ones >= 4) wrong_start = 1'b1;
      if (pair == 2'b11 && ones < 3 && !junk) tail_only = 1'b1;
      junk = 1'b1;
      ones = 0;
    end else begin
      lead++;
    end
    kinds[pair] = 1'b1;
  endfunction

  function automatic void frame_pair();
    if (pair_cnt == '0) crc_byte = crc_out;
    if (!crs_dv_last) toggles++;
    replaced = (pair == 2'b01) ? replaced + 1 : 0;
    if (pair_cnt == '1) begin
      if (bytes < 16) header[bytes] = next_data;
      bytes++;
    end
  endfunction

  function automatic void end_frame();
    ended = 1'b1;
    extra = int'(pair_cnt);
    crc_diff = ((extra == 0) ? crc_out : crc_byte) ^ Residue;
    crc_ok = (crc_diff == '0);
    for (int i = 0; i < 32; i++) if (crc_diff[i]) wrong_bit = i;
  endfunction

  function automatic void end_carrier();
    moment = CARRIER_END;
    rmii_rx_points.sample();
  endfunction

  function automatic void watch_line();
    if (!phy_crs_dv) begin
      line_run = 0;
      line_min = 100;
      line_changes = 0;
    end else begin
      if ({phy_crs_dv, phy_rxd} != line_q) begin
        if (line_changes > 0 && line_run < line_min) line_min = line_run;
        line_changes++;
        line_run = 0;
      end
      line_run++;
      if (line_changes >= LineChanges) wrong_speed = fast ? (line_min >= 9) : (line_min <= 2);
    end
    line_q = {phy_crs_dv, phy_rxd};
  endfunction

  always @(posedge clk) begin
    if (period > 0 && ($realtime - last_edge) > 5 * period && in_frame) clock_stopped = 1'b1;
    period = $realtime - last_edge;
    last_edge = $realtime;

    if (!rst_n) begin
      if (rst_q && in_frame) cut_by_reset = 1'b1;
      if (phy_crs_dv && !idle_seen) joined = 1'b1;
      ended = 1'b0;
      carrying = 1'b0;
      last_verdict = NONE;
      wrong_speed = 1'b0;
    end else begin
      watch_line();
      if (phy_crs_dv && !crs_q) phase = since_tick;
      if (ended) begin
        ended = 1'b0;
        finish_frame();
      end
      if (tick) begin
        if (in_frame && fast && !tick_q) went_slow = 1'b1;
        if (in_frame && !fast && tick_q) went_fast = 1'b1;
        fast = tick_q;
        if (pair_valid) begin
          if (!carrying) start_carrier();
          carrying = 1'b1;
          if (in_frame) frame_pair();
          else search_pair();
        end else begin
          if (in_frame) end_frame();
          if (carrying) begin
            end_carrier();
            carrying = 1'b0;
            idle_ticks = 0;
            wrong_speed = 1'b0;
          end
          idle_ticks++;
          if (!idle_done[rxd_last]) begin
            idle_done[rxd_last] = 1'b1;
            moment = IDLE_LINE;
            rmii_rx_points.sample();
          end
        end
        since_tick = 0;
      end else begin
        since_tick++;
      end
      tick_q = tick;
    end
    crs_q = phy_crs_dv;
    rst_q = rst_n;
  end

endmodule

module rmii_tx_cov (
    input wire clk,
    input wire rst_n,
    input wire tick,
    input wire [2:0] state,
    input wire tx_valid,
    input wire tx_xfer,
    input wire drop_byte,
    input wire underrun,
    input wire phy_tx_en,
    input wire [1:0] phy_txd
);

  localparam logic [31:0] Residue = 32'hC704_DD7B;

  localparam logic [ 2:0] StIdle  = 3'd0;
  localparam logic [ 2:0] StGap   = 3'd6;
  localparam logic [ 2:0] StBad   = 3'd7;

  logic rst_q = 1'b0;
  logic tick_q = 1'b0;
  logic en_q = 1'b0;
  logic [1:0] txd_q = '0;
  logic fast = 1'b0;
  logic last_fast = 1'b0;
  logic sent_since_reset = 1'b0;
  logic waited = 1'b0;
  logic from_idle = 1'b0;
  logic frame_waited = 1'b0;
  logic clock_stopped = 1'b0;
  logic stop_reset = 1'b0;
  logic illegal_done = 1'b0;
  logic frame_cut = 1'b0;
  logic [2:0] reset_state = StGap;
  logic [31:0] crc = '1;
  logic start_right = 1'b0;
  int pairs = 0;
  int low = 0;
  int low_clocks = 0;
  int frame_low = 0;
  int frame_low_clocks = 0;
  int held = 0;
  int longest_hold = 0;
  int accepted = 0;
  int payload = 0;
  realtime last_edge = 0;
  realtime period = 0;

  function automatic logic [31:0] add_pair(input logic [31:0] old, input logic [1:0] din);
    add_pair = old;
    for (int i = 0; i < 2; i++) begin
      add_pair = {add_pair[30:0], 1'b0} ^ ((add_pair[31] ^ din[i]) ? 32'h04C1_1DB7 : '0);
    end
  endfunction

  covergroup tx_frame_cg;
    type_option.merge_instances = 1;
    speed: coverpoint fast {bins at_10 = {0}; bins at_100 = {1};}
    length: coverpoint payload iff (!frame_cut) {
      bins under_header = {[1 : 13]};
      bins header_only = {14};
      bins padded = {[15 : 59]};
      bins min = {60};
      bins above_min = {61};
      bins mid = {[62 : 1513]};
      bins max = {1514};
      bins with_tag = {[1515 : 1518]};
    }
    length_and_speed: cross length, speed;
  endgroup

  covergroup rmii_tx_cg;
    type_option.merge_instances = 1;
    idle_start: coverpoint from_idle {bins hit = {1};}
    preamble_start: coverpoint start_right {bins hit = {1};}
    pad_1_to_59: coverpoint payload iff (!frame_cut) {bins num[] = {[1 : 59]};}
    length_60_to_1518: coverpoint payload iff (!frame_cut) {bins num[] = {60, 61, 1514, 1518};}
    crc_value: coverpoint (crc == Residue) iff (!frame_cut) {bins right = {1};}
    gap_exact: coverpoint frame_low iff (frame_waited) {bins hit = {[48 : 49]};}
    underrun_short: coverpoint payload iff (frame_cut) {bins hit = {[1 : 59]};}
    underrun_long: coverpoint payload iff (frame_cut) {bins hit = {[60 : 1518]};}
    reset_each_state: coverpoint reset_state iff (!frame_cut) {bins num[] = {[0 : 6]};}
    pins_hold: coverpoint longest_hold iff (!fast) {bins hit = {[10 : 100000]};}
    speed_idle: coverpoint {
      last_fast, fast
    } iff (sent_since_reset) {
      bins to_10 = {2'b10}; bins to_100 = {2'b01};
    }
    refclk_stop_reset: coverpoint stop_reset iff (!frame_cut) {bins hit = {1};}
  endgroup

  covergroup rmii_tx_state_cg;
    type_option.merge_instances = 1;
    illegal: coverpoint state {bins hit = {StBad};}
  endgroup

  covergroup tx_gap_cg;
    type_option.merge_instances = 1;
    after_speed_change: coverpoint {
      last_fast, fast
    } iff (frame_low_clocks >= (fast ? 48 : 480) && frame_waited) {
      bins to_10 = {2'b10}; bins to_100 = {2'b01};
    }
  endgroup

  tx_frame_cg tx_frame_points = new();
  rmii_tx_cg rmii_tx_points = new();
  rmii_tx_state_cg rmii_tx_state_points = new();
  tx_gap_cg tx_gap_points = new();

  function automatic void finish_frame();
    tx_frame_points.sample();
    rmii_tx_points.sample();
    tx_gap_points.sample();
    last_fast = fast;
    sent_since_reset = 1'b1;
    if (!frame_cut) begin
      stop_reset  = 1'b0;
      reset_state = StGap;
    end
    pairs = 0;
    low = 0;
    low_clocks = 0;
    longest_hold = 0;
  endfunction

  always @(posedge clk) begin
    if (period > 0 && ($realtime - last_edge) > 5 * period && !(state inside {StIdle, StGap}))
      clock_stopped = 1'b1;
    period = $realtime - last_edge;
    last_edge = $realtime;

    if (state == StBad && !illegal_done && rst_n) begin
      illegal_done = 1'b1;
      rmii_tx_state_points.sample();
    end

    if (!rst_n) begin
      if (rst_q) reset_state = state;
      if (clock_stopped && rst_q) stop_reset = 1'b1;
      clock_stopped = 1'b0;
      sent_since_reset = 1'b0;
      pairs = 0;
      accepted = 0;
      low = 0;
      low_clocks = 0;
    end else begin
      if (tick_q) begin
        if (phy_tx_en) begin
          if (pairs == 0) begin
            frame_low = low;
            frame_low_clocks = low_clocks;
            frame_waited = waited;
            from_idle = (low > 60);
            start_right = 1'b1;
          end
          if (pairs < 32) start_right &= (phy_txd == ((pairs == 31) ? 2'b11 : 2'b01));
          crc = (pairs < 32) ? '1 : add_pair(crc, phy_txd);
          pairs++;
        end else begin
          if (pairs > 0) finish_frame();
          low++;
          if (state == StGap) waited = tx_valid;
        end
      end
      if (!phy_tx_en) low_clocks++;
      held = (phy_tx_en && en_q && phy_txd == txd_q) ? held + 1 : 1;
      if (held > longest_hold && phy_tx_en) longest_hold = held;
      if (tick) fast = tick_q;
      if (tick && state == 3'd1) begin
        accepted  = 0;
        frame_cut = 1'b0;
      end
      if (tx_xfer && !drop_byte) accepted++;
      if (state == 3'd3) payload = accepted;
      if (underrun && state inside {3'd3, 3'd4, 3'd5}) frame_cut = 1'b1;
      tick_q = tick;
    end
    en_q  = phy_tx_en;
    txd_q = phy_txd;
    rst_q = rst_n;
  end

endmodule

module rmii_phy_if_cov (
    input wire clk,
    input wire rst_n,
    input wire speed_100,
    input wire loopback,
    input wire phy_tx_en,
    input wire phy_crs_dv,
    input wire rx_valid,
    input wire rx_last,
    input wire rx_bad
);

  logic en_q = 1'b0;
  logic loop_q = 1'b0;
  logic both = 1'b0;
  logic loop_frame_seen = 1'b0;
  logic any_frame = 1'b0;
  logic [3:0] changed = '0;
  int quiet = 0;

  covergroup rmii_phy_if_cg;
    type_option.merge_instances = 1;
    loop_frame: coverpoint speed_100 iff (rx_last && !rx_bad && loopback) {
      bins at_10 = {0}; bins at_100 = {1};
    }
    loop_ignores_line: coverpoint both iff (rx_last && !rx_bad && loopback) {bins hit = {1};}
    wire_duplex: coverpoint speed_100 iff (rx_last && !rx_bad && !loopback && both) {
      bins at_10 = {0}; bins at_100 = {1};
    }
    loop_change_idle: coverpoint {
      loop_frame_seen, loopback
    } iff (rx_last && !rx_bad && any_frame) {
      bins on = {2'b01}; bins off = {2'b10};
    }
    loop_on_sending: coverpoint changed[0] iff (rx_last) {bins hit = {1};}
    loop_off_sending: coverpoint changed[1] iff (rx_last) {bins hit = {1};}
    loop_on_line_frame: coverpoint changed[2] iff (rx_last) {bins hit = {1};}
    loop_off_line_frame: coverpoint changed[3] iff (rx_last) {bins hit = {1};}
  endgroup

  covergroup duplex_cg;
    type_option.merge_instances = 1;
    both_active: coverpoint speed_100 iff (both && !loopback && !rx_bad) {
      bins at_10 = {0}; bins at_100 = {1};
    }
  endgroup

  rmii_phy_if_cg rmii_phy_if_points = new();
  duplex_cg duplex_points = new();

  always @(posedge clk) begin
    if (rst_n) begin
      if (loopback != loop_q) begin
        if (phy_tx_en) changed[loopback ? 0 : 1] = 1'b1;
        if (phy_crs_dv) changed[loopback ? 2 : 3] = 1'b1;
      end
      if (phy_tx_en && phy_crs_dv) both = 1'b1;
      if (rx_valid && rx_last) begin
        rmii_phy_if_points.sample();
        duplex_points.sample();
        loop_frame_seen = loopback;
        any_frame = 1'b1;
        changed = '0;
        both = 1'b0;
      end
    end
    loop_q = loopback;
  end

endmodule

module addr_filter_cov (
    input wire clk,
    input wire rst_n,
    input wire byte_valid,
    input wire [7:0] byte_data,
    input wire byte_last,
    input wire [47:0] station_addr,
    input wire all_multicast,
    input wire promiscuous,
    input wire reject
);

  typedef enum {
    OWN,
    BROADCAST,
    MULTICAST,
    OTHER
  } kind_t;

  kind_t kind;
  logic [47:0] dest = '0;
  logic [47:0] dest_diff = '0;
  logic [1:0] mode_q = '0;
  logic mode_changed = 1'b0;
  logic slow = 1'b0;
  int num = 0;
  int since = 0;
  int wrong_bit = 0;

  covergroup addr_filter_cg;
    type_option.merge_instances = 1;
    each_address_bit: coverpoint wrong_bit iff (reject && $onehot(
        dest_diff
    )) {
      bins num[] = {[0 : 47]};
    }
    frame_kind: coverpoint kind {option.weight = 0; type_option.weight = 0;}
    mode: coverpoint {promiscuous, all_multicast} {option.weight = 0; type_option.weight = 0;}
    rules_10: cross frame_kind, mode iff (slow);
    rules_100: cross frame_kind, mode iff (!slow);
    mode_change_mid: coverpoint mode_changed {bins hit = {1};}
    station_zero: coverpoint {
      dest == '0, reject
    } iff (station_addr == '0 && !promiscuous) {
      bins own_kept = {2'b10}; bins other_rejected = {2'b01};
    }
  endgroup

  addr_filter_cg addr_filter_points = new();

  always @(posedge clk) begin
    since++;
    if (!rst_n) begin
      num = 0;
      mode_changed = 1'b0;
    end else begin
      if (num inside {[1 : 5]} && mode_q != {promiscuous, all_multicast}) mode_changed = 1'b1;
      if (byte_valid) begin
        if (num < 6) begin
          dest[8*num+:8] = byte_data;
          slow = (since >= 40);
        end
        since = 0;
        num++;
        if (byte_last) begin
          dest_diff = dest ^ station_addr;
          for (int i = 0; i < 48; i++) if (dest_diff[i]) wrong_bit = i;
          kind = OTHER;
          if (dest[0]) kind = MULTICAST;
          if (dest == '1) kind = BROADCAST;
          if (dest == station_addr) kind = OWN;
          if (num > 6) addr_filter_points.sample();
          num = 0;
          mode_changed = 1'b0;
        end
      end
    end
    mode_q = {promiscuous, all_multicast};
  end

endmodule

module frame_fifo_cov #(
    parameter int DEPTH = 2048,
    parameter int LEN_ENTRIES = 0
) (
    input wire wr_clk,
    input wire wr_rst_n,
    input wire wr_en,
    input wire wr_last,
    input wire wr_bad,
    input wire [10:0] wr_len,
    input wire full,
    input wire tx_fits,
    input wire count_frame,
    input wire [31:0] fill,
    input wire [31:0] wr_ptr,
    input wire [31:0] stored,
    input wire [31:0] waiting,
    input wire [31:0] rd_gray,
    input wire rd_clk,
    input wire rd_rst_n,
    input wire do_read,
    input wire empty
);

  localparam int Room = DEPTH - LEN_ENTRIES;

  logic wr_tick;
  logic lost = 1'b0;
  logic wrote_seen = 1'b0;
  logic empty_q = 1'b1;
  logic wrote_now = 1'b0;
  logic frame_size_same = 1'b1;
  int words = 0;
  int last_words = 0;
  int over = 0;
  int lost_run = 0;
  logic [31:0] ptr_q = '0;
  logic [31:0] stored_q = '0;
  logic [31:0] gray_q = '0;

  assign wr_tick = wr_en && wr_last;

  covergroup receive_fifo_cg;
    type_option.merge_instances = 1;
    data_kept: coverpoint words iff (wr_tick && !lost && !wr_bad) {
      bins few = {[1 : 15]}; bins mid = {[16 : 378]}; bins most = {[379 : 381]};
    }
    last_word_full: coverpoint Room - int'(fill) iff (wr_tick && !wr_bad && (over < 2)) {
      bins one_left = {2}; bins exact = {1}; bins one_over = {0};
    }
    full_more_frames: coverpoint lost_run iff (wr_tick) {
      bins num[] = {1, 2}; bins more = {[3 : 100000]};
    }
    wrap: coverpoint {
      wr_ptr < ptr_q, stored < stored_q
    } {
      bins words = {2'b10, 2'b11}; bins frames = {2'b01, 2'b11};
    }
    most_frames: coverpoint (int'(waiting) + 1 == Room / (words + LEN_ENTRIES)) iff (wr_tick &&
        !lost && !wr_bad && frame_size_same) {
      bins hit = {1};
    }
    read_while_write: coverpoint do_read iff (wr_en) {bins hit = {1};}
  endgroup

  covergroup rx_fifo_cg;
    type_option.merge_instances = 1;
    lost_words: coverpoint over iff (!wr_bad) {bins num[] = {[1 : 3]};}
    last_bytes: coverpoint wr_len[1:0];
    words_over: cross lost_words, last_bytes;
  endgroup

  covergroup rx_fifo_read_cg;
    type_option.merge_instances = 1;
    empty_edges: coverpoint {
      empty_q, empty, wrote_now != wrote_seen
    } {
      bins filled = {3'b100, 3'b101}; bins emptied = {3'b010}; bins emptied_in_write = {3'b011};
    }
    gray_one_bit: coverpoint $countones(rd_gray ^ gray_q) {bins one = {1};}
  endgroup

  covergroup transmit_fifo_cg;
    type_option.merge_instances = 1;
    exact_fit: coverpoint DEPTH - int'(fill) iff (wr_tick && !lost && !wr_bad) {
      bins one_left = {2}; bins exact = {1};
    }
    data_while_full: coverpoint full iff (wr_en && words > 1) {bins hit = {1};}
    length_while_full: coverpoint full iff (wr_en && words == 1) {bins hit = {1};}
    read_while_write: coverpoint do_read iff (wr_en) {bins hit = {1};}
    queued_behind: coverpoint waiting iff (count_frame) {bins hit = {[1 : 100000]};}
  endgroup

  covergroup tx_fifo_cg;
    type_option.merge_instances = 1;
    free: coverpoint DEPTH - int'(fill) {
      option.weight = 0; type_option.weight = 0; bins num[] = {[380 : 383]};
    }
    writing: coverpoint wr_en {option.weight = 0; type_option.weight = 0;}
    fits_edge: cross free, writing;
    fits: coverpoint tx_fits;
  endgroup

  receive_fifo_cg receive_fifo_points = new();
  rx_fifo_cg rx_fifo_points = new();
  rx_fifo_read_cg rx_fifo_read_points = new();
  transmit_fifo_cg transmit_fifo_points = new();
  tx_fifo_cg tx_fifo_points = new();

  always @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      words = 0;
      over = 0;
      lost = 1'b0;
      lost_run = 0;
      last_words = 0;
      frame_size_same = 1'b1;
    end else begin
      if (wr_en) begin
        words++;
        if (full) lost = 1'b1;
        if (lost) over++;
        wrote_now = !wrote_now;
      end
      if (wr_tick) begin
        lost_run = (lost && over == words) ? lost_run + 1 : 0;
        if (words != last_words && waiting > 0) frame_size_same = 1'b0;
        if (waiting == 0) frame_size_same = 1'b1;
      end
      if (LEN_ENTRIES == 1) begin
        if (wr_en || wr_ptr != ptr_q) receive_fifo_points.sample();
        if (wr_tick) rx_fifo_points.sample();
      end else begin
        if (wr_en) transmit_fifo_points.sample();
        if (DEPTH - int'(fill) inside {[380 : 383]}) tx_fifo_points.sample();
      end
      if (wr_tick) begin
        last_words = words;
        words = 0;
        over = 0;
        lost = 1'b0;
      end
    end
    ptr_q = wr_ptr;
    stored_q = stored;
  end

  always @(posedge rd_clk) begin
    if (rd_rst_n && LEN_ENTRIES == 1 && (empty != empty_q || rd_gray != gray_q)) begin
      rx_fifo_read_points.sample();
    end
    empty_q = empty;
    gray_q = rd_gray;
    wrote_seen = wrote_now;
  end

endmodule

module mm_to_stream_cov (
    input wire hclk,
    input wire hrst_n,
    input wire write_tx_len,
    input wire write_tx_data,
    input wire [31:0] wdata,
    input wire len_ok,
    input wire words_left,
    input wire wr_last_q
);

  int length = 0;

  covergroup transmit_writes_cg;
    type_option.merge_instances = 1;
    each_length: coverpoint length iff (wr_last_q) {bins num[] = {[1 : 1518]};}
    bad_length: coverpoint wdata iff (write_tx_len && !len_ok) {
      bins zero = {0};
      bins over[] = {[1519 : 2047]};
      bins high_bit[] = {
        32'h0000_0800, 32'h0000_1000, 32'h0000_2000, 32'h0000_4000, 32'h0000_8000,
        32'h0001_0000, 32'h0002_0000, 32'h0004_0000, 32'h0008_0000, 32'h0010_0000,
        32'h0020_0000, 32'h0040_0000, 32'h0080_0000, 32'h0100_0000, 32'h0200_0000,
        32'h0400_0000, 32'h0800_0000, 32'h1000_0000, 32'h2000_0000, 32'h4000_0000,
        32'h8000_0000
      };
    }
  endgroup

  transmit_writes_cg transmit_writes_points = new();

  always @(posedge hclk) begin
    if (hrst_n && (wr_last_q || (write_tx_len && !len_ok))) transmit_writes_points.sample();
    if (write_tx_len) length = int'(wdata);
  end

endmodule

module rx_trigger_cov (
    input wire hclk,
    input wire host_rst_n,
    input wire rx_trigger_en,
    input wire rx_valid,
    input wire rx_in_frame,
    input wire load_len,
    input wire pulses_left,
    input wire trigger
);

  logic rst_q = 1'b0;
  logic en_q = 1'b0;
  logic in_q = 1'b0;
  logic valid_q = 1'b0;
  logic paused = 1'b0;
  logic gone = 1'b0;
  logic sent = 1'b0;
  logic reset_hit = 1'b0;
  logic early = 1'b0;
  int   since_end = 0;

  covergroup rx_trigger_cg;
    type_option.merge_instances = 1;
    back_to_back: coverpoint since_end iff (load_len && rx_trigger_en) {bins hit = {[1 : 3]};}
    fast_reader: coverpoint early {bins hit = {1};}
    enable_after_cpu_read: coverpoint rx_in_frame iff (rx_trigger_en && !en_q && rx_valid) {
      bins hit = {1};
    }
    off_and_on: coverpoint pulses_left iff (rx_trigger_en && !en_q && paused) {bins hit = {1};}
    gone_before_enable: coverpoint gone iff (rx_trigger_en && !en_q && !rx_valid) {bins hit = {1};}
    reset_between: coverpoint reset_hit {bins hit = {1};}
  endgroup

  rx_trigger_cg rx_trigger_points = new();

  always @(posedge hclk) begin
    reset_hit = rst_q && !host_rst_n && sent && pulses_left;
    since_end++;
    if (in_q && !rx_in_frame) since_end = 0;
    early = host_rst_n && in_q && !rx_in_frame && pulses_left && rx_trigger_en;
    if (host_rst_n && valid_q && !rx_valid && !rx_trigger_en) gone = 1'b1;
    if (host_rst_n && en_q && !rx_trigger_en && pulses_left && sent) paused = 1'b1;
    if (reset_hit || (host_rst_n && (load_len || early || rx_trigger_en != en_q))) begin
      rx_trigger_points.sample();
    end
    if (rx_trigger_en) gone = 1'b0;
    if (load_len || !host_rst_n) begin
      sent   = 1'b0;
      paused = 1'b0;
    end
    if (trigger) sent = 1'b1;
    rst_q = host_rst_n;
    en_q = rx_trigger_en;
    in_q = rx_in_frame;
    valid_q = rx_valid;
  end

endmodule

module eth_mac_regs_cov (
    input wire hclk,
    input wire hrst_n,
    input wire wen,
    input wire ren,
    input wire [31:0] addr,
    input wire [3:0] strobe,
    input wire [5:0] flags_q,
    input wire [5:0] flags_set
);

  logic [1:0] access_q = '0;
  int num = 0;

  covergroup host_bus_cg;
    type_option.merge_instances = 1;
    where: coverpoint addr {
      option.weight = 0;
      type_option.weight = 0;
      bins offsets[] = {'h00, 'h04, 'h08, 'h10, 'h14, 'h18, 'h1C, 'h20, 'h24, 'h28, 'h2C, 'h30};
      bins no_register = {'h0C, ['h34 : 'hFFFF_FFFF]};
    }
    access: coverpoint {
      wen, ren
    } {
      option.weight = 0; type_option.weight = 0; bins read = {2'b01}; bins write = {2'b10};
    }
    offset: cross where, access;
    back_to_back: coverpoint {
      access_q, wen, ren
    } {
      bins read_read = {4'b0101};
      bins read_write = {4'b0110};
      bins write_read = {4'b1001};
      bins write_write = {4'b1010};
    }
  endgroup

  covergroup flags_cg;
    type_option.merge_instances = 1;
    read_as_set: coverpoint num iff (ren && addr == 'h08 && flags_set[num] && !flags_q[num]) {
      bins flag[] = {[0 : 5]};
    }
  endgroup

  host_bus_cg host_bus_points = new();
  flags_cg flags_points = new();

  always @(posedge hclk) begin
    if (hrst_n && (wen || ren)) begin
      host_bus_points.sample();
      if (flags_set != '0) for (num = 0; num < 6; num++) flags_points.sample();
      num = 0;
    end
    access_q = hrst_n ? {wen, ren} : '0;
  end

endmodule

module pulse_sync_cov (
    input wire src_clk,
    input wire src_rst_n,
    input wire src_pulse
);

  int spacing = 0;

  covergroup pulse_sync_cg;
    type_option.merge_instances = 1;
    closest_events: coverpoint spacing {
      bins under_26 = {[1 : 25]}; bins at_26 = {26}; bins near = {[27 : 60]};
    }
  endgroup

  pulse_sync_cg pulse_sync_points = new();

  always @(posedge src_clk) begin
    spacing++;
    if (!src_rst_n) spacing = 1000;
    else if (src_pulse) begin
      pulse_sync_points.sample();
      spacing = 0;
    end
  end

endmodule

module eth_mac_cov (
    input wire clk,
    input wire rst_n,
    input wire hclk,
    input wire hrst_n,
    input wire wen,
    input wire ren,
    input wire [31:0] addr,
    input wire [31:0] wdata,
    input wire [3:0] strobe,
    input wire phy_crs_dv,
    input wire [1:0] phy_rxd,
    input wire phy_tx_en,
    input wire line_rst_n,
    input wire host_rst_n,
    input wire reg_reset,
    input wire reg_speed_100,
    input wire reg_rx_en,
    input wire reg_loopback,
    input wire [47:0] reg_station_addr,
    input wire speed_100,
    input wire loopback,
    input wire rx_en,
    input wire promiscuous,
    input wire all_multicast,
    input wire tx_frame_open,
    input wire tx_drained,
    input wire tx_idle,
    input wire set_tx_err,
    input wire set_tx_ovf,
    input wire line_rx_valid,
    input wire line_rx_last,
    input wire line_rx_bad,
    input wire [7:0] line_rx_data,
    input wire rx_reject,
    input wire rx_word_valid,
    input wire rx_word_last,
    input wire rx_word_bad,
    input wire rx_word_reject,
    input wire [10:0] rx_frame_len,
    input wire store_rx_frame,
    input wire count_rx_frame,
    input wire drop_rx_full,
    input wire drop_rx_bad,
    input wire finish_tx_frame,
    input wire rx_empty,
    input wire rx_rd_valid,
    input wire rx_rd_last,
    input wire rx_valid,
    input wire rx_in_frame,
    input wire read_rx_data,
    input wire skip_rx_frame,
    input wire rx_skipping,
    input wire [2:0] tx_state,
    input wire in_frame,
    input wire [31:0] rx_fill
);

  localparam logic [31:0] CtrlAddr = 32'h00;
  localparam logic [31:0] StatusAddr = 32'h04;
  localparam logic [31:0] TxLenAddr = 32'h14;
  localparam logic [31:0] RxDataAddr = 32'h1C;
  localparam logic [31:0] RxSkipAddr = 32'h20;
  localparam logic [31:0] StationLowAddr = 32'h2C;
  localparam logic [31:0] StationHighAddr = 32'h30;

  typedef enum {
    GOOD,
    INVALID,
    GIANT
  } frame_t;

  typedef enum {
    BUS,
    VALID_EDGE,
    IDLE_RISE,
    PIN_RESET,
    LINE_RELEASE,
    LINE_FRAME
  } moment_t;

  moment_t moment;

  // Clocks
  realtime clk_edge = 0;
  realtime hclk_edge = 0;
  realtime clk_period = 0;
  int ratio = 0;
  int clk_edges = 0;
  int hclk_edges = 0;
  logic clock_stopped = 1'b0;
  logic refclk_late = 1'b0;

  // Line side
  frame_t frame;
  logic line_rst_q = 1'b0;
  logic [2:0] raw_q = '0;
  int since_change = 0;
  int phase = 0;
  logic phase_known = 1'b0;
  int low_clocks = 0;
  int line_gap = 0;
  int last_gap = 0;
  logic last_stored = 1'b0;
  int bytes = 0;
  int frame_bytes = 0;
  int zeros = 0;
  int word_num = 0;
  int change_word = 0;
  logic en_changed = 1'b0;
  logic en_start = 1'b0;
  logic rx_en_q = 1'b0;
  logic sent_first = 1'b0;
  logic first_done = 1'b0;
  logic [2:0] ctrl_diff = '0;

  // Host side
  logic [1:0] reset_q = '0;
  logic [1:0] reset_kind = '0;
  logic reg_reset_q = 1'b0;
  logic speed_q = 1'b0;
  logic valid_q = 1'b0;
  logic idle_q = 1'b0;
  logic tx_lost = 1'b0;
  logic read_q = 1'b0;
  int edge_access = 0;
  int since_valid = 1000;
  int since_read = 0;
  int read_run = 0;
  int read_gap = 0;
  int read_words = 0;
  int since_ctrl = 1000;
  int since_low = 1000;
  int ctrl_spacing = 0;
  int station_spacing = 0;

  covergroup clock_cg;
    type_option.merge_instances = 1;
    ratio: coverpoint ratio {
      bins host_much_faster = {[1 : 39]};
      bins host_faster = {[40 : 95]};
      bins host_slower = {[106 : 199]};
      bins host_much_slower = {[200 : 100000]};
    }
  endgroup

  covergroup ctrl_cg;
    type_option.merge_instances = 1;
    speed_change: coverpoint {speed_q, reg_speed_100} {bins to_100 = {2'b01}; bins to_10 = {2'b10};}
  endgroup

  covergroup ctrl_crossing_cg;
    type_option.merge_instances = 1;
    ctrl_gap: coverpoint ctrl_spacing iff (addr == CtrlAddr) {
      option.weight = 0; type_option.weight = 0; bins num[] = {[1 : 4]};
    }
    station_gap: coverpoint station_spacing iff (addr == StationHighAddr) {
      option.weight = 0; type_option.weight = 0; bins next = {1};
    }
    host_clock: coverpoint (ratio < 100) {
      option.weight = 0; type_option.weight = 0; bins faster = {1}; bins slower = {0};
    }
    write_spacing: cross ctrl_gap, host_clock;
    station_spacing_cross: cross station_gap, host_clock;
  endgroup

  covergroup sw_reset_cg;
    type_option.merge_instances = 1;
    transmit: coverpoint tx_state {
      bins idle = {0}; bins start = {1, 2}; bins data = {3, 4}; bins crc = {5}; bins gap = {6};
    }
    receive: coverpoint in_frame;
    state_cross: cross transmit, receive;
    rx_level: coverpoint rx_empty;
    tx_level: coverpoint tx_drained;
    level_cross: cross rx_level, tx_level;
    refclk_stopped: coverpoint (($realtime - clk_edge) > 5 * clk_period) {bins hit = {1};}
  endgroup

  covergroup reset_cg;
    type_option.merge_instances = 1;
    status_in_reset: coverpoint reg_reset iff (moment == BUS && ren && addr == StatusAddr) {
      bins pin = {0}; bins software = {1};
    }
    release_phase: coverpoint phase iff (moment == LINE_RELEASE && !speed_100 && phase_known) {
      bins at_10[] = {[0 : 9]};
    }
    release_phase_100: coverpoint speed_100 iff (moment == LINE_RELEASE && phase_known) {
      bins at_100 = {1};
    }
    late_refclk: coverpoint refclk_late iff (moment == LINE_RELEASE) {bins hit = {1};}
    first_traffic: coverpoint {
      sent_first, speed_100
    } iff (moment == LINE_FRAME) {
      bins send_10 = {2'b10};
      bins send_100 = {2'b11};
      bins receive_10 = {2'b00};
      bins receive_100 = {2'b01};
    }
    kind: coverpoint reset_kind {
      option.weight = 0;
      type_option.weight = 0;
      bins both = {2'b11};
      bins host_only = {2'b10};
      bins line_only = {2'b01};
    }
    activity: coverpoint {
      in_frame, tx_state inside {[1 : 5]}
    } {
      option.weight = 0; type_option.weight = 0;
    }
    both_and_host: cross kind, activity iff (moment == PIN_RESET);
    transmit: coverpoint tx_state {
      option.weight = 0; type_option.weight = 0; bins num[] = {[0 : 6]};
    }
    receive: coverpoint in_frame {option.weight = 0; type_option.weight = 0;}
    state_cross: cross transmit, receive iff (moment == PIN_RESET);
    any_order: coverpoint {
      reset_kind, clock_stopped
    } iff (moment == PIN_RESET) {
      bins running[] = {3'b010, 3'b100, 3'b110}; bins stopped[] = {3'b011, 3'b101, 3'b111};
    }
  endgroup

  covergroup registers_cg;
    type_option.merge_instances = 1;
    in_reset: coverpoint addr iff (!host_rst_n && ren) {
      bins ctrl = {CtrlAddr}; bins status = {StatusAddr}; bins rx_data = {RxDataAddr};
    }
  endgroup

  covergroup rx_frame_cg;
    type_option.merge_instances = 1;
    mode: coverpoint {promiscuous, all_multicast} {option.weight = 0; type_option.weight = 0;}
    level: coverpoint rx_fill {
      option.weight = 0;
      type_option.weight = 0;
      bins nothing = {[0 : 1]};
      bins some = {[2 : 380]};
      bins nearly_full = {[381 : 512]};
    }
    path: coverpoint loopback {option.weight = 0; type_option.weight = 0;}
    giant: cross mode, level iff (frame == GIANT);
    giant_loopback: coverpoint loopback iff (frame == GIANT) {bins off = {0}; bins on = {1};}
  endgroup

  covergroup receive_enable_cg;
    type_option.merge_instances = 1;
    off_keeps_stored: coverpoint reg_rx_en iff (moment == BUS) {bins hit = {0};}
    off: coverpoint frame iff (moment == LINE_FRAME && !store_rx_frame && !en_changed) {
      bins num[] = {GOOD, INVALID, GIANT};
    }
    when_changed: coverpoint change_word iff (en_changed) {
      option.weight = 0;
      type_option.weight = 0;
      bins first = {0};
      bins early = {[1 : 4]};
      bins later = {[5 : 400]};
    }
    turned_on: coverpoint rx_en {option.weight = 0; type_option.weight = 0;}
    change_mid: cross when_changed, turned_on iff (moment == LINE_FRAME);
    turned_off_mid: coverpoint {
      rx_word_bad, drop_rx_full
    } iff (moment == LINE_FRAME && en_changed && en_start && !rx_en) {
      bins good = {2'b00}; bins invalid = {2'b10}; bins no_room = {2'b01};
    }
  endgroup

  covergroup eth_mac_filter_path_cg;
    type_option.merge_instances = 1;
    loop_filter: coverpoint rx_word_reject iff (loopback && !promiscuous) {
      bins kept = {0}; bins rejected = {1};
    }
    rejected_and_bad: coverpoint frame iff (rx_word_reject) {bins num[] = {GOOD, INVALID, GIANT};}
  endgroup

  covergroup whole_receive_path_cg;
    type_option.merge_instances = 1;
    padding: coverpoint zeros iff (frame == GOOD && rx_frame_len == 60) {bins hit = {[1 : 45]};}
  endgroup

  covergroup receive_fifo_cg;
    type_option.merge_instances = 1;
    short_gaps_full_path: coverpoint last_gap iff (last_stored) {
      bins to_31 = {[18 : 31]}; bins to_47 = {[32 : 47]};
    }
  endgroup

  covergroup host_read_cg;
    type_option.merge_instances = 1;
    length_edge: coverpoint edge_access iff (moment == VALID_EDGE) {
      bins early = {0}; bins at_rise = {1}; bins after = {2};
    }
    burst_read: coverpoint read_run iff (moment == BUS) {bins two = {2}; bins more = {[8 : 10000]};}
    paused_read: coverpoint read_gap iff (moment == BUS && rx_in_frame) {
      bins num[] = {[1 : 3]}; bins more = {[4 : 1000]};
    }
    last_word: coverpoint rx_empty iff (moment == BUS && rx_in_frame && rx_rd_last) {
      bins next_waits = {0}; bins no_next = {1};
    }
    narrow_read: coverpoint $countones(
        strobe
    ) iff (moment == BUS) {
      bins byte_read = {1}; bins half_read = {2};
    }
  endgroup

  covergroup host_skip_cg;
    type_option.merge_instances = 1;
    position: coverpoint {
      rx_rd_last, rx_empty
    } iff (moment == BUS && skip_rx_frame) {
      bins last_next_waits = {2'b10}; bins last_no_next = {2'b11}; bins inside_more = {2'b00};
    }
    after_each_word: coverpoint read_words iff (moment == BUS && skip_rx_frame) {
      bins num[] = {[1 : 17]};
    }
    no_frame_open: coverpoint rx_valid iff (moment == BUS && wen &&
        addr == RxSkipAddr && !rx_in_frame) {
      bins length_unread = {1}; bins nothing = {0};
    }
    arrives_while_skipping: coverpoint rx_skipping iff (moment == LINE_FRAME) {bins hit = {1};}
    access_while_skipping: coverpoint {
      wen, addr
    } iff (moment == BUS && rx_skipping) {
      bins data = {{1'b0, RxDataAddr}};
      bins status = {{1'b0, StatusAddr}};
      bins skip = {{1'b1, RxSkipAddr}};
    }
  endgroup

  covergroup tx_idle_cg;
    type_option.merge_instances = 1;
    from_length: coverpoint tx_idle iff (moment == BUS && tx_frame_open) {bins busy = {0};}
    handover: coverpoint tx_drained iff (moment == BUS && !tx_frame_open && !tx_idle) {
      bins in_fifo = {0}; bins on_line = {1};
    }
    dropped_frames: coverpoint tx_lost iff (moment == IDLE_RISE) {bins hit = {1};}
  endgroup

  covergroup control_crossing_cg;
    type_option.merge_instances = 1;
    ctrl_sync: coverpoint $countones(
        {reg_rx_en, reg_loopback, reg_speed_100} ^ {rx_en, loopback, speed_100}
    ) {
      bins one = {1}; bins together = {[2 : 3]};
    }
  endgroup

  clock_cg clock_points = new();
  ctrl_cg ctrl_points = new();
  ctrl_crossing_cg ctrl_crossing_points = new();
  sw_reset_cg sw_reset_points = new();
  reset_cg reset_points = new();
  registers_cg registers_points = new();
  rx_frame_cg rx_frame_points = new();
  receive_enable_cg receive_enable_points = new();
  eth_mac_filter_path_cg filter_path_points = new();
  whole_receive_path_cg whole_receive_points = new();
  receive_fifo_cg receive_fifo_points = new();
  host_read_cg host_read_points = new();
  host_skip_cg host_skip_points = new();
  tx_idle_cg tx_idle_points = new();
  control_crossing_cg control_crossing_points = new();

  function automatic void sample_line_frame();
    moment = LINE_FRAME;
    rx_frame_points.sample();
    receive_enable_points.sample();
    filter_path_points.sample();
    whole_receive_points.sample();
    host_skip_points.sample();
    if (!first_done && count_store()) begin
      sent_first = 1'b0;
      first_done = 1'b1;
      reset_points.sample();
    end
    last_gap = line_gap;
    if (count_store()) receive_fifo_points.sample();
    last_stored = count_store();
  endfunction

  function automatic logic count_store();
    count_store = store_rx_frame && !rx_word_bad && !drop_rx_full;
  endfunction

  // Line clock
  always @(posedge clk) begin
    clk_period = $realtime - clk_edge;
    clk_edge   = $realtime;
    clk_edges++;

    if ({phy_crs_dv, phy_rxd} != raw_q) since_change = 0;
    else since_change++;
    raw_q = {phy_crs_dv, phy_rxd};

    if (line_rst_n && !line_rst_q) begin
      moment = LINE_RELEASE;
      phase = since_change % 10;
      phase_known = phy_crs_dv && since_change < 200;
      reset_points.sample();
      refclk_late = 1'b0;
      clock_points.sample();
    end

    if (!line_rst_n) begin
      bytes = 0;
      word_num = 0;
      en_changed = 1'b0;
      first_done = 1'b0;
      last_stored = 1'b0;
      low_clocks = 0;
    end else begin
      if (phy_crs_dv) begin
        if (low_clocks >= 2 * (speed_100 ? 1 : 10)) line_gap = low_clocks / (speed_100 ? 1 : 10);
        low_clocks = 0;
      end else begin
        low_clocks++;
      end

      if (rx_en != rx_en_q && (word_num > 0 || bytes > 0)) begin
        en_changed  = 1'b1;
        change_word = word_num;
      end

      if (rx_word_valid) begin
        if (word_num == 0) en_start = rx_en;
        word_num++;
        if (rx_word_last) begin
          sample_line_frame();
          word_num   = 0;
          en_changed = 1'b0;
        end
      end

      if (line_rx_valid) begin
        zeros = (line_rx_data == '0) ? zeros + 1 : 0;
        bytes++;
        if (line_rx_last) begin
          frame = !line_rx_bad ? GOOD : ((bytes > 1514) ? GIANT : INVALID);
          bytes = 0;
        end
      end

      if (finish_tx_frame && !first_done) begin
        moment = LINE_FRAME;
        sent_first = 1'b1;
        first_done = 1'b1;
        reset_points.sample();
      end

      if (ctrl_diff != ({reg_rx_en, reg_loopback, reg_speed_100} ^ {rx_en, loopback, speed_100}))
      begin
        ctrl_diff = {reg_rx_en, reg_loopback, reg_speed_100} ^ {rx_en, loopback, speed_100};
        control_crossing_points.sample();
      end
    end
    rx_en_q = rx_en;
    line_rst_q = line_rst_n;
  end

  // Host clock
  always @(posedge hclk) begin
    if (clk_period > 0) ratio = int'(100.0 * ($realtime - hclk_edge) / clk_period);
    hclk_edge = $realtime;
    hclk_edges++;
    clock_stopped = (clk_period > 0) && (($realtime - clk_edge) > 5 * clk_period);
    if (hclk_edges > 20 && clk_edges == 0) refclk_late = 1'b1;

    if (reset_q == '0 && {!hrst_n, !rst_n} != '0) begin
      moment = PIN_RESET;
      reset_kind = {!hrst_n, !rst_n};
      if (hclk_edges > 100) reset_points.sample();
    end
    reset_q = {!hrst_n, !rst_n};

    if (hrst_n) begin
      if (reg_reset && !reg_reset_q) sw_reset_points.sample();
      if (reg_speed_100 != speed_q) ctrl_points.sample();
      since_ctrl++;
      since_low++;
      if (wen && addr == CtrlAddr) begin
        ctrl_spacing = since_ctrl;
        since_ctrl   = 0;
        ctrl_crossing_points.sample();
      end
      if (wen && addr == StationHighAddr) begin
        station_spacing = since_low;
        ctrl_crossing_points.sample();
      end
      if (wen && addr == StationLowAddr) since_low = 0;
      if (ren && !host_rst_n) begin
        moment = BUS;
        registers_points.sample();
        reset_points.sample();
      end
    end

    since_valid++;
    since_read++;
    if (host_rst_n) begin
      if (set_tx_err || set_tx_ovf) tx_lost = 1'b1;
      if (tx_idle && !idle_q) begin
        moment = IDLE_RISE;
        tx_idle_points.sample();
        tx_lost = 1'b0;
      end
      if (ren && addr == StatusAddr) begin
        moment = BUS;
        tx_idle_points.sample();
      end

      if (rx_valid && !valid_q && !rx_in_frame) begin
        moment = VALID_EDGE;
        since_valid = 0;
        edge_access = 0;
        if (read_q) host_read_points.sample();
      end
      read_q = ren && (addr inside {StatusAddr, RxDataAddr});
      if (read_q && since_valid <= 1) begin
        moment = VALID_EDGE;
        edge_access = since_valid + 1;
        host_read_points.sample();
      end

      if (read_rx_data) begin
        moment = BUS;
        read_gap = since_read - 1;
        read_run = (since_read == 1) ? read_run + 1 : 1;
        since_read = 0;
        host_read_points.sample();
        receive_enable_points.sample();
        read_words = rx_in_frame ? read_words + 1 : 1;
      end
      if ((wen && addr == RxSkipAddr) || (ren && rx_skipping)) begin
        moment = BUS;
        host_skip_points.sample();
      end
    end else begin
      since_valid = 1000;
      read_q = 1'b0;
      tx_lost = 1'b0;
    end

    reg_reset_q = reg_reset;
    speed_q = reg_speed_100;
    valid_q = rx_valid;
    idle_q = tx_idle && host_rst_n;
  end

endmodule

`endif
`endif

`default_nettype wire
