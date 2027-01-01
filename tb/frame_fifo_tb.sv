`default_nettype none

module frame_fifo_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int Width = 8;
  localparam int Depth = 16;
  localparam int LenBits = 11;
  localparam int NumFrames = 2000;
  localparam int MaxLen = 12;
  localparam int StallEvery = 600;
  localparam int StallClks = 120;
  localparam int SettleClks = 200;
  localparam int TimeoutClks = 2_000_000;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;
  int min_checks;
  int counts_off;

  logic wr_clk = 0;
  logic rd_clk = 0;
  logic wr_rst_n;
  logic rd_rst_n;
  logic wr_en;
  logic [Width-1:0] wr_data;
  logic wr_last;
  logic wr_bad;
  logic [LenBits-1:0] wr_len;
  logic full;
  logic rd_en = 1'b0;
  logic [Width-1:0] rd_data;
  logic rd_last;
  logic empty;

  logic [Width-1:0] expect_data[$];
  logic expect_last[$];
  int full_hits = 0;
  int kept = 0;
  int bytes_kept = 0;
  int bad_drops = 0;
  int full_drops = 0;
  int rd_clks = 0;
  logic read_out = 1'b0;
  logic [Width-1:0] exp_data;
  logic exp_last;
  logic stalled;

  always #5 wr_clk = ~wr_clk;
  always #7 rd_clk = ~rd_clk;

  frame_fifo #(
      .WIDTH(Width),
      .DEPTH(Depth)
  ) dut (
      .wr_clk(wr_clk),
      .wr_rst_n(wr_rst_n),
      .wr_en(wr_en),
      .wr_data(wr_data),
      .wr_last(wr_last),
      .wr_bad(wr_bad),
      .wr_len(wr_len),
      .full(full),
      .rd_clk(rd_clk),
      .rd_rst_n(rd_rst_n),
      .rd_en(rd_en),
      .rd_data(rd_data),
      .rd_last(rd_last),
      .empty(empty),
      .tx_fits(),
      .tx_drained(),
      .count_frame(),
      .drop_full(),
      .drop_bad()
  );

  task automatic do_reset();
    wr_rst_n = 1'b0;
    rd_rst_n = 1'b0;
    wr_en = 1'b0;
    wr_data = '0;
    wr_last = 1'b0;
    wr_bad = 1'b0;
    wr_len = '0;
    repeat (5) @(posedge wr_clk);
    repeat (5) @(posedge rd_clk);
    #1 wr_rst_n = 1'b1;
    rd_rst_n = 1'b1;
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  frame_fifo_bench #(
      .WIDTH (1),
      .DEPTH (4),
      .ROUNDS(100)
  ) bit_bench ();

  frame_fifo_bench #(
      .WIDTH (8),
      .DEPTH (16),
      .ROUNDS(100)
  ) byte_bench ();

  frame_fifo_bench #(
      .WIDTH (32),
      .DEPTH (512),
      .ROUNDS(4)
  ) mac_bench ();

  frame_fifo_bench #(
      .WIDTH(11),
      .DEPTH(4),
      .LEN_ENTRIES(1),
      .ROUNDS(100)
  ) small_len_bench ();

  frame_fifo_bench #(
      .WIDTH(32),
      .DEPTH(16),
      .LEN_ENTRIES(1),
      .ROUNDS(100)
  ) len_bench ();

  frame_fifo_bench #(
      .WIDTH(32),
      .DEPTH(512),
      .LEN_ENTRIES(1),
      .ROUNDS(4)
  ) mac_len_bench ();

  // Too shallow for frame
  frame_fifo_bench #(
      .WIDTH (32),
      .DEPTH (128),
      .ROUNDS(2)
  ) shallow_bench ();

  task automatic add_benches();
    wait (bit_bench.done && byte_bench.done && mac_bench.done);
    wait (small_len_bench.done && len_bench.done && mac_len_bench.done);
    wait (shallow_bench.done);
    checks += bit_bench.checks + byte_bench.checks + mac_bench.checks;
    checks += small_len_bench.checks + len_bench.checks + mac_len_bench.checks;
    checks += shallow_bench.checks;
    errors += bit_bench.errors + byte_bench.errors + mac_bench.errors;
    errors += small_len_bench.errors + len_bench.errors + mac_len_bench.errors;
    errors += shallow_bench.errors;
    min_checks = bit_bench.min_checks + byte_bench.min_checks + mac_bench.min_checks;
    min_checks += small_len_bench.min_checks + len_bench.min_checks + mac_len_bench.min_checks;
    min_checks += shallow_bench.min_checks + bytes_kept;
    counts_off = 32'(bit_bench.count_off) + 32'(byte_bench.count_off) + 32'(mac_bench.count_off);
    counts_off += 32'(small_len_bench.count_off) + 32'(len_bench.count_off);
    counts_off += 32'(mac_len_bench.count_off) + 32'(shallow_bench.count_off);
  endtask  // Automatic

  task automatic do_verdict();
    if (checks < min_checks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, min_checks);
    end else if (counts_off != 0) begin
      $fatal(1, "TB UNDER-RAN: %0d sizes ran too few tests", counts_off);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic send_frame();
    int len = 1 + $urandom_range(MaxLen - 1);
    logic bad = 2'($urandom) == 2'b00;
    int hits0 = full_hits;
    logic [Width-1:0] bytes[$];
    for (int i = 0; i < len; i++) begin
      if (2'($urandom) == 2'b00) begin
        #1 wr_en = 1'b0;
        repeat (1 + int'(2'($urandom))) @(posedge wr_clk);
      end
      #1 wr_en = 1'b1;
      wr_data = Width'($urandom);
      wr_last = (i == len - 1);
      wr_bad  = bad && (i == len - 1);
      wr_len  = LenBits'($urandom);
      bytes.push_back(wr_data);
      @(posedge wr_clk);
    end
    #1 wr_en = 1'b0;
    wr_last = 1'b0;
    wr_bad  = 1'b0;
    if (bad) begin
      bad_drops++;
    end else if (full_hits != hits0) begin
      full_drops++;
    end else begin
      kept++;
      bytes_kept += len;
      for (int i = 0; i < len; i++) begin
        expect_data.push_back(bytes[i]);
        expect_last.push_back(i == len - 1);
      end
    end
    repeat (int'(3'($urandom))) @(posedge wr_clk);
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, frame_fifo_tb);
    do_reset();

    for (int f = 0; f < NumFrames; f++) send_frame();

    while (expect_data.size() != 0) @(posedge rd_clk);
    repeat (SettleClks) @(posedge rd_clk);
    check("empty at end", 32'(empty), 32'(1));
    check("frames kept", 32'(kept > 0), 32'(1));
    check("bad frames seen", 32'(bad_drops > 0), 32'(1));
    check("full drops seen", 32'(full_drops > 0), 32'(1));
    add_benches();
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge wr_clk);
    $fatal(1, "TB TIMEOUT: %0d bytes still expected", expect_data.size());
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

  always @(posedge wr_clk) begin
    if (wr_en && full) full_hits <= full_hits + 1;
  end

  assign stalled = (rd_clks % StallEvery) < StallClks;

  always @(posedge rd_clk) begin
    rd_clks <= rd_clks + 1;
    rd_en   <= !stalled && (2'($urandom) != 2'b00);
  end

  always @(posedge rd_clk) begin
    if (read_out) begin
      if (expect_data.size() == 0) begin
        check("byte past the last frame", 32'(1), 32'(0));
      end else begin
        exp_data = expect_data.pop_front();
        exp_last = expect_last.pop_front();
        check("byte", 32'({rd_last, rd_data}), 32'({exp_last, exp_data}));
      end
    end
    read_out <= rd_en && !empty;
  end

endmodule

module frame_fifo_bench #(
    parameter int WIDTH = 8,
    parameter int DEPTH = 16,
    parameter int LEN_ENTRIES = 0,
    parameter int ROUNDS = 1
) ();

  localparam int LenBits = 11;
  localparam int RoomWords = DEPTH - 2 * LEN_ENTRIES;
  localparam int OneWordFrames = DEPTH / (1 + LEN_ENTRIES);
  localparam int MaxFrameBytes = 1518;
  localparam int BytesPerWord = 4;
  localparam int LenWords = 1;
  localparam int FitWords = (MaxFrameBytes + BytesPerWord - 1) / BytesPerWord + LenWords;
  localparam int FitData = FitWords - LEN_ENTRIES;
  localparam int FitRounds = 2;
  localparam int FitFrames = 6;
  localparam int SlowFrames = 20;
  localparam int WrapFills = 5;
  localparam int StreamFrames = 2 * DEPTH + 16;
  localparam int SyncIdleClks = 8;
  localparam int NumResets = 100;
  localparam logic HasFits = (DEPTH >= FitWords);
  localparam logic HasLenStream = HasFits && LEN_ENTRIES != 0;
  localparam int NumTests =
      7 + ROUNDS + 2 * FitRounds * int'(HasFits) + int'(HasLenStream);
  localparam int ClkChecks = 3;
  localparam int FramesPerRound = 24;
  localparam int WrHalf = 5;
  localparam int WrHalfSlow = 24;
  localparam int RdHalfMin = 3;
  localparam int RdHalfMax = 12;
  localparam int SettleClks = 8;
  localparam int WaitClks = 64 * DEPTH + 1000;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;
  logic done = 1'b0;
  int num_clks = 0;
  int num_tests = 0;
  int min_checks;
  logic count_off;

  logic wr_clk = 0;
  logic rd_clk = 0;
  logic wr_rst_n = 1'b0;
  logic rd_rst_n = 1'b0;
  logic wr_en = 1'b0;
  logic [WIDTH-1:0] wr_data = '0;
  logic wr_last = 1'b0;
  logic wr_bad = 1'b0;
  logic [LenBits-1:0] wr_len = '0;
  logic full;
  logic tx_fits;
  logic tx_drained;
  logic count_frame;
  logic drop_full;
  logic drop_bad;
  logic rd_en = 1'b0;
  logic [WIDTH-1:0] rd_data;
  logic rd_last;
  logic empty;

  // Stimulus knobs
  int wr_half = WrHalf;
  int rd_half = 7;
  int rd_pct = 0;
  int gap_pct = 0;
  logic rd_when_ready = 1'b0;
  logic wr_when_ready = 1'b0;
  logic quiet_reset = 1'b0;

  // Write side model
  logic live = 1'b0;
  logic [WIDTH:0] frame_words[$];
  logic [WIDTH:0] stored_words[$];
  logic [LenBits-1:0] frame_len;
  logic skip_frame = 1'b0;
  logic count_next = 1'b0;
  logic full_early;
  logic wr_rst_q = 1'b0;
  logic drained_early;
  int entries = 0;
  int frames_stored = 0;
  int reads_seen = 0;
  int reads_synced = 0;

  // Read side model
  logic [WIDTH:0] exp_word;
  logic exp_vld = 1'b0;
  logic empty_early;
  int reads = 0;
  int frames_read = 0;
  int frames_seen = 0;
  int frames_synced = 0;

  // Reached situations
  int full_clks = 0;
  int bad_drops = 0;
  int full_drops = 0;
  int full_last_drops = 0;
  int kept = 0;
  int busy_resets = 0;
  int fits_clks = 0;
  int no_fit_clks = 0;
  int drained_clks = 0;
  int unread_clks = 0;
  int full_events = 0;
  int bad_events = 0;
  int both_events = 0;
  int count_events = 0;

  assign min_checks = ClkChecks * num_clks;
  assign count_off  = num_tests != NumTests;

  always begin
    repeat (wr_half) #1;
    wr_clk = !done && !wr_clk;
  end

  always begin
    repeat (rd_half) #1;
    rd_clk = !done && !rd_clk;
  end

  frame_fifo #(
      .WIDTH(WIDTH),
      .DEPTH(DEPTH),
      .LEN_ENTRIES(LEN_ENTRIES)
  ) dut (
      .wr_clk(wr_clk),
      .wr_rst_n(wr_rst_n),
      .wr_en(wr_en),
      .wr_data(wr_data),
      .wr_last(wr_last),
      .wr_bad(wr_bad),
      .wr_len(wr_len),
      .full(full),
      .rd_clk(rd_clk),
      .rd_rst_n(rd_rst_n),
      .rd_en(rd_en),
      .rd_data(rd_data),
      .rd_last(rd_last),
      .empty(empty),
      .tx_fits(tx_fits),
      .tx_drained(tx_drained),
      .count_frame(count_frame),
      .drop_full(drop_full),
      .drop_bad(drop_bad)
  );

  task automatic check(input string name, input logic [WIDTH:0] got, input logic [WIDTH:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  // Inputs settle before edge
  task automatic drive(input logic en, input logic last, input logic bad);
    #1 wr_en = 1'($urandom);
    wr_data = WIDTH'($urandom);
    wr_last = 1'($urandom);
    wr_bad  = 1'($urandom);
    wr_len  = LenBits'($urandom);
    @(negedge wr_clk);
    #1 wr_en = en;
    wr_data = WIDTH'($urandom);
    wr_last = last;
    wr_bad  = bad;
    wr_len  = LenBits'($urandom);
    @(posedge wr_clk);
  endtask  // Automatic

  task automatic idle(input int clks);
    repeat (clks) drive(1'b0, 1'($urandom), 1'($urandom));
  endtask  // Automatic

  task automatic send_frame(input int len, input logic bad);
    int waited = 0;
    for (int i = 0; i < len; i++) begin
      while ($urandom_range(99) < gap_pct) idle(1);
      while (wr_when_ready && full && waited < WaitClks) begin
        idle(1);
        waited++;
      end
      drive(1'b1, i == len - 1, (i == len - 1) ? bad : 1'($urandom));
    end
    if (wr_when_ready) check("full lets frame in", (WIDTH + 1)'(waited < WaitClks), 1);
    if (LEN_ENTRIES != 0) idle(1);
  endtask  // Automatic

  task automatic drain();
    int waited = 0;
    if (rd_pct == 0) rd_pct = 100;
    while ((stored_words.size() != 0 || count_next) && waited < WaitClks) begin
      idle(1);
      waited++;
    end
    idle(SettleClks * RdHalfMax / WrHalf);
    check("all words read", (WIDTH + 1)'(stored_words.size() == 0), 1);
    check("empty after last word", (WIDTH + 1)'(empty), 1);
    check("room after last word", (WIDTH + 1)'(full), 0);
    check("drained after last word", (WIDTH + 1)'(tx_drained), 1);
  endtask  // Automatic

  task automatic release_wr();
    @(negedge wr_clk);
    #1 wr_en = 1'b0;
    wr_rst_n = 1'b1;
    @(posedge wr_clk);
    idle(int'(2'($urandom)));
  endtask  // Automatic

  // Inputs stay random
  task automatic do_reset();
    int wr_first = quiet_reset ? 0 : int'(1'($urandom));
    int busy_clks = quiet_reset ? 0 : int'(2'($urandom));
    if (live && (stored_words.size() != 0 || frame_words.size() != 0)) busy_resets++;
    #1 live = 1'b0;
    fork
      begin
        @(negedge wr_clk);
        #1 wr_rst_n = 1'b0;
        @(posedge wr_clk);
        repeat (busy_clks) drive(1'($urandom), 1'($urandom), 1'($urandom));
      end
      begin
        @(negedge rd_clk);
        #1 rd_rst_n = 1'b0;
        repeat (1 + int'(2'($urandom))) @(posedge rd_clk);
      end
    join
    #1 stored_words.delete();
    check("empty in reset", (WIDTH + 1)'(empty), 1);
    check("not full in reset", (WIDTH + 1)'(full), 0);
    check("drained in reset", (WIDTH + 1)'(tx_drained), 1);
    check("fits in reset", (WIDTH + 1)'(tx_fits), (WIDTH + 1)'(DEPTH - LEN_ENTRIES >= FitWords));
    live = 1'b1;
    if (wr_first != 0) begin
      release_wr();
      if (1'($urandom)) send_frame(RoomWords + 1, 1'b0);
      if (1'($urandom)) send_frame(RoomWords, 1'b0);
      idle(int'(3'($urandom)));
    end
    @(negedge rd_clk);
    #1 rd_rst_n = 1'b1;
    if (wr_first == 0) release_wr();
    @(posedge wr_clk);
  endtask  // Automatic

  // Frame sizes around full
  task automatic test_room();
    for (int extra = -1; extra <= 3; extra++) begin
      rd_pct = 0;
      send_frame(RoomWords + extra, 1'b0);
      idle(2);
      send_frame(1, 1'b0);
      idle(2);
      drain();
      rd_pct = 0;
      send_frame(RoomWords, 1'b1);
      idle(2);
      send_frame(RoomWords + 1 + 2 * LEN_ENTRIES, 1'b1);
      idle(2);
      send_frame(RoomWords, 1'b0);
      idle(2);
      drain();
    end
    num_tests++;
  endtask  // Automatic

  // Pointers wrap near full
  task automatic test_stream(input int pct, input int len_max);
    rd_half = $urandom_range(RdHalfMax, RdHalfMin);
    rd_pct = pct;
    gap_pct = 0;
    rd_when_ready = 1'b0;
    wr_when_ready = 1'b1;
    for (int f = 0; f < StreamFrames; f++) begin
      send_frame(1 + $urandom_range(len_max - 1), 3'($urandom) == 3'b000);
      if (pct == 100) idle(SyncIdleClks);
    end
    wr_when_ready = 1'b0;
    drain();
    num_tests++;
  endtask  // Automatic

  // Largest frame stored whole
  task automatic send_full_size();
    int kept0 = kept;
    int drops0 = full_drops;
    send_frame(FitData, 1'b0);
    idle(2);
    check("full size frame kept", (WIDTH + 1)'(kept - kept0), 1);
    check("full size frame no drop", (WIDTH + 1)'(full_drops - drops0), 0);
  endtask  // Automatic

  // Room around largest frame
  task automatic test_fits_edge();
    for (int extra = -2; extra <= 2; extra++) begin
      drain();
      rd_pct = 0;
      idle(SyncIdleClks);
      send_frame(DEPTH - FitWords - extra - 2 * LEN_ENTRIES, 1'b0);
      idle(2);
      check("fits at edge", (WIDTH + 1)'(tx_fits), (WIDTH + 1)'(extra >= 0));
      if (tx_fits) send_full_size();
    end
    drain();
    num_tests++;
  endtask  // Automatic

  // Write once it fits
  task automatic test_fits_wait();
    int waited;
    rd_half = $urandom_range(RdHalfMax, RdHalfMin);
    rd_pct = $urandom_range(100, 30);
    gap_pct = 0;
    for (int f = 0; f < FitFrames; f++) begin
      if (1'($urandom)) send_frame(1 + $urandom_range(DEPTH - FitWords), 2'($urandom) == 2'b00);
      waited = 0;
      while (!tx_fits && waited < WaitClks) begin
        idle(1);
        waited++;
      end
      check("fits after reads", (WIDTH + 1)'(tx_fits), 1);
      send_full_size();
    end
    drain();
    num_tests++;
  endtask  // Automatic

  // Most frames at once
  task automatic test_one_word_frames();
    for (int f = 0; f < WrapFills; f++) begin
      rd_pct = 0;
      for (int i = 0; i < OneWordFrames + f; i++) send_frame(1, 1'b0);
      idle(2);
      drain();
    end
    num_tests++;
  endtask  // Automatic

  // Reader sees frame early
  task automatic test_slow_writer();
    wr_half = WrHalfSlow;
    rd_half = RdHalfMin;
    rd_pct = 100;
    gap_pct = 0;
    for (int f = 0; f < SlowFrames; f++) begin
      send_frame(1, 1'b0);
      idle(1);
    end
    drain();
    wr_half = WrHalf;
    num_tests++;
  endtask  // Automatic

  task automatic test_resets();
    for (int r = 0; r < NumResets; r++) begin
      rd_half = (1'($urandom)) ? RdHalfMax : RdHalfMin;
      rd_pct  = 100;
      repeat (3) send_frame(1 + $urandom_range(2), 1'b0);
      idle(int'(4'($urandom)));
      do_reset();
    end
    num_tests++;
  endtask  // Automatic

  // Reset forgets old frame
  task automatic test_reset_mid_frame();
    quiet_reset = 1'b1;
    for (int r = 0; r < 2; r++) begin
      rd_pct = 0;
      if (r == 0) repeat (DEPTH + 2) drive(1'b1, 1'b0, 1'b0);
      else drive(1'b1, 1'b1, 1'b0);
      do_reset();
      send_frame(1, 1'b0);
      idle(2);
      drain();
    end
    quiet_reset = 1'b0;
    num_tests++;
  endtask  // Automatic

  task automatic test_random();
    int top;
    wr_half = (3'($urandom) == 3'b000) ? WrHalfSlow : WrHalf;
    rd_half = (wr_half != WrHalf) ? RdHalfMin : $urandom_range(RdHalfMax, RdHalfMin);
    rd_pct = (2'($urandom) == 2'b00) ? 0 : $urandom_range(100, 10);
    gap_pct = (1'($urandom)) ? 0 : $urandom_range(60);
    rd_when_ready = 1'($urandom);
    wr_when_ready = (rd_pct != 0) && 1'($urandom);
    top = (1'($urandom)) ? RoomWords : 1 + RoomWords / 4;
    if (!wr_when_ready && 2'($urandom) == 2'b00) top = RoomWords + 4;
    for (int f = 0; f < FramesPerRound; f++) begin
      send_frame(1 + $urandom_range(top - 1), 2'($urandom) == 2'b00);
      if (1'($urandom)) idle(int'(3'($urandom)));
    end
    wr_when_ready = 1'b0;
    if (1'($urandom)) begin
      drain();
    end else begin
      repeat ($urandom_range(RoomWords - 1)) drive(1'b1, 1'b0, 1'($urandom));
      do_reset();
    end
    num_tests++;
  endtask  // Automatic

  initial begin
    @(posedge wr_clk);
    do_reset();
    drain();
    test_room();
    test_one_word_frames();
    test_stream(100, 1);
    test_stream(20, 2);
    test_slow_writer();
    test_resets();
    test_reset_mid_frame();
    if (HasFits) begin
      for (int r = 0; r < FitRounds; r++) begin
        test_fits_edge();
        test_fits_wait();
      end
      check("fits seen", (WIDTH + 1)'(fits_clks > 0), 1);
    end
    check("no fit seen", (WIDTH + 1)'(no_fit_clks > 0), 1);
    for (int r = 0; r < ROUNDS; r++) test_random();
    drain();
    // Every count at odd spacing
    if (HasLenStream) test_stream(100, 3);
    check("full seen", (WIDTH + 1)'(full_clks > 0), 1);
    check("drained seen", (WIDTH + 1)'(drained_clks > 0), 1);
    check("unread seen", (WIDTH + 1)'(unread_clks > 0), 1);
    check("frames kept", (WIDTH + 1)'(kept > 0), 1);
    check("bad drops seen", (WIDTH + 1)'(bad_drops > 0), 1);
    check("full drops seen", (WIDTH + 1)'(full_drops > 0), 1);
    check("last word drops seen", (WIDTH + 1)'(full_last_drops > 0), 1);
    check("busy resets seen", (WIDTH + 1)'(busy_resets > 0), 1);
    check("full events seen", (WIDTH + 1)'(full_events > 0), 1);
    check("bad events seen", (WIDTH + 1)'(bad_events > 0), 1);
    check("full and bad seen", (WIDTH + 1)'(both_events > 0), 1);
    check("stored events seen", (WIDTH + 1)'(count_events > 0), 1);
    done = 1'b1;
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

  // One event per frame
  task automatic check_events();
    logic last = wr_en && wr_last;
    logic lost = skip_frame || full;
    logic good = last && !lost && !wr_bad;
    logic exp_count = (LEN_ENTRIES != 0) ? count_next : good;
    check("drop_full", (WIDTH + 1)'(drop_full), (WIDTH + 1)'(last && lost && !wr_bad));
    check("drop_bad", (WIDTH + 1)'(drop_bad), (WIDTH + 1)'(last && wr_bad));
    check("count_frame", (WIDTH + 1)'(count_frame), (WIDTH + 1)'(exp_count));
    if (last && lost && !wr_bad) full_events++;
    if (last && lost && wr_bad) both_events++;
    if (last && wr_bad) bad_events++;
    if (exp_count) count_events++;
  endtask  // Automatic

  always @(posedge wr_clk) begin
    if (live && wr_rst_n) num_clks++;
  end

  // Entries used by writer
  always @(posedge wr_clk) begin
    if (live && wr_rst_n) check_events();
    if (live && wr_rst_n && full !== full_early) begin
      check("full between edges", (WIDTH + 1)'(full), (WIDTH + 1)'(full_early));
    end
    if (live && wr_rst_n && wr_rst_q) begin
      if (tx_fits) fits_clks++;
      else no_fit_clks++;
      if (DEPTH - used_entries() - int'(wr_en) + reads < FitWords)
        check("no fit without room", (WIDTH + 1)'(tx_fits), 0);
      if (DEPTH - entries - int'(wr_en) + reads_synced >= FitWords)
        check("fits with room", (WIDTH + 1)'(tx_fits), 1);
    end
    wr_rst_q = wr_rst_n;
    if (live && wr_rst_n && tx_drained !== drained_early) begin
      check("drained between edges", (WIDTH + 1)'(tx_drained), (WIDTH + 1)'(drained_early));
    end
    if (!wr_rst_n) begin
      frame_words.delete();
      skip_frame = 1'b0;
      count_next = 1'b0;
      entries = LEN_ENTRIES;
      frames_stored <= 0;
      reads_seen = 0;
      reads_synced = 0;
    end else begin
      reads_synced = reads_seen;
      reads_seen = reads;
      if (count_next) store_frame();
      if (wr_en && skip_frame) begin
        skip_frame = !wr_last;
      end else if (wr_en && full) begin
        full_drops++;
        if (wr_last) full_last_drops++;
        entries -= frame_words.size();
        frame_words.delete();
        skip_frame = !wr_last;
      end else if (wr_en && wr_last && wr_bad) begin
        bad_drops++;
        entries -= frame_words.size();
        frame_words.delete();
      end else if (wr_en) begin
        frame_words.push_back({wr_last, wr_data});
        entries++;
        if (wr_last) begin
          frame_len = wr_len;
          entries += LEN_ENTRIES;
          if (LEN_ENTRIES == 0) store_frame();
          else count_next = 1'b1;
        end
      end
    end
    #1 full_early = full;
    drained_early = tx_drained;
    if (live && wr_rst_n) begin
      if (full) full_clks++;
      if (entries - reads >= DEPTH) check("full with no room", (WIDTH + 1)'(full), 1);
      if (entries - reads_synced < DEPTH - LEN_ENTRIES)
        check("not full with room", (WIDTH + 1)'(full), 0);
      if (tx_drained) drained_clks++;
      else unread_clks++;
      if (used_entries() - reads != LEN_ENTRIES)
        check("not drained with words", (WIDTH + 1)'(tx_drained), 0);
      if (used_entries() - reads_synced == LEN_ENTRIES)
        check("drained with none", (WIDTH + 1)'(tx_drained), 1);
    end
  end

  // Next slot saved late
  function automatic int used_entries();
    used_entries = count_next ? entries - LEN_ENTRIES : entries;
  endfunction

  task automatic store_frame();
    if (LEN_ENTRIES != 0) stored_words.push_back((WIDTH + 1)'(frame_len));
    while (frame_words.size() != 0) stored_words.push_back(frame_words.pop_front());
    frames_stored <= frames_stored + 1;
    count_next = 1'b0;
    kept++;
  endtask  // Automatic

  always @(posedge rd_clk) begin
    #1 rd_en = 1'($urandom);
    @(negedge rd_clk);
    #1 rd_en = ($urandom_range(99) < rd_pct) && !(rd_when_ready && empty);
  end

  // Words owed to reader
  always @(posedge rd_clk) begin
    if (live && rd_rst_n) begin
      if (empty !== empty_early) begin
        check("empty between edges", (WIDTH + 1)'(empty), (WIDTH + 1)'(empty_early));
      end
      if (exp_vld && {rd_last, rd_data} !== exp_word) begin
        check("word held", {rd_last, rd_data}, exp_word);
      end
    end
    if (!rd_rst_n) begin
      exp_vld = 1'b0;
      reads <= 0;
      frames_read = 0;
      frames_seen = 0;
      frames_synced = 0;
    end else begin
      frames_synced = frames_seen;
      frames_seen = frames_stored;
      if (rd_en && empty) begin
        exp_vld = 1'b0;
      end else if (rd_en && stored_words.size() == 0) begin
        check("word past the last frame", 1, 0);
      end else if (rd_en) begin
        exp_word = stored_words.pop_front();
        exp_vld = 1'b1;
        reads <= reads + 1;
        if (exp_word[WIDTH]) frames_read++;
      end
    end
    #1 empty_early = empty;
    if (live && rd_rst_n) begin
      if (exp_vld) check("word", {rd_last, rd_data}, exp_word);
      if (frames_stored == frames_read) check("empty with no frame", (WIDTH + 1)'(empty), 1);
      if (frames_synced > frames_read) check("not empty with frame", (WIDTH + 1)'(empty), 0);
    end
  end

endmodule

`default_nettype wire
