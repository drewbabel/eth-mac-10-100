`default_nettype none

module frame_fifo_len_tb ();

  localparam int TimeoutClks = 2_000_000;
  localparam int NumFrames = 2000;

  int checks;
  int errors;
  int max_errors;

  frame_fifo_len_bench #(
      .LEN_ENTRIES(0),
      .NUM_FRAMES (NumFrames)
  ) plain_bench ();

  frame_fifo_len_bench #(
      .LEN_ENTRIES(1),
      .NUM_FRAMES (NumFrames)
  ) slot_bench ();

  task automatic do_verdict();
    checks = plain_bench.checks + slot_bench.checks;
    errors = plain_bench.errors + slot_bench.errors;
    if (checks < 2 * NumFrames) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, 2 * NumFrames);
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
    wait (plain_bench.done && slot_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge plain_bench.wr_clk);
    $fatal(1, "TB TIMEOUT: %0d and %0d words still expected", plain_bench.expect_data.size(),
           slot_bench.expect_data.size());
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (plain_bench.errors + slot_bench.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", plain_bench.errors + slot_bench.errors);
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

  always #5 wr_clk = ~wr_clk;
  always #7 rd_clk = ~rd_clk;

  frame_fifo_model #(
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
      .empty(empty)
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

  task automatic send_frame();
    int len = 1 + $urandom_range(MaxLen - 1);
    int words = (len + 3) / 4;
    logic bad = 2'($urandom) == 2'b00;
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

    for (int f = 0; f < NUM_FRAMES; f++) send_frame();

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

  assign stalled = (rd_clks % StallEvery) < StallClks;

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
    if (rd_rst_n && !empty) check("stored before slot", 32'(stored > read_frames), 32'(1));
    read_out <= rd_en && !empty;
  end

endmodule

module frame_fifo_model #(
    parameter int WIDTH = 32,
    parameter int DEPTH = 512,
    parameter int LEN_ENTRIES = 0
) (
    input  logic             wr_clk,
    input  logic             wr_rst_n,
    input  logic             wr_en,
    input  logic [WIDTH-1:0] wr_data,
    input  logic             wr_last,
    input  logic             wr_bad,
    input  logic [     10:0] wr_len,
    output logic             full,

    input  logic             rd_clk,
    input  logic             rd_rst_n,
    input  logic             rd_en,
    output logic [WIDTH-1:0] rd_data,
    output logic             rd_last,
    output logic             empty
);

  logic [WIDTH:0] frame_q[$];
  logic [WIDTH:0] stored_q[$];
  int taken = 0;
  int pushed = 0;
  int popped = 0;
  int popped_wr = 0;
  logic in_frame = 1'b0;
  logic dropping = 1'b0;
  logic slot_due = 1'b0;
  logic [10:0] slot_len;

  assign full  = (taken - popped_wr + (in_frame ? 0 : LEN_ENTRIES)) >= DEPTH;
  assign empty = (pushed == popped);

  task automatic drop_frame();
    taken = taken - frame_q.size() - LEN_ENTRIES;
    frame_q.delete();
    in_frame = 1'b0;
  endtask  // Automatic

  task automatic store_frame();
    if (LEN_ENTRIES != 0) stored_q.push_back({1'b0, WIDTH'(slot_len)});
    for (int i = 0; i < frame_q.size(); i++) stored_q.push_back(frame_q[i]);
    pushed <= pushed + frame_q.size() + LEN_ENTRIES;
    frame_q.delete();
  endtask  // Automatic

  always @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      frame_q.delete();
      stored_q.delete();
      taken = 0;
      pushed <= 0;
      popped_wr <= 0;
      in_frame = 1'b0;
      dropping = 1'b0;
      slot_due = 1'b0;
    end else begin
      popped_wr <= popped;
      if (slot_due) begin
        store_frame();
        slot_due = 1'b0;
      end
      if (wr_en && dropping) begin
        dropping = !wr_last;
      end else if (wr_en && full) begin
        if (in_frame) drop_frame();
        dropping = !wr_last;
      end else if (wr_en) begin
        if (!in_frame) taken = taken + LEN_ENTRIES;
        in_frame = 1'b1;
        frame_q.push_back({wr_last, wr_data});
        taken++;
        if (wr_last && wr_bad) begin
          drop_frame();
        end else if (wr_last) begin
          in_frame = 1'b0;
          slot_len = wr_len;
          if (LEN_ENTRIES != 0) slot_due = 1'b1;
          else store_frame();
        end
      end
    end
  end

  always @(posedge rd_clk) begin
    if (!rd_rst_n) begin
      popped <= 0;
    end else if (rd_en && !empty) begin
      {rd_last, rd_data} <= stored_q.pop_front();
      popped <= popped + 1;
    end
  end

endmodule

`default_nettype wire
