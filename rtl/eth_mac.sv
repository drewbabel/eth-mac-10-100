`default_nettype none

module eth_mac #(
    parameter int FIFO_DEPTH = 2048
) (
    input wire clk,
    input wire rst_n,

    input wire hclk,
    input wire hrst_n,

    input wire wen,
    input wire ren,
    input wire [31:0] addr,
    input wire [31:0] wdata,
    input wire [3:0] strobe,
    output logic [31:0] rdata,
    output logic error,
    output logic request_stall,

    output logic rx_trigger,

    // High until software clears
    output logic irq_rx_done,
    output logic irq_tx_done,
    output logic irq_drop,

    output logic phy_tx_en,
    output logic [1:0] phy_txd,
    input wire phy_crs_dv,
    input wire [1:0] phy_rxd
);

  localparam int MinFifoBytes = 1524;  // Full frame and length

`ifndef QUARTUS
  if (FIFO_DEPTH < MinFifoBytes) begin : g_depth_check
    $error("FIFO_DEPTH has to hold a full-size frame and its length word");
  end
`endif

  logic bus_rst_n;
  logic line_rst_n;
  logic host_up;
  logic host_rst_n;

  logic write_tx_len;
  logic write_tx_data;
  logic set_tx_err;
  logic set_tx_ovf;
  logic set_rx_done;
  logic set_tx_done;
  logic set_rx_full;
  logic set_rx_bad;
  logic phy_tx_en_q;
  logic finish_tx_frame;

  logic tx_wr_en;
  logic [31:0] tx_wr_data;
  logic tx_wr_last;
  logic tx_wr_bad;
  logic tx_full;
  logic tx_fits;
  logic tx_open;
  logic tx_frame_open;
  logic tx_drained;
  logic tx_drained_q;
  logic line_tx_idle;
  logic line_tx_idle_sync;
  logic tx_idle;
  logic tx_empty;
  logic tx_rd_en;
  logic [31:0] tx_rd_data;
  logic tx_word_valid;
  logic tx_word_ready;

  logic line_tx_valid;
  logic line_tx_ready;
  logic [7:0] line_tx_data;
  logic line_tx_last;
  logic [7:0] line_rx_data;
  logic line_rx_valid;
  logic line_rx_last;
  logic line_rx_bad;

  logic rx_word_valid;
  logic [31:0] rx_word_data;
  logic rx_word_last;
  logic rx_word_bad;
  logic rx_reject;
  logic rx_word_reject;
  logic [10:0] rx_frame_len;
  logic rx_words_open;
  logic rx_en_q;
  logic store_rx_frame;
  logic count_rx_frame;
  logic drop_rx_full;
  logic drop_rx_bad;

  logic rx_empty;
  logic rx_rd_en;
  logic [31:0] rx_rd_data;
  logic rx_rd_last;
  logic rx_rd_valid;
  logic rx_valid;
  logic rx_in_frame;
  logic read_rx_data;
  logic skip_rx_frame;
  logic drop_rx_word;
  logic take_rx_word;
  logic rx_skipping;

  logic reg_speed_100;
  logic reg_loopback;
  logic reg_rx_en;
  logic rx_trigger_en;
  logic reg_reset;
  logic trigger;
  logic speed_100;
  logic loopback;
  logic rx_en;

  logic [47:0] reg_station_addr;
  logic reg_all_multicast;
  logic reg_promiscuous;
  logic [47:0] station_addr;
  logic all_multicast;
  logic promiscuous;

  // Glitch free flop output
  assign bus_rst_n = hrst_n && !reg_reset;

  // Both sides reset together
  fifo_reset u_fifo_reset (
      .clk(clk),
      .rst_n(rst_n),
      .hclk(hclk),
      .hrst_n(bus_rst_n),
      .line_rst_n(line_rst_n),
      .host_rst_n(host_up)
  );

  // Timed in hclk
  assign host_rst_n = host_up && !reg_reset;

  eth_mac_regs u_regs (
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
      .speed_100(reg_speed_100),
      .loopback(reg_loopback),
      .rx_en(reg_rx_en),
      .rx_trigger_en(rx_trigger_en),
      .all_multicast(reg_all_multicast),
      .promiscuous(reg_promiscuous),
      .reset(reg_reset),
      .station_addr(reg_station_addr),
      .tx_fits(tx_fits && tx_open),
      .tx_idle(tx_idle),
      .rx_valid(rx_valid),
      .rx_skipping(rx_skipping),
      .rx_in_frame(rx_in_frame),
      .rx_data(rx_rd_data),
      .set_tx_err(set_tx_err),
      .set_tx_ovf(set_tx_ovf),
      .set_rx_done(set_rx_done),
      .set_tx_done(set_tx_done),
      .set_rx_full(set_rx_full),
      .set_rx_bad(set_rx_bad),
      .irq_rx_done(irq_rx_done),
      .irq_tx_done(irq_tx_done),
      .irq_drop(irq_drop),
      .write_tx_len(write_tx_len),
      .write_tx_data(write_tx_data),
      .read_rx_data(read_rx_data),
      .skip_rx_frame(skip_rx_frame)
  );

  synchronizer #(
      .WIDTH(3)
  ) u_ctrl_sync (
      .clk(clk),
      .rst_n(rst_n),
      .d({reg_rx_en, reg_loopback, reg_speed_100}),
      .q({rx_en, loopback, speed_100})
  );

  // Set before enabling receive
  synchronizer #(
      .WIDTH($bits(station_addr) + 2)
  ) u_filter_sync (
      .clk(clk),
      .rst_n(rst_n),
      .d({reg_promiscuous, reg_all_multicast, reg_station_addr}),
      .q({promiscuous, all_multicast, station_addr})
  );

  // Bus to line
  mm_to_stream u_mm_to_stream (
      .hclk(hclk),
      .hrst_n(host_rst_n),
      .write_tx_len(write_tx_len),
      .write_tx_data(write_tx_data),
      .wdata(wdata),
      .full(tx_full),
      .wr_en(tx_wr_en),
      .wr_data(tx_wr_data),
      .wr_last(tx_wr_last),
      .frame_open(tx_frame_open),
      .set_tx_err(set_tx_err),
      .wr_bad(tx_wr_bad),
      .set_tx_ovf(set_tx_ovf)
  );

  frame_fifo #(
      .WIDTH($bits(tx_wr_data)),
      .DEPTH(FIFO_DEPTH / 4)
  ) u_tx_fifo (
      .wr_clk(hclk),
      .wr_rst_n(host_rst_n),
      .wr_en(tx_wr_en),
      .wr_data(tx_wr_data),
      .wr_last(tx_wr_last),
      .wr_bad(tx_wr_bad),
      .wr_len('0),
      .full(tx_full),
      .tx_fits(tx_fits),
      .tx_drained(tx_drained),
      .count_frame(),
      .drop_full(),
      .drop_bad(),
      .rd_clk(clk),
      .rd_rst_n(line_rst_n),
      .rd_en(tx_rd_en),
      .rd_data(tx_rd_data),
      .rd_last(),
      .empty(tx_empty)
  );

  // No room in reset
  always_ff @(posedge hclk) tx_open <= host_rst_n;

  // Read ahead
  assign tx_rd_en = !tx_empty && (!tx_word_valid || tx_word_ready);

  always_ff @(posedge clk) begin
    if (!line_rst_n) begin
      tx_word_valid <= 1'b0;
    end else if (tx_rd_en) begin
      tx_word_valid <= 1'b1;
    end else if (tx_word_ready) begin
      tx_word_valid <= 1'b0;
    end
  end

  word_to_bytes u_splitter (
      .clk(clk),
      .rst_n(line_rst_n),
      .word_valid(tx_word_valid),
      .word_ready(tx_word_ready),
      .word_data(tx_rd_data),
      .byte_valid(line_tx_valid),
      .byte_ready(line_tx_ready),
      .byte_data(line_tx_data),
      .byte_last(line_tx_last)
  );

  rmii_phy_if u_line (
      .clk(clk),
      .rst_n(line_rst_n),
      .speed_100(speed_100),
      .loopback(loopback),
      .tx_valid(line_tx_valid),
      .tx_ready(line_tx_ready),
      .tx_data(line_tx_data),
      .tx_last(line_tx_last),
      .rx_data(line_rx_data),
      .rx_valid(line_rx_valid),
      .rx_last(line_rx_last),
      .rx_bad(line_rx_bad),
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd)
  );

  // Falls with first read
  always_ff @(posedge clk) begin
    if (!line_rst_n) begin
      line_tx_idle <= 1'b0;
    end else begin
      line_tx_idle <= tx_empty && !tx_word_valid && !line_tx_valid && !phy_tx_en;
    end
  end

  synchronizer u_tx_idle_sync (
      .clk(hclk),
      .rst_n(host_rst_n),
      .d(line_tx_idle),
      .q(line_tx_idle_sync)
  );

  // Line idle falls first
  always_ff @(posedge hclk) tx_drained_q <= tx_drained;

  assign tx_idle = !tx_frame_open && tx_drained && tx_drained_q && line_tx_idle_sync;

  addr_filter u_addr_filter (
      .clk(clk),
      .rst_n(line_rst_n),
      .byte_valid(line_rx_valid),
      .byte_data(line_rx_data),
      .byte_last(line_rx_last),
      .station_addr(station_addr),
      .all_multicast(all_multicast),
      .promiscuous(promiscuous),
      .reject(rx_reject)
  );

  // Line to bus
  bytes_to_word u_packer (
      .clk(clk),
      .rst_n(line_rst_n),
      .byte_valid(line_rx_valid),
      .byte_ready(),
      .byte_data(line_rx_data),
      .byte_last(line_rx_last),
      .byte_bad(line_rx_bad || rx_reject),
      .word_valid(rx_word_valid),
      .word_ready(1'b1),
      .word_data(rx_word_data),
      .word_last(rx_word_last),
      .word_bad(rx_word_bad),
      .frame_len(rx_frame_len)
  );

  // Aligned with word
  always_ff @(posedge clk) begin
    if (!line_rst_n) begin
      rx_word_reject <= 1'b0;
    end else if (line_rx_valid) begin
      rx_word_reject <= rx_reject;
    end
  end

  // First word decides
  assign store_rx_frame = rx_words_open ? rx_en_q : rx_en;

  always_ff @(posedge clk) begin
    if (!line_rst_n) begin
      rx_words_open <= 1'b0;
      rx_en_q   <= 1'b0;
    end else if (rx_word_valid) begin
      rx_words_open <= !rx_word_last;
      rx_en_q   <= store_rx_frame;
    end
  end

  frame_fifo #(
      .WIDTH($bits(rx_rd_data)),
      .DEPTH(FIFO_DEPTH / 4),
      .LEN_ENTRIES(1)
  ) u_rx_fifo (
      .wr_clk(clk),
      .wr_rst_n(line_rst_n),
      .wr_en(rx_word_valid && store_rx_frame),
      .wr_data(rx_word_data),
      .wr_last(rx_word_last),
      .wr_bad(rx_word_bad),
      .wr_len(rx_frame_len),
      .full(),
      .tx_fits(),
      .tx_drained(),
      .count_frame(count_rx_frame),
      .drop_full(drop_rx_full),
      .drop_bad(drop_rx_bad),
      .rd_clk(hclk),
      .rd_rst_n(host_rst_n),
      .rd_en(rx_rd_en),
      .rd_data(rx_rd_data),
      .rd_last(rx_rd_last),
      .empty(rx_empty)
  );

  // Line events to bus
  always_ff @(posedge clk) begin
    if (!line_rst_n) begin
      phy_tx_en_q <= 1'b0;
    end else begin
      phy_tx_en_q <= phy_tx_en;
    end
  end

  assign finish_tx_frame = phy_tx_en_q && !phy_tx_en;

  pulse_sync u_rx_done_sync (
      .src_clk(clk),
      .src_rst_n(line_rst_n),
      .src_pulse(count_rx_frame),
      .dst_clk(hclk),
      .dst_rst_n(host_rst_n),
      .dst_pulse(set_rx_done)
  );

  pulse_sync u_tx_done_sync (
      .src_clk(clk),
      .src_rst_n(line_rst_n),
      .src_pulse(finish_tx_frame),
      .dst_clk(hclk),
      .dst_rst_n(host_rst_n),
      .dst_pulse(set_tx_done)
  );

  pulse_sync u_rx_full_sync (
      .src_clk(clk),
      .src_rst_n(line_rst_n),
      .src_pulse(drop_rx_full),
      .dst_clk(hclk),
      .dst_rst_n(host_rst_n),
      .dst_pulse(set_rx_full)
  );

  pulse_sync u_rx_bad_sync (
      .src_clk(clk),
      .src_rst_n(line_rst_n),
      .src_pulse(drop_rx_bad && !rx_word_reject),
      .dst_clk(hclk),
      .dst_rst_n(host_rst_n),
      .dst_pulse(set_rx_bad)
  );

  // Read ahead
  assign rx_rd_en = !rx_empty && (!rx_rd_valid || take_rx_word);

  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      rx_rd_valid <= 1'b0;
    end else if (rx_rd_en) begin
      rx_rd_valid <= 1'b1;
    end else if (take_rx_word) begin
      rx_rd_valid <= 1'b0;
    end
  end

  // One word per clock
  assign drop_rx_word = skip_rx_frame || rx_skipping;
  assign take_rx_word = read_rx_data || drop_rx_word;
  assign rx_valid = rx_rd_valid && !rx_skipping;

  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      rx_in_frame <= 1'b0;
      rx_skipping  <= 1'b0;
    end else if (take_rx_word) begin
      rx_in_frame <= !rx_rd_last;
      rx_skipping  <= drop_rx_word && !rx_rd_last;
    end
  end

  rx_trigger u_rx_trigger (
      .hclk(hclk),
      .host_rst_n(host_rst_n),
      .rx_trigger_en(rx_trigger_en),
      .rx_valid(rx_valid),
      .rx_rd_data(rx_rd_data),
      .rx_in_frame(rx_in_frame),
      .trigger(trigger)
  );

  assign rx_trigger = trigger && !reg_reset;

endmodule

`default_nettype wire
