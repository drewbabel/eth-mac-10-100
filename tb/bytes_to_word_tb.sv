`default_nettype none

module bytes_to_word_tb ();

  int seed = read_seed();
  logic [31:0] count_mem[3];

  function automatic int read_seed();
    int state;
    $readmemh("tb/bytes_to_word_counts.hex", count_mem);
    read_seed = int'(count_mem[0]);
    $display("seed %0d", read_seed);
    if ($value$plusargs("seed=%d", state) && state != read_seed) begin
      $fatal(1, "vectors made with seed %0d, not %0d", read_seed, state);
    end
    state = read_seed;
    void'($urandom(state));
  endfunction

  localparam int MaxBytes = 5000000;
  localparam int MaxWords = 1260000;
  localparam int SettleClks = 50;
  localparam int TimeoutClks = 40_000_000;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;

  logic clk = 0;
  logic rst_n;
  logic byte_valid;
  logic byte_ready;
  logic [7:0] byte_data;
  logic byte_last;
  logic byte_bad;
  logic word_valid;
  logic word_ready;
  logic [31:0] word_data;
  logic word_last;
  logic word_bad;
  logic [10:0] frame_len;

  logic [13:0] byte_mem[MaxBytes];
  logic [51:0] expect_mem[MaxWords];

  int num_bytes;
  int num_words;
  int taken = 0;
  int mon_out = 0;
  int stall_left = 0;
  logic block_ready = 1'b0;
  logic waiting = 1'b0;
  logic [44:0] held_out;
  logic [51:0] exp_word;
  logic [31:0] lane_mask;

  always #5 clk = ~clk;

  bytes_to_word dut (
      .clk(clk),
      .rst_n(rst_n),
      .byte_valid(byte_valid),
      .byte_ready(byte_ready),
      .byte_data(byte_data),
      .byte_last(byte_last),
      .byte_bad(byte_bad),
      .word_valid(word_valid),
      .word_ready(word_ready),
      .word_data(word_data),
      .word_last(word_last),
      .word_bad(word_bad),
      .frame_len(frame_len)
  );

  stream_checker #(
      .WIDTH(8)
  ) u_in_rules (
      .clk(clk),
      .rst_n(rst_n),
      .valid(byte_valid),
      .ready(byte_ready),
      .data(byte_data),
      .last(byte_last),
      .bad(byte_bad),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  stream_checker #(
      .WIDTH(32),
      .ANY_LAST_DATA(1'b1)
  ) u_out_rules (
      .clk(clk),
      .rst_n(rst_n),
      .valid(word_valid),
      .ready(word_ready),
      .data(word_data),
      .last(word_last),
      .bad(word_bad),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  task automatic do_reset();
    rst_n = 1'b0;
    byte_valid = 1'b0;
    byte_data = '0;
    byte_last = 1'b0;
    byte_bad = 1'b0;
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
    if (u_in_rules.items < num_bytes || u_out_rules.items < num_words) begin
      $fatal(1, "TB UNDER-RAN: rules saw %0d items", u_in_rules.items);
    end else if (checks < num_words) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, num_words);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic send_bytes();
    for (int i = 0; i < num_bytes; i++) begin
      if (byte_mem[i][13:10] != '0) begin
        #1 byte_valid = 1'b0;
        repeat (int'(byte_mem[i][13:10])) @(posedge clk);
      end
      #1 byte_valid = 1'b1;
      byte_data = byte_mem[i][7:0];
      byte_last = byte_mem[i][8];
      byte_bad  = byte_mem[i][9];
      wait (taken == i + 1);
    end
    #1 byte_valid = 1'b0;
    byte_last = 1'b0;
    byte_bad  = 1'b0;
  endtask  // Automatic

  task automatic test_ready_when_empty();
    #1 block_ready = 1'b1;
    #1 check("no word waiting", 32'(word_valid), 32'(0));
    check("ready when empty", 32'(byte_ready), 32'(1));
    @(posedge clk);
    #1 block_ready = 1'b0;
  endtask  // Automatic

  task automatic test_reset_drops_word();
    #1 block_ready = 1'b1;
    byte_valid = 1'b1;
    byte_last  = 1'b1;
    @(posedge clk);
    #1 byte_valid = 1'b0;
    check("word waiting", 32'(word_valid), 32'(1));
    @(posedge clk);
    #1 do_reset();
    check("word dropped by reset", 32'(word_valid), 32'(0));
    block_ready = 1'b0;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, bytes_to_word_tb);
    num_bytes = int'(count_mem[1]);
    num_words = int'(count_mem[2]);
    $readmemh("tb/bytes_to_word_bytes.hex", byte_mem, 0, num_bytes - 1);
    $readmemh("tb/bytes_to_word_expect.hex", expect_mem, 0, num_words - 1);
    stall_left = int'(expect_mem[0][51:48]);
    do_reset();

    send_bytes();

    wait (mon_out == num_words);
    repeat (SettleClks) @(posedge clk);
    check("words out", 32'(mon_out), 32'(num_words));
    check("bytes taken", 32'(taken), 32'(num_bytes));
    check("idle at end", 32'(word_valid), 32'(0));
    test_ready_when_empty();
    test_reset_drops_word();
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge clk);
    $fatal(1, "TB TIMEOUT: %0d of %0d words out", mon_out, num_words);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors + u_in_rules.errors + u_out_rules.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors + u_in_rules.errors + u_out_rules.errors);
    end
  end

  assign word_ready = (stall_left == 0) && !block_ready;

  always @(posedge clk) begin
    if (byte_valid && byte_ready) taken <= taken + 1;
  end

  always @(posedge clk) begin
    if (word_valid && word_ready) begin
      stall_left <= (mon_out + 1 < num_words) ? int'(expect_mem[mon_out+1][51:48]) : 0;
    end else if (stall_left != 0) begin
      stall_left <= stall_left - 1;
    end
  end

  always @(posedge clk) begin
    if (rst_n) begin
      if (waiting) begin
        check("held valid", 32'(word_valid), 32'(1));
        check("held word", word_data, held_out[31:0]);
        check("held flags", 32'({word_last, word_bad, frame_len}), 32'(held_out[44:32]));
      end
      waiting  <= word_valid && !word_ready;
      held_out <= {word_last, word_bad, frame_len, word_data};
    end else begin
      waiting <= 1'b0;
    end
  end

  always @(posedge clk) begin
    if (rst_n && word_valid && word_ready) begin
      if (mon_out >= num_words) begin
        check("word past the last frame", 32'(1), 32'(0));
      end else begin
        exp_word  = expect_mem[mon_out];
        lane_mask = (exp_word[45:43] == 3'd4) ? '1 : (32'd1 << (8 * exp_word[45:43])) - 1;
        check("word", word_data & lane_mask, exp_word[31:0] & lane_mask);
        check("last", 32'(word_last), 32'(exp_word[47]));
        if (exp_word[47]) begin
          check("bad", 32'(word_bad), 32'(exp_word[46]));
          check("frame length", 32'(frame_len), 32'(exp_word[42:32]));
        end
      end
      mon_out <= mon_out + 1;
    end
  end

endmodule

`default_nettype wire
