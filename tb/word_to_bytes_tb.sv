`default_nettype none

module word_to_bytes_tb ();

  int seed = read_seed();
  logic [31:0] count_mem[3];

  function automatic int read_seed();
    int state;
    $readmemh("tb/word_to_bytes_counts.hex", count_mem);
    read_seed = int'(count_mem[0]);
    $display("seed %0d", read_seed);
    if ($value$plusargs("seed=%d", state) && state != read_seed) begin
      $fatal(1, "vectors made with seed %0d, not %0d", read_seed, state);
    end
    state = read_seed;
    void'($urandom(state));
  endfunction

  localparam int MaxWords = 1260000;
  localparam int MaxBytes = 5000000;
  localparam int SettleClks = 50;
  localparam int TimeoutClks = 40_000_000;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;

  logic clk = 0;
  logic rst_n;
  logic word_valid;
  logic word_ready;
  logic [31:0] word_data;
  logic byte_valid;
  logic byte_ready;
  logic [7:0] byte_data;
  logic byte_last;

  logic [35:0] word_mem[MaxWords];
  logic [12:0] expect_mem[MaxBytes];

  int num_words;
  int num_bytes;
  int taken = 0;
  int mon_out = 0;
  int stall_left = 0;
  logic waiting = 1'b0;
  logic [8:0] held_out;

  always #5 clk = ~clk;

  word_to_bytes dut (
      .clk(clk),
      .rst_n(rst_n),
      .word_valid(word_valid),
      .word_ready(word_ready),
      .word_data(word_data),
      .byte_valid(byte_valid),
      .byte_ready(byte_ready),
      .byte_data(byte_data),
      .byte_last(byte_last)
  );

  stream_checker #(
      .WIDTH(32)
  ) u_in_rules (
      .clk(clk),
      .rst_n(rst_n),
      .valid(word_valid),
      .ready(word_ready),
      .data(word_data),
      .last(1'b0),
      .bad(1'b0),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  stream_checker #(
      .WIDTH(8)
  ) u_out_rules (
      .clk(clk),
      .rst_n(rst_n),
      .valid(byte_valid),
      .ready(byte_ready),
      .data(byte_data),
      .last(byte_last),
      .bad(1'b0),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  task automatic do_reset();
    rst_n = 1'b0;
    word_valid = 1'b0;
    word_data = '0;
    repeat (5) @(posedge clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic do_verdict();
    errors += u_in_rules.errors + u_out_rules.errors;
    if (u_in_rules.items != num_words || u_out_rules.items != num_bytes) begin
      $fatal(1, "TB UNDER-RAN: rules saw %0d items", u_in_rules.items);
    end else if (checks < num_bytes) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, num_bytes);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic send_words();
    for (int i = 0; i < num_words; i++) begin
      if (word_mem[i][35:32] != '0) begin
        #1 word_valid = 1'b0;
        repeat (int'(word_mem[i][35:32])) @(posedge clk);
      end
      #1 word_valid = 1'b1;
      word_data = word_mem[i][31:0];
      wait (taken == i + 1);
    end
    #1 word_valid = 1'b0;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, word_to_bytes_tb);
    num_words = int'(count_mem[1]);
    num_bytes = int'(count_mem[2]);
    $readmemh("tb/word_to_bytes_words.hex", word_mem, 0, num_words - 1);
    $readmemh("tb/word_to_bytes_expect.hex", expect_mem, 0, num_bytes - 1);
    stall_left = int'(expect_mem[0][12:9]);
    do_reset();

    send_words();

    wait (mon_out == num_bytes);
    repeat (SettleClks) @(posedge clk);
    check("bytes out", 32'(mon_out), 32'(num_bytes));
    check("words taken", 32'(taken), 32'(num_words));
    check("idle at end", 32'(byte_valid), 32'(0));
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge clk);
    $fatal(1, "TB TIMEOUT: %0d of %0d bytes out", mon_out, num_bytes);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors + u_in_rules.errors + u_out_rules.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors + u_in_rules.errors + u_out_rules.errors);
    end
  end

  assign byte_ready = (stall_left == 0);

  always @(posedge clk) begin
    if (word_valid && word_ready) taken <= taken + 1;
  end

  always @(posedge clk) begin
    if (byte_valid && byte_ready) begin
      stall_left <= (mon_out + 1 < num_bytes) ? int'(expect_mem[mon_out+1][12:9]) : 0;
    end else if (stall_left != 0) begin
      stall_left <= stall_left - 1;
    end
  end

  always @(posedge clk) begin
    if (rst_n) begin
      if (waiting) begin
        check("held byte", 32'({byte_valid, byte_last, byte_data}), 32'({1'b1, held_out}));
      end
      waiting  <= byte_valid && !byte_ready;
      held_out <= {byte_last, byte_data};
    end
  end

  always @(posedge clk) begin
    if (rst_n && byte_valid && byte_ready) begin
      if (mon_out >= num_bytes) begin
        check("byte past the last frame", 32'(1), 32'(0));
      end else begin
        check("byte", 32'({byte_last, byte_data}), 32'(expect_mem[mon_out][8:0]));
      end
      mon_out <= mon_out + 1;
    end
  end

endmodule

`default_nettype wire
