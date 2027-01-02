`default_nettype none

module rmii_rx_tb ();

  int seed = read_seed();
  logic [31:0] count_mem[13];

  function automatic int read_seed();
    int state;
    $readmemh("tb/rmii_rx_counts.hex", count_mem);
    read_seed = int'(count_mem[0]);
    $display("seed %0d", read_seed);
    if ($value$plusargs("seed=%d", state) && state != read_seed) begin
      $fatal(1, "vectors made with seed %0d, not %0d", read_seed, state);
    end
    state = read_seed;
    void'($urandom(state));
  endfunction

  localparam int MinFrameBytes = 64;
  localparam int MaxFrameBytes = 1518;
  localparam int MaxTaggedFrameBytes = 1522;
  localparam int AltMinFrameBytes = 20;
  localparam int AltMaxFrameBytes = 200;
  localparam int AltMaxTaggedFrameBytes = 204;
  localparam int SmallMinFrameBytes = 5;
  localparam int SmallMaxFrameBytes = 6;
  localparam int SmallMaxTaggedFrameBytes = 7;
  localparam int PhyMinFrameBytes = 7;
  localparam int PhyMaxFrameBytes = 8;
  localparam int PhyMaxTaggedFrameBytes = 9;
  localparam int MaxFrames = 1800;
  localparam int MaxPins = 1300000;
  localparam int MaxOut = 280000;
  localparam int AltMaxFrames = 1800;
  localparam int AltMaxPins = 460000;
  localparam int AltMaxOut = 80000;
  localparam int SmallMaxFrames = 1800;
  localparam int SmallMaxPins = 160000;
  localparam int SmallMaxOut = 3300;
  localparam int PhyMaxFrames = 1800;
  localparam int PhyMaxPins = 170000;
  localparam int PhyMaxOut = 5000;
  localparam int MinRuleFrames = 5000;
  localparam int TimeoutClks = 5_000_000;

  int checks;
  int errors;
  int max_errors;
  int min_checks;
  int all_errors;
  int rule_frames;

  rmii_rx_bench #(
      .MIN_FRAME_BYTES(MinFrameBytes),
      .MAX_FRAME_BYTES(MaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(MaxTaggedFrameBytes),
      .MAX_FRAMES(MaxFrames),
      .MAX_PINS(MaxPins),
      .MAX_OUT(MaxOut),
      .FRAME_FILE("tb/rmii_rx_frames.hex"),
      .PIN_FILE("tb/rmii_rx_pins.hex"),
      .FIRST_COUNT(1),
      .EXPECT_FILE("tb/rmii_rx_expect.hex")
  ) std_bench ();

  rmii_rx_bench #(
      .MIN_FRAME_BYTES(AltMinFrameBytes),
      .MAX_FRAME_BYTES(AltMaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(AltMaxTaggedFrameBytes),
      .MAX_FRAMES(AltMaxFrames),
      .MAX_PINS(AltMaxPins),
      .MAX_OUT(AltMaxOut),
      .FRAME_FILE("tb/rmii_rx_frames_alt.hex"),
      .PIN_FILE("tb/rmii_rx_pins_alt.hex"),
      .FIRST_COUNT(4),
      .EXPECT_FILE("tb/rmii_rx_expect_alt.hex")
  ) alt_bench ();

  rmii_rx_bench #(
      .MIN_FRAME_BYTES(SmallMinFrameBytes),
      .MAX_FRAME_BYTES(SmallMaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(SmallMaxTaggedFrameBytes),
      .MAX_FRAMES(SmallMaxFrames),
      .MAX_PINS(SmallMaxPins),
      .MAX_OUT(SmallMaxOut),
      .FRAME_FILE("tb/rmii_rx_frames_small.hex"),
      .PIN_FILE("tb/rmii_rx_pins_small.hex"),
      .FIRST_COUNT(7),
      .EXPECT_FILE("tb/rmii_rx_expect_small.hex")
  ) small_bench ();

  rmii_rx_bench #(
      .MIN_FRAME_BYTES(PhyMinFrameBytes),
      .MAX_FRAME_BYTES(PhyMaxFrameBytes),
      .MAX_TAGGED_FRAME_BYTES(PhyMaxTaggedFrameBytes),
      .MAX_FRAMES(PhyMaxFrames),
      .MAX_PINS(PhyMaxPins),
      .MAX_OUT(PhyMaxOut),
      .FRAME_FILE("tb/rmii_rx_frames_phy.hex"),
      .PIN_FILE("tb/rmii_rx_pins_phy.hex"),
      .FIRST_COUNT(10),
      .EXPECT_FILE("tb/rmii_rx_expect_phy.hex")
  ) phy_bench ();

  assign all_errors = std_bench.errors + alt_bench.errors + small_bench.errors +
      phy_bench.errors + std_bench.rule_errors + alt_bench.rule_errors + small_bench.rule_errors +
      phy_bench.rule_errors;
  assign rule_frames = std_bench.u_rules.rx_frames + alt_bench.u_rules.rx_frames +
      small_bench.u_rules.rx_frames + phy_bench.u_rules.rx_frames;

  task automatic do_verdict();
    checks = std_bench.checks + alt_bench.checks + small_bench.checks + phy_bench.checks;
    errors = all_errors;
    min_checks = std_bench.num_out + alt_bench.num_out + small_bench.num_out + phy_bench.num_out;
    if (checks < min_checks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, min_checks);
    end else if (rule_frames < MinRuleFrames) begin
      $fatal(1, "TB UNDER-RAN: %0d frames by the rules, expected at least %0d", rule_frames,
             MinRuleFrames);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, rmii_rx_tb);
    wait (std_bench.done && alt_bench.done && small_bench.done && phy_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge std_bench.clk);
    $fatal(1, "TB TIMEOUT: %0d, %0d, %0d and %0d frames in", std_bench.frame, alt_bench.frame,
           small_bench.frame, phy_bench.frame);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (all_errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", all_errors);
    end
  end

endmodule

module rmii_rx_bench #(
    parameter int MIN_FRAME_BYTES = 64,
    parameter int MAX_FRAME_BYTES = 1518,
    parameter int MAX_TAGGED_FRAME_BYTES = 1522,
    parameter int MAX_FRAMES = 1,
    parameter int MAX_PINS = 1,
    parameter int MAX_OUT = 1,
    parameter int FIRST_COUNT = 1,
    parameter string FRAME_FILE = "tb/rmii_rx_frames.hex",
    parameter string PIN_FILE = "tb/rmii_rx_pins.hex",
    parameter string EXPECT_FILE = "tb/rmii_rx_expect.hex"
) ();

  int checks = 0;
  int errors = 0;

  logic [31:0] count_mem[13];
  int num_frames;
  int num_pins;
  int num_out;

  localparam int QuietClks = 40;
  localparam int OneClock = 128;  // Reset length code
  localparam int NumRxRules = 9;
  localparam int MinTickClks = 3;  // Synchronizer depth plus one
  localparam int SyncClks = 2;
  localparam int ResetClks = 5;
  localparam int SlowDiv = 10;
  localparam int StartClks = 25;  // Past two slow looks
  localparam int GapPairs = 48;
  localparam int PreambleBytes = 7;
  localparam int DataBytes = MIN_FRAME_BYTES - 4;
  localparam logic [31:0] CrcPoly = 32'hEDB8_8320;  // Reflected

  logic clk = 0;
  logic rst_n = 1'b1;  // First reset has edge
  logic tick;
  logic phy_crs_dv;
  logic [1:0] phy_rxd;
  logic [7:0] rx_data;
  logic rx_valid;
  logic rx_last;
  logic rx_bad;

  logic [71:0] frame_mem[MAX_FRAMES];
  logic [2:0] pin_mem[MAX_PINS];
  logic [9:0] expect_mem[MAX_OUT];

  int div = 1;
  int tick_clks = MinTickClks;
  int tick_cnt = 0;
  int frame = 0;
  int pin = 0;
  int mon_out = 0;
  logic irregular = 1'b0;
  logic unsettled;  // Outside setup and hold
  logic off_edge;  // Around falling edge
  logic was_reset = 1'b0;
  logic any_reset = 1'b0;
  logic aborting = 1'b0;
  logic done = 1'b0;
  logic [NumRxRules-1:0] rx_off;
  int rule_errors;
  logic starting = 1'b0;  // Starts after reset
  int start_out = 0;
  int start_index;

  function automatic logic [7:0] start_byte(input int index);
    start_byte = 8'(index * 37 + 90);
  endfunction

  initial while (!done) #5 clk = ~clk;

  assign #2 unsettled = irregular && clk;
  assign #2 off_edge = clk;
  assign tick = (tick_cnt == (irregular ? tick_clks : div) - 1);

  rmii_rx #(
      .MIN_FRAME_BYTES(MIN_FRAME_BYTES),
      .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
      .MAX_TAGGED_FRAME_BYTES(MAX_TAGGED_FRAME_BYTES)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .tick(tick && !off_edge),
      .phy_crs_dv(phy_crs_dv ^ unsettled),
      .phy_rxd(phy_rxd ^ {2{unsettled}}),
      .rx_data(rx_data),
      .rx_valid(rx_valid),
      .rx_last(rx_last),
      .rx_bad(rx_bad)
  );

  // Pins change after edge
  assign #1 rx_off = (frame < num_frames) ? frame_mem[frame][56+:NumRxRules] : '0;
  assign rule_errors = u_rules.rx_errors + u_stream_rules.errors;

  rmii_checker u_rules (
      .clk(clk),
      .clk_en(tick || !irregular),
      .rst_n(rst_n),
      .tx_pair_clks(8'd1),
      .tx_en(1'b0),
      .txd(2'b00),
      .tx_long(1'b0),
      .tx_cut(1'b0),
      .rx_pair_clks(irregular ? 8'd1 : 8'(div)),
      .crs_dv(phy_crs_dv),
      .rxd(phy_rxd),
      .rx_off(rx_off)
  );

  stream_checker #(
      .WIDTH(8)
  ) u_stream_rules (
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

  task automatic do_reset();
    #1 rst_n = 1'b0;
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

  task automatic wait_pair();
    if (irregular) begin
      @(posedge clk);
      while (!tick) @(posedge clk);
    end else begin
      repeat (div) @(posedge clk);
    end
  endtask  // Automatic

  task automatic drive_frame(input int f);
    int num_pins = int'(frame_mem[f][31:16]);
    int rst_at = int'(frame_mem[f][15:0]);
    int rst_len = int'(frame_mem[f][55:48]);
    div = int'(frame_mem[f][47:40]);
    irregular = (div == 0);
    aborting = (rst_at != 0);
    repeat (int'(frame_mem[f][39:32])) @(posedge clk);
    for (int i = 0; i < num_pins; i++) begin
      if (rst_len == 0 && rst_at != 0 && i == rst_at) begin
        do_reset();
        repeat (QuietClks) begin
          @(posedge clk);
          check("reset quiet", 32'(rx_valid), 32'd0);
        end
        pin += num_pins;
        return;
      end
      #1 phy_crs_dv = pin_mem[pin+i][2];
      phy_rxd = pin_mem[pin+i][1:0];
      if (rst_len == OneClock && i == rst_at) begin
        rst_n = 1'b0;
        @(posedge clk);
        #1 rst_n = 1'b1;
        aborting = 1'b0;
      end else if (rst_len != 0 && rst_len != OneClock) begin
        rst_n = !(i >= rst_at && i < rst_at + rst_len);
        if (i == rst_at + rst_len) aborting = 1'b0;
      end
      wait_pair();
    end
    pin += num_pins;
  endtask  // Automatic

  task automatic wait_gap();
    repeat (GapPairs * div) @(posedge clk);
    #1;
  endtask  // Automatic

  task automatic drive_byte(input logic [7:0] data);
    for (int i = 0; i < 8; i += 2) begin
      phy_crs_dv = 1'b1;
      phy_rxd = data[i+:2];
      repeat (div) @(posedge clk);
      #1;
    end
  endtask  // Automatic

  task automatic drive_good_frame();
    logic [31:0] crc = '1;
    logic [7:0] data;
    repeat (PreambleBytes) drive_byte(8'h55);
    drive_byte(8'hD5);
    for (int i = 0; i < DataBytes; i++) begin
      data = start_byte(i);
      for (int j = 0; j < 8; j++) crc = (crc >> 1) ^ ((crc[0] ^ data[j]) ? CrcPoly : '0);
      drive_byte(data);
    end
    crc = ~crc;
    for (int i = 0; i < 4; i++) drive_byte(crc[8*i+:8]);
    phy_crs_dv = 1'b0;
    phy_rxd = '0;
    wait_gap();
  endtask  // Automatic

  // Reset between two looks
  task automatic start_after_reset(input int rate, input int quiet_clks);
    int looks = 0;
    int prior_out;
    div = rate;
    irregular = 1'b0;
    wait_gap();
    @(posedge clk);
    while (!tick) @(posedge clk);
    #1 rst_n = 1'b0;
    repeat (ResetClks) @(posedge clk);
    #1 rst_n = 1'b1;
    repeat (quiet_clks) @(posedge clk);
    #1;

    // Looks that see quiet
    for (int i = rate; i <= ResetClks + quiet_clks + SyncClks; i += rate) begin
      if (i > ResetClks + SyncClks) looks++;
    end
    prior_out = start_out;
    drive_good_frame();
    check("frame after reset", 32'(start_out - prior_out), 32'(looks >= 2 ? DataBytes : 0));
    prior_out = start_out;
    drive_good_frame();
    check("next frame", 32'(start_out - prior_out), 32'(DataBytes));
  endtask  // Automatic

  initial begin
    $readmemh("tb/rmii_rx_counts.hex", count_mem);
    num_frames = int'(count_mem[FIRST_COUNT]);
    num_pins = int'(count_mem[FIRST_COUNT+1]);
    num_out = int'(count_mem[FIRST_COUNT+2]);
    $readmemh(FRAME_FILE, frame_mem, 0, num_frames - 1);
    $readmemh(PIN_FILE, pin_mem, 0, num_pins - 1);
    $readmemh(EXPECT_FILE, expect_mem, 0, num_out - 1);
    do_reset();
    repeat (QuietClks) @(posedge clk);

    // Rate moves after edge
    #1;
    for (frame = 0; frame < num_frames; frame++) begin
      drive_frame(frame);
      #1 aborting = 1'b0;
    end

    repeat (QuietClks) @(posedge clk);
    check("outputs", 32'(mon_out), 32'(num_out));

    // Armed by two quiet looks
    #1 starting = 1'b1;
    for (int i = 0; i <= StartClks; i++) begin
      start_after_reset(1, i);
      start_after_reset(SlowDiv, i);
    end
    done = 1'b1;
  end

  always @(posedge clk) begin
    tick_cnt <= (tick_cnt >= (irregular ? tick_clks : div) - 1) ? 0 : tick_cnt + 1;
    if (tick) tick_clks <= MinTickClks + int'(2'($urandom));
  end

  always @(posedge clk) begin
    was_reset <= !rst_n;
    if (!rst_n) any_reset <= 1'b1;
    if (was_reset) check("reset valid", 32'(rx_valid), 32'd0);
    if (any_reset && (rx_last || rx_bad)) check("flag valid", 32'(rx_valid), 32'd1);
  end

  always @(posedge clk) begin
    if (any_reset && rx_valid && !aborting && !starting) begin
      check("byte", 32'({rx_bad, rx_last, rx_data}), 32'(expect_mem[mon_out]));
      mon_out <= mon_out + 1;
    end
  end

  assign start_index = start_out % DataBytes;

  always @(posedge clk) begin
    if (starting && rx_valid) begin
      check("start byte", 32'({rx_bad, rx_last, rx_data}),
            32'({1'b0, start_index == DataBytes - 1, start_byte(start_index)}));
      start_out <= start_out + 1;
    end
  end

endmodule

`default_nettype wire
