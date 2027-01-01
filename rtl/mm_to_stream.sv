`default_nettype none

module mm_to_stream (
    input wire hclk,
    input wire hrst_n,

    // Never both high
    input wire        write_tx_len,
    input wire        write_tx_data,
    input wire [31:0] wdata,
    input wire        full,

    output logic        wr_en,
    output logic [31:0] wr_data,
    output logic        wr_last,
    output logic        frame_open,

    output logic set_tx_err,  // Software write error
    output logic wr_bad,      // Unfinished frame overwritten
    output logic set_tx_ovf   // Write while FIFO full
);

  localparam int MaxLenBytes = 1518;  // Ethernet maximum
  localparam int BytesPerWord = 4;
  localparam int MaxDataWords = (MaxLenBytes + BytesPerWord - 1) / BytesPerWord;
  localparam int WordCntBits = $clog2(MaxDataWords + 1);

  logic [WordCntBits-1:0] words_left_cnt;
  logic words_left;
  logic len_ok;  // Software written len
  logic extra_word;
  logic bad_len;

  logic wr_en_q;
  logic [31:0] wr_data_q;
  logic wr_last_q;

  assign wr_en = wr_en_q || wr_bad;
  assign wr_data = wr_data_q;
  assign wr_last = wr_last_q || wr_bad;
  assign frame_open = words_left;
  assign set_tx_err = extra_word || bad_len || wr_bad;
  assign wr_bad = write_tx_len && words_left;
  assign set_tx_ovf = full && wr_en;

  assign words_left = words_left_cnt >= 1;
  assign len_ok = (wdata != '0) && (wdata <= 32'(MaxLenBytes));
  assign extra_word = write_tx_data && !words_left;
  assign bad_len = write_tx_len && !len_ok;

  // Delay writes one clock
  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      wr_en_q   <= 1'b0;
      wr_data_q <= '0;
      wr_last_q <= 1'b0;
    end else begin
      wr_en_q   <= (write_tx_len && len_ok) || (write_tx_data && words_left);
      wr_data_q <= wdata;
      wr_last_q <= (words_left_cnt == 1) && write_tx_data;
    end
  end

  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      words_left_cnt <= '0;
    end else begin
      if (write_tx_len && !len_ok) begin
        words_left_cnt <= '0;
      end else if (write_tx_len) begin
        words_left_cnt <= WordCntBits'((wdata + BytesPerWord - 1) / BytesPerWord);
      end
      if (write_tx_data && words_left) begin
        words_left_cnt <= words_left_cnt - 1'b1;
      end
    end
  end

`ifdef FORMAL
  logic f_past_valid = 1'b0;
  logic f_accept;
  logic f_extra_word;
  logic f_cut_frame;

  assign f_accept = (write_tx_data && words_left) || (write_tx_len && len_ok);  // Goes to FIFO
  assign f_extra_word = write_tx_data && (words_left_cnt == 0);  // No frame open
  assign f_cut_frame = write_tx_len && (words_left_cnt != 0);  // Old frame unfinished

  always_ff @(posedge hclk) f_past_valid <= 1'b1;

  initial assume (!hrst_n);

  always_comb begin
    // One write per clock
    assume (~(write_tx_data & write_tx_len));
  end

  always_comb begin
    if (f_past_valid) begin
      assert (set_tx_err == (f_extra_word || (write_tx_len && !len_ok) || f_cut_frame));
      assert (wr_bad == f_cut_frame);
      assert (frame_open == (words_left_cnt != 0));
      assert (set_tx_ovf == (full && wr_en));
    end
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n && $past(hrst_n)) begin
      assert (wr_en == ($past(f_accept) || wr_bad));
      if (wr_en) assert (wr_data == $past(wdata));
      // Frame done/cut
      assert (wr_last == ($past(words_left_cnt == 1 && write_tx_data) || wr_bad));
      // Open until last word
      if (wr_en) assert (frame_open == (!wr_last || wr_bad));

      // Word counter
      if ($past(write_tx_len && !len_ok)) begin  // Bad length
        assert (words_left_cnt == 0);
      end else if ($past(write_tx_len)) begin  // Good length
        assert (((words_left_cnt * BytesPerWord) >= $past(wdata)) &&
                (((words_left_cnt - 1) * BytesPerWord) < $past(wdata)));
      end else if ($past(write_tx_data && words_left)) begin  // Decrement
        assert (words_left_cnt == ($past(words_left_cnt) - 1));
      end else if ($past(!write_tx_len)) begin  // Hold
        assert (words_left_cnt == $past(words_left_cnt));
      end
    end
    if (f_past_valid && !$past(hrst_n)) assert (words_left_cnt == 0);  // Reset
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n) begin
      cover (wr_en);
      cover (wr_last);
      cover (set_tx_err);
      cover (wr_bad);
      cover (set_tx_ovf);
      cover (!frame_open && wr_en);
      cover (write_tx_len && len_ok && wr_en && wr_last && !wr_bad);
    end
  end
`endif

endmodule

`default_nettype wire
