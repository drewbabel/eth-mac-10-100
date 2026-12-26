`default_nettype none

module bytes_to_word (
    input wire clk,
    input wire rst_n,

    input wire byte_valid,
    output logic byte_ready,
    input wire [7:0] byte_data,
    input wire byte_last,
    input wire byte_bad,

    output logic word_valid,
    input wire word_ready,
    output logic [31:0] word_data,
    output logic word_last,
    output logic word_bad,
    output logic [10:0] frame_len
);

  localparam int BytesPerWord = $bits(word_data) / $bits(byte_data);

  logic [$bits(word_data)-1:0] word_acc;
  logic [$bits(word_data)-1:0] word_next;
  logic [$clog2(BytesPerWord)-1:0] lane;
  logic [$bits(frame_len)-1:0] byte_cnt;
  logic byte_xfer;
  logic word_done;

  assign byte_ready = !word_valid || word_ready;
  assign byte_xfer = byte_valid && byte_ready;
  assign word_done = (lane == $bits(lane)'(BytesPerWord - 1)) || byte_last;

  always_comb begin
    word_next = (lane == '0) ? '0 : word_acc;
    word_next[$bits(byte_data)*lane+:$bits(byte_data)] = byte_data;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      word_valid <= 1'b0;
      lane <= '0;
      byte_cnt <= '0;
    end else begin
      if (word_ready) word_valid <= 1'b0;
      if (byte_xfer) begin
        word_acc <= word_next;
        lane <= word_done ? '0 : lane + 1'b1;
        byte_cnt <= byte_last ? '0 : byte_cnt + 1'b1;
        if (word_done) begin
          word_valid <= 1'b1;
          word_data <= word_next;
          word_last <= byte_last;
          word_bad <= byte_bad;
          frame_len <= byte_cnt + 1'b1;
        end
      end
    end
  end

`ifdef FORMAL
  localparam int NumBits = $clog2(BytesPerWord) + 2;

  // Any accepted byte
  (* anyconst *) logic [NumBits-1:0] f_num;

  logic f_past_valid = 1'b0;
  logic [NumBits-1:0] f_in_num;
  logic [NumBits-1:0] f_out_num;
  logic [NumBits-1:0] f_word_bytes;
  logic [NumBits-1:0] f_offset;
  logic [NumBits-1:0] f_waiting;
  logic [$bits(lane)-1:0] f_lane;
  logic [$bits(frame_len)-1:0] f_frame_cnt;
  logic f_in_word;
  logic f_open;
  logic [$bits(byte_data)-1:0] f_byte;
  logic f_last;
  logic f_bad;
  logic [$bits(frame_len)-1:0] f_len;

  assign f_word_bytes = (word_last && frame_len[$bits(lane)-1:0] != '0) ?
      NumBits'(frame_len[$bits(lane)-1:0]) : NumBits'(BytesPerWord);
  assign f_offset = f_num - f_out_num;
  assign f_lane = f_offset[$bits(lane)-1:0];
  assign f_in_word = word_valid && (f_offset < f_word_bytes);
  assign f_waiting = f_in_num - f_out_num - (word_valid ? f_word_bytes : '0);

  // Reset pin
  initial assume (!rst_n);

  // From rmii_rx
  always_comb assume (byte_last || !byte_bad);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) begin
      f_in_num <= '0;
      f_out_num <= '0;
      f_frame_cnt <= '0;
      f_open <= 1'b0;
    end else begin
      if (word_valid && word_ready) begin
        f_out_num <= f_out_num + f_word_bytes;
        if (f_in_word) f_open <= 1'b0;
      end
      if (byte_valid && byte_ready) begin
        f_in_num <= f_in_num + 1'b1;
        f_frame_cnt <= byte_last ? '0 : f_frame_cnt + 1'b1;
        if (f_in_num == f_num) begin
          f_open <= 1'b1;
          f_byte <= byte_data;
          f_last <= byte_last;
          f_bad <= byte_bad;
          f_len <= f_frame_cnt + 1'b1;
        end
      end
    end
  end

  always_comb begin
    if (f_past_valid) begin
      // Line never waits
      if (word_ready || !word_valid) assert (byte_ready);

      // Each byte leaves once
      if (f_in_word) begin
        assert (f_open);
        assert (word_data[$bits(byte_data)*f_lane+:$bits(byte_data)] == f_byte);
        assert (f_lane == $bits(lane)'(f_len - 1'b1));
        assert (f_last == (word_last && f_offset == f_word_bytes - 1'b1));
        if (f_last) assert (frame_len == f_len);
        if (f_last) assert (word_bad == f_bad);
      end
      if (f_open && !f_in_word) assert (!f_last);
      assert (f_waiting < NumBits'(BytesPerWord));

      if (word_valid) begin
        if (!word_last) assert (!word_bad);
        for (int i = 0; i < BytesPerWord; i++) begin
          if (NumBits'(i) >= f_word_bytes) begin
            assert (word_data[$bits(byte_data)*i+:$bits(byte_data)] == '0);
          end
        end
      end

      // Induction helpers
      assert (f_waiting == NumBits'(lane));
      assert (byte_cnt == f_frame_cnt);
      assert (lane == f_frame_cnt[$bits(lane)-1:0]);
      if (word_valid) assert (lane == '0);
      assert (f_open == (f_offset < NumBits'(f_in_num - f_out_num)));
      if (f_open && !f_in_word) begin
        assert (word_acc[$bits(byte_data)*f_lane+:$bits(byte_data)] == f_byte);
        assert (f_lane == $bits(lane)'(f_len - 1'b1));
      end
      for (int i = 0; i < BytesPerWord; i++) begin
        if (lane != '0 && i >= int'(lane)) begin
          assert (word_acc[$bits(byte_data)*i+:$bits(byte_data)] == '0);
        end
      end
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && !$past(rst_n)) assert (!word_valid);
    if (f_past_valid && $past(rst_n) && $past(word_valid && !word_ready)) begin
      assert (word_valid);
      assert ($stable({word_data, word_last, word_bad, frame_len}));
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      for (int i = 1; i <= BytesPerWord; i++) begin
        cover (word_valid && word_last && f_word_bytes == NumBits'(i));
      end
      cover (f_in_word && !word_last && f_byte != '0);
      cover (word_valid && word_last && word_bad && frame_len > $bits(frame_len)'(BytesPerWord));
      cover (f_in_word && f_last && !word_bad);
      cover ($past(word_valid && word_last && word_ready) && word_valid && word_last);
      cover (word_valid && !word_ready && byte_valid);
      cover (word_valid && !word_last && word_ready && byte_valid);
      cover ($past(f_past_valid && !rst_n && f_frame_cnt != '0) && byte_valid);
    end
  end
`endif

endmodule

`default_nettype wire
