`default_nettype none

module rmii_phy_if_tb ();

  int seed = read_seed();
  logic [31:0] count_mem[17];

  function automatic int read_seed();
    int state;
    $readmemh("tb/rmii_phy_if_counts.hex", count_mem);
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
  localparam int MinFrameBytes = 64;
  localparam int MaxFrameBytes = 1518;
  localparam int MaxTaggedFrameBytes = 1522;
  localparam int NumSegments = 12;
  localparam int NumTxFrames = 76;
  localparam int MaxTxBytes = 40000;
  localparam int MaxTxPins = 160000;
  localparam int MaxRxFrames = 120;
  localparam int MaxRxPins = 220000;
  localparam int MaxOut = 50000;

  localparam int SmallPreambleBytes = 2;
  localparam int SmallPadToBytes = 3;
  localparam int SmallGapBytes = 2;
  localparam int SmallMinFrameBytes = 7;
  localparam int SmallMaxFrameBytes = 8;
  localparam int SmallMaxTaggedFrameBytes = 9;
  localparam int SmallNumSegments = 10;
  localparam int SmallNumTxFrames = 140;
  localparam int SmallMaxTxBytes = 600;
  localparam int SmallMaxTxPins = 6500;
  localparam int SmallMaxRxFrames = 200;
  localparam int SmallMaxRxPins = 8000;
  localparam int SmallMaxOut = 700;

  localparam int StallTicks = 20;
  localparam int SettleClks = 400;

  localparam int TimeoutClks = 2_000_000;

  int checks;
  int errors;
  int max_errors;
  int min_checks;
  int all_errors;
  int rule_frames;

  rmii_phy_if_bench #(
      .PREAMBLE_BYTES(PreambleBytes),
      .PAD_TO_BYTES(PadToBytes),
      .GAP_BYTES(GapBytes),
      .MIN_FRAME_BYTES(MinFrameBytes),
      .MAX_FRAME_BYTES(MaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(MaxTaggedFrameBytes),
      .NUM_SEGMENTS(NumSegments),
      .NUM_TX_FRAMES(NumTxFrames),
      .MAX_TX_BYTES(MaxTxBytes),
      .MAX_TX_PINS(MaxTxPins),
      .MAX_RX_FRAMES(MaxRxFrames),
      .MAX_RX_PINS(MaxRxPins),
      .MAX_OUT(MaxOut),
      .STALL_TICKS(StallTicks),
      .SETTLE_CLKS(SettleClks),
      .FIRST_COUNT(1),
      .FILES("tb/rmii_phy_if_std")
  ) std_bench ();

  rmii_phy_if_bench #(
      .PREAMBLE_BYTES(SmallPreambleBytes),
      .PAD_TO_BYTES(SmallPadToBytes),
      .GAP_BYTES(SmallGapBytes),
      .MIN_FRAME_BYTES(SmallMinFrameBytes),
      .MAX_FRAME_BYTES(SmallMaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(SmallMaxTaggedFrameBytes),
      .NUM_SEGMENTS(SmallNumSegments),
      .NUM_TX_FRAMES(SmallNumTxFrames),
      .MAX_TX_BYTES(SmallMaxTxBytes),
      .MAX_TX_PINS(SmallMaxTxPins),
      .MAX_RX_FRAMES(SmallMaxRxFrames),
      .MAX_RX_PINS(SmallMaxRxPins),
      .MAX_OUT(SmallMaxOut),
      .STALL_TICKS(StallTicks),
      .SETTLE_CLKS(SettleClks),
      .FIRST_COUNT(9),
      .FILES("tb/rmii_phy_if_small")
  ) small_bench ();

  assign all_errors = std_bench.errors + small_bench.errors + std_bench.rule_errors +
      small_bench.rule_errors;
  assign rule_frames = std_bench.u_rules.tx_frames + small_bench.u_rules.tx_frames;

  task automatic do_verdict();
    checks = std_bench.checks + small_bench.checks;
    errors = all_errors;
    // Two pin checks per clock
    min_checks = 2 * (std_bench.num_clks + small_bench.num_clks);
    min_checks += std_bench.num_out + small_bench.num_out;
    if (checks < min_checks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, min_checks);
    end else if (rule_frames < NumTxFrames + SmallNumTxFrames) begin
      $fatal(1, "TB UNDER-RAN: %0d frames by the rules, expected at least %0d", rule_frames,
             NumTxFrames + SmallNumTxFrames);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, rmii_phy_if_tb);
    wait (std_bench.done && small_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge std_bench.clk);
    $fatal(1, "TB TIMEOUT: %0d of %0d and %0d of %0d outputs", std_bench.mon_out, std_bench.num_out,
           small_bench.mon_out, small_bench.num_out);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (all_errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", all_errors);
    end
  end

endmodule

module rmii_phy_if_bench #(
    parameter int PREAMBLE_BYTES = 7,
    parameter int PAD_TO_BYTES = 60,
    parameter int GAP_BYTES = 12,
    parameter int MIN_FRAME_BYTES = 64,
    parameter int MAX_FRAME_BYTES = 1518,
    parameter int MAX_TAGGED_FRAME_BYTES = 1522,
    parameter int NUM_SEGMENTS = 1,
    parameter int NUM_TX_FRAMES = 1,
    parameter int MAX_TX_BYTES = 1,
    parameter int MAX_TX_PINS = 1,
    parameter int MAX_RX_FRAMES = 1,
    parameter int MAX_RX_PINS = 1,
    parameter int MAX_OUT = 1,
    parameter int STALL_TICKS = 20,
    parameter int SETTLE_CLKS = 400,
    parameter int FIRST_COUNT = 1,
    parameter string FILES = "tb/rmii_phy_if_std"
) ();

  int checks = 0;
  int errors = 0;

  logic [31:0] count_mem[17];
  int num_tx_bytes;
  int num_tx_pins;
  int num_rx_frames;
  int num_rx_pins;
  int num_out;
  int num_clks;

  localparam int JunkClks = 300;
  localparam int PreamblePairs = 40;
  localparam int GapPairs = 4 * GAP_BYTES;
  localparam int CrcBytes = 4;
  localparam int NumRxRules = 9;

  logic clk = 0;
  logic rst_n;
  logic speed_100;
  logic loopback;
  logic tx_valid;
  logic tx_ready;
  logic [7:0] tx_data;
  logic tx_last;
  logic [7:0] rx_data;
  logic rx_valid;
  logic rx_last;
  logic rx_bad;
  logic phy_tx_en;
  logic [1:0] phy_txd;
  logic phy_crs_dv;
  logic [1:0] phy_rxd;

  logic [79:0] segment_mem[NUM_SEGMENTS];
  logic [63:0] tx_frame_mem[NUM_TX_FRAMES];
  logic [7:0] tx_data_mem[MAX_TX_BYTES];
  logic [1:0] tx_pin_mem[MAX_TX_PINS];
  logic [31:0] rx_frame_mem[MAX_RX_FRAMES];
  logic [1:0] rx_pin_mem[MAX_RX_PINS];
  logic [9:0] expect_mem[MAX_OUT];

  int div = 1;
  int tx_frame = 0;
  int tx_byte = 0;
  int rx_frame = 0;
  int rx_pin = 0;
  int taken = 0;
  int mon_out = 0;
  int pin_frame = 0;
  int pin_base = 0;
  int pin_clk = 0;
  int low_clk = 0;
  logic en_seen = 1'b0;
  logic live = 1'b0;
  logic [14:0] outs;
  logic [14:0] outs_mid;
  logic done = 1'b0;
  logic [NumRxRules-1:0] rx_off;
  int rule_errors;

  always #5 clk = ~clk;

  // Pins unused in loopback
  assign rx_off = {NumRxRules{loopback || !live}};
  assign rule_errors = u_rules.tx_errors + u_rules.rx_errors + u_tx_rules.errors +
      u_rx_rules.errors;

  rmii_phy_if #(
      .PREAMBLE_BYTES(PREAMBLE_BYTES),
      .PAD_TO_BYTES(PAD_TO_BYTES),
      .GAP_BYTES(GAP_BYTES),
      .MIN_FRAME_BYTES(MIN_FRAME_BYTES),
      .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
      .MAX_TAGGED_FRAME_BYTES(MAX_TAGGED_FRAME_BYTES)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .speed_100(speed_100),
      .loopback(loopback),
      .tx_valid(tx_valid),
      .tx_ready(tx_ready),
      .tx_data(tx_data),
      .tx_last(tx_last),
      .rx_data(rx_data),
      .rx_valid(rx_valid),
      .rx_last(rx_last),
      .rx_bad(rx_bad),
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd)
  );

  rmii_checker #(
      .PREAMBLE_BYTES(PREAMBLE_BYTES),
      .MIN_FRAME_BYTES(PAD_TO_BYTES + CrcBytes),
      .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
      .MAX_TAGGED_FRAME_BYTES(MAX_TAGGED_FRAME_BYTES),
      .GAP_BITS(8 * GAP_BYTES),
      .RX_GAP_BITS(8 * GAP_BYTES)
  ) u_rules (
      .clk(clk),
      .clk_en(1'b1),
      .rst_n(rst_n),
      .tx_pair_clks(8'(div)),
      .tx_en(phy_tx_en),
      .txd(phy_txd),
      .tx_long(!live || int'(tx_frame_mem[pin_frame][47:32]) + CrcBytes > MAX_FRAME_BYTES),
      .tx_cut(tx_frame_mem[pin_frame][31:16] != '0),
      .rx_pair_clks(8'(div)),
      .crs_dv(phy_crs_dv),
      .rxd(phy_rxd),
      .rx_off(rx_off)
  );

  stream_checker #(
      .WIDTH(8),
      .NO_PAUSE(1'b1)
  ) u_tx_rules (
      .clk(clk),
      .rst_n(rst_n && live),
      .valid(tx_valid),
      .ready(tx_ready),
      .data(tx_data),
      .last(tx_last),
      .bad(1'b0),
      .flags_zero(1'b0),
      .pause_off(tx_frame_mem[pin_frame][31:16] != '0)
  );

  stream_checker #(
      .WIDTH(8)
  ) u_rx_rules (
      .clk(clk),
      .rst_n(rst_n),
      .valid(rx_valid),
      .ready(1'b1),
      .data(rx_data),
      .last(rx_last),
      .bad(rx_bad),
      .flags_zero(1'b1),
      .pause_off(1'b0)
  );

  assign outs = {tx_ready, rx_valid, rx_last, rx_bad, rx_data, phy_tx_en, phy_txd};

  task automatic do_reset();
    rst_n = 1'b0;
    speed_100 = 1'b1;
    loopback = 1'b0;
    tx_valid = 1'b0;
    tx_data = '0;
    tx_last = 1'b0;
    phy_crs_dv = 1'b0;
    phy_rxd = '0;
    repeat (5) @(posedge clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  // Traffic for reset to stop
  task automatic drive_junk();
    for (int i = 0; i < JunkClks; i++) begin
      #1 tx_valid = 1'b1;
      tx_data = 8'($urandom);
      phy_crs_dv = 1'b1;
      phy_rxd = (i < PreamblePairs) ? 2'b01 : (i == PreamblePairs) ? 2'b11 : 2'($urandom);
      @(posedge clk);
    end
    #1;
  endtask  // Automatic

  task automatic send_frame(input int f);
    int t0 = taken;
    int len = int'(tx_frame_mem[f][47:32]);
    int stall = int'(tx_frame_mem[f][31:16]);
    repeat (int'(tx_frame_mem[f][63:48])) @(posedge clk);
    for (int i = 0; i < len; i++) begin
      if (stall != 0 && i == stall) begin
        #1 tx_valid = 1'b0;
        repeat (STALL_TICKS * div) @(posedge clk);
      end
      #1 tx_valid = 1'b1;
      tx_data = tx_data_mem[tx_byte+i];
      tx_last = (i == len - 1);
      wait (taken == t0 + i + 1);
    end
    #1 tx_valid = 1'b0;
    tx_last = 1'b0;
    tx_byte += len;
  endtask  // Automatic

  task automatic drive_frame(input int f);
    int num_pins = int'(rx_frame_mem[f][15:0]);
    repeat (int'(rx_frame_mem[f][31:16])) begin
      if (loopback) #1 {phy_crs_dv, phy_rxd} = 3'($urandom);
      @(posedge clk);
    end
    for (int i = 0; i < num_pins; i++) begin
      #1 phy_crs_dv = 1'b1;
      phy_rxd = rx_pin_mem[rx_pin+i];
      repeat (div) @(posedge clk);
    end
    #1 phy_crs_dv = 1'b0;
    phy_rxd = '0;
    repeat (GapPairs * div) @(posedge clk);
    rx_pin += num_pins;
  endtask  // Automatic

  // Both directions at once
  task automatic run_segment(input int s);
    int tx_end = tx_frame + int'(segment_mem[s][63:48]);
    int rx_end = rx_frame + int'(segment_mem[s][47:32]);
    div = int'(segment_mem[s][71:64]);
    #1 speed_100 = (div == 1);
    loopback = segment_mem[s][72];
    repeat (SETTLE_CLKS) @(posedge clk);
    fork
      for (; tx_frame < tx_end; tx_frame++) send_frame(tx_frame);
      for (; rx_frame < rx_end; rx_frame++) drive_frame(rx_frame);
    join
    wait (pin_frame == tx_end);
    repeat (SETTLE_CLKS) @(posedge clk);
    check("outputs", 32'(mon_out), segment_mem[s][31:0]);
  endtask  // Automatic

  initial begin
    $readmemh("tb/rmii_phy_if_counts.hex", count_mem);
    num_tx_bytes = int'(count_mem[FIRST_COUNT+2]);
    num_tx_pins = int'(count_mem[FIRST_COUNT+3]);
    num_rx_frames = int'(count_mem[FIRST_COUNT+4]);
    num_rx_pins = int'(count_mem[FIRST_COUNT+5]);
    num_out = int'(count_mem[FIRST_COUNT+6]);
    num_clks = int'(count_mem[FIRST_COUNT+7]);
    $readmemh({FILES, "_segments.hex"}, segment_mem);
    $readmemh({FILES, "_tx_frames.hex"}, tx_frame_mem);
    $readmemh({FILES, "_tx_data.hex"}, tx_data_mem, 0, num_tx_bytes - 1);
    $readmemh({FILES, "_tx_pins.hex"}, tx_pin_mem, 0, num_tx_pins - 1);
    $readmemh({FILES, "_rx_frames.hex"}, rx_frame_mem, 0, num_rx_frames - 1);
    $readmemh({FILES, "_rx_pins.hex"}, rx_pin_mem, 0, num_rx_pins - 1);
    $readmemh({FILES, "_expect.hex"}, expect_mem, 0, num_out - 1);
    do_reset();
    drive_junk();
    do_reset();
    taken = 0;
    live  = 1'b1;
    repeat (SETTLE_CLKS) @(posedge clk);

    for (int s = 0; s < NUM_SEGMENTS; s++) run_segment(s);
    live = 1'b0;
    done = 1'b1;
  end

  always @(posedge clk) begin
    if (tx_valid && tx_ready) taken <= taken + 1;
  end

  // Transmit pins
  always @(posedge clk) begin
    if (live) begin
      if (phy_tx_en) begin
        if (!en_seen && pin_frame != 0) check("gap", 32'(low_clk >= GapPairs * div), 32'd1);
        check("pin pair", 32'(phy_txd), 32'(tx_pin_mem[pin_base+pin_clk/div]));
        pin_clk++;
        low_clk = 0;
      end else begin
        check("idle pins", 32'({phy_tx_en, phy_txd}), 32'd0);
        if (en_seen) begin
          check("frame clocks", 32'(pin_clk), 32'(int'(tx_frame_mem[pin_frame][15:0]) * div));
          pin_base += int'(tx_frame_mem[pin_frame][15:0]);
          pin_frame++;
          pin_clk = 0;
        end
        low_clk++;
      end
      en_seen = phy_tx_en;
    end
  end

  always @(posedge clk) begin
    if (live && rx_valid) begin
      check("byte", 32'({rx_bad, rx_last, rx_data}), 32'(expect_mem[mon_out]));
      mon_out <= mon_out + 1;
    end
  end

  // Outputs move after posedge only
  always @(negedge clk) outs_mid = outs;

  always @(posedge clk) begin
    if (live) check("steady", 32'(outs), 32'(outs_mid));
  end

endmodule

`default_nettype wire
