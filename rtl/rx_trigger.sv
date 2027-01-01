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

`ifdef FORMAL
  logic f_past_valid = 1'b0;
  logic f_len_word;
  logic f_len_word_q;
  logic f_new_frame;
  logic [31:0] f_frame_pulses;
  logic [31:0] f_pulse_cnt;
  logic [31:0] f_sent_cnt;

  assign f_len_word  = rx_valid && !rx_in_frame;
  assign f_new_frame = f_len_word && !f_len_word_q;
  assign f_sent_cnt  = f_pulse_cnt + trigger;

  always_ff @(posedge hclk) f_past_valid <= 1'b1;

  // Reset pin
  initial assume (!host_rst_n);

  always_comb begin
    if (f_len_word) assume (rx_rd_data <= 32'd1518);
  end

  // Length waits until read
  always_ff @(posedge hclk) begin
    if (f_past_valid && $past(host_rst_n && f_len_word)) assume (rx_valid || rx_in_frame);
  end

  // Pulses of this frame
  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      f_len_word_q   <= 1'b0;
      f_frame_pulses <= '0;
      f_pulse_cnt    <= '0;
    end else begin
      f_len_word_q <= f_len_word;
      if (f_new_frame) begin
        f_frame_pulses <= 32'(rx_rd_data[31:2]) + (rx_rd_data[1:0] != '0) + 1'b1;
        f_pulse_cnt    <= '0;
      end else if (!rx_valid) begin
        f_frame_pulses <= '0;
        f_pulse_cnt    <= '0;
      end else begin
        f_pulse_cnt <= f_sent_cnt;
      end
    end
  end

  always_comb begin
    if (f_past_valid) begin
      assert (f_sent_cnt <= f_frame_pulses);
      // Induction help
      assert (pulses_left_cnt == f_frame_pulses - f_sent_cnt);
      assert (len_loaded == f_len_word_q);
    end
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && $past(host_rst_n)) begin
      if ($past(trigger)) assert (!trigger);
      if ($past(!rx_trigger_en)) assert (!trigger);
      if ($past(!rx_valid || f_new_frame)) assert (!trigger);  // Old frame gone
      if ($past(!f_new_frame && f_sent_cnt == f_frame_pulses)) assert (!trigger);  // Never repeats
      // Next pulse on time
      if ($past(rx_trigger_en && !trigger && rx_valid && !f_new_frame &&
                (f_pulse_cnt < f_frame_pulses))) begin
        assert (trigger);
      end
    end
    if (f_past_valid && !$past(host_rst_n)) assert (!trigger);
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && host_rst_n && $past(host_rst_n)) begin
      // Whole 60 byte frame
      cover (f_len_word && (f_frame_pulses == 16) && (f_pulse_cnt == 16));
      cover (rx_in_frame && (f_frame_pulses == 16) && (f_pulse_cnt == 16));
      // Pause then next pulse
      cover (trigger && (f_pulse_cnt != '0) && $past(!rx_trigger_en, 2));
      // Enable written after pulses
      cover (f_len_word && $past(rx_trigger_en && !rx_in_frame && f_pulse_cnt == 2 &&
             f_frame_pulses == 2) && $past(!rx_trigger_en, 2) && $past(trigger, 3));
      // Skipped with pulses left
      cover (rx_in_frame && !rx_valid && $past(rx_trigger_en && rx_valid && pulses_left));
      // Next frame right behind
      cover (f_new_frame && rx_trigger_en && $past(rx_in_frame && rx_valid && pulses_left));
    end
  end
`endif

endmodule

`default_nettype wire
