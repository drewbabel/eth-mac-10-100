`default_nettype none

module eth_mac_clocks_props (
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
    input wire [1:0] phy_rxd
);

  localparam logic [31:0] CtrlAddr = 32'h00;
  localparam logic [31:0] StatusAddr = 32'h04;
  localparam logic [31:0] StationLowAddr = 32'h2C;
  localparam logic [31:0] StationHighAddr = 32'h30;

  logic [31:0] rdata;
  logic error;
  logic request_stall;
  logic rx_trigger;
  logic irq_rx_done;
  logic irq_tx_done;
  logic irq_drop;
  logic phy_tx_en;
  logic [1:0] phy_txd;

  logic line_rst_n;
  logic host_rst_n;
  logic idle_late;
  logic line_tx_idle;
  logic line_tx_valid;
  logic line_tx_ready;
  logic line_tx_last;
  logic [2:0] ctrl_late;
  logic [49:0] filter_late;
  logic reg_reset;
  logic reg_rx_en;
  logic reg_loopback;
  logic reg_speed_100;
  logic reg_promiscuous;
  logic reg_all_multicast;
  logic [47:0] reg_station_addr;
  logic loopback;
  logic speed_100;
  logic promiscuous;
  logic all_multicast;
  logic [47:0] station_addr;
  logic chosen_stored;
  logic chosen_read;

  // For induction helpers only
  logic [2:0] ctrl_ff;
  logic [2:0] ctrl_old;
  logic [49:0] filter_ff;
  logic line_edge;
  logic host_edge;
  logic line_rst_ff;
  logic host_rst_ff;
  logic [8:0] words_left_cnt;
  logic tx_wr_en_q;
  logic tx_wr_last_q;
  logic fifo_lost;
  logic fifo_wr_open;
  logic fifo_open;
  logic fifo_first;
  logic fifo_open_chosen;
  logic [10:0] fifo_left;
  logic fifo_read_ff;
  logic fifo_same_q;
  logic fifo_read_seen;
  logic tx_word_valid;
  logic tx_word_ready;
  logic [31:0] tx_rd_data;
  logic [2:0] split_held;
  logic [10:0] split_left;
  logic line_open;
  logic line_open_q;
  logic idle_ff;
  logic line_tx_idle_sync;
  logic tx_drained_q;

  eth_mac dut (
      .clk(clk),
      .rst_n(rst_n),
      .hclk(hclk),
      .hrst_n(hrst_n),
      .wen(wen),
      .ren(ren),
      .addr(addr),
      .wdata(wdata),
      .strobe(strobe),
      .rdata(rdata),
      .error(error),
      .request_stall(request_stall),
      .rx_trigger(rx_trigger),
      .irq_rx_done(irq_rx_done),
      .irq_tx_done(irq_tx_done),
      .irq_drop(irq_drop),
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd)
`ifdef FORMAL,
      .line_rst_n(line_rst_n),
      .host_rst_n(host_rst_n),
      .line_tx_idle(line_tx_idle),
      .line_tx_valid(line_tx_valid),
      .line_tx_ready(line_tx_ready),
      .line_tx_last(line_tx_last),
      .\u_tx_idle_sync.f_late (idle_late),
      .\u_ctrl_sync.f_late (ctrl_late),
      .\u_filter_sync.f_late (filter_late),
      .\u_ctrl_sync.ff (ctrl_ff),
      .\u_ctrl_sync.f_old (ctrl_old),
      .\u_filter_sync.ff (filter_ff),
      .reg_reset(reg_reset),
      .reg_rx_en(reg_rx_en),
      .reg_loopback(reg_loopback),
      .reg_speed_100(reg_speed_100),
      .reg_promiscuous(reg_promiscuous),
      .reg_all_multicast(reg_all_multicast),
      .reg_station_addr(reg_station_addr),
      .loopback(loopback),
      .speed_100(speed_100),
      .promiscuous(promiscuous),
      .all_multicast(all_multicast),
      .station_addr(station_addr),
      .\u_tx_fifo.f_stored (chosen_stored),
      .\u_tx_fifo.f_read (chosen_read),
      .\u_fifo_reset.line_up_ff (line_edge),
      .\u_fifo_reset.host_up_ff (host_edge),
      .\u_fifo_reset.line_rst_ff (line_rst_ff),
      .\u_fifo_reset.host_rst_ff (host_rst_ff),
      .\u_mm_to_stream.words_left_cnt (words_left_cnt),
      .\u_mm_to_stream.wr_en_q (tx_wr_en_q),
      .\u_mm_to_stream.wr_last_q (tx_wr_last_q),
      .\u_tx_fifo.f_lost (fifo_lost),
      .\u_tx_fifo.f_wr_open (fifo_wr_open),
      .\u_tx_fifo.f_open (fifo_open),
      .\u_tx_fifo.f_first (fifo_first),
      .\u_tx_fifo.f_open_chosen (fifo_open_chosen),
      .\u_tx_fifo.f_left (fifo_left),
      .\u_tx_fifo.f_read_ff (fifo_read_ff),
      .\u_tx_fifo.f_same_q (fifo_same_q),
      .\u_tx_fifo.f_read_seen (fifo_read_seen),
      .tx_word_valid(tx_word_valid),
      .tx_word_ready(tx_word_ready),
      .tx_rd_data(tx_rd_data),
      .\u_splitter.held (split_held),
      .\u_splitter.remaining (split_left),
      .\u_line.f_open (line_open),
      .\u_line.f_open_q (line_open_q),
      .\u_tx_idle_sync.ff (idle_ff),
      .line_tx_idle_sync(line_tx_idle_sync),
      .tx_drained_q(tx_drained_q)
`endif
  );

  (* gclk *) logic f_gclk;
  logic f_init = 1'b1;
  logic f_clk_q;
  logic f_idle_q;
  logic f_fresh;  // Changed this clk
  logic f_fresh_q;

  initial assume (!rst_n && !hrst_n);

  // Delay below one clk
  assign f_fresh = (line_tx_idle != f_idle_q) || (f_fresh_q && !(clk && !f_clk_q));

  always_ff @(posedge f_gclk) begin
    f_init <= 1'b0;
    f_clk_q <= clk;
    f_idle_q <= line_tx_idle;
    f_fresh_q <= !f_init && f_fresh;
  end

  always_comb if (f_init || !f_fresh) assume (!idle_late);

  // Settings change in reset
  logic [51:0] f_reg_set;
  logic [51:0] f_line_set;
  logic [51:0] f_ff_set;
  logic [51:0] f_reg_set_q;
  logic f_rx_en_q;
  logic f_hclk_q;
  logic f_hclk_rose;
  logic f_ctrl_fresh;  // Changed this hclk
  logic f_ctrl_fresh_q;
  logic f_filter_fresh;
  logic f_filter_fresh_q;

  assign f_reg_set = {
    reg_loopback, reg_speed_100, reg_promiscuous, reg_all_multicast, reg_station_addr
  };
  assign f_line_set = {loopback, speed_100, promiscuous, all_multicast, station_addr};
  assign f_ff_set = {ctrl_ff[1:0], filter_ff};
  assign f_hclk_rose = hclk && !f_hclk_q;
  assign f_ctrl_fresh = ({reg_rx_en, f_reg_set[51:50]} != {f_rx_en_q, f_reg_set_q[51:50]}) ||
      (f_ctrl_fresh_q && !f_hclk_rose);
  assign f_filter_fresh = (f_reg_set[49:0] != f_reg_set_q[49:0]) ||
      (f_filter_fresh_q && !f_hclk_rose);

  always_ff @(posedge f_gclk) begin
    f_hclk_q <= hclk;
    f_rx_en_q <= reg_rx_en;
    f_reg_set_q <= f_reg_set;
    f_ctrl_fresh_q <= !f_init && f_ctrl_fresh;
    f_filter_fresh_q <= !f_init && f_filter_fresh;
  end

  always_comb begin
    if (f_init || !f_ctrl_fresh) assume (ctrl_late == '0);
    if (f_init || !f_filter_fresh) assume (filter_late == '0);
  end

  // Software rule
  always_comb begin
    if (wen && !reg_reset) begin
      if (addr == CtrlAddr && strobe[0] && !wdata[6]) begin
        assume (wdata[1:0] == {reg_loopback, reg_speed_100});
        assume (wdata[5:4] == {reg_promiscuous, reg_all_multicast});
      end
      assume (addr != StationLowAddr && addr != StationHighAddr);
    end
  end

  // Line sees them steady
  always_ff @(posedge f_gclk) begin
    if (!f_init && $past(line_rst_n) && line_rst_n) assert ($stable(f_line_set));
  end

  // Resets fall together
  logic f_any_up;
  logic f_line_held = 1'b0;
  logic f_host_held = 1'b0;

  assign f_any_up = line_rst_n || host_rst_n;

  always_ff @(posedge clk, posedge f_any_up) begin
    if (f_any_up) f_line_held <= 1'b0;
    else f_line_held <= 1'b1;
  end

  always_ff @(posedge hclk, posedge f_any_up) begin
    if (f_any_up) f_host_held <= 1'b0;
    else f_host_held <= 1'b1;
  end

  always_ff @(posedge f_gclk) begin
    if (f_init) assert (!f_any_up);
    if (!f_init && $fell(line_rst_n)) assert (!host_rst_n);
    if (!f_init && $fell(host_rst_n)) assert (!line_rst_n);
  end

  // Both held before release
  always_ff @(posedge f_any_up) assert (f_line_held && f_host_held);

  // Chosen frame left
  logic f_last_sent;
  logic f_gone;

  always_ff @(posedge clk) begin
    if (!line_rst_n) begin
      f_last_sent <= 1'b0;
      f_gone <= 1'b0;
    end else begin
      if (chosen_read && line_tx_valid && line_tx_ready && line_tx_last) f_last_sent <= 1'b1;
      if (f_last_sent && !phy_tx_en) f_gone <= 1'b1;
    end
  end

  // Idle means all sent
  always_ff @(posedge hclk) begin
    if (host_rst_n && ren && addr == StatusAddr && rdata[2]) assert (!chosen_stored || f_gone);
  end

`ifndef LATE_IDLE
  // Induction helpers
  logic f_live;
  logic f_taken;  // Last word at splitter
  logic [10:0] f_unsplit;
  logic f_on_way;

  assign f_live = f_any_up || (f_line_held && f_host_held);
  assign f_unsplit = split_left - 11'(split_held);
  assign f_on_way = chosen_stored && !f_gone;

  always_ff @(posedge clk) begin
    if (!line_rst_n) f_taken <= 1'b0;
    else if (chosen_read && tx_word_valid && tx_word_ready) f_taken <= 1'b1;
  end

  always_comb begin
    // Edges since pins rose
    if (line_rst_ff) assert (line_edge);
    if (host_rst_ff) assert (host_edge);
    if (!f_any_up && line_edge) assert (f_line_held);
    if (!f_any_up && host_edge) assert (f_host_held);

    // Settings across the clocks
    if (host_edge) assert (hrst_n && !reg_reset);
    if (host_edge) assert (f_reg_set == f_reg_set_q && !f_filter_fresh);
    if (host_edge && f_ctrl_fresh) assert (ctrl_old[1:0] == f_reg_set[51:50]);
    if (line_rst_ff) assert (host_edge && f_ff_set == f_reg_set);
    if (line_rst_n) assert (line_rst_ff && f_line_set == f_reg_set);

    // Start state after reset
    if (f_line_held || (f_live && !line_rst_n)) begin
      assert (!fifo_open && !fifo_first && !fifo_open_chosen && fifo_left == '0 && !chosen_read);
      assert (!tx_word_valid && split_held == '0 && split_left == '0 && !line_open && !line_open_q);
      assert (!line_tx_idle && !f_last_sent && !f_gone && !f_taken);
    end
    if (f_host_held || (f_live && !host_rst_n)) begin
      assert (words_left_cnt == '0 && !tx_wr_en_q && !tx_wr_last_q);
      assert (!fifo_lost && !fifo_wr_open && !chosen_stored && !fifo_read_seen);
      assert (!fifo_read_ff && !fifo_same_q && !idle_ff && !line_tx_idle_sync);
    end

    if (f_live) begin
      // Frame being written
      if (tx_wr_last_q) assert (tx_wr_en_q && words_left_cnt == '0);
      if (tx_wr_last_q || (words_left_cnt != '0 && !tx_wr_en_q)) assert (fifo_wr_open || fifo_lost);
      assert (!(fifo_wr_open && fifo_lost));

      // Words and bytes left
      assert (split_held <= 3'd4 && split_left >= 11'(split_held));
      if (fifo_open) assert (fifo_left != '0 && fifo_left <= 11'd1518);
      if (tx_word_valid && fifo_first) begin
        assert (fifo_open && f_unsplit == '0 && fifo_left == tx_rd_data[10:0]);
      end else if (tx_word_valid) begin
        if (fifo_open) assert (split_left == 11'(split_held) + 11'd4 + fifo_left);
        else assert (f_unsplit != '0 && f_unsplit <= 11'd4);
      end else begin
        assert (f_unsplit == (fifo_open ? fifo_left : '0));
      end
      if (split_held != 3'd4 && split_held != '0 && f_unsplit != '0) assert (line_open);

      // Chosen frame in order
      if (chosen_read) assert (!(fifo_open && fifo_open_chosen));
      if (chosen_read && !f_taken) assert (tx_word_valid && !fifo_open && !fifo_first);
      if (f_taken) assert (chosen_read);
      if (f_taken && !f_last_sent) assert (split_held != '0 && f_unsplit == '0);
      if (f_last_sent) assert (f_taken);
      if (f_gone) assert (f_last_sent);
      if (fifo_same_q || fifo_read_ff || fifo_read_seen) assert (chosen_read);
      if (fifo_read_seen) assert (fifo_read_ff);

      // Idle low until gone
      if (fifo_open || (chosen_read && !f_last_sent)) assert (!line_tx_idle);
      if (chosen_read && !f_gone) assert (!line_tx_idle && !f_fresh);
      if (fifo_read_ff && !f_gone) assert (!idle_ff);
      if (fifo_read_seen && !f_gone) assert (!idle_ff);
      if (tx_drained_q && chosen_stored) assert (fifo_read_seen);
      if (tx_drained_q && f_on_way) assert (!line_tx_idle_sync);
    end
  end

`endif

  // Interesting cases
  logic f_soft = 1'b0;

  always_ff @(posedge hclk) begin
    if (wen && addr == CtrlAddr && strobe[0] && wdata[6]) f_soft <= 1'b1;
    if (host_rst_n && ren && addr == StatusAddr) begin
      cover (rdata[2] && chosen_stored);
      cover (!rdata[2] && chosen_stored && f_gone);
      cover (rdata[2] && chosen_stored && f_soft);
    end
  end

endmodule

`default_nettype wire
