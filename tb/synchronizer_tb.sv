`default_nettype none

module synchronizer_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int MinChecks = 2400;

  int checks;
  int errors;
  int max_errors;

  synchronizer_bench #(.WIDTH(4)) std_bench ();

  // Widths the design uses
  synchronizer_bench #(.WIDTH(1)) idle_bench ();
  synchronizer_bench #(.WIDTH(2)) ctrl_bench ();
  synchronizer_bench #(.WIDTH(3)) line_bench ();
  synchronizer_bench #(.WIDTH(5)) small_fifo_bench ();
  synchronizer_bench #(.WIDTH(10)) fifo_bench ();

  assign checks = std_bench.checks + ctrl_bench.checks + line_bench.checks +
      small_fifo_bench.checks + fifo_bench.checks + idle_bench.checks;
  assign errors = std_bench.errors + ctrl_bench.errors + line_bench.errors +
      small_fifo_bench.errors + fifo_bench.errors + idle_bench.errors;

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

  task automatic verdict();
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
    $dumpvars(0, synchronizer_tb);
    wait (std_bench.done && ctrl_bench.done && line_bench.done && small_fifo_bench.done &&
          fifo_bench.done && idle_bench.done);
    #1 verdict();
  end

endmodule

module synchronizer_bench #(
    parameter int WIDTH = 4
) ();

  int errors = 0;
  int checks = 0;

  logic clk = 0;
  logic rst_n = 1'b1;  // First reset has edge
  logic [WIDTH-1:0] d;
  logic [WIDTH-1:0] q;
  logic done = 1'b0;

  always #5 clk = ~clk;

  synchronizer #(
      .WIDTH(WIDTH)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .d(d),
      .q(q)
  );

  logic was_reset = 1'b0;
  logic [WIDTH-1:0] d1;
  logic [WIDTH-1:0] d2;

  task automatic check(input string name, input logic [WIDTH-1:0] got, input logic [WIDTH-1:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%b  exp=%b", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic do_reset();
    #1 rst_n = 1'b0;
    d = '1;
    @(posedge clk);
    @(posedge clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  // Stimulus
  initial begin
    // Second reset stops traffic
    repeat (2) begin
      do_reset();
      repeat (100) begin
        #1 d = (WIDTH)'($urandom);
        @(posedge clk);
      end
      #1;
    end

    @(posedge clk);

    done = 1'b1;
  end

  // Reference model
  always @(posedge clk) begin
    if (!rst_n) begin
      d1 <= '0;
      d2 <= '0;
    end else begin
      d1 <= d;
      d2 <= d1;
    end
  end

  // Comparison to DUT
  always @(negedge clk) begin
    check("ff2", q, d2);
  end

  // Sampled where users sample
  always @(posedge clk) begin
    if (!rst_n) was_reset <= 1'b1;
    if (was_reset) check("ff2 at posedge", q, d2);
  end

endmodule

`default_nettype wire
