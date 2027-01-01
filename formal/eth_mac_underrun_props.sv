`default_nettype none

module eth_mac_underrun (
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

  localparam int AW = 9;
  localparam int MaxLenBytes = 1518;
  localparam int MaxDataWords = 380;

  localparam logic [2:0] Idle = 3'd0;
  localparam logic [2:0] Preamble = 3'd1;
  localparam logic [2:0] Start = 3'd2;
  localparam logic [2:0] Data = 3'd3;
  localparam logic [2:0] Pad = 3'd4;
  localparam logic [2:0] Crc = 3'd5;
  localparam logic [2:0] Gap = 3'd6;

  // Reset block
  logic host_up_ff;
  logic line_up_ff;
  logic host_rst_ff;
  logic line_rst_ff;

  // Bus side
  logic [8:0] words_left_cnt;
  logic wr_en_q;
  logic [31:0] wr_data_q;
  logic wr_last_q;

  // Transmit FIFO
  logic wr_rst_n;
  logic rd_rst_n;
  logic wr_en;
  logic [31:0] wr_data;
  logic wr_last;
  logic [AW:0] wr_ptr;
  logic [AW:0] frame_start;
  logic ignore_frame;
  logic [AW-1:0] mem_wr_addr;
  logic mem_wr;
  logic [AW:0] rd_ptr;
  logic rd_en;
  logic empty;
  logic [31:0] rd_data;
  logic rd_last;
  logic [AW:0] num;
  logic [1:0][32:0] mem_word;
  logic any_up;
  logic live;
  logic wr_held;
  logic rd_held;

  // Line side
  logic word_valid;
  logic [2:0] held;
  logic [10:0] remaining;
  logic [2:0] state;
  logic [1:0] pair_cnt;
  logic [6:0] byte_cnt;
  logic last_pair;
  logic data_last;
  logic tx_valid;
  logic tx_last;
  logic tx_xfer;
  logic drop_byte;
  logic is_underrun;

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
      .rdata(),
      .error(),
      .request_stall(),
      .rx_trigger(),
      .irq_rx_done(),
      .irq_tx_done(),
      .irq_drop(),
      .phy_tx_en(),
      .phy_txd(),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd)
`ifdef FORMAL,
      .\u_fifo_reset.host_up_ff (host_up_ff),
      .\u_fifo_reset.line_up_ff (line_up_ff),
      .\u_fifo_reset.host_rst_ff (host_rst_ff),
      .\u_fifo_reset.line_rst_ff (line_rst_ff),
      .\u_mm_to_stream.words_left_cnt (words_left_cnt),
      .\u_mm_to_stream.wr_en_q (wr_en_q),
      .\u_mm_to_stream.wr_data_q (wr_data_q),
      .\u_mm_to_stream.wr_last_q (wr_last_q),
      .\u_tx_fifo.wr_rst_n (wr_rst_n),
      .\u_tx_fifo.rd_rst_n (rd_rst_n),
      .\u_tx_fifo.wr_en (wr_en),
      .\u_tx_fifo.wr_data (wr_data),
      .\u_tx_fifo.wr_last (wr_last),
      .\u_tx_fifo.wr_ptr (wr_ptr),
      .\u_tx_fifo.frame_start (frame_start),
      .\u_tx_fifo.ignore_frame (ignore_frame),
      .\u_tx_fifo.mem_wr_addr (mem_wr_addr),
      .\u_tx_fifo.f_mem_wr (mem_wr),
      .\u_tx_fifo.rd_ptr (rd_ptr),
      .\u_tx_fifo.rd_en (rd_en),
      .\u_tx_fifo.empty (empty),
      .\u_tx_fifo.rd_data (rd_data),
      .\u_tx_fifo.rd_last (rd_last),
      .\u_tx_fifo.f_num (num),
      .\u_tx_fifo.f_mem (mem_word),
      .\u_tx_fifo.f_any_up (any_up),
      .\u_tx_fifo.f_live (live),
      .\u_tx_fifo.f_wr_held (wr_held),
      .\u_tx_fifo.f_rd_held (rd_held),
      .tx_word_valid(word_valid),
      .\u_splitter.held (held),
      .\u_splitter.remaining (remaining),
      .\u_line.u_tx.state (state),
      .\u_line.u_tx.pair_cnt (pair_cnt),
      .\u_line.u_tx.byte_cnt (byte_cnt),
      .\u_line.u_tx.last_pair (last_pair),
      .\u_line.u_tx.data_last (data_last),
      .\u_line.u_tx.tx_valid (tx_valid),
      .\u_line.u_tx.tx_last (tx_last),
      .\u_line.u_tx.tx_xfer (tx_xfer),
      .\u_line.u_tx.drop_byte (drop_byte),
      .\u_line.u_tx.underrun (is_underrun)
`endif
  );

  (* gclk *) logic gclk;

  // Power up in reset
  initial assume (!rst_n || !hrst_n);

  function automatic logic [8:0] to_words(input logic [10:0] bytes);
    to_words = 9'((bytes + 11'd3) >> 2);
  endfunction

  function automatic logic len_ok(input logic [31:0] len);
    len_ok = len != '0 && len <= 32'(MaxLenBytes);
  endfunction

  // Words after this one
  function automatic logic [8:0] left_after(input logic [8:0] left, input logic [31:0] data);
    left_after = (left == '0) ? to_words(data[10:0]) : left - 1'b1;
  endfunction

  // Word stream at the write
  logic [8:0] wr_left;
  logic [8:0] tag[2**AW];

  always_ff @(posedge hclk) begin
    if (!wr_rst_n) wr_left <= '0;
    else if (wr_en) wr_left <= wr_last ? '0 : left_after(wr_left, wr_data);
  end

  always_ff @(posedge hclk) if (mem_wr) tag[mem_wr_addr] <= wr_left;

  function automatic logic word_ok(input logic [AW:0] pos, input logic [32:0] word,
                                   input logic [8:0] left, input logic [8:0] left_next);
    logic [AW:0] next;
    logic [8:0] after;
    next = pos + 1'b1;
    after = left_after(left, word[31:0]);
    word_ok = 1'b1;
    if (pos - rd_ptr < wr_ptr - rd_ptr) begin
      if (left == '0) begin
        if (!len_ok(word[31:0]) || word[32]) word_ok = 1'b0;
      end else begin
        if (left > 9'(MaxDataWords) || word[32] != (left == 9'd1)) word_ok = 1'b0;
      end
      if (pos == frame_start && left != '0) word_ok = 1'b0;
      if (next == frame_start && after != '0) word_ok = 1'b0;
      if (next != wr_ptr && after != left_next) word_ok = 1'b0;
      if (next == wr_ptr && wr_ptr != frame_start && after != wr_left) word_ok = 1'b0;
    end
  endfunction

  logic [AW-1:0] num_next;
  logic [AW-1:0] rd_next;
  logic [8:0] num_tag;
  logic [8:0] num_tag_next;
  logic [8:0] rd_tag;
  logic [8:0] rd_tag_next;

  assign num_next = num[AW-1:0] + 1'b1;
  assign rd_next = rd_ptr[AW-1:0] + 1'b1;
  assign num_tag = tag[num[AW-1:0]];
  assign num_tag_next = tag[num_next];
  assign rd_tag = tag[rd_ptr[AW-1:0]];
  assign rd_tag_next = tag[rd_next];

  // Asserted below for num
  logic rd_ok = 1'b1;
  always_ff @(posedge gclk) rd_ok <= !live || word_ok(rd_ptr, mem_word[1], rd_tag, rd_tag_next);
  always_comb assume (rd_ok);

  // Word stream at the read
  logic [8:0] rd_left;

  always_ff @(posedge clk) begin
    if (!rd_rst_n) rd_left <= '0;
    else if (rd_en && !empty) rd_left <= left_after(rd_tag, mem_word[1][31:0]);
  end

  // Bytes not in splitter
  logic [10:0] to_load;
  assign to_load = remaining - 11'(held);

  // Line side was reset
  logic seen = 1'b0;
  always_ff @(posedge clk) if (!rd_rst_n) seen <= 1'b1;

  always_comb begin
    // Both held before release
    if (!any_up && (host_up_ff || host_rst_ff)) h_host_held: assert (wr_held);
    if (!any_up && (line_up_ff || line_rst_ff)) h_line_held: assert (rd_held);
    if (live || rd_held) h_seen: assert (seen);

    // State in reset
    if (wr_held || (live && !wr_rst_n)) begin
      h_wr_reset: assert (words_left_cnt == '0 && !wr_en_q && !wr_last_q && wr_left == '0);
    end
    if (rd_held || (live && !rd_rst_n)) begin
      h_rd_reset: assert (held == '0 && remaining == '0 && !word_valid && rd_left == '0);
      h_tx_reset: assert (state == Gap && !data_last && pair_cnt == '0 && byte_cnt == '0);
      h_un_reset: assert (!is_underrun);
    end

    if (live) begin
      // Length and words agree
      h_cnt_max: assert (words_left_cnt <= 9'(MaxDataWords) && wr_left <= 9'(MaxDataWords));
      if (!wr_en_q) begin
        h_wr_idle: assert (words_left_cnt == wr_left && !wr_last_q);
      end else if (wr_left == '0) begin
        h_wr_len: assert (len_ok(wr_data_q) && !wr_last_q);
        h_wr_len_cnt: assert (words_left_cnt == to_words(wr_data_q[10:0]));
      end else begin
        h_wr_data: assert (words_left_cnt == wr_left - 1'b1 && wr_last_q == (wr_left == 9'd1));
      end
      if (wr_ptr != frame_start) h_open: assert (!ignore_frame && wr_left != '0);
      else if (!ignore_frame) h_closed: assert (wr_left == '0);

      // Every stored word
      h_word: assert (word_ok(num, mem_word[0], num_tag, num_tag_next));

      // Next word to read
      if (rd_ptr != wr_ptr) h_rd_tag: assert (rd_tag == rd_left);
      if (rd_ptr == frame_start) h_rd_start: assert (rd_left == '0);
      if (rd_left != '0) h_not_empty: assert (!empty);
    end

    if (rd_rst_n) begin
      // Splitter follows the stream
      h_split: assert (held <= 3'd4 && 11'(held) <= remaining && remaining <= 11'(MaxLenBytes));
      if (!word_valid) begin
        h_split_none: assert (rd_left == to_words(to_load));
      end else if (to_load == '0) begin
        h_split_len: assert (len_ok(rd_data) && rd_left == to_words(rd_data[10:0]) && !rd_last);
      end else begin
        h_split_data: assert (rd_left == to_words(to_load) - 1'b1);
      end

      // Transmitter always has byte
      if (state == Preamble || state == Start) h_first: assert (held != '0);
      if (state == Data && !data_last) begin
        h_mid: assert (remaining != '0);
        if (held == '0) h_refill: assert (pair_cnt <= 2'(word_valid));
      end

      // Byte count per state
      case (state)
        Idle: h_idle: assert (byte_cnt == '0 && pair_cnt == '0);
        Preamble: h_preamble: assert (byte_cnt <= 7'd6);
        Start: h_start: assert (byte_cnt == '0);
        Data, Pad: h_data: assert (byte_cnt <= 7'd59);
        Crc: h_crc: assert (byte_cnt <= 7'd3);
        Gap: h_gap: assert (byte_cnt <= 7'd11);
        default: h_state: assert (1'b0);
      endcase
    end

    // Coverage items
    if (rd_rst_n) begin
      c_underrun_set: assert (!(state == Data && last_pair && !data_last && !tx_valid));
      c_underrun_clear: assert (!(drop_byte && tx_xfer && tx_last));
    end
    if (seen) begin
      c_underrun: assert (!is_underrun);
      c_drop_byte: assert (!drop_byte);
      c_byte_cnt_6: assert (!byte_cnt[6]);
    end
  end

`ifdef ETH_MAC_UNDERRUN_COVER
  localparam int FrameLen = 57;  // Needs padding
  localparam int FrameWords = 15;
  localparam int LenCycle = 20;  // Room in the FIFO

  // Shorter search only
  logic [10:0] step = '0;
  logic [9:0] cycle;
  assign cycle = step[10:1];

  always_ff @(posedge gclk) step <= step + 1'b1;

  always_comb begin
    assume (clk == step[0] && hclk == step[0]);
    assume (rst_n == (cycle >= 10'd4) && hrst_n == rst_n);
    assume (!ren && strobe == '1 && !phy_crs_dv && phy_rxd == '0);
    assume (wen == (cycle == 10'd6 || cycle == 10'd7 ||
        (cycle >= 10'(LenCycle) && cycle <= 10'(LenCycle + FrameWords))));
    if (cycle == 10'd6) begin
      assume (addr == 32'h00 && wdata == 32'h41);  // Speed set in reset
    end else if (cycle < 10'(LenCycle)) begin
      assume (addr == 32'h00 && wdata == 32'h01);
    end else if (cycle == 10'(LenCycle)) begin
      assume (addr == 32'h14 && wdata == 32'(FrameLen));
    end else begin
      assume (addr == 32'h18 && wdata == 32'hA5A5_A5A5);
    end
  end

  // States of this frame
  logic [6:0] passed = '0;
  logic [5:0] sent_cnt = '0;
  logic last_sent = 1'b0;

  always_ff @(posedge clk) begin
    if (rd_rst_n) begin
      if (state == Idle) passed <= '0;
      passed[state] <= 1'b1;
      if (tx_xfer) begin
        sent_cnt <= sent_cnt + 1'b1;
        last_sent <= tx_last;
      end
      // Whole frame left
      v_frame: cover (state == Gap && passed == 7'h3F && last_sent && sent_cnt == 6'(FrameLen));
    end
  end
`endif

endmodule

`default_nettype wire
