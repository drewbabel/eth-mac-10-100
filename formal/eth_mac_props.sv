`default_nettype none

module eth_mac_props (
    input wire clk,
    input wire rst_n,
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
  localparam logic [31:0] FlagsAddr = 32'h08;
  localparam logic [31:0] ClearAddr = 32'h10;
  localparam logic [31:0] TxLenAddr = 32'h14;
  localparam logic [31:0] TxDataAddr = 32'h18;
  localparam logic [31:0] RxDataAddr = 32'h1C;
  localparam logic [31:0] RxSkipAddr = 32'h20;
  localparam logic [31:0] StationLowAddr = 32'h2C;
  localparam logic [31:0] StationHighAddr = 32'h30;
  localparam int MaxLenBytes = 1518;
  localparam int MinLenBytes = 60;
  localparam int MaxFrameWords = 381;  // Length word first
  localparam int MinEventClks = 26;
  localparam int LenBits = 11;
  localparam int PulseClks = 3;  // Through pulse_sync
  localparam int SettleClks = 8;

  logic [31:0] rdata;
  logic error;
  logic request_stall;
  logic rx_trigger;
  logic irq_rx_done;
  logic irq_tx_done;
  logic irq_drop;
  logic phy_tx_en;
  logic [1:0] phy_txd;

  // Ports of the stubs
  logic bus_up;
  logic line_up;
  logic line_speed_100;
  logic line_loopback;
  logic line_tx_valid;
  logic line_tx_ready;
  logic [7:0] line_tx_data;
  logic line_tx_last;
  logic [7:0] line_rx_data;
  logic line_rx_valid;
  logic line_rx_last;
  logic line_rx_bad;
  logic line_tx_en;
  logic [1:0] line_txd;
  logic line_crs_dv;
  logic [1:0] line_rxd;

  logic tx_wr_up;
  logic tx_wr_en;
  logic [31:0] tx_wr_data;
  logic tx_wr_last;
  logic tx_wr_bad;
  logic tx_full;
  logic tx_fits;
  logic tx_drained;
  logic tx_rd_up;
  logic tx_rd_en;
  logic [31:0] tx_rd_data;
  logic tx_empty;

  logic rx_wr_up;
  logic rx_wr_en;
  logic [31:0] rx_wr_data;
  logic rx_wr_last;
  logic rx_wr_bad;
  logic [LenBits-1:0] rx_wr_len;
  logic rx_count_frame;
  logic rx_drop_full;
  logic rx_drop_bad;
  logic rx_rd_up;
  logic rx_rd_en;
  logic [31:0] rx_rd_data;
  logic rx_rd_last;
  logic rx_empty;

  logic set_tx_err;
  logic set_tx_ovf;
  logic set_rx_done;
  logic set_tx_done;
  logic set_rx_full;
  logic set_rx_bad;

  logic filter_reject;
  logic [47:0] filter_station_addr;
  logic filter_all_multicast;
  logic filter_promiscuous;

  // For induction helpers only
  logic reg_reset;
  logic stub_open;
  logic [LenBits-1:0] stub_left;
  logic stub_rx_open;
  logic [LenBits-1:0] stub_rx_left;
  logic [11:0] stub_byte_cnt;
  logic [5:0] stub_end_cnt;
  logic [5:0] stub_low_cnt;
  logic [8:0] words_left_cnt;
  logic [2:0] split_held;
  logic [LenBits-1:0] split_left;
  logic [31:0] split_word;
  logic [1:0] pack_lane;
  logic [31:0] pack_word;
  logic [LenBits-1:0] pack_cnt;
  logic tx_word_valid;
  logic reg_speed_100;
  logic reg_loopback;
  logic reg_rx_en;
  logic rx_trigger_en;
  logic reg_all_multicast;
  logic reg_promiscuous;
  logic [47:0] reg_station_addr;
  logic rx_en;
  logic rx_word_valid;
  logic rx_word_reject;
  logic rx_words_open;
  logic rx_en_q;
  logic rx_rd_valid;
  logic rx_in_frame;
  logic rx_skipping;

  eth_mac dut (
      .clk(clk),
      .rst_n(rst_n),
      .hclk(clk),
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
      .\u_fifo_reset.hrst_n (bus_up),
      .\u_line.rst_n (line_up),
      .\u_line.speed_100 (line_speed_100),
      .\u_line.loopback (line_loopback),
      .\u_line.tx_valid (line_tx_valid),
      .\u_line.tx_ready (line_tx_ready),
      .\u_line.tx_data (line_tx_data),
      .\u_line.tx_last (line_tx_last),
      .\u_line.rx_data (line_rx_data),
      .\u_line.rx_valid (line_rx_valid),
      .\u_line.rx_last (line_rx_last),
      .\u_line.rx_bad (line_rx_bad),
      .\u_line.phy_tx_en (line_tx_en),
      .\u_line.phy_txd (line_txd),
      .\u_line.phy_crs_dv (line_crs_dv),
      .\u_line.phy_rxd (line_rxd),
      .\u_tx_fifo.wr_rst_n (tx_wr_up),
      .\u_tx_fifo.wr_en (tx_wr_en),
      .\u_tx_fifo.wr_data (tx_wr_data),
      .\u_tx_fifo.wr_last (tx_wr_last),
      .\u_tx_fifo.wr_bad (tx_wr_bad),
      .\u_tx_fifo.full (tx_full),
      .\u_tx_fifo.tx_fits (tx_fits),
      .\u_tx_fifo.tx_drained (tx_drained),
      .\u_tx_fifo.rd_rst_n (tx_rd_up),
      .\u_tx_fifo.rd_en (tx_rd_en),
      .\u_tx_fifo.rd_data (tx_rd_data),
      .\u_tx_fifo.empty (tx_empty),
      .\u_rx_fifo.wr_rst_n (rx_wr_up),
      .\u_rx_fifo.wr_en (rx_wr_en),
      .\u_rx_fifo.wr_data (rx_wr_data),
      .\u_rx_fifo.wr_last (rx_wr_last),
      .\u_rx_fifo.wr_bad (rx_wr_bad),
      .\u_rx_fifo.wr_len (rx_wr_len),
      .\u_rx_fifo.count_frame (rx_count_frame),
      .\u_rx_fifo.drop_full (rx_drop_full),
      .\u_rx_fifo.drop_bad (rx_drop_bad),
      .\u_rx_fifo.rd_rst_n (rx_rd_up),
      .\u_rx_fifo.rd_en (rx_rd_en),
      .\u_rx_fifo.rd_data (rx_rd_data),
      .\u_rx_fifo.rd_last (rx_rd_last),
      .\u_rx_fifo.empty (rx_empty),
      .\u_regs.set_tx_err (set_tx_err),
      .\u_regs.set_tx_ovf (set_tx_ovf),
      .\u_regs.set_rx_done (set_rx_done),
      .\u_regs.set_tx_done (set_tx_done),
      .\u_regs.set_rx_full (set_rx_full),
      .\u_regs.set_rx_bad (set_rx_bad),
      .\u_addr_filter.reject (filter_reject),
      .\u_addr_filter.station_addr (filter_station_addr),
      .\u_addr_filter.all_multicast (filter_all_multicast),
      .\u_addr_filter.promiscuous (filter_promiscuous),
      .\u_tx_fifo.f_open (stub_open),
      .\u_tx_fifo.f_left (stub_left),
      .\u_rx_fifo.f_open (stub_rx_open),
      .\u_rx_fifo.f_left (stub_rx_left),
      .\u_line.f_cnt (stub_byte_cnt),
      .\u_line.f_end_cnt (stub_end_cnt),
      .\u_line.f_low_cnt (stub_low_cnt),
      .\u_mm_to_stream.words_left_cnt (words_left_cnt),
      .\u_splitter.held (split_held),
      .\u_splitter.remaining (split_left),
      .\u_splitter.word_q (split_word),
      .\u_packer.lane (pack_lane),
      .\u_packer.word_acc (pack_word),
      .\u_packer.byte_cnt (pack_cnt),
      .tx_word_valid(tx_word_valid),
      .reg_reset(reg_reset),
      .reg_speed_100(reg_speed_100),
      .reg_loopback(reg_loopback),
      .reg_rx_en(reg_rx_en),
      .rx_trigger_en(rx_trigger_en),
      .reg_all_multicast(reg_all_multicast),
      .reg_promiscuous(reg_promiscuous),
      .reg_station_addr(reg_station_addr),
      .rx_en(rx_en),
      .rx_word_valid(rx_word_valid),
      .rx_word_reject(rx_word_reject),
      .rx_words_open(rx_words_open),
      .rx_en_q(rx_en_q),
      .rx_rd_valid(rx_rd_valid),
      .rx_in_frame(rx_in_frame),
      .rx_skipping(rx_skipping)
`endif
  );

  logic f_past_valid = 1'b0;

  initial assume (!rst_n && !hrst_n);
  always_ff @(posedge clk) f_past_valid <= 1'b1;

  // Resets
  logic [3:0] f_calm_cnt;

  always_ff @(posedge clk) begin
    if (!rst_n || !bus_up) f_calm_cnt <= '0;
    else if (f_calm_cnt != '1) f_calm_cnt <= f_calm_cnt + 1'b1;
  end

  always_comb begin
    if (f_past_valid) begin
      assert (tx_rd_up == line_up && rx_wr_up == line_up && rx_rd_up == tx_wr_up);
      if (!rst_n || !bus_up) assert (!line_up && !tx_wr_up);
      else if (f_calm_cnt >= 4'(SettleClks)) assert (line_up && tx_wr_up);
      assert (!error && !request_stall);
      assert (phy_tx_en == line_tx_en && phy_txd == line_txd);
      assert (line_crs_dv == phy_crs_dv && line_rxd == phy_rxd);
    end
  end

  // Settings reach the line
  logic [6:0] f_ctrl;
  logic [6:0] f_ctrl_mid;
  logic [6:0] f_ctrl_line;
  logic [47:0] f_station;
  logic [47:0] f_station_mid;
  logic [47:0] f_station_line;
  logic f_rx_en;

  assign f_rx_en = f_ctrl_line[2];

  always_ff @(posedge clk) begin
    if (!hrst_n) begin
      f_ctrl <= '0;
      f_station <= '0;
    end else if (wen) begin
      if (addr == CtrlAddr && strobe[0]) f_ctrl <= wdata[6:0];
      if (addr == StationLowAddr && strobe == '1) f_station[31:0] <= wdata;
      if (addr == StationHighAddr && strobe == '1) f_station[47:32] <= wdata[15:0];
    end
    if (!rst_n) begin
      {f_ctrl_line, f_ctrl_mid} <= '0;
      {f_station_line, f_station_mid} <= '0;
    end else begin
      {f_ctrl_line, f_ctrl_mid} <= {f_ctrl_mid, f_ctrl};
      {f_station_line, f_station_mid} <= {f_station_mid, f_station};
    end
  end

  always_comb begin
    if (f_past_valid) begin
      assert (bus_up == (hrst_n && !f_ctrl[6]));
      assert (line_speed_100 == f_ctrl_line[0] && line_loopback == f_ctrl_line[1]);
      assert (filter_all_multicast == f_ctrl_line[4] && filter_promiscuous == f_ctrl_line[5]);
      assert (filter_station_addr == f_station_line);

      // Induction helpers
      assert (reg_speed_100 == f_ctrl[0] && reg_loopback == f_ctrl[1] && reg_rx_en == f_ctrl[2]);
      assert (rx_trigger_en == f_ctrl[3] && reg_reset == f_ctrl[6]);
      assert (reg_all_multicast == f_ctrl[4] && reg_promiscuous == f_ctrl[5]);
      assert (reg_station_addr == f_station && rx_en == f_rx_en);
    end
  end

  // Software reset hides status
  logic f_ctrl_read;

  assign f_ctrl_read = ren && addr == CtrlAddr;

  always_comb begin
    if (f_past_valid && hrst_n) begin
      if (f_ctrl_read) assert (rdata == 32'(f_ctrl));
      if (f_ctrl[6]) begin
        assert (!rx_trigger);
        if (ren && (addr == StatusAddr || addr == RxDataAddr)) assert (rdata == '0);
      end
    end
  end

  // Bus writes to FIFO
  logic f_write_len;
  logic f_write_data;
  logic f_len_ok;
  logic f_cut;
  logic f_tx_due;
  logic f_tx_due_last;
  logic [31:0] f_tx_due_data;
  logic [LenBits-1:0] f_tx_left;  // Bytes still to write

  assign f_write_len = wen && addr == TxLenAddr && strobe == '1;
  assign f_write_data = wen && addr == TxDataAddr && strobe == '1;
  assign f_len_ok = wdata != '0 && wdata <= MaxLenBytes;
  assign f_cut = f_write_len && f_tx_left != '0;

  always_ff @(posedge clk) begin
    f_tx_due_data <= wdata;
    if (!tx_wr_up) begin
      f_tx_left <= '0;
      f_tx_due <= 1'b0;
      f_tx_due_last <= 1'b0;
    end else begin
      f_tx_due <= (f_write_len && f_len_ok) || (f_write_data && f_tx_left != '0);
      f_tx_due_last <= f_write_data && f_tx_left != '0 && f_tx_left <= LenBits'(4);
      if (f_write_len) f_tx_left <= f_len_ok ? wdata[LenBits-1:0] : '0;
      else if (f_write_data) begin
        f_tx_left <= (f_tx_left <= LenBits'(4)) ? '0 : f_tx_left - LenBits'(4);
      end
    end
  end

  always_comb begin
    if (f_past_valid && tx_wr_up) begin
      assert (tx_wr_en == (f_tx_due || f_cut));
      assert (tx_wr_bad == f_cut);
      if (tx_wr_en) assert (tx_wr_last == (f_tx_due_last || f_cut));
      if (f_tx_due) assert (tx_wr_data == f_tx_due_data);
      assert (words_left_cnt == 9'((13'(f_tx_left) + 13'd3) >> 2));
      assert (f_tx_left <= LenBits'(MaxLenBytes));
      assert (set_tx_ovf == (tx_full && tx_wr_en));
      assert (set_tx_err ==
          (f_cut || (f_write_len && !f_len_ok) || (f_write_data && f_tx_left == '0)));
    end
  end

  // FIFO words to line
  (* anyconst *) logic [2:0] f_num;  // Any popped word
  logic f_popped;
  logic [2:0] f_word_num;
  logic [LenBits-1:0] f_left_q;
  logic [LenBits-1:0] f_left;  // Frame bytes not popped
  logic [2:0] f_bytes_q;
  logic [2:0] f_bytes;  // In newest word
  logic [4:0] f_in_q;
  logic [4:0] f_in_cnt;
  logic [4:0] f_out_cnt;
  logic [4:0] f_flight;
  logic f_have;
  logic [31:0] f_word;
  logic [2:0] f_word_bytes;
  logic f_word_end;
  logic [4:0] f_word_start;
  logic [4:0] f_lane;
  logic [1:0] f_wait_cnt;

  always_comb begin
    f_bytes = f_bytes_q;
    f_left  = f_left_q;
    if (f_popped) begin
      f_bytes = (f_left_q > LenBits'(4)) ? 3'd4 : f_left_q[2:0];
      f_left  = (f_left_q == '0) ? tx_rd_data[LenBits-1:0] : f_left_q - LenBits'(f_bytes);
    end
  end

  assign f_in_cnt = f_popped ? f_in_q + 5'(f_bytes) : f_in_q;
  assign f_flight = f_in_cnt - f_out_cnt;
  assign f_lane = f_out_cnt - f_word_start;

  always_ff @(posedge clk) begin
    if (!line_up) begin
      f_popped <= 1'b0;
      f_word_num <= '0;
      f_left_q <= '0;
      f_bytes_q <= '0;
      f_in_q <= '0;
      f_out_cnt <= '0;
      f_have <= 1'b0;
      f_wait_cnt <= '0;
    end else begin
      f_popped <= tx_rd_en && !tx_empty;
      f_left_q <= f_left;
      f_bytes_q <= f_bytes;
      f_in_q <= f_in_cnt;
      f_wait_cnt <= (f_flight != '0 && !line_tx_valid) ? f_wait_cnt + 1'b1 : '0;
      if (line_tx_valid && line_tx_ready) begin
        f_out_cnt <= f_out_cnt + 1'b1;
        if (f_lane == 5'(f_word_bytes) - 1'b1) f_have <= 1'b0;
      end
      if (f_popped) begin
        f_word_num <= f_word_num + 1'b1;
        if (f_word_num == f_num && f_bytes != '0) begin
          f_have <= 1'b1;
          f_word <= tx_rd_data;
          f_word_bytes <= f_bytes;
          f_word_end <= f_left == '0;
          f_word_start <= f_in_q;
        end
      end
    end
  end

  always_comb begin
    if (f_past_valid && line_up) begin
      if (line_tx_valid) assert (f_flight != '0);
      if (line_tx_valid && f_have && f_lane < 5'(f_word_bytes)) begin
        assert (line_tx_data == f_word[8*f_lane[1:0]+:8]);
        assert (line_tx_last == (f_word_end && f_lane == 5'(f_word_bytes) - 1'b1));
      end
      assert (f_flight <= 5'd8);
      assert (f_wait_cnt < 2'd3);
      if (!tx_empty && f_flight == '0 && !f_popped) assert (tx_rd_en);

      // Induction helpers
      assert (stub_open == (f_left != '0) && (!stub_open || stub_left == f_left));
      assert (f_left <= LenBits'(MaxLenBytes));
      assert (split_held <= 3'd4 && f_bytes <= 3'd4);
      if (f_bytes != '0 && f_left != '0) assert (f_bytes == 3'd4);
      if (f_popped) assert (tx_word_valid);
      assert (f_flight == 5'(split_held) + (tx_word_valid ? 5'(f_bytes) : 5'd0));
      if (tx_word_valid && f_bytes == '0) begin
        assert (split_left == LenBits'(split_held) && f_left == tx_rd_data[LenBits-1:0]);
      end else begin
        assert (split_left == f_left + LenBits'(f_flight));
      end
      if (f_have) begin
        if (tx_word_valid && !f_popped && f_word_num - 1'b1 == f_num) begin
          assert (f_word_start == f_in_cnt - 5'(f_bytes) && f_word_bytes == f_bytes);
          assert (f_word == tx_rd_data && f_word_end == (f_left == '0) && f_bytes != '0);
        end else begin
          assert (f_num == f_word_num - 3'(tx_word_valid && !f_popped) - 1'b1);
          assert (f_lane < 5'(f_word_bytes) && split_held == f_word_bytes - f_lane[2:0]);
          assert (f_word_bytes <= 3'd4 && f_word_end == (split_left == LenBits'(split_held)));
          assert (split_word == f_word >> {f_lane[1:0], 3'b000});
        end
      end
    end
  end

  // Bytes as rmii_phy_if needs
  logic f_line_open;
  logic [LenBits-1:0] f_line_cnt;
  logic [1:0] f_line_wait;

  always_ff @(posedge clk) begin
    if (!line_up) begin
      f_line_open <= 1'b0;
      f_line_cnt  <= '0;
      f_line_wait <= '0;
    end else begin
      f_line_wait <= (f_line_open && !line_tx_valid) ? f_line_wait + 1'b1 : '0;
      if (line_tx_valid && line_tx_ready) begin
        f_line_open <= !line_tx_last;
        f_line_cnt  <= line_tx_last ? '0 : f_line_cnt + 1'b1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && $past(line_up) && line_up && $past(line_tx_valid && !line_tx_ready)) begin
      assert (line_tx_valid && $stable({line_tx_data, line_tx_last}));
    end
  end

  always_comb begin
    if (f_past_valid && line_up) begin
      if (f_line_open) assert (f_line_wait < 2'd3);
      if (line_tx_valid && f_line_cnt == LenBits'(MaxLenBytes - 1)) assert (line_tx_last);

      // Induction helpers
      if (f_line_open) assert (f_line_wait == f_wait_cnt && split_left != '0);
      else assert (f_line_wait == '0 && f_line_cnt == '0);
      if (f_line_open) assert (f_line_cnt != '0);
      if (split_held != '0 || f_line_open) begin
        assert (12'(f_line_cnt) + 12'(split_left) <= 12'(MaxLenBytes));
      end
    end
  end

  // Line bytes to FIFO
  logic [1:0] f_rx_lane;
  logic [31:0] f_rx_word;
  logic [31:0] f_rx_word_next;
  logic [LenBits-1:0] f_rx_cnt;
  logic [LenBits-1:0] f_rx_len;
  logic f_rx_due;
  logic f_rx_due_last;
  logic f_rx_due_bad;
  logic f_rx_rejected;
  logic f_rx_open;
  logic f_rx_keep_q;
  logic f_rx_keep;

  assign f_rx_keep = f_rx_open ? f_rx_keep_q : f_rx_en;

  always_comb begin
    f_rx_word_next = (f_rx_lane == '0) ? '0 : f_rx_word;
    f_rx_word_next[8*f_rx_lane+:8] = line_rx_data;
  end

  always_ff @(posedge clk) begin
    if (!line_up) begin
      f_rx_lane <= '0;
      f_rx_cnt <= '0;
      f_rx_due <= 1'b0;
      f_rx_open <= 1'b0;
    end else begin
      f_rx_due <= line_rx_valid && (line_rx_last || f_rx_lane == '1);
      if (line_rx_valid) begin
        f_rx_word <= f_rx_word_next;
        f_rx_lane <= line_rx_last ? '0 : f_rx_lane + 1'b1;
        f_rx_cnt <= line_rx_last ? '0 : f_rx_cnt + 1'b1;
        f_rx_len <= f_rx_cnt + 1'b1;
        f_rx_due_last <= line_rx_last;
        f_rx_due_bad <= line_rx_bad || filter_reject;
        f_rx_rejected <= filter_reject;
      end
      if (f_rx_due) begin
        f_rx_open   <= !f_rx_due_last;
        f_rx_keep_q <= f_rx_keep;
      end
    end
  end

  always_comb begin
    if (f_past_valid && line_up) begin
      assert (rx_wr_en == (f_rx_due && f_rx_keep));
      if (f_rx_due) begin
        assert (rx_wr_data == f_rx_word && rx_wr_last == f_rx_due_last);
        if (rx_wr_last) assert (rx_wr_bad == f_rx_due_bad && rx_wr_len == f_rx_len);
      end
      if (rx_wr_en && rx_wr_last && !rx_wr_bad) begin
        assert (rx_wr_len >= LenBits'(MinLenBytes) && rx_wr_len <= LenBits'(MaxLenBytes));
      end
      // Gap for length entry
      if (rx_count_frame) assert (!rx_wr_en);

      // Induction helpers
      assert (pack_lane == f_rx_lane && pack_cnt == f_rx_cnt);
      if (stub_byte_cnt != '1) assert (f_rx_cnt == stub_byte_cnt[LenBits-1:0]);
      if (f_rx_due && f_rx_due_last && !f_rx_due_bad) begin
        assert (f_rx_len >= LenBits'(MinLenBytes) && f_rx_len <= LenBits'(MaxLenBytes));
      end
      if (f_rx_lane != '0) assert (pack_word == f_rx_word);
      assert (rx_word_valid == f_rx_due && rx_words_open == f_rx_open);
      if (f_rx_due) assert (rx_word_reject == f_rx_rejected);
      if (f_rx_open) assert (rx_en_q == f_rx_keep_q);
    end
  end

  // FIFO words to bus
  logic f_rx_popped;
  logic f_trigger_ok;
  logic f_rx_held;
  logic f_rx_mid;
  logic f_rx_skip;
  logic f_skip_now;
  logic f_take;
  logic f_got_last_q;
  logic f_got_last;
  logic f_len_word;
  logic f_len_word_q;
  logic [8:0] f_skip_cnt;
  logic [31:0] f_got_q;
  logic [31:0] f_got;

  assign f_got = f_rx_popped ? rx_rd_data : f_got_q;
  assign f_got_last = f_rx_popped ? rx_rd_last : f_got_last_q;
  assign f_skip_now = f_rx_skip || (wen && addr == RxSkipAddr && strobe[0] && f_rx_mid);
  assign f_len_word = f_rx_held && !f_rx_mid;
  assign f_take = f_rx_held && (f_skip_now || (ren && addr == RxDataAddr));

  always_ff @(posedge clk) begin
    if (!rx_rd_up) begin
      f_rx_popped <= 1'b0;
      f_trigger_ok <= 1'b0;
      f_rx_held <= 1'b0;
      f_rx_mid <= 1'b0;
      f_rx_skip <= 1'b0;
      f_len_word_q <= 1'b0;
      f_skip_cnt <= '0;
    end else begin
      f_len_word_q <= f_len_word;
      f_skip_cnt <= (f_rx_skip && f_skip_now) ? f_skip_cnt + 1'b1 : '0;
      f_rx_popped <= rx_rd_en && !rx_empty;
      f_trigger_ok <= f_rx_held && !f_rx_skip && f_ctrl[3];
      f_got_q <= f_got;
      f_got_last_q <= f_got_last;
      f_rx_held <= (rx_rd_en && !rx_empty) || (f_rx_held && !f_take);
      if (f_take) f_rx_mid <= !f_got_last;
      f_rx_skip <= f_skip_now && !(f_take && f_got_last);
    end
  end

  always_comb begin
    if (f_past_valid && rx_rd_up) begin
      if (ren && addr == RxDataAddr) begin
        assert (rdata == ((f_rx_held && !f_rx_skip) ? f_got : '0));
      end
      if (ren && addr == StatusAddr) begin
        assert (rdata[1] == (f_rx_held && !f_rx_skip));
        assert (rdata[3] == f_rx_skip && rdata[31:4] == '0);
      end
      if (!rx_empty) assert (rx_rd_en == (!f_rx_held || f_take));
      if (rx_trigger) assert (f_trigger_ok);
      if (f_len_word) assert (f_got <= 32'(MaxLenBytes) && !f_got_last);
      if (f_len_word_q) assert (f_rx_held || f_rx_mid);

      // Every skip ends
      if (f_rx_skip) assert (f_rx_held && f_skip_cnt < 9'(MaxFrameWords));

      // Induction helpers
      assert (rx_rd_valid == f_rx_held && rx_in_frame == f_rx_mid && rx_skipping == f_rx_skip);
      if (f_rx_skip) assert (f_rx_mid);
      if (f_rx_mid && !f_rx_held) assert (!rx_rd_last);
      if (f_rx_held || f_rx_mid) assert (stub_rx_open == !rx_rd_last);
      if (!f_rx_held) assert (stub_rx_open == f_rx_mid);
      if (stub_rx_open) assert (stub_rx_left != '0 && stub_rx_left <= LenBits'(MaxLenBytes));
      if (f_rx_skip && stub_rx_open) begin
        assert (13'(stub_rx_left) + 13'(f_skip_cnt) * 4 <= 13'(MaxLenBytes));
      end else if (f_rx_skip) begin
        assert (13'(f_skip_cnt) * 4 < 13'(MaxLenBytes) + 13'd4);
      end
      if (f_rx_held) assert (rx_rd_data == f_got && rx_rd_last == f_got_last);
      if (f_rx_popped) assert (f_rx_held);
    end
  end

  // Skip stops with frame
  logic f_write_skip;
  logic f_skip_end;

  assign f_write_skip = wen && addr == RxSkipAddr && strobe[0];
  assign f_skip_end = rx_rd_up && rx_skipping && rx_rd_valid && rx_rd_last;

  always_ff @(posedge clk) begin
    if (f_past_valid && rx_rd_up) begin
      if ($past(f_skip_end)) assert (!rx_skipping && !rx_in_frame);
      if ($past(rx_rd_up && !rx_in_frame)) assert (!rx_skipping);
      cover ($past(f_skip_end && f_write_skip) && rx_rd_valid);
      cover ($past(f_write_skip) && $past(f_skip_end, 2) && rx_rd_valid && !rx_skipping);
    end
  end

  // Events to flags
  logic f_tx_en_q;
  logic [3:0] f_events;
  logic [3:0] f_flags;
  logic [PulseClks-1:0][3:0] f_events_q;

  assign f_flags = {set_rx_done, set_tx_done, set_rx_full, set_rx_bad};
  assign f_events = {
    rx_count_frame,
    f_tx_en_q && !phy_tx_en,
    rx_drop_full,
    rx_drop_bad && !f_rx_rejected
  };

  always_ff @(posedge clk) begin
    if (!line_up) begin
      f_tx_en_q <= 1'b0;
      f_events_q <= '0;
    end else begin
      f_tx_en_q <= phy_tx_en;
      f_events_q <= {f_events_q[PulseClks-2:0], f_events};
    end
  end

  always_comb if (f_past_valid && tx_wr_up && line_up) assert (f_flags == f_events_q[PulseClks-1]);

  // Space between line events
  logic [4:0] f_end_clks;
  logic [4:0] f_full_clks;  // Same kind only
  logic [4:0] f_bad_clks;
  logic [4:0] f_sent_clks;

  // Proven in rmii_rx_spacing
  always_comb if (line_rx_last) assume (stub_end_cnt >= 6'(MinEventClks));

  always_ff @(posedge clk) begin
    if (!line_up) begin
      f_end_clks  <= '1;
      f_full_clks <= '1;
      f_bad_clks  <= '1;
      f_sent_clks <= '1;
    end else begin
      if (rx_count_frame || rx_drop_full || rx_drop_bad) f_end_clks <= 5'd1;
      else if (f_end_clks != '1) f_end_clks <= f_end_clks + 1'b1;
      if (rx_drop_full) f_full_clks <= 5'd1;
      else if (f_full_clks != '1) f_full_clks <= f_full_clks + 1'b1;
      if (rx_drop_bad) f_bad_clks <= 5'd1;
      else if (f_bad_clks != '1) f_bad_clks <= f_bad_clks + 1'b1;
      if (f_events[2]) f_sent_clks <= 5'd1;
      else if (f_sent_clks != '1) f_sent_clks <= f_sent_clks + 1'b1;
    end
  end

  always_comb begin
    if (f_past_valid && line_up) begin
      if (rx_drop_full || rx_drop_bad) assert (f_end_clks >= 5'(MinEventClks - 1));
      if (rx_drop_full) assert (f_full_clks >= 5'(MinEventClks));
      if (rx_drop_bad) assert (f_bad_clks >= 5'(MinEventClks));
      if (rx_count_frame) assert (f_end_clks >= 5'(MinEventClks));
      if (f_events[2]) assert (f_sent_clks >= 5'(MinEventClks));

      // Induction helpers
      if (f_rx_due && f_rx_due_last) assert (stub_end_cnt == 6'd1);
      if (rx_count_frame) assert (stub_end_cnt == 6'd2 && f_end_clks >= 5'(MinEventClks));
      if (stub_end_cnt == 6'd1) assert (f_end_clks >= 5'(MinEventClks - 1));
      else assert (f_end_clks == '1 || 6'(f_end_clks) + 6'd2 >= stub_end_cnt);
      if (stub_end_cnt == 6'd1) begin
        assert (f_full_clks >= 5'(MinEventClks) && f_bad_clks >= 5'(MinEventClks));
      end else begin
        assert (f_full_clks == '1 || 6'(f_full_clks) + 6'd1 >= stub_end_cnt);
        assert (f_bad_clks == '1 || 6'(f_bad_clks) + 6'd1 >= stub_end_cnt);
      end
      if (phy_tx_en || f_tx_en_q) assert (f_sent_clks == '1);
      else assert (f_sent_clks == '1 || 6'(f_sent_clks) >= stub_low_cnt);
    end
  end

  // Event beats any write
  logic f_clear_all;

  assign f_clear_all = wen && addr == ClearAddr && strobe[0] && wdata[5:0] == '1;

  always_ff @(posedge clk) begin
    if (f_past_valid && $past(hrst_n && bus_up)) begin
      if ($past(set_rx_done)) assert (irq_rx_done);
      if ($past(set_tx_done)) assert (irq_tx_done);
      if ($past(set_rx_full || set_rx_bad || set_tx_ovf || set_tx_err)) assert (irq_drop);
      cover ($past(set_rx_done && f_clear_all && !irq_rx_done) && irq_rx_done);
      cover ($past(set_tx_done && f_clear_all && !irq_tx_done) && irq_tx_done);
      cover ($past(set_rx_full && f_clear_all && !irq_drop) && irq_drop);
      cover ($past(set_rx_bad && f_clear_all && !irq_drop) && irq_drop);
      cover ($past(set_tx_ovf && f_clear_all && !irq_drop) && irq_drop);
    end
  end

  // Interrupt pins show flags
  always_comb begin
    if (f_past_valid && ren && addr == FlagsAddr) begin
      assert (irq_rx_done == rdata[2] && irq_tx_done == rdata[3]);
      if (irq_drop) assert (rdata[1:0] != '0 || rdata[5:4] != '0);
      if (rdata[0] || rdata[5:4] != '0) assert (irq_drop);
      if (rdata[1] && !(tx_wr_en && tx_full)) assert (irq_drop);
      if (tx_wr_en && tx_full && tx_wr_up) assert (rdata[1]);
    end
  end

  // Transmit status
  logic f_quiet;
  logic f_open_q;
  logic f_drained_q;
  logic [PulseClks-1:0] f_quiet_q;
  logic [2:0] f_quiet_cnt;

  assign f_quiet = tx_empty && f_flight == '0 && !f_popped && !phy_tx_en;

  always_ff @(posedge clk) begin
    f_open_q <= tx_wr_up;
    f_drained_q <= tx_drained;
    f_quiet_q <= line_up ? {f_quiet_q[PulseClks-2:0], f_quiet} : '0;
    if (!line_up || !f_quiet) f_quiet_cnt <= '0;
    else if (f_quiet_cnt != '1) f_quiet_cnt <= f_quiet_cnt + 1'b1;
  end

  always_comb begin
    if (f_past_valid && tx_wr_up && ren && addr == StatusAddr) begin
      assert (rdata[0] == (tx_fits && f_open_q));
      if (rdata[2]) begin
        assert (f_tx_left == '0 && tx_drained && f_drained_q && f_quiet_q[PulseClks-1]);
      end
      if (f_tx_left == '0 && tx_drained && f_drained_q && f_quiet_cnt == '1) assert (rdata[2]);
    end
  end

  // Interesting cases
  logic f_was_up = 1'b0;
  logic f_was_reset = 1'b0;
  logic f_skipped = 1'b0;
  logic f_sent = 1'b0;

  always_ff @(posedge clk) begin
    if (line_up) f_was_up <= 1'b1;
    if (f_was_up && !line_up) f_was_reset <= 1'b1;
    if (f_rx_skip && f_take && f_got_last) f_skipped <= 1'b1;
    if (line_tx_valid && line_tx_ready && line_tx_last) f_sent <= 1'b1;
    if (f_past_valid && line_up && tx_wr_up) begin
      cover (f_have && f_lane == 5'd1 && f_word_end && f_word_bytes == 3'd2 && line_tx_valid);
      cover (f_sent && line_tx_valid && f_was_reset);
      cover (f_cut && f_tx_due);
      cover (rx_wr_en && rx_wr_last && rx_wr_bad && !line_rx_bad && f_rx_rejected);
      cover (rx_wr_en && rx_wr_last && !rx_wr_bad && rx_wr_len == LenBits'(MinLenBytes));
      cover (f_rx_due && f_rx_open && f_rx_keep && !f_rx_en);
      cover (rx_drop_bad && f_rx_rejected);
      cover (set_rx_full && set_tx_done);
      cover (set_rx_bad);
      cover (f_skipped && f_take && !f_rx_skip && f_got != '0);
      cover (ren && addr == StatusAddr && rdata[2] && f_sent);
      cover (rx_trigger && irq_rx_done);
      cover (ren && addr == StatusAddr && rdata[3]);
    end
    if (f_past_valid) cover (f_ctrl_read && f_ctrl[6] && f_was_up);
  end

endmodule

`default_nettype wire
