`default_nettype none

module rmii_phy_if_tb ();

  localparam int PreambleBytes = 7;
  localparam int PadToBytes = 60;
  localparam int GapBytes = 12;
  localparam int MinFrameBytes = 64;
  localparam int MaxFrameBytes = 1518;
  localparam int MaxTaggedFrameBytes = 1522;
  localparam int NumSegments = 12;
  localparam int NumTxFrames = 76;
  localparam int NumTxBytes = 25881;
  localparam int NumTxPins = 107356;
  localparam int NumRxFrames = 91;
  localparam int NumRxPins = 144320;
  localparam int NumOut = 32655;
  localparam int NumClks = 758542;

  localparam int SmallPreambleBytes = 2;
  localparam int SmallPadToBytes = 3;
  localparam int SmallGapBytes = 2;
  localparam int SmallMinFrameBytes = 7;
  localparam int SmallMaxFrameBytes = 8;
  localparam int SmallMaxTaggedFrameBytes = 9;
  localparam int SmallNumSegments = 10;
  localparam int SmallNumTxFrames = 140;
  localparam int SmallNumTxBytes = 441;
  localparam int SmallNumTxPins = 5976;
  localparam int SmallNumRxFrames = 158;
  localparam int SmallNumRxPins = 6560;
  localparam int SmallNumOut = 512;
  localparam int SmallNumClks = 56373;

  localparam int StallTicks = 20;
  localparam int SettleClks = 400;

  // Two pin checks per clock
  localparam int MinChecks = 2 * (NumClks + SmallNumClks) + NumOut + SmallNumOut;
  localparam int TimeoutClks = NumClks + NumClks / 2;

  int checks;
  int errors;
  int max_errors;

  rmii_phy_if_bench #(
      .PREAMBLE_BYTES(PreambleBytes),
      .PAD_TO_BYTES(PadToBytes),
      .GAP_BYTES(GapBytes),
      .MIN_FRAME_BYTES(MinFrameBytes),
      .MAX_FRAME_BYTES(MaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(MaxTaggedFrameBytes),
      .NUM_SEGMENTS(NumSegments),
      .NUM_TX_FRAMES(NumTxFrames),
      .NUM_TX_BYTES(NumTxBytes),
      .NUM_TX_PINS(NumTxPins),
      .NUM_RX_FRAMES(NumRxFrames),
      .NUM_RX_PINS(NumRxPins),
      .NUM_OUT(NumOut),
      .STALL_TICKS(StallTicks),
      .SETTLE_CLKS(SettleClks),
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
      .NUM_TX_BYTES(SmallNumTxBytes),
      .NUM_TX_PINS(SmallNumTxPins),
      .NUM_RX_FRAMES(SmallNumRxFrames),
      .NUM_RX_PINS(SmallNumRxPins),
      .NUM_OUT(SmallNumOut),
      .STALL_TICKS(StallTicks),
      .SETTLE_CLKS(SettleClks),
      .FILES("tb/rmii_phy_if_small")
  ) small_bench ();

  task automatic do_verdict();
    checks = std_bench.checks + small_bench.checks;
    errors = std_bench.errors + small_bench.errors;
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
    $dumpvars(0, rmii_phy_if_tb);
    wait (std_bench.done && small_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge std_bench.clk);
    $fatal(1, "TB TIMEOUT: %0d of %0d and %0d of %0d outputs", std_bench.mon_out, NumOut,
           small_bench.mon_out, SmallNumOut);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (std_bench.errors + small_bench.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", std_bench.errors + small_bench.errors);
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
    parameter int NUM_TX_BYTES = 1,
    parameter int NUM_TX_PINS = 1,
    parameter int NUM_RX_FRAMES = 1,
    parameter int NUM_RX_PINS = 1,
    parameter int NUM_OUT = 1,
    parameter int STALL_TICKS = 20,
    parameter int SETTLE_CLKS = 400,
    parameter string FILES = "tb/rmii_phy_if_std"
) ();

  int checks = 0;
  int errors = 0;

  localparam int JunkClks = 300;
  localparam int PreamblePairs = 40;
  localparam int GapPairs = 4 * GAP_BYTES;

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
  logic [7:0] tx_data_mem[NUM_TX_BYTES];
  logic [1:0] tx_pin_mem[NUM_TX_PINS];
  logic [31:0] rx_frame_mem[NUM_RX_FRAMES];
  logic [1:0] rx_pin_mem[NUM_RX_PINS];
  logic [9:0] expect_mem[NUM_OUT];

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

  always #5 clk = ~clk;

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
    $readmemh({FILES, "_segments.hex"}, segment_mem);
    $readmemh({FILES, "_tx_frames.hex"}, tx_frame_mem);
    $readmemh({FILES, "_tx_data.hex"}, tx_data_mem);
    $readmemh({FILES, "_tx_pins.hex"}, tx_pin_mem);
    $readmemh({FILES, "_rx_frames.hex"}, rx_frame_mem);
    $readmemh({FILES, "_rx_pins.hex"}, rx_pin_mem);
    $readmemh({FILES, "_expect.hex"}, expect_mem);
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
