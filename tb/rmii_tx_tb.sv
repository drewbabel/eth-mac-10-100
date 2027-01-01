`default_nettype none

module rmii_tx_tb ();

  int seed = read_seed();
  logic [31:0] count_mem[8];

  function automatic int read_seed();
    int state;
    $readmemh("tb/rmii_tx_counts.hex", count_mem);
    read_seed = int'(count_mem[0]);
    $display("seed %0d", read_seed);
    if ($value$plusargs("seed=%d", state) && state != read_seed) begin
      $fatal(1, "vectors made with seed %0d, not %0d", read_seed, state);
    end
    state = read_seed;
    void'($urandom(state));
  endfunction

  localparam int PreambleBytes = 7;
  localparam int PadToBytes = 60;
  localparam int GapBytes = 12;
  localparam int AltPreambleBytes = 10;
  localparam int AltPadToBytes = 30;
  localparam int AltGapBytes = 70;
  localparam int SmallPreambleBytes = 2;
  localparam int SmallPadToBytes = 3;
  localparam int SmallGapBytes = 2;
  localparam int NumFrames = 195;
  localparam int MaxBytes = 35000;
  localparam int MaxPairs = 160000;
  localparam int AltMaxPairs = 150000;
  localparam int SmallMaxPairs = 135000;
  localparam int MinFrames = 3 * NumFrames;
  localparam int TimeoutClks = 800_000;

  int checks;
  int pair_checks;
  int frames;
  int rule_frames;
  int rule_errors;
  int errors;
  int max_errors;
  int min_checks;
  int min_rule_frames;

  rmii_tx_bench #(
      .PREAMBLE_BYTES(PreambleBytes),
      .PAD_TO_BYTES(PadToBytes),
      .GAP_BYTES(GapBytes),
      .NUM_FRAMES(NumFrames),
      .MAX_BYTES(MaxBytes),
      .MAX_PAIRS(MaxPairs),
      .FRAMES_FILE("tb/rmii_tx_frames.hex"),
      .PAIR_COUNT(2),
      .EXPECT_FILE("tb/rmii_tx_expect.hex")
  ) std_bench ();

  rmii_tx_bench #(
      .PREAMBLE_BYTES(AltPreambleBytes),
      .PAD_TO_BYTES(AltPadToBytes),
      .GAP_BYTES(AltGapBytes),
      .NUM_FRAMES(NumFrames),
      .MAX_BYTES(MaxBytes),
      .MAX_PAIRS(AltMaxPairs),
      .FRAMES_FILE("tb/rmii_tx_frames_alt.hex"),
      .PAIR_COUNT(4),
      .EXPECT_FILE("tb/rmii_tx_expect_alt.hex")
  ) alt_bench ();

  rmii_tx_bench #(
      .PREAMBLE_BYTES(SmallPreambleBytes),
      .PAD_TO_BYTES(SmallPadToBytes),
      .GAP_BYTES(SmallGapBytes),
      .NUM_FRAMES(NumFrames),
      .MAX_BYTES(MaxBytes),
      .MAX_PAIRS(SmallMaxPairs),
      .FRAMES_FILE("tb/rmii_tx_frames_small.hex"),
      .PAIR_COUNT(6),
      .EXPECT_FILE("tb/rmii_tx_expect_small.hex")
  ) small_bench ();

  assign rule_frames = std_bench.u_rules.tx_frames + alt_bench.u_rules.tx_frames +
      small_bench.u_rules.tx_frames;
  assign rule_errors = std_bench.u_rules.tx_errors + alt_bench.u_rules.tx_errors +
      small_bench.u_rules.tx_errors;

  task automatic do_verdict();
    checks = std_bench.checks + alt_bench.checks + small_bench.checks;
    errors = std_bench.errors + alt_bench.errors + small_bench.errors + rule_errors;
    pair_checks = std_bench.pair_checks + alt_bench.pair_checks + small_bench.pair_checks;
    frames = std_bench.mon_frame + alt_bench.mon_frame + small_bench.mon_frame;
    // Frames without reset
    min_checks = int'(count_mem[3] + count_mem[5] + count_mem[7]);
    min_rule_frames = std_bench.whole_frames + alt_bench.whole_frames + small_bench.whole_frames;
    if (pair_checks < min_checks || frames < MinFrames) begin
      $fatal(1, "TB UNDER-RAN: %0d pair checks and %0d frames, expected at least %0d and %0d",
             pair_checks, frames, min_checks, MinFrames);
    end else if (rule_frames < min_rule_frames) begin
      $fatal(1, "TB UNDER-RAN: %0d frames by the rules, expected at least %0d", rule_frames,
             min_rule_frames);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, rmii_tx_tb);
    wait (std_bench.done && alt_bench.done && small_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge std_bench.clk);
    $fatal(1, "TB TIMEOUT: %0d, %0d and %0d of %0d frames out", std_bench.mon_frame,
           alt_bench.mon_frame, small_bench.mon_frame, NumFrames);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (std_bench.errors + alt_bench.errors + small_bench.errors + rule_errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches",
             std_bench.errors + alt_bench.errors + small_bench.errors + rule_errors);
    end
  end

endmodule

module rmii_tx_bench #(
    parameter int PREAMBLE_BYTES = 7,
    parameter int PAD_TO_BYTES = 60,
    parameter int GAP_BYTES = 12,
    parameter int NUM_FRAMES = 1,
    parameter int MAX_BYTES = 1,
    parameter int MAX_PAIRS = 1,
    parameter int PAIR_COUNT = 2,
    parameter string FRAMES_FILE = "tb/rmii_tx_frames.hex",
    parameter string EXPECT_FILE = "tb/rmii_tx_expect.hex"
) ();

  int checks = 0;
  int pair_checks = 0;
  int errors = 0;

  localparam int PairsPerByte = 4;
  localparam int GapTicks = GAP_BYTES * PairsPerByte;
  localparam int EndClks = 1000;
  localparam int CrcBytes = 4;
  localparam int MaxFrameBytes = 1518;
  localparam int NeverTick = 32'h7FFF_FFFF;

  logic clk = 0;
  logic rst_n = 1'b1;  // First reset has edge
  logic tick;
  logic tx_valid;
  logic tx_ready;
  logic [7:0] tx_data;
  logic tx_last;
  logic phy_tx_en;
  logic [1:0] phy_txd;

  logic [7:0] data_mem[MAX_BYTES];
  logic [127:0] frame_mem[NUM_FRAMES];
  logic [1:0] expect_mem[MAX_PAIRS];
  logic [31:0] count_mem[8];
  int byte_offset[NUM_FRAMES];
  int pair_offset[NUM_FRAMES];

  int div = 1;
  int tick_cnt = 0;
  int ticks = 0;
  int rst_tick = NeverTick;
  int taken = 0;
  int whole_frames = 0;
  logic irregular_tick = 1'b0;
  logic off_edge;  // Around falling edge
  logic tick_q = 1'b1;
  logic rst_q = 1'b0;
  logic started = 1'b0;
  logic done = 1'b0;

  int mon_next = 0;
  int mon_frame = 0;
  int mon_pair = 0;
  int mon_cnt = 0;
  int gap_ticks = 0;
  int gap_taken = 0;
  logic gap_idle = 1'b0;
  logic en_q = 1'b0;
  logic [2:0] pins_q;

  always #5 clk = ~clk;

  // Div 0 ticks irregularly
  assign #2 off_edge = clk;
  assign tick = (div == 0) ? irregular_tick : (tick_cnt == div - 1);

  rmii_tx #(
      .PREAMBLE_BYTES(PREAMBLE_BYTES),
      .PAD_TO_BYTES(PAD_TO_BYTES),
      .GAP_BYTES(GAP_BYTES)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .tick(tick && !off_edge),
      .tx_valid(tx_valid),
      .tx_ready(tx_ready),
      .tx_data(tx_data),
      .tx_last(tx_last),
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd)
  );

  // Pairs start after ticks
  rmii_checker #(
      .PREAMBLE_BYTES(PREAMBLE_BYTES),
      .MIN_FRAME_BYTES(PAD_TO_BYTES + CrcBytes),
      .GAP_BITS(8 * GAP_BYTES)
  ) u_rules (
      .clk(clk),
      .clk_en(tick_q || !rst_n),
      .rst_n(rst_n),
      .tx_pair_clks(8'd1),
      .tx_en(phy_tx_en),
      .txd(phy_txd),
      .tx_long(int'(frame_mem[mon_frame][95:80]) + CrcBytes > MaxFrameBytes),
      .tx_cut(frame_mem[mon_frame][79:64] != '0),
      .rx_pair_clks(8'd1),
      .crs_dv(1'b0),
      .rxd(2'b00),
      .rx_off('0)
  );

  task automatic do_idle();
    tx_valid = 1'b0;
    tx_data = 8'($urandom);
    tx_last = 1'($urandom);
  endtask  // Automatic

  task automatic do_reset(input int clks, input int next_frame);
    mon_next = next_frame;
    rst_tick = NeverTick;
    #1 rst_n = 1'b0;
    do_idle();
    repeat (clks) @(posedge clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic send_frame(input int f);
    int t0 = taken;
    int gaps = int'(frame_mem[f][119:112]);
    int len = int'(frame_mem[f][95:80]);
    int stall = int'(frame_mem[f][79:64]);
    int rst_at = int'(frame_mem[f][47:32]);
    int resume;
    div = int'(frame_mem[f][127:120]);
    repeat (int'(frame_mem[f][111:96])) @(posedge clk);
    if (rst_at == 0) whole_frames++;
    if (rst_at != 0) begin
      wait (mon_frame == f);
      rst_tick = ticks + rst_at;
    end
    for (int i = 0; i < len; i++) begin
      resume = ticks;
      if (stall != 0 && i == stall) resume = ticks + int'(frame_mem[f][63:48]);
      else if (i != 0) resume = ticks + int'(8'($urandom)) % (gaps + 1);
      if (resume != ticks) begin
        #1 do_idle();
        wait (ticks >= resume || ticks >= rst_tick);
        @(negedge clk);
        if (!tick) @(posedge clk);
      end
      #1 tx_valid = 1'b1;
      tx_data = data_mem[byte_offset[f]+i];
      tx_last = (i == len - 1);
      wait (taken == t0 + i + 1 || ticks >= rst_tick);
      if (ticks >= rst_tick) begin
        do_reset(1 + int'(2'($urandom)), f + 1);
        return;
      end
    end
    #1 do_idle();
    if (rst_at != 0) begin
      wait (ticks >= rst_tick);
      do_reset(1 + int'(2'($urandom)), f + 1);
    end
  endtask  // Automatic

  initial begin
    $readmemh("tb/rmii_tx_counts.hex", count_mem);
    $readmemh("tb/rmii_tx_data.hex", data_mem, 0, int'(count_mem[1]) - 1);
    $readmemh(FRAMES_FILE, frame_mem);
    $readmemh(EXPECT_FILE, expect_mem, 0, int'(count_mem[PAIR_COUNT]) - 1);
    byte_offset[0] = 0;
    pair_offset[0] = 0;
    for (int f = 1; f < NUM_FRAMES; f++) begin
      byte_offset[f] = byte_offset[f-1] + int'(frame_mem[f-1][95:80]);
      pair_offset[f] = pair_offset[f-1] + int'(frame_mem[f-1][31:0]);
    end
    do_reset(5, 0);

    for (int f = 0; f < NUM_FRAMES; f++) send_frame(f);

    wait (mon_frame == NUM_FRAMES);
    repeat (EndClks) @(posedge clk);
    check("frames", 32'(mon_frame), 32'(NUM_FRAMES));
    done = 1'b1;
  end

  always @(posedge clk) begin
    tick_cnt <= (tick_cnt >= div - 1) ? 0 : tick_cnt + 1;
    irregular_tick <= 1'($urandom);
    tick_q <= tick;
    if (tick) ticks <= ticks + 1;
    if (tx_valid && tx_ready) taken <= taken + 1;
  end

  always @(posedge clk) begin
    started <= 1'b1;
    rst_q   <= rst_n;
    pins_q  <= {phy_tx_en, phy_txd};
    if (started) begin
      if (!rst_q) check("reset quiet", 32'({phy_tx_en, phy_txd}), 32'd0);
      else if (!tick_q) check("pins hold", 32'({phy_tx_en, phy_txd}), 32'(pins_q));
      else if (!phy_tx_en) check("idle txd", 32'(phy_txd), 32'd0);
    end
  end

  always @(posedge clk) begin
    if (!rst_n || phy_tx_en) begin
      gap_taken <= 0;
      gap_idle  <= 1'b0;
    end else begin
      if (tx_valid && tx_ready) gap_taken <= gap_taken + 1;
      if (!tx_valid) gap_idle <= 1'b1;
    end
  end

  always @(posedge clk) begin
    if (!rst_q) begin
      en_q <= 1'b0;
      gap_ticks <= 0;
      mon_frame <= mon_next;
    end else if (tick_q) begin
      en_q <= phy_tx_en;
      if (phy_tx_en) begin
        if (!en_q) begin
          check("gap", 32'(gap_ticks >= GapTicks), 32'd1);
          // Next frame waited
          if (!gap_idle && gap_taken < GapTicks - PairsPerByte)
            check("gap pairs", 32'(gap_ticks), 32'(GapTicks + 1));
          mon_pair <= pair_offset[mon_frame] + 1;
          mon_cnt  <= 1;
          check("pair", 32'(phy_txd), 32'(expect_mem[pair_offset[mon_frame]]));
        end else begin
          mon_pair <= mon_pair + 1;
          mon_cnt  <= mon_cnt + 1;
          check("pair", 32'(phy_txd), 32'(expect_mem[mon_pair]));
        end
      end else begin
        gap_ticks <= en_q ? 1 : gap_ticks + 1;
        if (en_q) begin
          check("frame pairs", 32'(mon_cnt), frame_mem[mon_frame][31:0]);
          if (frame_mem[mon_frame][47:32] == '0) pair_checks <= pair_checks + mon_cnt;
          mon_frame <= mon_frame + 1;
        end
      end
    end
  end

endmodule

`default_nettype wire
