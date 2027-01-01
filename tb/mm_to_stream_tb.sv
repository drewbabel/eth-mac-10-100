`default_nettype none

module mm_to_stream_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int TimeoutClks = 1_000_000;
  localparam int BytesPerWord = 4;
  localparam int MaxLenBytes = 1518;  // Ethernet maximum
  localparam int ExtraOneIn = 4;
  localparam int MaxExtraWords = 3;
  localparam int FifoDepth = 512;
  localparam int FitLen = 520;  // Fills FIFO exactly
  localparam int OverflowRuns = 12;
  localparam int FullRuns = 14;
  localparam int CutSpan = 2;
  localparam int LenValues = 2048;
  localparam int ClkChecks = 5;
  localparam int NumTests = 5 + 2 + OverflowRuns + FullRuns - 2 + 2 * (2 * CutSpan + 1);
  localparam int MinBadLens = 2 + LenValues - MaxLenBytes - 1 + 32 - $clog2(LenValues);

  int checks = 0;
  int errors = 0;
  int max_errors = 0;
  int num_clks = 0;
  int num_tests = 0;
  int num_bad_lens = 0;

  logic hclk = 0;
  logic hrst_n = 0;
  logic write_tx_len = 0;
  logic write_tx_data = 0;
  logic [31:0] wdata = '0;
  logic wr_en;
  logic [31:0] wr_data;
  logic wr_last;
  logic frame_open;
  logic set_tx_err;
  logic wr_bad;
  logic set_tx_ovf;

  logic exp_en = 0;
  logic [31:0] exp_len = '0;
  logic [31:0] exp_data = '0;
  logic exp_last = 0;
  logic exp_err = 0;
  logic exp_bad = 0;
  logic exp_ovf = 0;
  int exp_ovf_cnt = 0;
  int cut_full_cnt = 0;
  int exp_words_left = 0;

  logic exp_en_q = 0;
  logic [31:0] exp_data_q = '0;
  logic exp_last_q = 0;

  logic fifo_full;
  logic tx_fits;
  logic fifo_rd_en = 1;
  logic fifo_empty;
  logic fifo_read_out = 0;
  logic [31:0] fifo_rd_data;
  logic fifo_rd_last;
  logic [32:0] exp_fifo_q[$];
  logic [32:0] exp_fifo_word;

  always #5 hclk = ~hclk;

  mm_to_stream dut (
      .hclk(hclk),
      .hrst_n(hrst_n),
      .write_tx_len(write_tx_len),
      .write_tx_data(write_tx_data),
      .wdata(wdata),
      .full(fifo_full),
      .wr_en(wr_en),
      .wr_data(wr_data),
      .wr_last(wr_last),
      .frame_open(frame_open),
      .set_tx_err(set_tx_err),
      .wr_bad(wr_bad),
      .set_tx_ovf(set_tx_ovf)
  );

  frame_fifo #(
      .WIDTH(32),
      .DEPTH(FifoDepth)
  ) u_fifo (
      .wr_clk(hclk),
      .wr_rst_n(hrst_n),
      .wr_en(wr_en),
      .wr_data(wr_data),
      .wr_last(wr_last),
      .wr_bad(wr_bad),
      .wr_len('0),
      .full(fifo_full),
      .tx_fits(tx_fits),
      .tx_drained(),
      .count_frame(),
      .drop_full(),
      .drop_bad(),
      .rd_clk(hclk),
      .rd_rst_n(hrst_n),
      .rd_en(fifo_rd_en),
      .rd_data(fifo_rd_data),
      .rd_last(fifo_rd_last),
      .empty(fifo_empty)
  );

  stream_checker #(
      .WIDTH(32)
  ) u_rules (
      .clk(hclk),
      .rst_n(hrst_n),
      .valid(wr_en),
      .ready(1'b1),
      .data(wr_data),
      .last(wr_last),
      .bad(wr_bad),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  task automatic do_reset();
    hrst_n = 1'b0;
    write_tx_len = 1'b0;
    write_tx_data = 1'b0;
    wdata = '0;
    repeat (3) @(posedge hclk);
    #1 hrst_n = 1'b1;
  endtask  // Automatic

  task automatic do_verdict();
    repeat (3) @(posedge hclk);
    errors += u_rules.errors;
    if (u_rules.frames < MaxLenBytes) begin
      $fatal(1, "TB UNDER-RAN: rules saw %0d frames", u_rules.frames);
    end else if (checks < ClkChecks * num_clks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks,
             ClkChecks * num_clks);
    end else if (num_tests != NumTests || num_bad_lens < MinBadLens) begin
      $fatal(1, "TB UNDER-RAN: %0d tests and %0d bad lengths, expected %0d and %0d", num_tests,
             num_bad_lens, NumTests, MinBadLens);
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

  task automatic write_len(input int len);
    wdata = len;
    write_tx_len = 1'b1;
    @(posedge hclk);
    #1;
    write_tx_len = 1'b0;
  endtask  // Automatic

  task automatic write_word(input logic [31:0] data);
    wdata = data;
    write_tx_data = 1'b1;
    @(posedge hclk);
    #1;
    write_tx_data = 1'b0;
  endtask  // Automatic

  task automatic send_frame(input int len);
    int num_words = len_to_words(len);
    exp_len  = len;
    exp_last = 1'b0;
    exp_en   = 1'b1;
    exp_fifo_q.push_back({1'b0, exp_len});
    write_len(exp_len);
    exp_bad = 1'b0;
    exp_err = 1'b0;
    for (int i = 0; i < num_words; i++) begin
      exp_data = $urandom;
      exp_last = (i == num_words - 1);
      exp_fifo_q.push_back({exp_last, exp_data});
      write_word(exp_data);
    end
    exp_en   = 1'b0;
    exp_last = 1'b0;
  endtask  // Automatic

  task automatic send_extra_word();
    exp_err = 1'b1;
    write_word($urandom);
    exp_err = 1'b0;
  endtask  // Automatic

  task automatic send_partial_frame(input int len, input int words_sent);
    int num_words = len_to_words(len);
    exp_len  = len;
    exp_last = 1'b0;
    exp_en   = 1'b1;
    write_len(exp_len);
    exp_bad = 1'b0;
    exp_err = 1'b0;
    for (int i = 0; i < words_sent; i++) begin
      exp_data = $urandom;
      exp_last = (i == num_words - 1);
      write_word(exp_data);
    end
    exp_en   = 1'b0;
    exp_last = 1'b0;
    exp_bad  = 1'b1;
    exp_err  = 1'b1;
  endtask  // Automatic

  task automatic send_bad_len(input int len);
    exp_err = 1'b1;
    write_len(len);
    num_bad_lens++;
    exp_bad = 1'b0;
    exp_err = 1'b0;
    repeat ($urandom_range(MaxExtraWords, 0)) send_extra_word();
  endtask  // Automatic

  task automatic drain_fifo();
    repeat (2 * FifoDepth) @(posedge hclk);
    check("fifo words missing", exp_fifo_q.size(), 0);
    #1;
  endtask  // Automatic

  // Second frame overflows
  task automatic test_overflow(input int len);
    int ovf_before = exp_ovf_cnt;
    fifo_rd_en = 1'b0;
    send_frame(MaxLenBytes);
    send_frame(len);
    @(posedge hclk);
    #1;
    repeat (len_to_words(len) + 1) exp_fifo_word = exp_fifo_q.pop_back();
    check("overflow reached", 32'(exp_ovf_cnt > ovf_before), 32'(1));
    fifo_rd_en = 1'b1;
    drain_fifo();
    send_frame($urandom_range(MaxLenBytes, 1));
    drain_fifo();
    num_tests++;
  endtask  // Automatic

  task automatic test_tx_fits(input int len, input logic exp_fits);
    check("tx_fits when empty", 32'(tx_fits), 32'(1));
    fifo_rd_en = 1'b0;
    send_frame(len);
    check("tx_fits after last write", 32'(tx_fits), 32'(exp_fits));
    @(posedge hclk);
    #1;
    check("tx_fits after frame", 32'(tx_fits), 32'(exp_fits));
    fifo_rd_en = 1'b1;
    drain_fifo();
    check("tx_fits after drain", 32'(tx_fits), 32'(1));
    num_tests++;
  endtask  // Automatic

  task automatic test_exact_fit();
    int ovf_before = exp_ovf_cnt;
    fifo_rd_en = 1'b0;
    send_frame(MaxLenBytes);
    send_frame(FitLen);
    @(posedge hclk);
    #1;
    check("fifo full", 32'(fifo_full), 32'(1));
    check("no overflow", 32'(exp_ovf_cnt), 32'(ovf_before));
    fifo_rd_en = 1'b1;
    drain_fifo();
    num_tests++;
  endtask  // Automatic

  // Length word finds none
  task automatic test_full_len(input int len, input int words_before_room);
    int ovf_before = exp_ovf_cnt;
    fifo_rd_en = 1'b0;
    send_frame(MaxLenBytes);
    send_frame(FitLen);
    @(posedge hclk);
    #1;
    check("full before length", 32'(fifo_full), 32'(1));
    fork
      send_frame(len);
      begin
        repeat (words_before_room) @(posedge hclk);
        #1 fifo_rd_en = 1'b1;
      end
    join
    @(posedge hclk);
    #1;
    repeat (len_to_words(len) + 1) exp_fifo_word = exp_fifo_q.pop_back();
    check("length lost", 32'(exp_ovf_cnt > ovf_before), 32'(1));
    drain_fifo();
    send_frame($urandom_range(MaxLenBytes, 1));
    drain_fifo();
    num_tests++;
  endtask  // Automatic

  // Cut frame then good
  task automatic test_full_cut(input int words_sent, input int len);
    fifo_rd_en = 1'b0;
    send_frame(MaxLenBytes);
    send_partial_frame(MaxLenBytes, words_sent);
    send_frame(len);
    @(posedge hclk);
    #1;
    fifo_rd_en = 1'b1;
    drain_fifo();
    num_tests++;
  endtask  // Automatic

  // Writes nothing after release
  task automatic test_reset_write();
    hrst_n = 1'b0;
    write_len(MaxLenBytes);
    hrst_n = 1'b1;
    repeat (3) @(posedge hclk);
    #1;
    num_tests++;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, mm_to_stream_tb);
    do_reset();

    // Bad lengths
    send_bad_len(0);
    send_bad_len(MaxLenBytes + 1);

    // Len sweep
    for (int i = 1; i <= MaxLenBytes; i++) begin
      // Unfinished frame
      if ($urandom_range(ExtraOneIn, 1) == 1) begin
        repeat ($urandom_range(MaxExtraWords, 1))
            send_partial_frame(i, len_to_words(i) / $urandom_range(3, 2));
      end

      // Bad length
      if ($urandom_range(ExtraOneIn, 1) == 1) begin
        case ($urandom_range(2, 0))
          0: send_bad_len(0);
          1: send_bad_len(MaxLenBytes + 1);
          default: send_bad_len($urandom | 32'h800);
        endcase
      end

      send_frame(i);

      // Extra word post-last
      if ($urandom_range(ExtraOneIn, 1) == 1) begin
        repeat ($urandom_range(MaxExtraWords, 1)) send_extra_word();
      end
    end

    drain_fifo();

    // Room for largest frame
    test_tx_fits(FitLen, 1'b1);
    test_tx_fits(FitLen + 1, 1'b0);
    test_tx_fits(MaxLenBytes, 1'b0);

    // Full FIFO
    test_exact_fit();
    test_overflow(FitLen + 1);
    test_overflow(MaxLenBytes);
    repeat (OverflowRuns) test_overflow($urandom_range(MaxLenBytes, FitLen + 1));

    // Length at full FIFO
    for (int i = 2; i < FullRuns; i++) test_full_len($urandom_range(MaxLenBytes, 4 * i), i);
    for (int i = -CutSpan; i <= CutSpan; i++) begin
      test_full_cut(len_to_words(FitLen) + i, $urandom_range(FitLen, 1));
      test_full_cut(len_to_words(FitLen) + i, FitLen);
    end
    check("cut at full FIFO", 32'(cut_full_cnt != 0), 32'(1));

    // Every bad 11-bit length
    for (int i = MaxLenBytes + 1; i < LenValues; i++) send_bad_len(i);
    for (int i = $clog2(LenValues); i < 32; i++) send_bad_len(1 << i);

    test_reset_write();
    do_verdict();
  end

  // Words owed by software
  always @(posedge hclk) begin
    if (!hrst_n) exp_words_left = 0;
    else if (write_tx_len) exp_words_left = (wdata <= 32'(MaxLenBytes)) ? len_to_words(wdata) : 0;
    else if (write_tx_data && exp_words_left > 0) exp_words_left--;
  end

  always @(negedge hclk) begin
    check("frame_open", 32'(frame_open), 32'(exp_words_left > 0));
    check("wr_en", 32'(wr_en), 32'(exp_en_q || exp_bad));
    check("set_tx_err", 32'(set_tx_err), 32'(exp_err));
    check("wr_bad", 32'(wr_bad), 32'(exp_bad));
    exp_ovf = (exp_en_q || exp_bad) && fifo_full;
    if (exp_ovf) exp_ovf_cnt++;
    if (exp_bad && fifo_full) cut_full_cnt++;
    check("set_tx_ovf", 32'(set_tx_ovf), 32'(exp_ovf));
    if (exp_en_q || exp_bad) begin
      check("wr_last", 32'(wr_last), 32'(exp_last_q || exp_bad));
    end
    if (exp_en_q && !exp_bad) begin
      check("wr_data", wr_data, exp_data_q);
    end
    exp_en_q   = exp_en;
    exp_data_q = write_tx_len ? exp_len : exp_data;
    exp_last_q = exp_last;
  end

  always @(negedge hclk) num_clks++;

  always @(posedge hclk) fifo_read_out <= hrst_n && fifo_rd_en && !fifo_empty;

  // Only complete frames
  always @(negedge hclk) begin
    if (fifo_read_out) begin
      if (exp_fifo_q.size() == 0) begin
        check("fifo extra word", 1, 0);
      end else begin
        exp_fifo_word = exp_fifo_q.pop_front();
        check("fifo data", fifo_rd_data, exp_fifo_word[31:0]);
        check("fifo last", 32'(fifo_rd_last), 32'(exp_fifo_word[32]));
      end
    end
  end

  initial begin
    repeat (TimeoutClks) @(posedge hclk);
    $fatal(1, "TB TIMEOUT: %0d checks done", checks);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors + u_rules.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors + u_rules.errors);
    end
  end

endmodule

`default_nettype wire
