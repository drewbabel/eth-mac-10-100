`default_nettype none

module frame_fifo_len_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int TimeoutClks = 2_000_000;
  localparam int NumFrames = 2000;

  int checks;
  int errors;
  int max_errors;

  frame_fifo_len_bench #(
      .LEN_ENTRIES(1),
      .NUM_FRAMES (NumFrames)
  ) len_bench ();

  task automatic do_verdict();
    checks = len_bench.checks;
    errors = len_bench.errors;
    if (checks < NumFrames) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, NumFrames);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, frame_fifo_len_tb);
    wait (len_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge len_bench.wr_clk);
    $fatal(1, "TB TIMEOUT: %0d words still expected", len_bench.expect_data.size());
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (len_bench.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", len_bench.errors);
    end
  end

endmodule

module frame_fifo_len_bench #(
    parameter int LEN_ENTRIES = 0,
    parameter int NUM_FRAMES  = 1
) ();

  localparam int Width = 32;
  localparam int Depth = 16;
  localparam int LenBits = 11;
  localparam int MaxLen = 48;
  localparam int StallEvery = 600;
  localparam int StallClks = 120;
  localparam int SettleClks = 200;
  localparam int MinGapClks = 80;
  localparam int NumFits = 40;
  localparam int FitWords = Depth - 2 * LEN_ENTRIES;  // One length kept free
  localparam int RdHalfSlow = 7;
  localparam int RdHalfFast = 2;

  int checks = 0;
  int errors = 0;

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
  int bad_drops = 0;
  int full_drops = 0;
  int stored = 0;
  int read_frames = 0;
  int rd_clks = 0;
  logic read_out = 1'b0;
  logic [Width-1:0] exp_data;
  logic exp_last;
  logic stalled;
  logic done = 1'b0;
  logic rd_fast = 1'b0;
  logic hold_reads = 1'b0;

  always #5 wr_clk = ~wr_clk;
  always begin
    if (rd_fast) #(RdHalfFast);
    else #(RdHalfSlow);
    rd_clk = ~rd_clk;
  end

  frame_fifo #(
      .WIDTH(Width),
      .DEPTH(Depth),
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
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic send_random();
    send_frame(1 + $urandom_range(MaxLen - 1), 2'($urandom) == 2'b00);
  endtask  // Automatic

  // Longest frame and one more
  task automatic test_capacity();
    int hits0;
    for (int i = 0; i < NumFits; i++) begin
      while (expect_data.size() != 0) @(posedge rd_clk);
      repeat (SettleClks) @(posedge rd_clk);
      hold_reads = 1'b1;
      @(posedge wr_clk);
      hits0 = full_hits;
      send_frame(4 * (FitWords + i % 2), 1'b0);
      check("longest frame fits", 32'(full_hits != hits0), 32'(i % 2));
      check("frame waits", 32'(empty), 32'(i % 2));
      hold_reads = 1'b0;
      repeat (i % 5) send_random();
    end
  endtask  // Automatic

  task automatic send_frame(input int len, input logic bad);
    int words = (len + 3) / 4;
    int hits0 = full_hits;
    logic [Width-1:0] data[$];
    for (int i = 0; i < words; i++) begin
      if (2'($urandom) == 2'b00) begin
        #1 wr_en = 1'b0;
        repeat (1 + int'(2'($urandom))) @(posedge wr_clk);
      end
      #1 wr_en = 1'b1;
      wr_data = $urandom;
      wr_last = (i == words - 1);
      wr_bad  = bad && (i == words - 1);
      wr_len  = (i == words - 1) ? LenBits'(len) : LenBits'($urandom);
      data.push_back(wr_data);
      @(posedge wr_clk);
    end
    #1 wr_en = 1'b0;
    wr_last = 1'b0;
    wr_bad  = 1'b0;
    wr_len  = LenBits'($urandom);
    if (bad) begin
      bad_drops++;
    end else if (full_hits != hits0) begin
      full_drops++;
    end else begin
      kept++;
      if (LEN_ENTRIES != 0) begin
        expect_data.push_back(Width'(len));
        expect_last.push_back(1'b0);
      end
      for (int i = 0; i < words; i++) begin
        expect_data.push_back(data[i]);
        expect_last.push_back(i == words - 1);
      end
      if (LEN_ENTRIES == 0) stored++;
    end
    @(posedge wr_clk);
    if (LEN_ENTRIES != 0 && !bad && full_hits == hits0) stored++;
    repeat (MinGapClks + int'(2'($urandom))) @(posedge wr_clk);
  endtask  // Automatic

  initial begin
    do_reset();

    for (int f = 0; f < NUM_FRAMES; f++) begin
      if (f == NUM_FRAMES / 2) rd_fast = 1'b1;
      send_random();
    end
    test_capacity();

    while (expect_data.size() != 0) @(posedge rd_clk);
    repeat (SettleClks) @(posedge rd_clk);
    check("empty at end", 32'(empty), 32'(1));
    check("frames kept", 32'(kept > 0), 32'(1));
    check("bad frames seen", 32'(bad_drops > 0), 32'(1));
    check("full drops seen", 32'(full_drops > 0), 32'(1));
    check("frames read", 32'(read_frames), 32'(kept));
    done = 1'b1;
  end

  always @(negedge wr_clk) begin
    if (wr_en && full) full_hits <= full_hits + 1;
  end

  assign stalled = hold_reads || (rd_clks % StallEvery) < StallClks;

  always @(posedge rd_clk) begin
    rd_clks <= rd_clks + 1;
    rd_en   <= !stalled && (2'($urandom) != 2'b00);
  end

  always @(posedge rd_clk) begin
    if (read_out) begin
      if (expect_data.size() == 0) begin
        check("word past the last frame", 32'(1), 32'(0));
      end else begin
        exp_data = expect_data.pop_front();
        exp_last = expect_last.pop_front();
        check("word", rd_data, exp_data);
        check("last", 32'(rd_last), 32'(exp_last));
        if (exp_last) read_frames++;
      end
    end
    if (rd_rst_n && !empty) check("stored before length", 32'(stored > read_frames), 32'(1));
    read_out <= rd_en && !empty;
  end

endmodule

`default_nettype wire
