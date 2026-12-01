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

endmodule

`default_nettype wire
