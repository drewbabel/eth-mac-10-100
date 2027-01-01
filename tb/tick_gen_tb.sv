`default_nettype none

module tick_gen_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int Divisor = 4;
  localparam int LineDivisor = 10;
  localparam int MinChecks = 4500;

  int checks;
  int errors;
  int max_errors;

  tick_gen_bench #(.DIVISOR(Divisor)) std_bench ();

  tick_gen_bench #(.DIVISOR(LineDivisor)) line_bench ();

  task automatic do_verdict();
    checks = std_bench.checks + line_bench.checks;
    errors = std_bench.errors + line_bench.errors;
    if (checks < MinChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, MinChecks);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, tick_gen_tb);
    wait (std_bench.done && line_bench.done);
    do_verdict();
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (std_bench.errors + line_bench.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", std_bench.errors + line_bench.errors);
    end
  end

endmodule

module tick_gen_bench #(
    parameter int DIVISOR = 4
) ();

  int   errors = 0;
  int   checks = 0;

  logic clk = 0;
  logic rst_n;
  logic clr = 0;
  logic tick;
  logic done = 1'b0;

  int   phase;  // Reference divisor phase: rst_n or clr clears it, else count and wrap

  always #5 clk = ~clk;

  tick_gen #(
      .DIVISOR(DIVISOR)
  ) dut (
      .clk  (clk),
      .rst_n(rst_n),
      .clr  (clr),
      .tick (tick)
  );

  task automatic do_reset();
    #1 rst_n = 1'b0;
    clr = 1'b0;
    @(posedge clk);
    @(posedge clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  task automatic check(input logic got, input logic exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m mismatch: got=%b, exp=%b", $time, got, exp);
    end
  endtask  // Automatic

  // Pulse clr high for one clock to force a phase resync
  task automatic pulse_clr();
    #1 clr = 1'b1;
    @(posedge clk);
    #1 clr = 1'b0;
  endtask  // Automatic

  initial begin
    do_reset();

    // Free-run
    repeat ($urandom_range(109, 100)) @(posedge clk);

    // Resync mid-phase: clr at an arbitrary offset, tick must realign
    repeat (2) @(posedge clk);
    pulse_clr();
    repeat ($urandom_range(109, 100)) @(posedge clk);

    // Back-to-back clr on consecutive clocks
    pulse_clr();
    pulse_clr();
    repeat ($urandom_range(59, 50)) @(posedge clk);

    // Clear and reset everywhere
    for (int i = 1; i <= 2 * DIVISOR; i++) begin
      repeat (i) @(posedge clk);
      pulse_clr();
      repeat (2 * DIVISOR + i) @(posedge clk);
      do_reset();
    end
    repeat (2 * DIVISOR) @(posedge clk);

    #1 done = 1'b1;
  end

  // Reference model
  always @(posedge clk) begin
    if (!rst_n) phase <= 0;
    else if (clr) phase <= 0;
    else phase <= (phase == DIVISOR - 1) ? 0 : phase + 1;
  end

  always @(negedge clk) begin
    if (rst_n) check(tick, (phase == DIVISOR - 1));
  end

  // Sampled where users sample
  always @(posedge clk) begin
    if (rst_n) check(tick, (phase == DIVISOR - 1));
  end

endmodule

`default_nettype wire
