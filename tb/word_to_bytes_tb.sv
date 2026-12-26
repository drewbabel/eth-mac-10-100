`default_nettype none

module word_to_bytes_tb ();

  localparam int NumWords = 1209916;
  localparam int NumBytes = 4813757;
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

  logic [35:0] word_mem[NumWords];
  logic [12:0] expect_mem[NumBytes];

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
    if (checks < NumBytes) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, NumBytes);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic send_words();
    for (int i = 0; i < NumWords; i++) begin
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
    $readmemh("tb/word_to_bytes_words.hex", word_mem);
    $readmemh("tb/word_to_bytes_expect.hex", expect_mem);
    stall_left = int'(expect_mem[0][12:9]);
    do_reset();

    send_words();

    wait (mon_out == NumBytes);
    repeat (SettleClks) @(posedge clk);
    check("bytes out", 32'(mon_out), 32'(NumBytes));
    check("words taken", 32'(taken), 32'(NumWords));
    check("idle at end", 32'(byte_valid), 32'(0));
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge clk);
    $fatal(1, "TB TIMEOUT: %0d of %0d bytes out", mon_out, NumBytes);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

  assign byte_ready = (stall_left == 0);

  always @(posedge clk) begin
    if (word_valid && word_ready) taken <= taken + 1;
  end

  always @(posedge clk) begin
    if (byte_valid && byte_ready) begin
      stall_left <= (mon_out + 1 < NumBytes) ? int'(expect_mem[mon_out+1][12:9]) : 0;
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
      if (mon_out >= NumBytes) begin
        check("byte past the last frame", 32'(1), 32'(0));
      end else begin
        check("byte", 32'({byte_last, byte_data}), 32'(expect_mem[mon_out][8:0]));
      end
      mon_out <= mon_out + 1;
    end
  end

endmodule

`default_nettype wire
