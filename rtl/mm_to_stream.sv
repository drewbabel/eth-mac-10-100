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

endmodule

`default_nettype wire
