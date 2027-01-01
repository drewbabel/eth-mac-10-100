`default_nettype none

module pulse_sync_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  int checks;
  int min_checks;
  int counts_off;
  int errors;
  int max_errors;

  // Quarter ns units
  pulse_sync_bench #(.DST_HALF(160)) mhz_12_bench ();
  pulse_sync_bench #(.DST_HALF(80)) mhz_25_bench ();
  pulse_sync_bench #(.DST_HALF(50)) mhz_40_bench ();
  pulse_sync_bench #(.DST_HALF(40)) mhz_50_bench ();
  pulse_sync_bench #(.DST_HALF(25)) mhz_80_bench ();
  pulse_sync_bench #(.DST_HALF(20)) mhz_100_bench ();

  assign checks = mhz_12_bench.checks + mhz_25_bench.checks + mhz_40_bench.checks +
      mhz_50_bench.checks + mhz_80_bench.checks + mhz_100_bench.checks;
  assign errors = mhz_12_bench.errors + mhz_25_bench.errors + mhz_40_bench.errors +
      mhz_50_bench.errors + mhz_80_bench.errors + mhz_100_bench.errors;

  // Every settle and edge
  assign min_checks = mhz_12_bench.min_checks + mhz_25_bench.min_checks + mhz_40_bench.min_checks +
      mhz_50_bench.min_checks + mhz_80_bench.min_checks + mhz_100_bench.min_checks;
  assign counts_off = 32'(mhz_12_bench.count_off) + 32'(mhz_25_bench.count_off) +
      32'(mhz_40_bench.count_off) + 32'(mhz_50_bench.count_off) + 32'(mhz_80_bench.count_off) +
      32'(mhz_100_bench.count_off);

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

  task automatic do_verdict();
    if (checks < min_checks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, min_checks);
    end else if (counts_off != 0) begin
      $fatal(1, "TB UNDER-RAN: %0d clock rates sent too few pulses", counts_off);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, pulse_sync_tb);
    wait (mhz_12_bench.done && mhz_25_bench.done && mhz_40_bench.done);
    wait (mhz_50_bench.done && mhz_80_bench.done && mhz_100_bench.done);
    #1 do_verdict();
  end

endmodule

module pulse_sync_bench #(
    parameter int DST_HALF = 160
) ();

  localparam int SrcHalf = 40;
  localparam int SrcPeriod = 2 * SrcHalf;
  localparam int MinGap = (2 * DST_HALF) / SrcPeriod + 1;
  localparam int SettleClks = 6;
  localparam int NumClosest = 9;
  localparam int NumRandom = 20;
  localparam int StepSettles = 8;
  localparam int StepPulses = 6 + NumClosest + NumRandom;
  localparam int NumSettles = 1 + SrcPeriod * StepSettles;
  localparam int NumPulses = SrcPeriod * StepPulses;

  int checks = 0;
  int errors = 0;
  logic done = 1'b0;

  logic src_clk = 1'b0;
  logic dst_clk = 1'b0;
  logic src_rst_n;
  logic dst_rst_n;
  logic src_pulse;
  logic dst_pulse;

  logic stretch = 1'b0;
  logic was_reset = 1'b0;
  int sent_cnt = 0;
  int seen_cnt = 0;
  int event_cnt = 0;
  int sampled_cnt = 0;
  int num_edges = 0;
  int num_settles = 0;
  int num_pulses = 0;
  int min_checks;
  logic count_off;
  logic found;
  logic exp_pulse;

  assign min_checks = num_edges + NumSettles;
  assign count_off  = num_settles != NumSettles || num_pulses != NumPulses;

  always #(SrcHalf) src_clk = ~src_clk;

  always begin
    #(DST_HALF);
    if (stretch) begin
      #1 stretch = 1'b0;
    end
    dst_clk = ~dst_clk;
  end

  pulse_sync dut (
      .src_clk(src_clk),
      .src_rst_n(src_rst_n),
      .src_pulse(src_pulse),
      .dst_clk(dst_clk),
      .dst_rst_n(dst_rst_n),
      .dst_pulse(dst_pulse)
  );

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%0d, exp=%0d", $time, name, got, exp);
    end
  endtask  // Automatic

  // Reset ignores src_pulse
  task automatic hold_reset();
    src_rst_n <= 1'b0;
    dst_rst_n <= 1'b0;
    src_pulse = 1'b1;
    repeat (2) @(posedge src_clk);
    repeat (2) @(posedge dst_clk);
    @(posedge src_clk);
    #1 src_pulse = 1'b0;
    sent_cnt  = 0;
    was_reset = 1'b1;
  endtask  // Automatic

  task automatic release_src();
    @(posedge src_clk);
    #1 src_rst_n <= 1'b1;
  endtask  // Automatic

  task automatic release_dst();
    @(posedge dst_clk);
    #1 dst_rst_n <= 1'b1;
  endtask  // Automatic

  task automatic send_pulse(input int gap);
    src_pulse = 1'b1;
    sent_cnt++;
    num_pulses++;
    @(posedge src_clk);
    #1;
    if (gap > 1) begin
      src_pulse = 1'b0;
      repeat (gap - 1) @(posedge src_clk);
      #1;
    end
  endtask  // Automatic

  task automatic settle();
    src_pulse = 1'b0;
    repeat (SettleClks) @(posedge dst_clk);
    #1 check("pulse count", seen_cnt, sent_cnt);
    num_settles++;
    @(posedge src_clk);
    #1;
  endtask  // Automatic

  // Rising and falling level
  task automatic test_single();
    repeat (2) begin
      send_pulse(1);
      settle();
    end
  endtask  // Automatic

  // Closest legal spacing
  task automatic test_closest();
    repeat (NumClosest) send_pulse(MinGap);
    settle();
  endtask  // Automatic

  task automatic test_random();
    repeat (NumRandom) send_pulse(MinGap + $urandom_range(6));
    settle();
  endtask  // Automatic

  // Reset cancels pulse
  task automatic test_reset(input int wait_clks);
    send_pulse(1);
    src_pulse = 1'b0;
    repeat (wait_clks) @(posedge src_clk);
    #1 hold_reset();
    if (1'($urandom)) begin
      release_src();
      release_dst();
    end else begin
      release_dst();
      release_src();
    end
    settle();
  endtask  // Automatic

  // Pulse before dst_rst_n rises
  task automatic test_early_pulse();
    hold_reset();
    release_src();
    send_pulse(1);
    src_pulse = 1'b0;
    repeat (3) @(posedge dst_clk);
    release_dst();
    settle();
  endtask  // Automatic

  initial begin
    hold_reset();
    release_src();
    release_dst();
    settle();

    // Every dst_clk position
    for (int i = 0; i < SrcPeriod; i++) begin
      test_single();
      test_closest();
      test_random();
      test_reset(i % (4 * MinGap));
      test_early_pulse();
      test_single();
      stretch = 1'b1;
      @(posedge dst_clk);
      @(posedge src_clk);
      #1;
    end

    done = 1'b1;
  end

  // Reference model
  always @(posedge src_clk) begin
    if (!src_rst_n) event_cnt <= 0;
    else if (src_pulse) event_cnt <= event_cnt + 1;
  end

  always @(posedge dst_clk) begin
    if (!dst_rst_n) begin
      sampled_cnt <= 0;
      found <= 1'b0;
      exp_pulse <= 1'b0;
      seen_cnt <= 0;
    end else begin
      sampled_cnt <= event_cnt;
      found <= (event_cnt != sampled_cnt);
      exp_pulse <= found;
      if (dst_pulse) seen_cnt <= seen_cnt + 1;
    end
  end

  always @(dst_clk) begin
    if (was_reset && !done) num_edges++;
  end

  // Comparison to DUT
  always @(negedge dst_clk) begin
    if (was_reset && !done) check("dst_pulse", 32'(dst_pulse), 32'(exp_pulse));
  end

  // Sampled where users sample
  always @(posedge dst_clk) begin
    if (was_reset && !done) check("dst_pulse at posedge", 32'(dst_pulse), 32'(exp_pulse));
  end

endmodule

`default_nettype wire
