`default_nettype none

module rx_trigger_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int MinChecks = 1_000_000;
  localparam int TimeoutClks = 20_000_000;
  localparam int BytesPerWord = 4;
  localparam int MinLenBytes = 60;  // Checksum removed
  localparam int MaxLenBytes = 1518;  // Ethernet maximum
  localparam int MaxClksPerPulse = 4;  // Slowest clock word rate
  localparam int MaxClksPerRead = 16;
  localparam int SlackClks = 200;
  localparam int SettleClks = 12;
  localparam int IdleClks = 50;
  localparam int LongWaitClks = 5000;
  localparam int SmallFrameClks = 45;  // Covers every pulse
  localparam int MaxReadOneIn = 4;
  localparam int RandomRuns = 100;
  localparam int EndSpan = 5;  // Around the last pulse
  localparam int MinDoneRounds = EndSpan * EndSpan * (2 * EndSpan + 2);

  typedef enum logic [1:0] {
    READ_NONE,
    READ_DMA,
    READ_CPU
  } read_mode_t;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;
  int done_rounds = 0;

  logic hclk = 0;
  logic host_rst_n = 0;
  logic rx_trigger_en = 0;
  logic rx_valid = 0;
  logic [31:0] rx_rd_data = '0;
  logic rx_in_frame = 0;
  logic trigger;

  logic [32:0] fifo_q[$];
  logic [32:0] fifo_word;
  logic word_last = 0;
  logic word_valid = 0;
  logic read_word = 0;
  logic skip_frame = 0;
  logic skip_word = 0;
  logic skipping = 0;
  read_mode_t read_mode = READ_NONE;
  int read_one_in = 1;

  logic [2:0] dma_trigger = '0;
  int dma_credits = 0;

  int exp_pulses_left = 0;
  int pulses_left_q = 0;  // Before this edge
  logic frame_changed = 0;
  logic trigger_q = 0;
  logic en_q = 0;
  logic rst_n_q = 0;
  time edge_time = 0;

  always #5 hclk = ~hclk;

  rx_trigger dut (
      .hclk(hclk),
      .host_rst_n(host_rst_n),
      .rx_trigger_en(rx_trigger_en),
      .rx_valid(rx_valid),
      .rx_rd_data(rx_rd_data),
      .rx_in_frame(rx_in_frame),
      .trigger(trigger)
  );

  task automatic step(input int clks);
    repeat (clks) @(posedge hclk);
    #2;
  endtask  // Automatic

  task automatic do_reset();
    host_rst_n = 1'b0;
    rx_trigger_en = 1'b0;
    step(3);
    host_rst_n = 1'b1;
  endtask  // Automatic

  task automatic do_verdict();
    repeat (3) @(posedge hclk);
    if (checks < MinChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, MinChecks);
    end else if (done_rounds < MinDoneRounds) begin
      $fatal(1, "TB UNDER-RAN: %0d enable rounds, expected at least %0d", done_rounds,
             MinDoneRounds);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  function automatic int len_to_words(input int len);
    return (len + BytesPerWord - 1) / BytesPerWord;
  endfunction  // Automatic

  function automatic int random_len();
    return $urandom_range(MaxLenBytes, MinLenBytes);
  endfunction  // Automatic

  // Length word then data
  task automatic queue_frame(input int len);
    int num_words = len_to_words(len);
    logic [31:0] data;
    fifo_q.push_back({1'b0, 32'(len)});
    for (int i = 0; i < num_words; i++) begin
      data = $urandom;
      if ($urandom_range(1, 0) == 1) data = 32'(random_len());  // Looks like length
      fifo_q.push_back({i == num_words - 1, data});
    end
  endtask  // Automatic

  // Stuck frame gets cleared
  task automatic recover();
    logic en_before = rx_trigger_en;
    do_reset();
    rx_trigger_en = en_before;
  endtask  // Automatic

  task automatic drain();
    int clks_left = MaxClksPerRead * (fifo_q.size() + 1) + SlackClks;
    step(1);
    while ((fifo_q.size() > 0 || rx_valid) && clks_left > 0) begin
      step(1);
      clks_left--;
    end
    check("words never read", 32'(fifo_q.size()) + 32'(rx_valid), 0);
    if (clks_left == 0) recover();
    step(SettleClks);
    check("pulses without a word", 32'(dma_credits), 0);
  endtask  // Automatic

  // Pulses need no reads
  task automatic wait_pulses();
    int clks_left;
    step(2);
    clks_left = MaxClksPerPulse * exp_pulses_left + SlackClks;
    while (exp_pulses_left > 0 && clks_left > 0) begin
      step(1);
      clks_left--;
    end
    check("pulses never sent", 32'(exp_pulses_left), 0);
    if (exp_pulses_left > 0) recover();
  endtask  // Automatic

  task automatic test_idle();
    rx_trigger_en = 1'b1;
    step(IdleClks);
  endtask  // Automatic

  // Length word waits unread
  task automatic test_unread_frame(input int len, input int wait_clks);
    rx_trigger_en = 1'b1;
    read_mode = READ_NONE;
    queue_frame(len);
    wait_pulses();
    step(wait_clks);
    read_mode = READ_DMA;
    drain();
  endtask  // Automatic

  task automatic test_back_to_back(input int len_a, input int len_b, input int len_c);
    rx_trigger_en = 1'b1;
    read_mode = READ_DMA;
    queue_frame(len_a);
    queue_frame(len_b);
    queue_frame(len_c);
    drain();
  endtask  // Automatic

  // Frame arrives before enable
  task automatic test_late_enable(input int len, input int wait_clks);
    rx_trigger_en = 1'b0;
    read_mode = READ_DMA;
    queue_frame(len);
    step(wait_clks);
    rx_trigger_en = 1'b1;
    drain();
  endtask  // Automatic

  task automatic test_enable_gap(input int len, input int on_clks, input int off_clks);
    rx_trigger_en = 1'b1;
    read_mode = READ_DMA;
    queue_frame(len);
    step(on_clks);
    rx_trigger_en = 1'b0;
    step(off_clks);
    rx_trigger_en = 1'b1;
    drain();
  endtask  // Automatic

  // Same frame never repeats
  task automatic test_enable_done(input int len, input int left, input int wait_clks,
                                  input int off_clks, input logic frame_behind);
    rx_trigger_en = 1'b1;
    read_mode = READ_NONE;
    queue_frame(len);
    if (frame_behind) queue_frame(len);
    step(2);
    while (exp_pulses_left > left) step(1);
    step(wait_clks);
    rx_trigger_en = 1'b0;
    step(off_clks);
    rx_trigger_en = 1'b1;
    wait_pulses();
    step(IdleClks);
    done_rounds++;
    read_mode = READ_DMA;
    drain();
  endtask  // Automatic

  // Write around last read
  task automatic test_enable_end(input int len, input int left, input int off_clks,
                                 input logic frame_behind);
    int behind = frame_behind ? len_to_words(len) + 1 : 0;
    rx_trigger_en = 1'b1;
    read_mode = READ_DMA;
    queue_frame(len);
    if (frame_behind) queue_frame(len);
    step(2);
    while (!rx_in_frame || fifo_q.size() > left + behind) step(1);
    rx_trigger_en = 1'b0;
    step(off_clks);
    rx_trigger_en = 1'b1;
    done_rounds++;
    drain();
  endtask  // Automatic

  task automatic test_enable_toggle(input int len);
    read_mode = READ_DMA;
    queue_frame(len);
    repeat ($urandom_range(
        RandomRuns, 1
    )) begin
      rx_trigger_en = 1'($urandom);
      step($urandom_range(6, 1));
    end
    rx_trigger_en = 1'b1;
    drain();
  endtask  // Automatic

  // Pulses off during reads
  task automatic test_cpu_read(input int len);
    rx_trigger_en = 1'b0;
    read_mode = READ_CPU;
    queue_frame(len);
    if ($urandom_range(1, 0) == 1) queue_frame(random_len());
    drain();
    rx_trigger_en = 1'b1;
    step(IdleClks);
    read_mode = READ_DMA;
    queue_frame(random_len());
    drain();
  endtask  // Automatic

  // Software stops mid frame
  task automatic test_skip(input int len, input int on_clks, input logic frame_behind);
    rx_trigger_en = 1'b1;
    read_mode = READ_DMA;
    queue_frame(len);
    if (frame_behind) queue_frame(random_len());
    step(on_clks);
    rx_trigger_en = 1'b0;
    read_mode = READ_NONE;
    step(SettleClks);
    dma_credits = 0;  // Channel disarmed

    // Length read first
    if (rx_valid && !rx_in_frame) begin
      read_mode = READ_CPU;
      while (rx_valid && !rx_in_frame) step(1);
      read_mode = READ_NONE;
      step(1);
    end
    skip_frame = rx_in_frame;
    step(1);
    skip_frame = 1'b0;
    step($urandom_range(SettleClks, 2));  // Next write lands

    rx_trigger_en = 1'b1;
    step(IdleClks);
    read_mode = READ_DMA;
    queue_frame(random_len());
    drain();
  endtask  // Automatic

  // Frame gone before pulses
  task automatic test_fast_reader(input int len, input int on_clks, input int words_read,
                                  input logic frame_behind);
    rx_trigger_en = 1'b1;
    read_mode = READ_NONE;
    queue_frame(len);
    if (frame_behind) queue_frame(random_len());
    step(on_clks);
    read_mode = READ_CPU;
    while (!rx_in_frame) step(1);
    if (words_read < len_to_words(len)) begin
      step(words_read);
      skip_frame = 1'b1;
      step(1);
      skip_frame = 1'b0;
    end
    while (rx_in_frame) step(1);
    read_mode = READ_NONE;
    wait_pulses();
    step(SettleClks);

    read_mode = READ_CPU;
    while (fifo_q.size() > 0 || rx_valid) step(1);
    step(SettleClks);
    dma_credits = 0;  // Channel disarmed
    read_mode = READ_DMA;
    queue_frame(random_len());
    drain();
  endtask  // Automatic

  task automatic test_reset(input int len, input int on_clks);
    rx_trigger_en = 1'b1;
    read_mode = READ_DMA;
    queue_frame(len);
    step(on_clks);
    host_rst_n = 1'b0;  // Enable still on
    step(1);
    do_reset();
    rx_trigger_en = 1'b1;
    step(IdleClks);
    queue_frame(random_len());
    drain();
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, rx_trigger_tb);
    do_reset();
    test_idle();

    // One frame
    test_unread_frame(MinLenBytes, IdleClks);
    for (int i = 0; i < BytesPerWord; i++) begin
      test_unread_frame(MinLenBytes + i, IdleClks);
      test_unread_frame(MaxLenBytes - i, IdleClks);
    end
    test_unread_frame(MinLenBytes, LongWaitClks);

    // Back to back
    test_back_to_back(MinLenBytes, MinLenBytes, MinLenBytes);
    test_back_to_back(MaxLenBytes, MaxLenBytes, MaxLenBytes);
    test_back_to_back(MinLenBytes, MaxLenBytes, MinLenBytes);
    test_back_to_back(MaxLenBytes, MinLenBytes, MaxLenBytes);

    // Sweep over one frame
    for (int i = 0; i <= SmallFrameClks; i++) begin
      test_late_enable(MinLenBytes, i);
      for (int j = 1; j <= 4; j++) test_enable_gap(MinLenBytes, i, j);
      test_skip(MinLenBytes, i, 1'b0);
      test_skip(MinLenBytes, i, 1'b1);
      test_reset(MinLenBytes, i);
      for (int j = 0; j <= len_to_words(MinLenBytes); j++) begin
        test_fast_reader(MinLenBytes, i, j, 1'b0);
        test_fast_reader(MinLenBytes, i, j, 1'b1);
      end
    end

    // Enable at the end
    for (int left = 0; left < EndSpan; left++) begin
      for (int j = 1; j <= EndSpan; j++) begin
        for (int i = 0; i < 2 * EndSpan; i++) begin
          test_enable_done(MinLenBytes, left, i / 2, j, i[0]);
          if (i < 2) test_enable_end(MinLenBytes, left, j, i[0]);
        end
      end
    end

    // Random mixes
    repeat (RandomRuns) begin
      read_one_in = $urandom_range(MaxReadOneIn, 1);
      test_back_to_back(random_len(), random_len(), random_len());
      test_late_enable(random_len(), $urandom_range(LongWaitClks / 10, 0));
      test_enable_toggle(random_len());
      test_cpu_read(random_len());
      test_skip(random_len(), $urandom_range(IdleClks * 10, 0), 1'($urandom));
      test_reset(random_len(), $urandom_range(2 * len_to_words(MaxLenBytes), 0));
      test_fast_reader(random_len(), $urandom_range(IdleClks, 0),
                       $urandom_range(len_to_words(MaxLenBytes), 0), 1'($urandom));
    end

    // Every length unread
    read_one_in = 1;
    for (int i = MinLenBytes; i <= MaxLenBytes; i++) test_unread_frame(i, SettleClks);

    // Every length with reads
    for (int i = MinLenBytes; i <= MaxLenBytes; i++) begin
      read_one_in = $urandom_range(MaxReadOneIn, 1);
      queue_frame(i);
      if ($urandom_range(1, 0) == 1) drain();
      else step($urandom_range(IdleClks, 1));
    end
    drain();

    do_verdict();
  end

  // Read side of eth_mac
  always @(posedge hclk) begin
    #1;
    pulses_left_q = exp_pulses_left;
    frame_changed = 1'b0;
    if (!host_rst_n) begin
      fifo_q.delete();
      word_valid = 1'b0;
      rx_valid = 1'b0;
      rx_in_frame = 1'b0;
      rx_rd_data = $urandom;
      read_word = 1'b0;
      skip_word = 1'b0;
      skipping = 1'b0;
      dma_credits = 0;
      exp_pulses_left = 0;
    end else begin
      if (read_word || skip_word) begin
        word_valid = 1'b0;
        rx_in_frame = !word_last;
        skipping = skip_word && !word_last;
        frame_changed = word_last || skip_word;
        if (frame_changed) exp_pulses_left = 0;
      end

      if (!word_valid && fifo_q.size() > 0) begin
        fifo_word  = fifo_q.pop_front();
        word_last  = fifo_word[32];
        rx_rd_data = fifo_word[31:0];
        word_valid = 1'b1;
        if (!rx_in_frame) exp_pulses_left = len_to_words(rx_rd_data) + 1;
      end else if (!word_valid) begin
        rx_rd_data = $urandom;
      end
      rx_valid = word_valid && !skipping;

      // One credit per pulse
      if (dma_trigger[1] && !dma_trigger[2]) dma_credits++;

      skip_word = word_valid && (skipping || (skip_frame && rx_in_frame));
      read_word = rx_valid && !skip_word && ($urandom_range(read_one_in, 1) == 1);
      if (read_mode == READ_NONE) read_word = 1'b0;
      if (read_mode == READ_DMA) begin
        if (dma_credits == 0) read_word = 1'b0;
        if (read_word) dma_credits--;
      end
    end
  end

  always @(posedge hclk) begin
    dma_trigger <= host_rst_n ? {dma_trigger[1:0], trigger} : '0;
    en_q <= rx_trigger_en;
    rst_n_q <= host_rst_n;
  end

  always @(negedge hclk) begin
    check("trigger unknown", 32'(trigger), 32'(trigger === 1'b1));
    if (!rst_n_q) begin
      check("trigger in reset", 32'(trigger), 0);
    end else if (trigger) begin
      check("no gap between pulses", 32'(trigger_q), 0);
      if (!trigger_q) begin
        check("pulse while disabled", 32'(!en_q), 0);
        check("extra pulse", 32'(pulses_left_q == 0), 0);
        if (!frame_changed && exp_pulses_left > 0) exp_pulses_left--;
      end
    end
    trigger_q = trigger;
  end

  // Only flip-flops change here
  always @(posedge hclk) edge_time = $time;
  always @(trigger) check("trigger off clock edge", 32'($time != edge_time), 0);

  initial begin
    repeat (TimeoutClks) @(posedge hclk);
    $fatal(1, "TB TIMEOUT: %0d checks done", checks);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

endmodule

`default_nettype wire
