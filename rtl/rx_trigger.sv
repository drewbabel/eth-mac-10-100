`default_nettype none

module rx_trigger (
    input wire hclk,
    input wire host_rst_n,

    input wire        rx_trigger_en,
    input wire        rx_valid,
    input wire [31:0] rx_rd_data,
    input wire        rx_in_frame,

    output logic trigger
);

  localparam int MaxLenBytes = 1518;  // Ethernet maximum
  localparam int BytesPerWord = 4;
  localparam int MaxDataWords = (MaxLenBytes + BytesPerWord - 1) / BytesPerWord;
  localparam int WordCntBits = $clog2(MaxDataWords + 1);

  logic [WordCntBits-1:0] pulses_left_cnt;
  logic pulses_left;
  logic load_len;
  logic len_loaded;
  logic no_frame;
  logic send_pulse;

  assign pulses_left = pulses_left_cnt > 0;
  assign load_len = rx_valid && !rx_in_frame && !len_loaded;
  assign no_frame = !rx_valid;  // Read or skipped
  assign send_pulse = rx_trigger_en && !trigger && pulses_left && !no_frame && !load_len;

  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      trigger <= 1'b0;
      len_loaded <= 1'b0;
      pulses_left_cnt <= '0;
    end else begin
      trigger <= send_pulse;

      if (rx_in_frame) begin
        len_loaded <= 1'b0;
      end else if (load_len) begin
        len_loaded <= 1'b1;
      end

      // +1 for length word
      if (load_len) begin
        pulses_left_cnt <= WordCntBits'((rx_rd_data + BytesPerWord - 1) / BytesPerWord + 1);
      end else if (no_frame) begin
        pulses_left_cnt <= '0;
      end else if (send_pulse) begin
        pulses_left_cnt <= pulses_left_cnt - 1'b1;
      end
    end
  end

endmodule

`default_nettype wire
