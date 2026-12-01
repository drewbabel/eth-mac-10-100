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

endmodule

`default_nettype wire
