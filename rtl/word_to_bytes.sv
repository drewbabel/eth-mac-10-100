`default_nettype none

module word_to_bytes (
    input wire clk,
    input wire rst_n,

    input wire word_valid,
    output logic word_ready,
    input wire [31:0] word_data,

    output logic byte_valid,
    input wire byte_ready,
    output logic [7:0] byte_data,
    output logic byte_last
);

  localparam int BytesPerWord = $bits(word_data) / $bits(byte_data);
  localparam int LenBits = 11;

  logic [$bits(word_data)-1:0] word_q;
  logic [LenBits-1:0] remaining;
  logic [$clog2(BytesPerWord):0] held;
  logic byte_xfer;
  logic word_xfer;
  logic [LenBits-1:0] remaining_next;
  logic [$clog2(BytesPerWord):0] held_next;

  assign byte_valid = (held != '0);
  assign byte_data = word_q[$bits(byte_data)-1:0];
  assign byte_last = (remaining == LenBits'(1));
  assign byte_xfer = byte_valid && byte_ready;

  assign remaining_next = remaining - LenBits'(byte_xfer);
  assign held_next = held - $bits(held)'(byte_xfer);
  assign word_ready = (held_next == '0);
  assign word_xfer = word_valid && word_ready;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      remaining <= '0;
      held <= '0;
    end else if (word_xfer && remaining_next == '0) begin
      remaining <= word_data[LenBits-1:0];
      held <= '0;
    end else if (word_xfer) begin
      remaining <= remaining_next;
      held <= (remaining_next > LenBits'(BytesPerWord)) ?
          $bits(held)'(BytesPerWord) : $bits(held)'(remaining_next);
    end else begin
      remaining <= remaining_next;
      held <= held_next;
    end
  end

  always_ff @(posedge clk) begin
    if (word_xfer) begin
      word_q <= word_data;
    end else if (byte_xfer) begin
      word_q <= word_q >> $bits(byte_data);
    end
  end

`ifdef FORMAL
  localparam int NumBits = $bits(held) + 1;

  // Any accepted byte
  (* anyconst *) logic [NumBits-1:0] f_num;

  logic f_past_valid = 1'b0;
  logic [NumBits-1:0] f_in_num;
  logic [NumBits-1:0] f_out_num;
  logic [NumBits-1:0] f_pending;
  logic [NumBits-1:0] f_word_bytes;
  logic [NumBits-1:0] f_in_offset;
  logic [NumBits-1:0] f_offset;
  logic [$clog2(BytesPerWord)-1:0] f_in_lane;
  logic [$clog2(BytesPerWord)-1:0] f_lane;
  logic [LenBits-1:0] f_len;
  logic [LenBits-1:0] f_left;
  logic [LenBits-1:0] f_sent;
  logic f_open;
  logic [$bits(byte_data)-1:0] f_byte;

  assign f_pending = f_in_num - f_out_num;
  assign f_word_bytes = (f_left < LenBits'(BytesPerWord)) ?
      NumBits'(f_left) : NumBits'(BytesPerWord);
  assign f_in_offset = f_num - f_in_num;
  assign f_offset = f_num - f_out_num;
  assign f_in_lane = f_in_offset[$bits(f_in_lane)-1:0];
  assign f_lane = f_offset[$bits(f_lane)-1:0];

  // Reset pin
  initial assume (!rst_n);

  // Length then data words
  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) begin
      f_in_num <= '0;
      f_out_num <= '0;
      f_len <= '0;
      f_left <= '0;
      f_sent <= '0;
      f_open <= 1'b0;
    end else begin
      if (byte_valid && byte_ready) begin
        f_out_num <= f_out_num + 1'b1;
        f_sent <= byte_last ? '0 : f_sent + 1'b1;
        if (f_offset == '0) f_open <= 1'b0;
      end
      if (word_valid && word_ready) begin
        if (f_left == '0) begin
          f_len <= word_data[LenBits-1:0];
          f_left <= word_data[LenBits-1:0];
        end else begin
          f_left <= f_left - LenBits'(f_word_bytes);
          f_in_num <= f_in_num + f_word_bytes;
          if (f_in_offset < f_word_bytes) begin
            f_open <= 1'b1;
            f_byte <= word_data[$bits(byte_data)*f_in_lane+:$bits(byte_data)];
          end
        end
      end
    end
  end

  always_comb begin
    if (f_past_valid) begin
      // Each byte leaves once
      assert (byte_valid == (f_pending != '0));
      if (byte_valid && f_offset == '0) begin
        assert (f_open);
        assert (byte_data == f_byte);
      end
      if (byte_valid) assert (byte_last == (f_sent + 1'b1 == f_len));
      if (f_pending == NumBits'(byte_valid && byte_ready)) assert (word_ready);
      assert (f_pending <= NumBits'(BytesPerWord));

      // Induction helpers
      assert (f_pending == NumBits'(held));
      assert (remaining == f_left + LenBits'(f_pending));
      assert (f_left <= remaining);
      if (remaining != '0) assert (LenBits'(f_sent + remaining) == f_len);
      if (remaining != '0) assert (f_sent < f_len);
      if (remaining == '0) assert (f_sent == '0);
      assert (f_open == (f_offset < f_pending));
      if (f_open) begin
        assert (word_q[$bits(byte_data)*f_lane+:$bits(byte_data)] == f_byte);
      end
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && !$past(rst_n)) assert (!byte_valid);
    if (f_past_valid && $past(rst_n) && $past(byte_valid && !byte_ready)) begin
      assert (byte_valid);
      assert ($stable({byte_data, byte_last}));
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      for (int i = 1; i <= BytesPerWord; i++) begin
        cover (byte_valid && byte_ready && byte_last && f_len == LenBits'(BytesPerWord + i));
      end
      cover (byte_valid && byte_ready && byte_last && f_len == LenBits'(1));
      cover (byte_valid && !byte_ready && f_open && f_offset == '0 && f_byte != '0);
      cover (word_valid && word_ready && f_left == '0 && word_data[LenBits-1:0] == '0);
      cover (byte_valid && byte_ready && !byte_last && word_valid && word_ready);
      cover (byte_valid && byte_ready && byte_last && word_valid && word_ready);
      cover ($past(f_past_valid && !rst_n && f_left != '0) && word_valid);
    end
  end
`endif

endmodule

`default_nettype wire
