`default_nettype none

module eth_mac_tb ();

  int seed = read_seed();
  logic [31:0] count_mem[6];

  function automatic int read_seed();
    int state;
    $readmemh("tb/eth_mac_counts.hex", count_mem);
    read_seed = int'(count_mem[0]);
    $display("seed %0d", read_seed);
    if ($value$plusargs("seed=%d", state) && state != read_seed) begin
      $fatal(1, "vectors made with seed %0d, not %0d", read_seed, state);
    end
    state = read_seed;
    void'($urandom(state));
  endfunction

  localparam int NumFrames = 36;
  // Largest over seeds
  localparam int NumWords = 8000;
  localparam int NumOut = 8000;
  localparam int WireNumOut = 8000;
  localparam int MinDirectedChecks = 15_000_000;
  localparam int MinIdleChecks = 6_400_000;
  localparam int MinResetChecks = 3_500_000;
`ifdef VERILATOR
  localparam int NumResetRounds = 169;  // No stuck transmitter
  localparam int NumSoftRounds = 109;  // No stuck transmitter
  localparam int NumCovChecks = 1170;  // No counter carry wrap
`else
  localparam int NumResetRounds = 170;
  localparam int NumSoftRounds = 110;
  localparam int NumCovChecks = 1172;
`endif
  localparam int MinEventChecks = 2_250_000;
  localparam int MinPortChecks = 62_000;
  localparam int MinLateSteps = 150;
  localparam int MinRuleFrames = 400;
  localparam int MinRuleReads = 15_000;
  localparam int MinRaceCells = 1200;  // Every pair and clock
  localparam int MinRaceChecks = 600_000;
  localparam int MinWakeChecks = 10_000;
  localparam int SlowWakeChecks = 4_000;
  localparam int SlowHalf = 50;
  localparam int MinRaceDoubles = 150;
  localparam int MinSetRounds = 440;
  localparam int NumSettingBits = 53;
  localparam int MinLineRounds = 496;
  localparam int TimeoutClks = 8_000_000;
  localparam int ForcedTimeouts = 8;

  int event_checks;
  int race_cells;
  int race_checks;
  int race_wake_checks;
  int race_doubles;
  int late_steps;
  logic [NumSettingBits-1:0] late_bits;
  int checks;
  int line_checks;
  int directed_checks;
  int reset_checks;
  int reset_rounds;
  int soft_rounds;
  int line_rounds;
  int errors;
  int all_errors;
  int min_line_checks;
  int min_wake_checks;
  int given_half;
  int timeouts = 1;
  int rule_errors;
  int rule_frames;
  int rule_reads;
  int max_errors;

  eth_mac_bench #(
      .LOOPBACK  (1'b1),
      .FIFO_DEPTH(2048),
      .NUM_FRAMES(NumFrames),
      .NUM_WORDS (NumWords),
      .NUM_OUT   (NumOut),
      .EXPECT_FILE("tb/eth_mac_expect.hex")
  ) loop_bench ();

  eth_mac_bench #(
      .LOOPBACK  (1'b0),
      .FIFO_DEPTH(2048),
      .NUM_FRAMES(NumFrames),
      .NUM_WORDS (NumWords),
      .NUM_OUT   (WireNumOut),
      .EXPECT_FILE("tb/eth_mac_expect_wire.hex")
  ) wire_bench ();

  eth_mac_bench #(
      .LOOPBACK  (1'b0),
      .FIFO_DEPTH(2048),
      .COLD_START(1'b1),
      .NUM_FRAMES(NumFrames),
      .NUM_WORDS (NumWords),
      .NUM_OUT   (WireNumOut),
      .EXPECT_FILE("tb/eth_mac_expect_wire.hex")
  ) cold_bench ();

  // Bus faster than line
  eth_mac_bench #(
      .LOOPBACK (1'b0),
      .IDLE_ONLY(1'b1),
      .HCLK_HALF(2)
  ) fast_bench ();

  // Bus slower than line
  eth_mac_bench #(
      .LOOPBACK (1'b0),
      .IDLE_ONLY(1'b1),
      .HCLK_HALF(23)
  ) slow_bench ();

  eth_mac_bench #(
      .LOOPBACK(1'b0),
      .IDLE_ONLY(1'b1),
      .EVENTS_ONLY(1'b1),
      .HCLK_HALF(3)
  ) fast_event_bench ();

  eth_mac_bench #(
      .LOOPBACK(1'b0),
      .IDLE_ONLY(1'b1),
      .EVENTS_ONLY(1'b1),
      .HCLK_HALF(20)
  ) slow_event_bench ();

  // Settings and host side
  eth_mac_bench #(
      .LOOPBACK(1'b0),
      .IDLE_ONLY(1'b1),
      .EVENTS_ONLY(1'b1),
      .SETTINGS_ONLY(1'b1),
      .HCLK_HALF(0)
  ) set_bench ();

  assign all_errors = set_bench.errors + loop_bench.errors + wire_bench.errors + cold_bench.errors +
      fast_bench.errors + slow_bench.errors + fast_event_bench.errors + slow_event_bench.errors +
      rule_errors;
  assign rule_errors = set_bench.rule_errors + loop_bench.rule_errors + wire_bench.rule_errors +
      cold_bench.rule_errors + fast_bench.rule_errors + slow_bench.rule_errors +
      fast_event_bench.rule_errors + slow_event_bench.rule_errors;

  function automatic int least(input int a, input int b);
    least = (a < b) ? a : b;
  endfunction

  task automatic do_verdict();
    checks = loop_bench.checks + wire_bench.checks + cold_bench.checks;
    checks += fast_bench.checks + slow_bench.checks;
    checks += fast_event_bench.checks + slow_event_bench.checks + set_bench.checks;
    event_checks = least(fast_event_bench.event_checks, slow_event_bench.event_checks);
    event_checks = least(event_checks, least(fast_bench.event_checks, slow_bench.event_checks));
    event_checks = least(event_checks, wire_bench.event_checks);
    late_steps = least(cold_bench.setting_late_cnt, cold_bench.line_late_cnt);
    late_steps = least(late_steps, cold_bench.host_late_cnt);
    late_steps = least(late_steps, least(wire_bench.line_late_cnt, wire_bench.host_late_cnt));
    race_cells = least(fast_event_bench.race_cells, slow_event_bench.race_cells);
    race_checks = least(fast_event_bench.race_checks, slow_event_bench.race_checks);
    race_wake_checks = least(fast_event_bench.race_wake_checks, slow_event_bench.race_wake_checks);
    race_doubles = least(fast_event_bench.race_doubles, slow_event_bench.race_doubles);
    late_bits = cold_bench.setting_late_bits | fast_event_bench.setting_late_bits;
    rule_frames = least(wire_bench.u_rules.tx_frames, wire_bench.u_rules.rx_frames);
    rule_frames = least(rule_frames, cold_bench.u_rules.tx_frames);
    rule_frames = least(rule_frames, cold_bench.u_rules.rx_frames);
    rule_frames = least(rule_frames, wire_bench.u_tx_byte_rules.frames);
    rule_frames = least(rule_frames, wire_bench.u_rx_byte_rules.frames);
    rule_frames = least(rule_frames, wire_bench.u_rx_word_rules.frames);
    rule_frames = least(rule_frames, wire_bench.u_rx_read_rules.frames);
    rule_reads = least(wire_bench.u_bus_rules.reads, cold_bench.u_bus_rules.reads);
    rule_reads = least(rule_reads, wire_bench.u_tx_word_rules.items);
    errors = all_errors;
    line_checks = loop_bench.line_checks + wire_bench.line_checks;
    directed_checks = wire_bench.directed_checks;
    reset_checks = cold_bench.reset_checks;
    reset_rounds = cold_bench.reset_rounds;
    soft_rounds = least(fast_bench.reset_rounds, slow_bench.reset_rounds);
    line_rounds = least(fast_event_bench.line_rounds, slow_event_bench.line_rounds);
    min_line_checks = 2 * int'(count_mem[1]);
    min_wake_checks = (fast_event_bench.hclk_half < SlowHalf) ? MinWakeChecks : SlowWakeChecks;
    $display("Counts: line %0d, directed %0d, reset %0d %0d, soft %0d, port %0d %0d, corner %0d",
             line_checks, directed_checks, reset_checks, reset_rounds, soft_rounds,
             wire_bench.port_checks, wire_bench.packets_read, wire_bench.cov_checks);
    $display("Counts: idle %0d %0d, event %0d, line rounds %0d, late %0d, settings %0d",
             fast_bench.checks, slow_bench.checks, event_checks, line_rounds, late_steps,
             set_bench.set_rounds);
    $display("Counts: race %0d %0d %0d %0d, rules %0d %0d", race_cells, race_checks,
             race_wake_checks, race_doubles, rule_frames, rule_reads);
    if (line_checks < min_line_checks || directed_checks < MinDirectedChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d line and %0d directed checks, expected at least %0d and %0d",
             line_checks, directed_checks, min_line_checks, MinDirectedChecks);
    end else if (reset_checks < MinResetChecks || reset_rounds != NumResetRounds) begin
      $fatal(1, "TB UNDER-RAN: %0d reset checks and %0d rounds, expected at least %0d, exactly %0d",
             reset_checks, reset_rounds, MinResetChecks, NumResetRounds);
    end else if (wire_bench.port_checks < MinPortChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d read port checks, expected at least %0d",
             wire_bench.port_checks, MinPortChecks);
    end else if (wire_bench.packets_fit == 0 ||
                 wire_bench.packets_read != wire_bench.PacketsRead + wire_bench.packets_fit) begin
      $fatal(1, "TB UNDER-RAN: %0d packets read, expected %0d", wire_bench.packets_read,
             wire_bench.PacketsRead + wire_bench.packets_fit);
    end else if (wire_bench.cov_checks != NumCovChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d corner cases, expected %0d", wire_bench.cov_checks,
             NumCovChecks);
    end else if (soft_rounds != NumSoftRounds) begin
      $fatal(1, "TB UNDER-RAN: %0d software reset rounds, expected %0d", soft_rounds,
             NumSoftRounds);
    end else if (fast_bench.checks < MinIdleChecks || slow_bench.checks < MinIdleChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d fast and %0d slow checks, expected at least %0d each",
             fast_bench.checks, slow_bench.checks, MinIdleChecks);
    end else if (event_checks < MinEventChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d event checks, expected at least %0d each", event_checks,
             MinEventChecks);
    end else if (line_rounds < MinLineRounds) begin
      $fatal(1, "TB UNDER-RAN: %0d line rounds, expected at least %0d", line_rounds, MinLineRounds);
    end else if (late_steps < MinLateSteps) begin
      $fatal(1, "TB UNDER-RAN: %0d late steps, expected at least %0d", late_steps, MinLateSteps);
    end else if (race_cells < MinRaceCells || race_checks < MinRaceChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d race cells and %0d checks, expected at least %0d and %0d",
             race_cells, race_checks, MinRaceCells, MinRaceChecks);
    end else if (race_wake_checks < min_wake_checks || race_doubles < MinRaceDoubles) begin
      $fatal(1, "TB UNDER-RAN: %0d wake and %0d double checks, expected at least %0d and %0d",
             race_wake_checks, race_doubles, min_wake_checks, MinRaceDoubles);
    end else if (set_bench.set_rounds < MinSetRounds) begin
      $fatal(1, "TB UNDER-RAN: %0d settings rounds, expected at least %0d", set_bench.set_rounds,
             MinSetRounds);
    end else if (late_bits !== '1) begin
      $fatal(1, "TB UNDER-RAN: late setting bits %b", late_bits);
    end else if (rule_frames < MinRuleFrames || rule_reads < MinRuleReads) begin
      $fatal(1, "TB UNDER-RAN: rules saw %0d frames and %0d reads, expected at least %0d and %0d",
             rule_frames, rule_reads, MinRuleFrames, MinRuleReads);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, eth_mac_tb);
    wait (loop_bench.done && wire_bench.done && cold_bench.done);
    wait (fast_bench.done && slow_bench.done);
    wait (fast_event_bench.done && slow_event_bench.done && set_bench.done);
    do_verdict();
  end

  initial begin
    if ($value$plusargs("hclk_half=%d", given_half)) timeouts = ForcedTimeouts;
    repeat (timeouts) begin
      repeat (TimeoutClks) @(posedge loop_bench.clk);
    end
    $fatal(1, "TB TIMEOUT: %0d and %0d of %0d outputs", loop_bench.mon_out, wire_bench.mon_out,
           loop_bench.num_out);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (all_errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", all_errors);
    end
  end

endmodule

module eth_mac_bench #(
    parameter logic LOOPBACK = 1'b1,
    parameter int FIFO_DEPTH = 2048,
    parameter logic COLD_START = 1'b0,
    parameter logic IDLE_ONLY = 1'b0,
    parameter logic EVENTS_ONLY = 1'b0,
    parameter logic SETTINGS_ONLY = 1'b0,
    parameter int HCLK_HALF = 7,  // Random when zero
    parameter int NUM_FRAMES = 1,
    parameter int NUM_WORDS = 1,
    parameter int NUM_OUT = 1,
    parameter string EXPECT_FILE = "tb/eth_mac_expect.hex"
) ();

  int checks = 0;
  int line_checks = 0;
  int directed_checks = 0;
  int event_checks = 0;
  int reset_checks = 0;
  int reset_rounds = 0;
  int cov_checks = 0;
  int set_rounds = 0;
  int line_rounds = 0;
  int errors = 0;

  localparam int SettleClks = 400;
  localparam int LongPauseClks = 2000;
  localparam int StoppedClks = 400;  // Longer than line gap
  localparam int ReaderClks = 40;
  localparam int QuietClks = 1000;
  localparam int MaxPolls = 50_000;
  localparam int NumResets = 8;
  localparam int PairsPerByte = 4;
  localparam int PadToBytes = 60;
  localparam int MaxLenBytes = 1518;
  localparam int LineExtraBytes = 12;  // Preamble start and checksum
  localparam int CrcBytes = 4;
  localparam int BlockBytes = 52;
  localparam int NumRxRules = 9;
  localparam logic [NumRxRules-1:0] CutRules = 9'h0C4;  // Held nibble toggle
  localparam logic [NumRxRules-1:0] StrayRules = 9'h1FA;  // Carrier comes and goes
  localparam logic [NumRxRules-1:0] RandomRules = 9'h078;  // Any pairs with carrier
  localparam logic [NumRxRules-1:0] StartRules = 9'h050;  // No start byte
  localparam logic [NumRxRules-1:0] NibbleRule = 9'h040;
  localparam logic [NumRxRules-1:0] GapRule = 9'h100;
  localparam int CutClks = 80;  // Two slow bytes
  localparam int GapPairs = 48;
  localparam int HoldPolls = 12;
  localparam int NumRandomResets = 24;
  localparam int PreambleClks = 32;
  localparam int FirstWordClks = 80;
  localparam int FrameClks = 440;
  localparam int ClkStep = 5;
  localparam int NumChanges = 20;
  localparam int NumPackets = 17;
  localparam int NumPacketWords = 800;
  localparam int PacketTag = 1000;  // Tags from packets file
  localparam int HeaderEndWords = 13;
  localparam int PacketsRead = 3 * NumPackets + HeaderEndWords;
  localparam int NumRandomFrames = 40;
  localparam int IdleWaitClks = 20;  // Both crossings done
  localparam int NumHandovers = 40;
  localparam int NumSlowHandovers = 10;
  localparam int NumOneWordFrames = 400;
  localparam int NumTriggerFrames = 10;
  localparam int NumSoftCases = 32;
  localparam int NumRandomSoft = 24;
  localparam int StopWays = 4;
  localparam int NumEventClks = 12;
  localparam int SkipTag = 55;
  localparam int SkipBytes = 400;
  localparam int NumSkipEnds = 14;  // Around both crossings
  localparam int NumSkipWaits = 8;
  localparam int AvailBit = 1;
  localparam int SkipBit = 3;
  localparam logic [31:0] SkipStatus = 32'hD;
  localparam logic [2:0] UnusedState = 3'd7;
  localparam logic [31:0] CrcPoly = 32'hEDB8_8320;  // Reflected

  localparam logic [31:0] CtrlAddr = 32'h00;
  localparam logic [31:0] StatusAddr = 32'h04;
  localparam logic [31:0] FlagsAddr = 32'h08;
  localparam logic [31:0] ClearAddr = 32'h10;
  localparam logic [31:0] TxLenAddr = 32'h14;
  localparam logic [31:0] TxDataAddr = 32'h18;
  localparam logic [31:0] RxDataAddr = 32'h1C;
  localparam logic [31:0] RxSkipAddr = 32'h20;
  localparam logic [31:0] RxFullCntAddr = 32'h24;
  localparam logic [31:0] RxBadCntAddr = 32'h28;

  localparam logic [31:0] StationLowAddr = 32'h2C;
  localparam logic [31:0] StationHighAddr = 32'h30;

  localparam logic [31:0] KeepAll = 32'h20;  // Promiscuous bit
  localparam logic [31:0] ResetBit = 32'h40;
  localparam int BroadcastTag = 501;
  localparam int StationTag = 340;  // Even tags are unicast
  localparam int GroupTag = 341;
  localparam int NumFilterAddrs = 16;
  localparam int ClearBitTag = 342;  // Address bit 32 clear

  localparam logic [31:0] RxDoneFlag = 32'h04;
  localparam logic [31:0] TxDoneFlag = 32'h08;
  localparam logic [31:0] RxFullFlag = 32'h10;
  localparam logic [31:0] RxBadFlag = 32'h20;
  localparam logic [31:0] LineFlags = RxDoneFlag | TxDoneFlag | RxFullFlag | RxBadFlag;
  localparam logic [31:0] LostFlags = RxFullFlag | RxBadFlag | 32'h03;
  localparam int NumEvents = 4;
  localparam int RxDoneEvent = 0;
  localparam int TxDoneEvent = 1;
  localparam int RxFullEvent = 2;
  localparam int RxBadEvent = 3;
  localparam int MinEventClks = 26;
  localparam int ClkPeriod = 10;
  localparam int StressClks = 4;  // Constraint allows one
  localparam int RxRoomWords = FIFO_DEPTH / 4 - 2;
  localparam int HalfRoomBytes = 4 * (RxRoomWords / 2);
  localparam int NumMixRounds = 3;
  localparam int NumMixFrames = 14;
  localparam int NumRunts = 40;
  localparam int RuntGapPairs = 2;
  localparam int VlanTag = 700;  // Type field set
  localparam int NumFullRounds = 16;
  localparam int FullLeadWords = 2 + (MaxLenBytes - 1) / 4;  // Both lengths included
  localparam int NumCountFrames = 1030;  // Frame counters hold 1024
  localparam int MinGapPairs = 18;  // RMII receive minimum
  localparam int SlowClks = 10;
  localparam int FragmentBytes = 5;  // Shorter ones uncounted
  localparam int FieldTag = 502;
  localparam int ZeroTag = 503;
  localparam int LineTag = 600;
  localparam logic [7:0] StartByte = 8'hD5;
  localparam logic [31:0] CrcCheck = 32'hDEBB_20E3;  // Reflected

  logic [NumEvents-1:0] events;
  logic [NumEvents-1:0] event_levels;
  logic [NumEvents-1:0] sets;
  time clk_rise = 0;
  time hclk_rise = 0;
  time hclk_at = 0;  // Last rising edge
  time bus_at = 0;
  int event_cnt[NumEvents];
  int event_age[NumEvents];
  int set_cnt[NumEvents];
  int event_cnt_was[NumEvents];
  int set_cnt_was[NumEvents];
  int line_frame_was = 0;
  int min_event_clks = MinEventClks + 1;
  int words_waiting = 0;
  int skip_hits = 0;
  int last_word_full_cnt = 0;
  int first_full_word = 0;
  logic [31:0] count_end;
  int good_tags[$];
  int good_lens[$];
  logic [31:0] exp_flags = '0;
  logic [31:0] exp_full_cnt = '0;
  logic [31:0] exp_bad_cnt = '0;

  logic clk = 0;
  logic hclk = 0;
  int hclk_half = start_half();
  int hclk_phase = (HCLK_HALF != 0) ? 0 : int'(4'(clock_random(2)));
  int hclk_wait = hclk_half + hclk_phase;
  int hclk_slip = 0;  // New phase to clk
  logic [31:0] slip_state = clock_random(3) | 32'd1;
  logic line_odd = 1'b0;  // Speed changed while sending
  logic rst_n = 1'b1;
  logic hrst_n = 1'b1;
  logic speed_100;
  logic wen;
  logic ren;
  logic [31:0] addr;
  logic [31:0] wdata;
  logic [3:0] strobe;
  logic [31:0] rdata;
  logic error;
  logic request_stall;
  logic rx_trigger;
  logic irq_rx_done;
  logic irq_tx_done;
  logic irq_drop;
  logic bus_busy = 1'b0;
  logic phy_tx_en;
  logic [1:0] phy_txd;
  logic phy_crs_dv;
  logic [1:0] phy_rxd;

  logic [31:0] word_mem[NUM_WORDS];
  logic [71:0] frame_mem[NUM_FRAMES];
  logic [35:0] expect_mem[NUM_OUT];
  int word_offset[NUM_FRAMES];
  logic [31:0] packet_mem[NumPacketWords];
  int packet_at[NumPackets];
  int packets_due[$];

  logic [31:0] count_mem[6];
  int num_out;

  int div = 1;
  int mon_out = 0;
  int pin_frame = 0;
  int pin_pair = 0;
  logic en_seen = 1'b0;
  logic flip_now;
  logic done = 1'b0;
  logic rx_more = 1'b0;
  logic tx_more = 1'b0;
  logic [31:0] lane_mask;

  int words_due = 0;
  int frames_due = 0;
  int quiet_clks = 0;
  int handovers = 0;
  logic last_written = 1'b0;
  logic frame_lost = 1'b0;
  logic tx_busy = 1'b0;

  logic auto_read = !COLD_START && !IDLE_ONLY;
  logic clk_run = !COLD_START;
  logic hclk_run = 1'b1;
  logic step_clk = 1'b0;
  int cuts = 0;
  int cuts_ff = 0;
  int cuts_seen = 0;
  logic cut;
  logic soft_reset = 1'b0;
  logic soft_dead = 1'b0;
  logic [31:0] kept_flags;
  logic [31:0] kept_full_cnt;
  logic [31:0] kept_bad_cnt;
  logic [47:0] kept_station;
  int kept_trigger_cnt = 0;
  logic [2:0] pins[$];
  logic [15:0] length_field = '0;
  logic filter_on = 1'b0;
  logic train_on = 1'b0;
  int stop_at = -1;
  int model_good = 0;
  int model_bad = 0;
  int model_short = 0;
  int bad_seen = 0;
  int done_was = 0;
  int clk_cnt = 0;
  int low_pins = 0;
  int overlap_hits = 0;
  int train_words = 0;
  int train_ends = 0;
  int train_lost = 0;
  int train_stored = 0;
  int train_read = 0;
  int train_waiting = 0;
  logic [GapPairs-1:0] train_kept = '0;
  int gap_hits[GapPairs];
  int pair_hits[4];
  int restart_pairs = 0;
  logic [NumRxRules-1:0] rx_off;
  logic short_gaps = 1'b0;
  logic pins_cut;
  logic peer_on_q = 1'b0;
  int cut_age = 0;
  logic addr_off = 1'b0;
  logic tx_long = 1'b0;
  int rule_errors;
  logic peer_on = 1'b0;
  logic [NumRxRules-1:0] line_rules = '0;  // Broken by these pins
  int line_clks = 0;  // Pair clocks on pins
  logic peer_crs_dv = 1'b0;
  logic [1:0] peer_rxd = 2'b00;
  int len_queue[$];
  int line_frame = 0;
  int frame_clk = 0;
  int low_clk = 0;
  int gap_clks = 0;
  int exp_bytes = 0;
  logic line_seen = 1'b0;
  logic [1:0] pair_seen;
  logic [2:0] pins_mid;
  logic [31:0] rdata_mid;
  logic ren_mid = 1'b0;
  int trigger_cnt = 0;
  logic trigger_q = 1'b0;
  logic trigger_en_q = 1'b0;
  logic rx_valid_q = 1'b0;
  logic host_rst_q = 1'b0;
  logic port_known = 1'b0;
  int port_word = 0;
  int port_left = 0;
  int port_checks = 0;
  int packets_read = 0;
  int packets_fit = 0;
  logic line_rst_q = 1'b1;
  time read_at = 0;
  time mid_at = 0;

  localparam int PtrBits = $clog2(FIFO_DEPTH / 4) + 1;
  localparam int CtrlBits = 3;
  localparam int FilterBits = 50;
  localparam int PinBits = 3;
  localparam int IdleBit = 2 * PtrBits;
  localparam int HostBits = NumEvents + 1 + 2 * PtrBits;

  logic [CtrlBits-1:0] ctrl_src;
  logic [CtrlBits-1:0] ctrl_ff;
  logic [CtrlBits-1:0] ctrl_out;
  logic [FilterBits-1:0] filter_src;
  logic [FilterBits-1:0] filter_ff;
  logic [FilterBits-1:0] filter_out;
  logic [CtrlBits+FilterBits-1:0] setting_out;
  logic [CtrlBits+FilterBits-1:0] setting_ff;
  logic [CtrlBits+FilterBits-1:0] setting_hold;
  logic [CtrlBits+FilterBits-1:0] setting_missed;
  logic [2*PtrBits-1:0] line_hold;
  logic [HostBits-1:0] host_hold;
  logic [CtrlBits+FilterBits-1:0] setting_exp;
  logic [CtrlBits+FilterBits-1:0] setting_q;
  logic setting_known = 1'b0;
  int setting_late_cnt = 0;
  logic [CtrlBits+FilterBits-1:0] setting_late_bits = '0;
  logic rst_pin_n = 1'b1;
  logic [2*PtrBits-1:0] line_src;
  logic [2*PtrBits-1:0] line_out;
  logic [2*PtrBits-1:0] line_ff;
  logic [2*PtrBits-1:0] line_missed;
  logic [2*PtrBits-1:0] line_exp;
  logic [2*PtrBits-1:0] line_q;
  logic [2*PtrBits-1:0] line_diff;
  logic [2*PtrBits-1:0] line_was;
  logic [PtrBits-1:0] tx_frames_ff;
  logic [PtrBits-1:0] rx_ptr_ff;
  logic line_known = 1'b0;
  int line_late_cnt = 0;
  logic [PinBits-1:0] pin_out;
  logic [PinBits-1:0] pin_exp;
  logic [PinBits-1:0] pin_q;
  logic [HostBits-1:0] host_src;
  logic [HostBits-1:0] host_out;
  logic [HostBits-1:0] host_ff;
  logic [HostBits-1:0] host_missed;
  logic [HostBits-1:0] host_exp;
  logic [HostBits-1:0] host_q;
  logic [HostBits-1:0] host_diff;
  int event_late_limit = event_limit();
  logic [HostBits-1:0] host_was;
  logic [PtrBits-1:0] rx_frames_ff;
  logic [PtrBits-1:0] tx_ptr_ff;
  logic rx_bad_ff;
  logic rx_full_ff;
  logic tx_done_ff;
  logic rx_done_ff;
  logic idle_ff;
  logic host_known = 1'b0;
  int host_late_cnt = 0;

  localparam int AimTag = 700;  // Own address
  localparam int OldTag = 701;  // Previous own address
  localparam int CrossTag = 702;  // Old low new high
  localparam int OtherTag = 704;
  localparam int NumSetLine = 5;
  localparam int NumSlowLine = 2;
  localparam int NumSetSends = 2;
  localparam int SlowRate = 10;
  localparam int ForeverClks = 60_000;
  localparam int NumTxStates = 7;
  localparam int NumRxClasses = 5;
  localparam int NumPhases = 10;
  localparam int MaxStateTries = 100;
  localparam int FastTries = 20;  // State outlasts slow hclk
  localparam int TxStart = 2;
  localparam int TxCrc = 5;
  localparam int RxQuiet = 0;
  localparam int RxStart = 3;
  localparam int FirstAddrClks = 40;
  localparam int LastAddrClks = 100;
  localparam int MaxDoneLag = 2;
  localparam int NumRingFrames = 4;
  localparam int NumRingRuns = 3;
  localparam int NumRingStops = 16;
  localparam int NumRingLosses = 4;
  localparam int RingQueueItems = 16;
  localparam int MaxRingGap = 4;
  localparam int FillWords = 250;
  localparam int FirstRoomBytes = 1500;
  localparam int SpareReads = 16;  // Before frame end
  localparam int LeftWords = 20;
  localparam int AddrBytes = 6;
  localparam int FirstInsideClks = 100;
  localparam int LastInsideClks = 240;
  localparam int EnableStepClks = 8;
  localparam int RunBytes = 500;
  localparam logic [31:0] CrcGood = 32'hDEBB_20E3;  // Reflected residue
  localparam logic [31:0] LoopBit = 32'h02;
  localparam logic [31:0] ReceiveBit = 32'h04;
  localparam logic [31:0] TriggerBit = 32'h08;
  localparam logic [31:0] SettingBits = 32'h3F;
  localparam logic [31:0] OpenCtrl = KeepAll | ReceiveBit;

  typedef enum {
    SET_STATION,
    SET_ENABLE,
    SET_SLOW,
    SET_FAST,
    SET_LOOP_ON,
    SET_LOOP_OFF,
    SET_ANY,
    NUM_SETS
  } set_kind_e;

  typedef enum {
    RING_LATE_TRIGGER,
    RING_LATE_ARM,
    RING_REARMED,
    RING_SKIPPED,
    RING_SHARED,
    NUM_RING_WAYS
  } ring_way_e;

  logic [31:0] now_ctrl = '0;
  logic [47:0] now_station = '0;
  logic [47:0] old_station = '0;
  logic [47:0] aim_station = '0;
  logic [47:0] prior_station = '0;
  logic [47:0] cross_station = '0;
  logic [31:0] flags_now;
  logic phase_on = 1'b0;
  logic traffic_stops = 1'b0;
  logic sends_ready = 1'b0;
  time pair_at = 0;
  int line_pair = 0;
  logic pins_free = 1'b0;
  logic pins_away = 1'b0;
  logic line_sending = 1'b0;
  logic traffic_on = 1'b0;
  logic sends_done = 1'b0;
  logic line_done = 1'b0;
  logic [1:0] far_pins[$];
  logic [7:0] pin_bytes[2048];
  logic [31:0] got_words[512];
  int pin_len = 0;
  logic pin_good = 1'b0;
  int due_tags[$];
  int due_lens[$];
  int sent_tags[$];
  int sent_lens[$];
  int want_tags[$];
  int want_lens[$];
  int line_tags[NumSetLine];
  int line_lens[NumSetLine];
  int send_tags[NumSetSends];
  int send_lens[NumSetSends];
  int free_frames = 0;
  int station_hits = 0;
  int enable_hits = 0;
  int slow_hits = 0;
  int fast_hits = 0;
  int speed_state_hits[8];
  int loop_send_hits[2];
  int loop_receive_hits[2];
  int reset_hits[NumTxStates][NumRxClasses];
  int soft_tx_hits[NumTxStates];
  int soft_rx_hits[NumRxClasses];
  int phase_hits[2][NumPhases];
  int edge_hits[3];
  int send_first_fast = 0;
  int send_first_slow = 0;
  logic [31:0] ring[$];
  int ring_lens[NumRingFrames];
  logic [2:0] ring_pulse_q = '0;
  logic ring_rise;
  logic ring_take;
  logic ring_armed = 1'b0;
  int ring_credit = 0;
  int ring_asked = 0;
  int ring_done = 0;
  int ring_gap = 0;
  int rx_overlap = 0;
  int tx_overlap = 0;
  int valid_age = 0;
  int idle_age = 0;
  logic tx_done_seen = 1'b0;
  int done_lags[MaxDoneLag+1];

  always #5 if (clk_run) clk = ~clk;
  // Every delay a constant
  task automatic pause(input int steps);
    repeat (steps / 256) #256;
    if (steps[0]) #1;
    if (steps[1]) #2;
    if (steps[2]) #4;
    if (steps[3]) #8;
    if (steps[4]) #16;
    if (steps[5]) #32;
    if (steps[6]) #64;
    if (steps[7]) #128;
  endtask  // Automatic

  always begin
    pause(hclk_wait);
    hclk_wait = hclk_half + hclk_slip;
    hclk_slip = 0;
    if (hclk_run) begin
      if (!hclk) hclk_at = $time;
      hclk = ~hclk;
    end
  end

  function automatic int clock_seed();
    int given;
    if (!$value$plusargs("delay_seed=%d", given) && !$value$plusargs("seed=%d", given)) given = 1;
    clock_seed = given;
  endfunction

  function automatic logic [31:0] next_random(input logic [31:0] state);
    next_random = state ^ (state << 13);
    next_random ^= next_random >> 17;
    next_random ^= next_random << 5;
  endfunction

  // Equal in every simulator
  function automatic logic [31:0] clock_random(input int salt);
    clock_random = ((32'(clock_seed()) * 32'd8 + 32'(salt)) * 32'h9E37_79B1) ^ 32'h5A5A_1234;
    for (int i = 0; i < 4; i++) clock_random = next_random(clock_random);
  endfunction

  function automatic int event_limit();
    int stress;
    event_limit = ClkPeriod;
    if ($value$plusargs("late_events=%d", stress) && stress != 0) begin
      event_limit = StressClks * ClkPeriod;
    end
  endfunction

  // Slow benches stay slow
  function automatic int start_half();
    int given;
    start_half = HCLK_HALF;
    if (HCLK_HALF == 0) start_half = 2 + int'(clock_random(1) % 32'd24);
    if (IDLE_ONLY && HCLK_HALF < 7 && $value$plusargs("hclk_half=%d", given)) start_half = given;
  endfunction

  task automatic move_hclk();
    slip_state = next_random(slip_state);
    hclk_slip  = int'(slip_state % 32'(hclk_half + 1));
  endtask  // Automatic

  initial begin
    #1 $display("Clock %m: half %0d, phase %0d, seed %0d", hclk_half, hclk_phase, clock_seed());
  end

  eth_mac #(
      .FIFO_DEPTH(FIFO_DEPTH)
  ) dut (
      .clk(clk),
      .rst_n(rst_pin_n),
      .hclk(hclk),
      .hrst_n(hrst_n),
      .wen(wen),
      .ren(ren),
      .addr(addr),
      .wdata(wdata),
      .strobe(strobe),
      .rdata(rdata),
      .error(error),
      .request_stall(request_stall),
      .rx_trigger(rx_trigger),
      .irq_rx_done(irq_rx_done),
      .irq_tx_done(irq_tx_done),
      .irq_drop(irq_drop),
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd)
  );

  assign flip_now = !LOOPBACK && auto_read && phy_tx_en && pin_frame < NUM_FRAMES &&
      frame_mem[pin_frame][31:16] != '0 && pin_pair == int'(frame_mem[pin_frame][31:16]);
  assign phy_crs_dv = LOOPBACK ? 1'b0 : peer_on ? peer_crs_dv : phy_tx_en;
  assign phy_rxd = LOOPBACK ? 2'b00 : peer_on ? peer_rxd : phy_txd ^ {1'b0, flip_now};

  // Reset or peer cuts
  assign pins_cut = cut || (peer_on != peer_on_q && phy_tx_en);
  assign rx_off = {short_gaps, 8'd0} | line_rules |
      ((pins_cut || cut_age < CutClks) ? CutRules : '0);

  // Until line stays idle
  always @(posedge clk) begin
    peer_on_q <= peer_on;
    if (pins_cut || (phy_crs_dv && cut_age < CutClks)) cut_age <= 0;
    else cut_age <= cut_age + 1;
  end

  // Tag not written
  always @(negedge clk) begin
    tx_long = len_queue.size() != 0 && len_queue[0] > MaxLenBytes - CrcBytes;
  end

  rmii_checker u_rules (
      .clk(clk),
      .clk_en(1'b1),
      .rst_n(dut.line_rst_n && !cut && !line_odd),
      .tx_pair_clks(8'(div)),
      .tx_en(phy_tx_en),
      .txd(phy_txd),
      .tx_long(tx_long),
      .tx_cut(1'b0),
      .rx_pair_clks(8'((line_clks != 0) ? line_clks : div)),
      .crs_dv(phy_crs_dv),
      .rxd(phy_rxd),
      .rx_off(rx_off)
  );

  stream_checker #(
      .WIDTH(32)
  ) u_tx_word_rules (
      .clk(clk),
      .rst_n(line_known && dut.line_rst_n),
      .valid(dut.tx_word_valid),
      .ready(dut.tx_word_ready),
      .data(dut.tx_rd_data),
      .last(1'b0),
      .bad(1'b0),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  stream_checker #(
      .WIDTH(8),
      .NO_PAUSE(1'b1)
  ) u_tx_byte_rules (
      .clk(clk),
      .rst_n(line_known && dut.line_rst_n),
      .valid(dut.line_tx_valid),
      .ready(dut.line_tx_ready),
      .data(dut.line_tx_data),
      .last(dut.line_tx_last),
      .bad(1'b0),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  stream_checker #(
      .WIDTH(8)
  ) u_rx_byte_rules (
      .clk(clk),
      .rst_n(line_known && dut.line_rst_n),
      .valid(dut.line_rx_valid),
      .ready(1'b1),
      .data(dut.line_rx_data),
      .last(dut.line_rx_last),
      .bad(dut.line_rx_bad),
      .flags_zero(1'b1),
      .pause_off(1'b0)
  );

  stream_checker #(
      .WIDTH(32),
      .ANY_LAST_DATA(1'b1),
      .ANY_TIME_BAD(1'b1)
  ) u_rx_word_rules (
      .clk(clk),
      .rst_n(line_known && dut.line_rst_n),
      .valid(dut.rx_word_valid),
      .ready(1'b1),
      .data(dut.rx_word_data),
      .last(dut.rx_word_last),
      .bad(dut.rx_word_bad),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  stream_checker #(
      .WIDTH(32),
      .ANY_LAST_DATA(1'b1)
  ) u_rx_read_rules (
      .clk(hclk),
      .rst_n(host_known && dut.host_rst_n),
      .valid(dut.rx_rd_valid),
      .ready(dut.take_rx_word),
      .data(dut.rx_rd_data),
      .last(dut.rx_rd_last),
      .bad(1'b0),
      .flags_zero(1'b0),
      .pause_off(1'b0)
  );

  // Same block as aftx07
  bus_checker #(
      .NUM_BYTES(BlockBytes)
  ) u_bus_rules (
      .clk(hclk),
      .rst_n(hrst_n),
      .wen(wen),
      .ren(ren),
      .addr(addr),
      .wdata(wdata),
      .strobe(strobe),
      .rdata(rdata),
      .error(error),
      .request_stall(request_stall),
      .any_lanes(dut.rx_rd_last),
      .addr_off(addr_off)
  );

  assign rule_errors = u_rules.tx_errors + u_rules.rx_errors + u_tx_word_rules.errors +
      u_tx_byte_rules.errors + u_rx_byte_rules.errors + u_rx_word_rules.errors +
      u_rx_read_rules.errors + u_bus_rules.mac_errors + u_bus_rules.bench_errors;

  task automatic do_reset();
    rst_n = 1'b0;
    hrst_n = 1'b0;
    speed_100 = 1'b1;
    wen = 1'b0;
    ren = 1'b0;
    addr = '0;
    wdata = '0;
    strobe = '0;
    repeat (5) @(posedge clk);
    repeat (5) @(posedge hclk);
    #1 rst_n = 1'b1;
    hrst_n = 1'b1;
  endtask  // Automatic

  // Line clock not running
  task automatic do_cold_reset();
    rst_n = 1'b0;
    hrst_n = 1'b0;
    wen = 1'b0;
    ren = 1'b0;
    addr = '0;
    wdata = '0;
    strobe = '0;
    repeat (5) @(posedge hclk);
    #1 hrst_n = 1'b1;
  endtask  // Automatic

  // Bus moves after hclk
  task automatic wait_bus_edge();
    if ($time - hclk_at > 1) @(posedge hclk);
  endtask  // Automatic

  // One bus access
  task automatic write_reg(input logic [31:0] reg_addr, input logic [31:0] data);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    #1 wen = 1'b1;
    addr   = reg_addr;
    wdata  = data;
    strobe = 4'hF;
    #1 check("no stall", 32'({error, request_stall}), 32'(0));
    @(posedge hclk);
    #1 wen = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  task automatic read_reg(input logic [31:0] reg_addr, output logic [31:0] data);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    #1 ren = 1'b1;
    addr = reg_addr;
    #1 data = rdata;
    check("no stall", 32'({error, request_stall}), 32'(0));
    if (reg_addr == FlagsAddr) begin
      check("irq_rx_done", 32'(irq_rx_done), 32'((data & RxDoneFlag) != '0));
      check("irq_tx_done", 32'(irq_tx_done), 32'((data & TxDoneFlag) != '0));
      check("irq_drop", 32'(irq_drop), 32'((data & LostFlags) != '0));
    end
    @(posedge hclk);
    #1 ren = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  task automatic write_ctrl();
    logic [31:0] data;
    write_reg(CtrlAddr, KeepAll | 32'({1'b1, LOOPBACK, speed_100}));
    read_reg(CtrlAddr, data);
    check("ctrl readback", data, KeepAll | 32'({1'b1, LOOPBACK, speed_100}));
    repeat (4) @(posedge clk);
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic wait_tx_fits();
    logic [31:0] status;
    read_reg(StatusAddr, status);
    while (!status[0]) begin
      repeat (2) @(posedge hclk);
      read_reg(StatusAddr, status);
    end
  endtask  // Automatic

  task automatic check_idle();
    logic [31:0] data;
    int num_good = 0;
    int num_bad;
    for (int i = 0; i < num_out; i++) num_good += int'(expect_mem[i][35]);
    num_bad = NUM_FRAMES - num_good;
    read_reg(FlagsAddr, data);
    check("flags", data, RxDoneFlag | TxDoneFlag | ((num_bad != 0) ? RxBadFlag : '0));
    read_reg(RxBadCntAddr, data);
    check("bad count", data, 32'(num_bad));
    read_reg(RxFullCntAddr, data);
    check("full count", data, 32'(0));
    read_reg(StatusAddr, data);
    check("status", data, 32'(5));
  endtask  // Automatic

  // Length then words
  task automatic read_frame();
    logic [31:0] data;
    int exp_len = 0;
    int num_words = 1;
    read_reg(StatusAddr, data);
    if (data[1]) begin
      while (!expect_mem[mon_out+num_words-1][35]) begin
        exp_len += 4;
        num_words++;
      end
      exp_len += int'(expect_mem[mon_out+num_words-1][34:32]);
      read_reg(RxDataAddr, data);
      check("length", data, exp_len);
      repeat (num_words) begin
        if (2'($urandom) == 2'd0) @(posedge hclk);
        read_reg(RxDataAddr, data);
        lane_mask = (expect_mem[mon_out][34:32] == 3'd4) ? '1 :
            (32'd1 << (8 * expect_mem[mon_out][34:32])) - 1;
        check("word", data & lane_mask, expect_mem[mon_out][31:0] & lane_mask);
        mon_out++;
      end
    end
    repeat (1 + int'(4'($urandom))) @(posedge hclk);
  endtask  // Automatic

  task automatic send_frame(input int f);
    int frame_div = int'(frame_mem[f][71:64]);
    int len = int'(frame_mem[f][15:0]);
    len_queue.push_back(int'(frame_mem[f][47:32]));
    if (frame_div != div) begin
      wait (pin_frame == f);
      repeat (SettleClks) @(posedge clk);
      div = frame_div;
      speed_100 = (div == 1);
      write_ctrl();
    end
    repeat (int'(frame_mem[f][63:48])) @(posedge hclk);
    wait_tx_fits();
    for (int i = 0; i < len; i++) begin
      if (3'($urandom) == 3'd0) repeat (1 + int'(6'($urandom))) @(posedge hclk);
      if (8'($urandom) == 8'd0) repeat (LongPauseClks) @(posedge hclk);
      write_reg((i == 0) ? TxLenAddr : TxDataAddr, word_mem[word_offset[f]+i]);
    end
  endtask  // Automatic

  function automatic logic [31:0] test_word(input int tag, input int k);
    test_word = (32'(tag) * 32'h9E37_79B1) ^ (32'(k) * 32'h85EB_CA6B);
    if (tag == BroadcastTag && k == 0) test_word = '1;
    if (tag == BroadcastTag && k == 1) test_word |= 32'h0000_FFFF;
    if (tag == ClearBitTag && k == 1) test_word[0] = 1'b0;
    if (tag == VlanTag && k == 3) test_word[15:0] = 16'h0081;  // Type 81 00
    if (tag == VlanTag + 1 && k == 3) test_word[15:0] = 16'h0181;
    if (tag == VlanTag + 2 && k == 3) test_word[15:0] = 16'h0080;
    if (tag == AimTag && k == 0) test_word = aim_station[31:0];
    if (tag == AimTag && k == 1) test_word[15:0] = aim_station[47:32];
    if (tag == OldTag && k == 0) test_word = prior_station[31:0];
    if (tag == OldTag && k == 1) test_word[15:0] = prior_station[47:32];
    if (tag == CrossTag && k == 0) test_word = cross_station[31:0];
    if (tag == CrossTag && k == 1) test_word[15:0] = cross_station[47:32];
    if (tag == FieldTag && k == 3) test_word[15:0] = {length_field[7:0], length_field[15:8]};
    if (tag == ZeroTag && k == 0) test_word = '0;
    if (tag == ZeroTag && k == 1) test_word[15:0] = '0;
    if (tag >= PacketTag) test_word = packet_mem[packet_at[tag-PacketTag]+1+k];
  endfunction

  function automatic int line_bytes(input int len);
    line_bytes = (len < PadToBytes) ? PadToBytes : len;
  endfunction

  function automatic logic [31:0] byte_mask(input int num_bytes);
    byte_mask = (num_bytes >= 4) ? '1 : (num_bytes <= 0) ? '0 : (32'd1 << (8 * num_bytes)) - 1;
  endfunction

  function automatic logic writable(input logic [31:0] reg_addr);
    writable = (reg_addr == CtrlAddr) || (reg_addr == ClearAddr) || (reg_addr == TxLenAddr) ||
        (reg_addr == TxDataAddr) || (reg_addr == RxSkipAddr) ||
        (reg_addr == StationLowAddr) || (reg_addr == StationHighAddr);
  endfunction

  // Any enable and strobe
  task automatic drive_bus(input logic wen_val, input logic ren_val, input logic [31:0] reg_addr,
                           input logic [31:0] data, input logic [3:0] lanes);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    #1 wen = wen_val;
    ren = ren_val;
    addr = reg_addr;
    wdata = data;
    strobe = lanes;
    #1 if (!ren_val) check("no read", rdata, 32'(0));
    @(posedge hclk);
    #1 wen = 1'b0;
    ren = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  // Line flags checked apart
  task automatic check_reg(input string name, input logic [31:0] reg_addr, input logic [31:0] exp);
    logic [31:0] data;
    read_reg(reg_addr, data);
    if (reg_addr == FlagsAddr) data &= ~LineFlags;
    check(name, data, exp);
  endtask  // Automatic

  task automatic clear_flags();
    write_reg(ClearAddr, 32'(3) | LineFlags);
    check_reg("flags cleared", FlagsAddr, 32'(0));
  endtask  // Automatic

  task automatic set_mode(input logic loop_on, input int new_div);
    repeat (SettleClks) @(posedge clk);
    @(posedge hclk);
    div = new_div;
    write_reg(CtrlAddr, {25'($urandom), 5'b01001, loop_on, new_div == 1});
    check_reg("mode", CtrlAddr, KeepAll | 32'({1'b1, loop_on, new_div == 1}));
    repeat (4) @(posedge clk);
    @(posedge hclk);
  endtask  // Automatic

  // One write each cycle
  task automatic write_burst(input int tag, input int len, input int num_words);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    for (int k = -1; k < num_words; k++) begin
      #1 wen = 1'b1;
      addr   = (k < 0) ? TxLenAddr : TxDataAddr;
      wdata  = (k < 0) ? 32'(len) : test_word(tag, k);
      strobe = 4'hF;
      @(posedge hclk);
    end
    #1 wen = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  task automatic send_burst(input int tag, input int len);
    len_queue.push_back(len);
    write_burst(tag, len, (len + 3) / 4);
  endtask  // Automatic

  // One read each cycle
  task automatic read_words(input int tag, input int len, input int first, input int num_words);
    int exp_len = line_bytes(len);
    logic [31:0] mask;
    logic [31:0] exp;
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    for (int k = first - 1; k < first + num_words - 1; k++) begin
      #1 ren = 1'b1;
      addr = RxDataAddr;
      mask = (k < 0) ? '1 : byte_mask(exp_len - 4 * k);
      exp  = (k < 0) ? 32'(exp_len) : test_word(tag, k) & byte_mask(len - 4 * k);
      #1 check("burst word", rdata & mask, exp);
      @(posedge hclk);
    end
    #1 ren = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  // Length word included
  function automatic int read_count(input int len);
    read_count = 1 + (line_bytes(len) + 3) / 4;
  endfunction

  task automatic read_burst(input int tag, input int len);
    read_words(tag, len, 0, read_count(len));
  endtask  // Automatic

  task automatic wait_status(input int index, input logic value);
    logic [31:0] status;
    int polls = 0;
    read_reg(StatusAddr, status);
    while (status[index] !== value && polls < MaxPolls) begin
      read_reg(StatusAddr, status);
      polls++;
    end
    check("status bit", 32'(status[index]), 32'(value));
  endtask  // Automatic

  task automatic wait_line();
    int waited = 0;
    while ((len_queue.size() != 0 || line_seen) && waited < MaxPolls) begin
      @(posedge clk);
      waited++;
    end
    check("frames sent", 32'(len_queue.size()), 32'(0));
    repeat (SettleClks) @(posedge clk);
    @(posedge hclk);
  endtask  // Automatic

  // Nothing sent or received
  task automatic check_quiet(input logic [31:0] exp_flags);
    int frame_was = line_frame;
    repeat (QuietClks) @(posedge clk);
    @(posedge hclk);
    check("no frame sent", 32'({line_seen, line_frame != frame_was}), 32'(0));
    check_reg("flags quiet", FlagsAddr, exp_flags);
    check_reg("status quiet", StatusAddr, 32'(5));
  endtask  // Automatic

  // One address bit off
  task automatic test_decode();
    logic [31:0] near;
    addr_off = 1'b1;
    set_mode(1'b0, 1);
    send_burst(1, 61);
    wait_status(1, 1'b1);
    wait_line();
    write_reg(TxDataAddr, 32'(1));
    check_reg("extra word", FlagsAddr, 32'(1));

    for (int b = 0; b < 32; b++) begin
      near = CtrlAddr ^ (32'd1 << b);
      if (near != StatusAddr && near != FlagsAddr) check_reg("near ctrl", near, 32'(0));
      near = StatusAddr ^ (32'd1 << b);
      if (near != CtrlAddr && near != RxFullCntAddr) check_reg("near status", near, 32'(0));
      near = FlagsAddr ^ (32'd1 << b);
      if (near != CtrlAddr && near != RxBadCntAddr) check_reg("near flags", near, 32'(0));
      near = RxDataAddr ^ (32'd1 << b);
      check_reg("near data", near, 32'(0));
      near = CtrlAddr ^ (32'd1 << b);
      if (!writable(near)) write_reg(near, 32'(2));
      near = ClearAddr ^ (32'd1 << b);
      if (!writable(near)) write_reg(near, 32'(3));
      check_reg("ctrl kept", CtrlAddr, KeepAll | 32'(5));
      check_reg("flags kept", FlagsAddr, 32'(1));
      check_reg("status kept", StatusAddr, 32'(7));
    end
    write_reg(RxDataAddr, 32'(0));

    // Enables and strobes
    for (int s = 0; s < 16; s++) begin
      drive_bus(1'b0, 1'b0, 32'(4 * s), 32'(2), 4'hF);
      if (!s[0]) drive_bus(1'b1, 1'b0, CtrlAddr, 32'(2), 4'(s));
      if (!s[0]) drive_bus(1'b1, 1'b0, ClearAddr, 32'(3), 4'(s));
      check_reg("ctrl strobes", CtrlAddr, KeepAll | 32'(5));
      check_reg("flags strobes", FlagsAddr, 32'(1));
    end
    drive_bus(1'b0, 1'b0, ClearAddr, 32'(3), 4'hF);
    check_reg("no write", FlagsAddr, 32'(1));
    drive_bus(1'b1, 1'b0, ClearAddr, 32'(2), 4'h1);
    check_reg("other flag", FlagsAddr, 32'(1));
    drive_bus(1'b1, 1'b0, ClearAddr, 32'(1), 4'h1);
    check_reg("low strobe", FlagsAddr, 32'(0));
    for (int v = 63; v >= 0; v--) begin
      drive_bus(1'b1, 1'b0, CtrlAddr, {25'($urandom), 7'(v)}, 4'h1);
      check_reg("ctrl values", CtrlAddr, 32'(v));
    end

    for (int b = 0; b < 32; b++) begin
      near = TxLenAddr ^ (32'd1 << b);
      if (!writable(near)) write_reg(near, 32'(0));
      near = TxDataAddr ^ (32'd1 << b);
      if (!writable(near)) write_reg(near, 32'(0));
      check_reg("near send", FlagsAddr, 32'(0));
    end
    for (int s = 0; s < 15; s++) begin
      drive_bus(1'b1, 1'b0, TxLenAddr, 32'(0), 4'(s));
      drive_bus(1'b1, 1'b0, TxDataAddr, 32'(0), 4'(s));
      check_reg("send strobes", FlagsAddr, 32'(0));
    end
    drive_bus(1'b0, 1'b0, TxLenAddr, 32'(0), 4'hF);
    drive_bus(1'b0, 1'b0, TxDataAddr, 32'(0), 4'hF);
    check_reg("no send", FlagsAddr, 32'(0));

    read_burst(1, 61);
    check_reg("read when empty", RxDataAddr, 32'(0));
    addr_off = 1'b0;
    check_quiet(32'(0));
  endtask  // Automatic

  // Wrong lengths and words
  task automatic test_send_errors();
    set_mode(1'b0, 1);
    write_reg(TxLenAddr, 32'(0));
    check_reg("zero length", FlagsAddr, 32'(1));
    clear_flags();
    write_burst(2, MaxLenBytes + 1, 2);
    check_reg("long length", FlagsAddr, 32'(1));
    clear_flags();
    for (int b = 11; b < 32; b++) begin
      write_burst(2, (32'd1 << b) | 32'd4, 1);
      check_reg("high length", FlagsAddr, 32'(1));
      clear_flags();
    end
    check_quiet(32'(0));

    // Cut by good length
    write_burst(3, 100, 10);
    check_reg("open frame", FlagsAddr, 32'(0));
    send_burst(4, 64);
    check_reg("cut frame", FlagsAddr, 32'(1));
    clear_flags();
    write_burst(5, 100, 0);
    repeat (5) @(posedge hclk);
    send_burst(6, 65);
    check_reg("cut at start", FlagsAddr, 32'(1));
    clear_flags();
    wait_line();
    read_burst(4, 64);
    read_burst(6, 65);
    check_quiet(32'(0));

    // Cut by wrong length
    write_burst(7, 100, 10);
    write_reg(TxLenAddr, 32'(0));
    check_reg("cut by zero", FlagsAddr, 32'(1));
    clear_flags();
    check_quiet(32'(0));

    // Words past the length
    send_burst(8, 70);
    write_reg(TxDataAddr, 32'(5));
    write_reg(TxDataAddr, 32'(6));
    send_burst(9, 60);
    check_reg("words past length", FlagsAddr, 32'(1));
    clear_flags();
    wait_line();
    read_burst(8, 70);
    read_burst(9, 60);
    check_quiet(32'(0));
  endtask  // Automatic

  // Two full frames unasked
  task automatic test_overflow();
    set_mode(1'b0, 1);
    send_burst(10, MaxLenBytes - 4);
    check_reg("no room", StatusAddr, 32'(0));
    check_reg("no overflow", FlagsAddr, 32'(0));
    write_burst(11, MaxLenBytes - 4, (MaxLenBytes - 1) / 4);
    check_reg("overflow", FlagsAddr, 32'(2));
    write_reg(ClearAddr, 32'(1));
    check_reg("overflow kept", FlagsAddr, 32'(2));
    clear_flags();
    wait_status(0, 1'b1);
    send_burst(12, 90);
    wait_line();
    read_burst(10, MaxLenBytes - 4);
    read_burst(12, 90);
    check_quiet(32'(0));
  endtask  // Automatic

  task automatic test_bursts(input logic loop_on, input int new_div);
    set_mode(loop_on, new_div);
    for (int i = 0; i < 4; i++) send_burst(20 + i, 1 + 21 * i);
    wait_line();
    for (int i = 0; i < 4; i++) read_burst(20 + i, 1 + 21 * i);
    check_quiet(32'(0));
  endtask  // Automatic

  // Data words must remain
  task automatic skip_frame(input int len, input int words_read);
    logic [31:0] data;
    write_reg(RxSkipAddr, $urandom);
    for (int k = 1; k < read_count(len) - words_read; k++) begin
      read_reg(k[0] ? RxDataAddr : StatusAddr, data);
      if (k[0]) check("no data in skip", data, 32'(0));
      else check("nothing in skip", 32'(data[1]), 32'(0));
    end
  endtask  // Automatic

  // Two frames waiting
  task automatic test_skip_at(input int len, input int words_read);
    int next_len = 60 + words_read % 5;
    send_burst(40, len);
    send_burst(41, next_len);
    wait_line();
    read_words(40, len, 0, words_read);
    skip_frame(len, words_read);
    read_burst(41, next_len);
    check_reg("both frames gone", StatusAddr, 32'(5));
  endtask  // Automatic

  // No frame being read
  task automatic test_skip_nothing();
    write_reg(RxSkipAddr, 32'(1));
    for (int i = 0; i < 3; i++) send_burst(42 + i, 61 + i);
    wait_line();
    for (int i = 0; i < 3; i++) begin
      write_reg(RxSkipAddr, 32'(1));
      read_burst(42 + i, 61 + i);
    end
    repeat (3) write_reg(RxSkipAddr, 32'(1));
    check_reg("no frame to skip", StatusAddr, 32'(5));
    send_burst(45, 64);
    wait_line();
    read_burst(45, 64);
  endtask  // Automatic

  // Other addresses and strobes
  task automatic test_skip_decode();
    logic [31:0] near;
    send_burst(46, 64);
    wait_line();
    read_words(46, 64, 0, 2);
    addr_off = 1'b1;
    for (int b = 0; b < 32; b++) begin
      near = RxSkipAddr ^ (32'd1 << b);
      if (!writable(near)) write_reg(near, '1);
    end
    addr_off = 1'b0;
    for (int s = 0; s < 16; s += 2) drive_bus(1'b1, 1'b0, RxSkipAddr, '1, 4'(s));
    drive_bus(1'b0, 1'b0, RxSkipAddr, '1, 4'hF);
    drive_bus(1'b0, 1'b1, RxSkipAddr, '1, 4'hF);
    read_words(46, 64, 2, read_count(64) - 2);
  endtask  // Automatic

  task automatic test_skip();
    set_mode(1'b0, 1);
    for (int n = 1; n < read_count(61); n++) test_skip_at(61, n);
    for (int i = 0; i < 4; i++) test_skip_at(MaxLenBytes - 4, 1 + 100 * i);
    test_skip_nothing();
    test_skip_decode();

    // Second write ignored
    for (int i = 0; i < 3; i++) send_burst(50 + i, 200);
    wait_line();
    read_words(50, 200, 0, 1);
    repeat (3) write_reg(RxSkipAddr, 32'(1));
    wait_status(1, 1'b1);
    write_reg(RxSkipAddr, 32'(1));
    read_burst(51, 200);
    read_burst(52, 200);

    // Next frame arrives later
    for (int i = 0; i < 4; i++) begin
      send_burst(53, 400);
      wait_line();
      read_words(53, 400, 0, 5);
      fork
        peer_frame(54, 80 + i);
        begin
          repeat (int'(7'($urandom))) @(posedge hclk);
          skip_frame(400, 5);
          check_reg("no frame after skip", StatusAddr, 32'(5));
          check_reg("no word after skip", RxDataAddr, 32'(0));
        end
      join
      @(posedge hclk);
      wait_status(1, 1'b1);
      read_burst(54, 80 + i);
    end
    check_quiet(32'(0));
  endtask  // Automatic

  // One line edge only
  task automatic do_short_reset();
    @(posedge hclk);
    #1 hrst_n = 1'b0;
    repeat (5) @(posedge hclk);
    @(negedge clk);
    #1 rst_n = 1'b0;
    @(posedge clk);
    #1 rst_n = 1'b1;
    repeat (5) @(posedge hclk);
    #1 hrst_n = 1'b1;
  endtask  // Automatic

  // Every block holds something
  task automatic test_reset(input logic loop_on, input logic short_reset);
    set_mode(loop_on, 1);
    send_burst(30, 64);
    wait_status(1, 1'b1);
    read_words(30, 64, 0, 3);
    write_reg(TxDataAddr, 32'(0));
    check_reg("flag before reset", FlagsAddr, 32'(1));
    send_burst(31, 200);
    send_burst(32, 200);
    write_burst(33, 200, 10);
    check_reg("frame before reset", StatusAddr, 32'(3));
    repeat (100 + int'(9'($urandom))) @(posedge clk);
    check("sending before reset", 32'(phy_tx_en), 32'(1));
    if (short_reset) do_short_reset();
    else do_reset();
    div = 10;
    check("pins after reset", 32'({phy_tx_en, phy_txd}), 32'(0));
    check_reg("ctrl after reset", CtrlAddr, 32'(0));
    check_quiet(32'(0));
    write_reg(TxDataAddr, 32'(0));
    check_reg("no frame open", FlagsAddr, 32'(1));
    clear_flags();
    send_burst(34, 60);
    wait_line();
    check_reg("receive off after reset", StatusAddr, 32'(5));
    write_reg(CtrlAddr, KeepAll | 32'(4));
    repeat (4) @(posedge clk);
    @(posedge hclk);
    send_burst(35, 60);
    wait_line();
    write_reg(RxSkipAddr, 32'(1));
    read_burst(35, 60);
    check_quiet(32'(0));
  endtask  // Automatic

  function automatic logic [31:0] crc_byte(input logic [31:0] crc, input logic [7:0] data);
    crc_byte = crc ^ 32'(data);
    repeat (8) crc_byte = crc_byte[0] ? (crc_byte >> 1) ^ CrcPoly : crc_byte >> 1;
  endfunction

  task automatic peer_byte(input logic [7:0] data);
    for (int p = 0; p < PairsPerByte; p++) begin
      repeat (div) @(negedge clk);
      peer_crs_dv = 1'b1;
      peer_rxd = data[2*p+:2];
    end
  endtask  // Automatic

  // Frame from other end
  task automatic peer_frame(input int tag, input int len);
    peer_send(tag, len, 1'b0, 7, GapPairs);
  endtask  // Automatic

  task automatic peer_send(input int tag, input int len, input logic bad, input int preamble,
                           input int gap);
    logic [31:0] crc = '1;
    logic [31:0] word;
    peer_on = 1'b1;
    repeat (preamble) peer_byte(8'h55);
    peer_byte(8'hD5);
    for (int k = 0; k < len; k++) begin
      word = test_word(tag, k / 4) >> (8 * (k % 4));
      crc  = crc_byte(crc, word[7:0]);
      peer_byte(word[7:0]);
    end
    if (!bad) crc = ~crc;
    for (int k = 0; k < 4; k++) peer_byte(8'(crc >> (8 * k)));
    repeat (div) @(negedge clk);
    peer_crs_dv = 1'b0;
    peer_rxd = 2'b00;
    repeat (div * (gap - 1)) @(negedge clk);
    if (gap == GapPairs) repeat (div) @(negedge clk);
    peer_on = 1'b0;
  endtask  // Automatic

  // Known start for events
  task automatic start_events();
    wait_events();
    clear_flags();
    exp_flags = '0;
    read_reg(RxFullCntAddr, exp_full_cnt);
    read_reg(RxBadCntAddr, exp_bad_cnt);
    for (int i = 0; i < NumEvents; i++) begin
      event_cnt_was[i] = event_cnt[i];
      set_cnt_was[i]   = set_cnt[i];
    end
    line_frame_was = line_frame;
    check_events();
  endtask  // Automatic

  task automatic wait_events();
    repeat (IdleWaitClks) @(posedge clk);
    repeat (IdleWaitClks) @(posedge hclk);
  endtask  // Automatic

  // Exact flags and counters
  task automatic check_events();
    logic [31:0] data;
    wait_events();
    repeat (2) begin
      read_reg(FlagsAddr, data);
      check("event flags", data, exp_flags);
      read_reg(RxFullCntAddr, data);
      check("full count", data, exp_full_cnt);
      read_reg(RxBadCntAddr, data);
      check("bad count", data, exp_bad_cnt);
    end
    for (int i = 0; i < NumEvents; i++) begin
      check("every event crossed", 32'(set_cnt[i] - set_cnt_was[i]),
            32'(event_cnt[i] - event_cnt_was[i]));
    end
    check("one event each frame", 32'(event_cnt[TxDoneEvent] - event_cnt_was[TxDoneEvent]),
          32'(line_frame - line_frame_was));
  endtask  // Automatic

  // Each flag alone
  task automatic clear_events();
    for (int i = 0; i < 32; i++) begin
      if (exp_flags[i]) begin
        write_reg(ClearAddr, 32'd1 << i);
        exp_flags[i] = 1'b0;
        check_events();
      end
    end
  endtask  // Automatic

  // Unread words fill FIFO
  task automatic expect_frame(input int tag, input int len, input logic bad);
    int num_words = (len + 3) / 4;
    if (bad || len < PadToBytes || len > MaxLenBytes - 4) begin
      exp_flags |= RxBadFlag;
      exp_bad_cnt++;
    end else if (words_waiting + num_words > RxRoomWords) begin
      exp_flags |= RxFullFlag;
      exp_full_cnt++;
    end else begin
      exp_flags |= RxDoneFlag;
      words_waiting += num_words + ((words_waiting == 0) ? 0 : 1);
      good_tags.push_back(tag);
      good_lens.push_back(len);
      if (tag >= PacketTag) packets_due.push_back(tag - PacketTag);
    end
  endtask  // Automatic

  task automatic receive_frame(input int tag, input int len, input logic bad);
    expect_frame(tag, len, bad);
    peer_send(tag, len, bad, 7, GapPairs);
    check_events();
  endtask  // Automatic

  task automatic read_good_frames();
    while (good_tags.size() != 0) read_burst(good_tags.pop_front(), good_lens.pop_front());
    words_waiting = 0;
    wait_events();
    check_reg("good frames read", StatusAddr, 32'(5));
  endtask  // Automatic

  // Good bad and full
  task automatic test_event_mix();
    int len;
    for (int r = 0; r < NumMixRounds; r++) begin
      for (int f = 0; f < NumMixFrames; f++) begin
        len = $urandom_range(MaxLenBytes - 4, PadToBytes);
        if (2'($urandom) == 2'd0) len = $urandom_range(PadToBytes - 1, 1);
        receive_frame(300 + f, len, 2'($urandom) == 2'd0);
        if (1'($urandom)) clear_events();
      end
      clear_events();
      read_good_frames();
    end
  endtask  // Automatic

  function automatic int packet_len(input int num);
    packet_len = int'(packet_mem[packet_at[num]]);
  endfunction

  task automatic receive_packet(input int num);
    receive_frame(PacketTag + num, packet_len(num), 1'b0);
    good_tags.delete();
    good_lens.delete();
    words_waiting = 0;
  endtask  // Automatic

  task automatic read_slowly(input int tag, input int len);
    for (int k = 0; k < read_count(len); k++) begin
      read_words(tag, len, k, 1);
      repeat (int'(2'($urandom))) @(posedge hclk);
    end
  endtask  // Automatic

  // Every way to read
  task automatic test_packet_reads();
    int num_words;
    for (int i = 0; i < NumPackets; i++) begin
      receive_packet(i);
      read_burst(PacketTag + i, packet_len(i));
      receive_packet(i);
      read_slowly(PacketTag + i, packet_len(i));
      receive_packet(i);
      num_words = 1 + i % HeaderEndWords;
      read_words(PacketTag + i, packet_len(i), 0, num_words);
      skip_frame(packet_len(i), num_words);
    end
    check_packets_out();
  endtask  // Automatic

  // Dropped packets give nothing
  task automatic test_packet_drops();
    receive_frame(PacketTag, packet_len(0), 1'b1);
    check("bad packet dropped", exp_flags & LostFlags, RxBadFlag);
    clear_events();
    for (int i = NumPackets - 1; i >= 0; i--) begin
      receive_frame(PacketTag + i, packet_len(i), 1'b0);
    end
    packets_fit = good_tags.size();
    check("some packets had no room", exp_flags & LostFlags, RxFullFlag);
    read_good_frames();
    check_packets_out();
  endtask  // Automatic

  // Reset inside a packet
  task automatic test_packet_reset(input int num_words);
    receive_packet(0);
    read_words(PacketTag, packet_len(0), 0, num_words);
    repeat (int'(2'($urandom))) @(posedge hclk);
    do_host_reset();
    packets_due.delete();
    set_mode(1'b0, 1);
    start_events();
    receive_packet(1);
    read_burst(PacketTag + 1, packet_len(1));
    check_packets_out();
  endtask  // Automatic

  task automatic check_packets_out();
    wait_events();
    check("every packet read", 32'(packets_due.size()), 32'(0));
  endtask  // Automatic

  task automatic test_packets();
    set_mode(1'b0, 1);
    start_events();
    test_packet_reads();
    test_packet_drops();
    for (int n = 1; n <= HeaderEndWords; n++) test_packet_reset(n);
    clear_events();
  endtask  // Automatic

  // Closest events possible
  task automatic test_event_runts();
    short_gaps = 1'b1;
    for (int f = 0; f < NumRunts; f++) begin
      expect_frame(320, 1, 1'b1);
      peer_send(320, 1, 1'b1, 0, RuntGapPairs);
    end
    short_gaps = 1'b0;
    check_events();
  endtask  // Automatic

  // Last word fits exactly
  task automatic test_event_room();
    receive_frame(321, HalfRoomBytes, 1'b0);
    receive_frame(322, HalfRoomBytes + 1, 1'b0);
    check("full by one word", exp_flags, RxDoneFlag | RxFullFlag);
    clear_events();
    receive_frame(323, HalfRoomBytes + 1, 1'b1);
    check("bad beats full", exp_flags, RxBadFlag);
    clear_events();
    receive_frame(324, HalfRoomBytes, 1'b0);
    check("last word fits", exp_flags, RxDoneFlag);
    clear_events();
    test_event_runts();
    check("runts bad when full", exp_flags, RxBadFlag);
    clear_events();
    read_good_frames();
    test_event_runts();
    check("runts are bad", exp_flags, RxBadFlag);
    check("closest events", 32'(min_event_clks), 32'(MinEventClks));
    clear_events();
    for (int k = 0; k < 3; k++) begin
      expect_frame(325, FIFO_DEPTH - 4 + k, 1'b1);
      peer_send(325, FIFO_DEPTH - 4 + k, 1'b0, 7, GapPairs);
      check_events();
      check("too long is bad", exp_flags, RxBadFlag);
      clear_events();
    end
  endtask  // Automatic

  // Receive off raises nothing
  task automatic test_event_off();
    set_receive(1'b0);
    repeat (4) @(posedge clk);
    for (int i = 0; i < 4; i++) peer_send(330, i[0] ? 70 : 20, i[1], 7, GapPairs);
    peer_send(330, MaxLenBytes, 1'b0, 7, GapPairs);
    check_events();
    fork
      peer_frame(331, 100);
      begin
        repeat (FirstWordClks) @(posedge clk);
        @(posedge hclk);
        set_receive(1'b1);
      end
    join
    check_events();
    receive_frame(332, 100, 1'b0);
    receive_frame(333, 100, 1'b1);
    clear_events();
    read_good_frames();
  endtask  // Automatic

  // First word decides
  task automatic receive_then_off(input int tag, input int len, input logic bad);
    expect_frame(tag, len, bad);
    fork
      peer_send(tag, len, bad, 7, GapPairs);
      begin
        repeat (FirstWordClks) @(posedge clk);
        @(posedge hclk);
        set_receive(1'b0);
      end
    join
    check_events();
    peer_frame(334, 100);
    check_events();
    set_receive(1'b1);
    repeat (4) @(posedge clk);
    @(posedge hclk);
  endtask  // Automatic

  task automatic test_event_turned_off();
    receive_then_off(335, HalfRoomBytes, 1'b0);
    check("good then off", exp_flags, RxDoneFlag);
    clear_events();
    receive_then_off(336, HalfRoomBytes + 1, 1'b0);
    check("full then off", exp_flags, RxFullFlag);
    clear_events();
    receive_then_off(337, 100, 1'b1);
    check("bad then off", exp_flags, RxBadFlag);
    clear_events();
    read_good_frames();
  endtask  // Automatic

  task automatic test_event_slow_line();
    receive_frame(341, HalfRoomBytes, 1'b0);
    check("slow line good", exp_flags, RxDoneFlag);
    clear_events();
    receive_frame(342, HalfRoomBytes + 1, 1'b0);
    check("slow line full", exp_flags, RxFullFlag);
    clear_events();
    receive_frame(343, 100, 1'b1);
    check("slow line bad", exp_flags, RxBadFlag);
    clear_events();
    read_good_frames();
  endtask  // Automatic

  // Set after last bit
  task automatic test_event_sent(input int num_frames);
    logic [31:0] data;
    int frame_was = line_frame;
    write_reg(CtrlAddr, 32'(div == 1));
    repeat (4) @(posedge clk);
    @(posedge hclk);
    for (int i = 0; i < num_frames; i++) send_burst(340, 1 + 30 * i);
    while (line_frame == frame_was) begin
      read_reg(FlagsAddr, data);
      if (line_frame == frame_was) check("not sent yet", data, 32'(0));
    end
    exp_flags = TxDoneFlag;
    wait_line();
    check_events();
    clear_events();
  endtask  // Automatic

  // Sent frame comes back
  task automatic raise_every_event();
    receive_frame(350, HalfRoomBytes, 1'b0);
    receive_frame(351, HalfRoomBytes + 1, 1'b0);
    receive_frame(352, 100, 1'b1);
    expect_frame(353, 60, 1'b0);
    send_burst(353, 60);
    wait_line();
    exp_flags |= TxDoneFlag;
    check("every event raised", exp_flags, LineFlags);
    check_events();
  endtask  // Automatic

  // Line reset keeps flags
  task automatic test_event_line_reset(input logic flags_set);
    raise_every_event();
    if (!flags_set) clear_events();
    len_queue.push_back(200);
    write_burst(354, 200, 50);
    wait (phy_tx_en);
    if (flags_set) repeat (FirstWordClks) @(posedge clk);
    #1 rst_n = 1'b0;
    repeat (5) @(posedge clk);
    @(posedge hclk);
    check_events();
    @(posedge clk);
    #1 rst_n = 1'b1;
    @(posedge hclk);
    good_tags.delete();
    good_lens.delete();
    words_waiting = 0;
    wait_status(2, 1'b1);
    check_events();
    clear_events();
  endtask  // Automatic

  task automatic test_event_host_reset();
    raise_every_event();
    #1 hrst_n = 1'b0;
    repeat (2) @(posedge hclk);
    exp_flags = '0;
    exp_full_cnt = '0;
    exp_bad_cnt = '0;
    good_tags.delete();
    good_lens.delete();
    words_waiting = 0;
    check_events();
    #1 hrst_n = 1'b1;
    wait_status(2, 1'b1);
    check_events();
    set_mode(1'b0, 1);
  endtask  // Automatic

  function automatic logic [47:0] tag_addr(input int tag);
    tag_addr = {16'(test_word(tag, 1)), test_word(tag, 0)};
  endfunction

  task automatic set_filter(input logic [47:0] new_addr, input logic all_multi,
                            input logic promisc);
    write_reg(CtrlAddr, 32'(div == 1));
    write_reg(StationLowAddr, new_addr[31:0]);
    write_reg(StationHighAddr, 32'(new_addr[47:32]));
    write_reg(CtrlAddr, 32'({promisc, all_multi, 3'b010, div == 1}));
    check_reg("station low", StationLowAddr, new_addr[31:0]);
    check_reg("station high", StationHighAddr, 32'(new_addr[47:32]));
    repeat (4) @(posedge clk);
    @(posedge hclk);
  endtask  // Automatic

  // No flag or count
  task automatic reject_frame(input int tag, input int len, input logic bad);
    peer_send(tag, len, bad, 7, GapPairs);
    check_events();
  endtask  // Automatic

  task automatic test_filter_rules();
    for (int i = 0; i < 4; i++) begin
      set_filter(tag_addr(StationTag), i[0], i[1]);
      receive_frame(StationTag, 100, 1'b0);
      receive_frame(StationTag, 100, 1'b1);
      receive_frame(BroadcastTag, 64, 1'b0);
      if (i[0] || i[1]) receive_frame(GroupTag, 70, 1'b0);
      else reject_frame(GroupTag, 70, 1'b0);
      if (i[1]) receive_frame(StationTag + 2, 90, 1'b0);
      else reject_frame(StationTag + 2, 90, 1'b0);
      receive_frame(StationTag, 61, 1'b0);
      clear_events();
      read_good_frames();
    end
  endtask  // Automatic

  // One address bit wrong
  task automatic test_filter_bits();
    for (int b = 0; b < 48; b++) begin
      set_filter(tag_addr(StationTag) ^ (48'd1 << b), 1'b0, 1'b0);
      reject_frame(StationTag, 64, 1'b0);
    end
  endtask  // Automatic

  // Every bit both ways
  task automatic test_filter_addrs();
    for (int i = 1; i <= NumFilterAddrs; i++) begin
      set_filter(tag_addr(StationTag + 2 * i), 1'b0, 1'b0);
      receive_frame(StationTag + 2 * i, 64, 1'b0);
      reject_frame(StationTag, 64, 1'b0);
      reject_frame(GroupTag, 64, 1'b0);
      clear_events();
      read_good_frames();
    end
  endtask  // Automatic

  // Group bit station address
  task automatic test_filter_group();
    set_filter(tag_addr(GroupTag), 1'b0, 1'b0);
    receive_frame(GroupTag, 64, 1'b0);
    reject_frame(StationTag, 64, 1'b0);
    clear_events();
    read_good_frames();
  endtask  // Automatic

  // Rejected bad and full
  task automatic test_filter_drops();
    set_filter(tag_addr(StationTag), 1'b0, 1'b0);
    reject_frame(StationTag + 2, 100, 1'b1);
    reject_frame(StationTag + 2, 30, 1'b0);
    reject_frame(StationTag + 2, 7, 1'b0);  // Ends right after address
    receive_frame(StationTag, 30, 1'b0);
    receive_frame(StationTag, HalfRoomBytes, 1'b0);
    reject_frame(StationTag + 2, MaxLenBytes, 1'b0);
    reject_frame(StationTag + 2, MaxLenBytes, 1'b1);
    receive_frame(StationTag, MaxLenBytes, 1'b0);
    receive_frame(StationTag, MaxLenBytes - 4, 1'b0);
    receive_frame(StationTag, 64, 1'b0);
    clear_events();
    read_good_frames();
  endtask  // Automatic

  task automatic test_filter();
    set_mode(1'b0, 10);
    test_filter_rules();
    set_mode(1'b0, 1);
    test_filter_rules();
    test_filter_bits();
    test_filter_addrs();
    test_filter_group();
    test_filter_drops();
    set_mode(1'b0, 1);
  endtask  // Automatic

  task automatic test_events();
    set_mode(1'b0, 10);
    start_events();
    test_event_sent(1);
    set_mode(1'b0, 10);
    test_event_slow_line();
    set_mode(1'b0, 1);
    for (int i = 1; i < 4; i++) test_event_sent(i);
    set_mode(1'b0, 1);
    test_event_mix();
    test_event_room();
    test_event_off();
    test_event_turned_off();
    test_filter();
    for (int i = 0; i < 2; i++) begin
      test_event_line_reset(i[0]);
      test_event_host_reset();
    end
    raise_every_event();
    clear_events();
    read_good_frames();
    check_quiet(32'(0));
  endtask  // Automatic

  function automatic logic [7:0] test_byte(input int tag, input int k);
    test_byte = 8'(test_word(tag, k / 4) >> (8 * (k % 4)));
  endfunction

  task automatic add_pairs(input logic crs_dv, input logic [1:0] data, input int num_pairs);
    repeat (num_pairs) pins.push_back({crs_dv, data});
  endtask  // Automatic

  task automatic add_byte(input logic [7:0] data);
    for (int p = 0; p < PairsPerByte; p++) pins.push_back({1'b1, data[2*p+:2]});
  endtask  // Automatic

  task automatic add_start(input int preamble, input logic [7:0] last);
    repeat (preamble) add_byte(8'h55);
    add_byte(last);
  endtask  // Automatic

  task automatic add_frame(input int tag, input int len);
    logic [31:0] crc = '1;
    add_start(7, StartByte);
    for (int k = 0; k < len; k++) begin
      add_byte(test_byte(tag, k));
      crc = crc_byte(crc, test_byte(tag, k));
    end
    for (int k = 0; k < 4; k++) add_byte(8'(~crc >> (8 * k)));
  endtask  // Automatic

  // Never a start byte
  task automatic add_quiet(input int num_pairs);
    logic [1:0] data;
    int ones = PairsPerByte;
    repeat (num_pairs) begin
      data = 2'($urandom);
      if (data == 2'd3 && ones >= PairsPerByte - 1) data = 2'd2;
      ones = (data == 2'd1) ? ones + 1 : 0;
      pins.push_back({1'b1, data});
    end
  endtask  // Automatic

  // Any alignment
  task automatic add_false_start(input int first, input int num_pairs);
    add_quiet(first);
    add_byte(StartByte);
    add_quiet(num_pairs - first - PairsPerByte);
  endtask  // Automatic

  task automatic add_gap();
    add_pairs(1'b0, 2'd0, $urandom_range(GapPairs - 1, MinGapPairs));
    line_rules |= GapRule;
  endtask  // Automatic

  // Two low pairs end carrier
  task automatic model_pins(input int line_div, input int mac_div, input int first);
    int num_samples = (pins.size() * line_div - first + mac_div - 1) / mac_div;
    int num_pairs = 0;
    logic frame_open = 1'b0;
    logic crs_was = 1'b0;
    logic crs_next;
    logic [2:0] now;
    logic [7:0] data = '0;
    logic [15:0] kind = '0;
    logic [31:0] crc = '1;
    for (int i = 0; i < num_samples; i++) begin
      now = pins[(first+i*mac_div)/line_div];
      crs_next = 1'b0;
      if (i + 1 < num_samples) crs_next = 1'(pins[(first+(i+1)*mac_div)/line_div] >> 2);
      if (now[2] || (crs_was && crs_next)) begin
        data = {now[1:0], data[7:2]};
        if (frame_open) begin
          num_pairs++;
          if (num_pairs % PairsPerByte == 0) begin
            crc = crc_byte(crc, data);
            if (num_pairs / PairsPerByte == 13) kind[15:8] = data;
            if (num_pairs / PairsPerByte == 14) kind[7:0] = data;
          end
        end else if (data == StartByte) begin
          frame_open = 1'b1;
          num_pairs = 0;
          kind = '0;
          crc = '1;
        end
      end else begin
        if (frame_open) model_frame(num_pairs / PairsPerByte, kind == 16'h8100, crc == CrcCheck);
        frame_open = 1'b0;
        data = '0;
      end
      crs_was = now[2];
    end
  endtask  // Automatic

  task automatic model_frame(input int num_bytes, input logic has_tag, input logic crc_right);
    if (num_bytes < FragmentBytes) model_short++;
    else if (crc_right && num_bytes >= PadToBytes + 4 && num_bytes <= (has_tag ? 1522 : 1518)) begin
      model_good++;
    end else begin
      model_bad++;
    end
  endtask  // Automatic

  task automatic clear_model();
    model_good  = 0;
    model_bad   = 0;
    model_short = 0;
  endtask  // Automatic

  task automatic drive_pins(input int line_div);
    peer_on = 1'b1;
    line_clks = line_div;
    for (int i = 0; i < pins.size(); i++) begin
      @(negedge clk);
      {peer_crs_dv, peer_rxd} = pins[i];
      if (i == stop_at) stop_line();
      repeat (line_div - 1) @(negedge clk);
    end
    pins.delete();
    line_rules = '0;
    line_clks = 0;
    stop_at = -1;
  endtask  // Automatic

  // Any phase after restart
  task automatic stop_line();
    clk_run = 1'b0;
    repeat (HoldPolls) check_reg("status while stopped", StatusAddr, 32'(5));
    clk_run = 1'b1;
    if (div != 1) repeat (int'(4'($urandom))) @(negedge clk);
  endtask  // Automatic

  // Settings change in reset
  task automatic set_line(input logic loop_on, input int new_div, input logic [1:0] modes,
                          input logic write_addr);
    logic [31:0] ctrl = 32'({modes, 2'b01, loop_on, new_div == 1});
    logic [47:0] own_addr = tag_addr(StationTag);
    repeat (SettleClks) @(posedge clk);
    @(posedge hclk);
    write_reg(CtrlAddr, ctrl | ResetBit);
    if (write_addr) begin
      write_reg(StationLowAddr, own_addr[31:0]);
      write_reg(StationHighAddr, 32'(own_addr[47:32]));
    end
    write_reg(CtrlAddr, ctrl);
    div = new_div;
    wait_status(0, 1'b1);
    wait_status(2, 1'b1);
    soft_dead = 1'b0;
    filter_on = !modes[1];
    start_events();
  endtask  // Automatic

  task automatic start_round();
    done_was = event_cnt[RxDoneEvent];
    clear_model();
  endtask  // Automatic

  // Flags then every byte
  task automatic end_round(input int num_good);
    check_events();
    check("frames stored", 32'(event_cnt[RxDoneEvent] - done_was), 32'(num_good));
    read_good_frames();
    clear_events();
    line_rounds++;
  endtask  // Automatic

  task automatic expect_bad(input int num_bad);
    if (num_bad != 0) exp_flags |= RxBadFlag;
    exp_bad_cnt += 32'(num_bad);
  endtask  // Automatic

  // Count not in any document
  task automatic accept_bad(input int max_bad);
    logic [31:0] data;
    wait_events();
    read_reg(RxBadCntAddr, data);
    bad_seen = int'(data - exp_bad_cnt);
    check("few bad frames", 32'(bad_seen <= max_bad), 32'(1));
    expect_bad(bad_seen);
  endtask  // Automatic

  task automatic add_good_frame();
    int tag = filter_on ? StationTag : LineTag + int'(6'($urandom));
    int len = PadToBytes + int'(4'($urandom));
    add_frame(tag, len);
    expect_frame(tag, len, 1'b0);
  endtask  // Automatic

  // Good frame right after
  task automatic run_round(input int num_bad);
    start_round();
    add_gap();
    add_good_frame();
    add_pairs(1'b0, 2'd0, GapPairs);
    model_pins(1, 1, 0);
    check("modelled bad", 32'(model_bad), 32'(num_bad));
    check("modelled good", 32'(model_good), 32'(1));
    check("modelled short", 32'(model_short), 32'(0));
    expect_bad(num_bad);
    drive_pins(div);
    end_round(1);
  endtask  // Automatic

  // Length word counts bytes
  task automatic test_length_field(input int value, input int len);
    length_field = 16'(value);
    start_round();
    add_frame(FieldTag, len);
    add_gap();
    expect_frame(FieldTag, len, 1'b0);
    add_good_frame();
    add_pairs(1'b0, 2'd0, GapPairs);
    drive_pins(div);
    end_round(2);
  endtask  // Automatic

  task automatic test_length_fields();
    for (int len = 60; len < 64; len++) begin
      test_length_field(len - 13, len);
      test_length_field(len - 14, len);
      test_length_field(len - 15, len);
    end
    test_length_field(0, 60);
    test_length_field(1, 60);
    test_length_field(1500, 60);
    test_length_field(1501, 60);
    test_length_field(1535, 60);
    test_length_field(1536, 60);
    if (div == 1) test_length_field(46, MaxLenBytes - 4);
    if (div == 1) test_length_field(1499, MaxLenBytes - 4);
  endtask  // Automatic

  // Start byte inside payload
  task automatic test_start_missing();
    for (int a = 0; a < PairsPerByte; a++) begin
      for (int k = 12; k < 58; k += 45) begin
        add_start(7, 8'h55);
        add_false_start(PairsPerByte * k + a, PairsPerByte * 64);
        line_rules = StartRules;
        run_round(1);
      end
      add_pairs(1'b1, 2'd1, PairsPerByte * 7);
      add_false_start(PairsPerByte * 20 + a, PairsPerByte * 64);
      line_rules = StartRules;
      run_round(1);
    end
    for (int b = 0; b < 8; b++) begin
      // High bit moves start
      for (int again = 0; again < 2; again++) begin
        add_start(7, StartByte ^ 8'(1 << b));
        if (again != 0) add_false_start(PairsPerByte * 30 + b / 2, PairsPerByte * 64);
        else add_quiet(PairsPerByte * 64);
        line_rules = StartRules;
        run_round(int'(again != 0 || (b[0] && b != 7)));
      end
    end
  endtask  // Automatic

  // Carrier back inside frame
  task automatic test_carrier_drop();
    for (int n = 0; n < 6; n++) begin
      for (int again = 0; again < 2; again++) begin
        add_start(7, StartByte);
        add_quiet(PairsPerByte * (5 + 9 * n) + n % PairsPerByte);
        for (int i = 0; i < 2 + n * n; i++) pins.push_back({1'b0, 2'($urandom)});
        if (again != 0) add_false_start(30 + n, 200);
        else add_quiet(200);
        line_rules = StrayRules;
        run_round(1 + again);
      end
    end
  endtask  // Automatic

  // Receive error to end
  task automatic test_data_replaced(input int first);
    add_frame(LineTag, 96);
    for (int i = PairsPerByte * (8 + first); i < PairsPerByte * 108; i++) pins[i] = {1'b1, 2'd1};
    run_round(int'(first >= 0));
  endtask  // Automatic

  // Pins return during frame
  task automatic test_joined_midway();
    for (int n = 0; n < 8; n++) begin
      add_frame(LineTag + n, 40);
      if (n[0]) add_false_start(20 + n, 200);
      else add_quiet(200);
      for (int i = 0; i < PairsPerByte * 52 + n; i++) begin
        pins[i] = n[1] ? 3'd0 : pins[i] & 3'd3;
      end
      line_rules = StrayRules;
      run_round(int'(n[0]));
    end
  endtask  // Automatic

  task automatic test_line_stops();
    int num_pairs = PairsPerByte * (8 + 100);
    int first_stop = PairsPerByte * (8 + FragmentBytes) + 1;
    int skipped;
    for (int n = 0; n < 6; n++) begin
      add_frame(LineTag + n, 96);
      add_pairs(1'b0, 2'd0, 20);
      stop_at = $urandom_range(num_pairs - 60, first_stop);
      skipped = $urandom_range(40, 8);
      if (n >= 4) skipped = num_pairs + 4 * (n - 4) - stop_at;
      repeat (skipped) pins.delete(stop_at);
      line_rules = NibbleRule;
      run_round(1);
    end
  endtask  // Automatic

  // Every value seen
  task automatic test_random_carrier();
    int num_bad;
    for (int i = 0; i < 4; i++) pair_hits[i] = 0;
    for (int n = 0; n < 24; n++) begin
      model_short = 1;
      while (model_short != 0) begin
        pins.delete();
        clear_model();
        if (n[0]) add_quiet($urandom_range(200, 1));
        else repeat ($urandom_range(800, 1)) pins.push_back({1'b1, 2'($urandom)});
        add_pairs(1'b0, 2'd0, 2);
        model_pins(1, 1, 0);
      end
      num_bad = model_bad;
      line_rules = RandomRules;
      for (int i = 0; i < pins.size(); i++) if (pins[i] >= 3'd4) pair_hits[int'(pins[i])-4]++;
      run_round(num_bad);
    end
    for (int i = 0; i < 4; i++) check("pair value seen", 32'(pair_hits[i] > 200), 32'(1));
  endtask  // Automatic

  // One length per range
  task automatic test_length_range(input int low, input int high);
    int num_bytes = $urandom_range(high, low);
    int flip;
    logic good_size = num_bytes >= 64 && num_bytes <= 1518;
    start_round();
    add_frame(LineTag, num_bytes - 4);
    expect_frame(LineTag, num_bytes - 4, 1'b0);
    drive_pins(div);
    add_gap();
    add_frame(LineTag, num_bytes - 4);
    flip = $urandom_range(pins.size() - 1, pins.size() - 20);
    pins[flip] = pins[flip] ^ 3'($urandom_range(3, 1));
    expect_bad(1);
    add_gap();
    add_good_frame();
    add_pairs(1'b0, 2'd0, GapPairs);
    drive_pins(div);
    end_round(good_size ? 2 : 1);
  endtask  // Automatic

  task automatic test_length_ranges();
    test_length_range(5, 22);
    test_length_range(23, 59);
    test_length_range(60, 63);
    test_length_range(64, 127);
    test_length_range(128, 255);
    if (div == 1) begin
      test_length_range(256, 511);
      test_length_range(512, 1023);
      test_length_range(1024, 1517);
      test_length_range(1518, 1518);
      test_length_range(1519, 1521);
      test_length_range(1522, 2046);
      test_length_range(2047, 2100);
    end
  endtask  // Automatic

  // No byte or a few
  task automatic test_short_fragments();
    for (int n = 0; n < FragmentBytes; n++) begin
      start_round();
      add_start(7, StartByte);
      add_quiet(PairsPerByte * n + int'(2'($urandom)));
      line_rules = NibbleRule;
      add_gap();
      add_good_frame();
      add_pairs(1'b0, 2'd0, GapPairs);
      drive_pins(div);
      accept_bad(1);
      end_round(1);
    end
  endtask  // Automatic

  // Address complete or not
  task automatic test_fragments(input logic own);
    for (int n = FragmentBytes; n < 13; n++) begin
      start_round();
      add_start(7, StartByte);
      for (int k = 0; k < n; k++) add_byte(test_byte(StationTag + (own ? 0 : 2), k));
      if (own || n < 11) expect_bad(1);
      add_gap();
      add_good_frame();
      add_pairs(1'b0, 2'd0, GapPairs);
      drive_pins(div);
      end_round(1);
    end
  endtask  // Automatic

  task automatic align_line(input int phase);
    @(negedge clk);
    while (clk_cnt % SlowClks != phase) @(negedge clk);
  endtask  // Automatic

  task automatic test_phases();
    for (int p = 0; p < SlowClks; p++) begin
      align_line(p);
      run_round(0);
    end
  endtask  // Automatic

  // Reset inside a frame
  task automatic test_reset_phases();
    int tag;
    for (int p = 0; p < SlowClks; p++) begin
      start_round();
      tag = LineTag + p;
      add_start(7, StartByte);
      add_quiet(100 + p % PairsPerByte);
      add_frame(tag, 60);
      add_gap();
      add_good_frame();
      add_pairs(1'b0, 2'd0, GapPairs);
      align_line(0);
      fork
        drive_pins(div);
        begin
          repeat (PairsPerByte * 12 * div + p) @(posedge clk);
          #1 rst_n = 1'b0;
          repeat (5) @(posedge clk);
          #1 rst_n = 1'b1;
        end
      join
      accept_bad(1);

      // Sent frame comes back
      peer_on = 1'b0;
      expect_frame(tag, 60, 1'b0);
      send_burst(tag, 60);
      wait_line();
      exp_flags |= TxDoneFlag;
      end_round(2);
    end
  endtask  // Automatic

  function automatic int train_len(input int kind, input int i);
    train_len = (kind == 0 || (kind == 2 && i[0])) ? PadToBytes : MaxLenBytes - 4;
  endfunction

  task automatic read_train(input int kind, input int num_frames);
    for (int i = 0; i < num_frames; i++) begin
      while (train_on && train_ends <= i) @(posedge hclk);
      if (train_kept[i] || train_ends <= i) begin
        wait_status(AvailBit, 1'b1);
        read_burst(LineTag + i, train_len(kind, i));
      end
    end
  endtask  // Automatic

  // One read each hclk
  function automatic logic bus_keeps_up(input int len);
    bus_keeps_up = (read_count(len) + 4) * 2 * hclk_half <=
        (line_bytes(len) + LineExtraBytes) * PairsPerByte * div * ClkPeriod;
  endfunction

  // Lost only without room
  always @(posedge clk) begin
    if (train_on && (events[RxDoneEvent] || events[RxFullEvent])) begin
      if (events[RxFullEvent]) begin
        check("lost with no room", 32'(train_waiting + train_words > RxRoomWords), 32'(1));
        train_lost++;
      end else begin
        check("kept with room", 32'(train_stored == train_read ||
              train_stored - train_read + train_words <= RxRoomWords + 1), 32'(1));
        train_kept[train_ends] = 1'b1;
        train_stored += 1 + train_words;
      end
      train_ends++;
    end
  end

  always @(posedge hclk) begin
    if (train_on && ren && addr == RxDataAddr) train_read++;
  end

  // Gap grows each frame
  task automatic test_train(input int kind, input int num_frames);
    for (int i = 0; i < GapPairs; i++) gap_hits[i] = 0;
    overlap_hits = 0;
    train_ends = 0;
    train_lost = 0;
    train_stored = 0;
    train_read = 0;
    train_kept = '0;
    start_round();
    train_on = 1'b1;
    short_gaps = 1'b1;
    fork
      begin
        for (int i = 0; i < num_frames; i++) begin
          add_frame(LineTag + i, train_len(kind, i));
          add_pairs(1'b0, 2'd0, MinGapPairs + i);
          train_words = (train_len(kind, i) + 3) / 4;
          train_waiting = train_stored - train_read;
          drive_pins(div);
        end
        wait_events();
        train_on = 1'b0;
      end
      read_train(kind, num_frames);
    join
    short_gaps = 1'b0;
    exp_flags |= RxDoneFlag | ((train_lost != 0) ? RxFullFlag : '0);
    exp_full_cnt += 32'(train_lost);
    check("every frame ended", 32'(train_ends), 32'(num_frames));
    if (bus_keeps_up(PadToBytes) && (kind == 0 || bus_keeps_up(MaxLenBytes - 4))) begin
      check("no frame lost", 32'(train_lost), 32'(0));
    end
    if (div == 1 && kind != 0) check("read while written", 32'(overlap_hits > 100), 32'(1));
    for (int i = 0; i < num_frames - 1; i++) begin
      check("gap on pins", 32'(gap_hits[MinGapPairs+i]), 32'(1));
    end
    end_round(num_frames - train_lost);
  endtask  // Automatic

  task automatic test_gaps();
    int num_frames = GapPairs - MinGapPairs + 1;
    test_train(0, num_frames);
    test_train(2, (div == 1) ? num_frames : 3);
    if (div == 1) test_train(1, num_frames);
  endtask  // Automatic

  // Every alignment once
  task automatic test_line_faster(input int len);
    int tag = LineTag;
    int num_model = 0;
    int num_seen = 0;
    while (num_model == 0) begin
      tag++;
      pins.delete();
      clear_model();
      add_frame(tag, len);
      add_pairs(1'b0, 2'd0, GapPairs);
      for (int p = 0; p < SlowClks; p++) model_pins(1, SlowClks, p);
      check("no good frame modelled", 32'(model_good), 32'(0));
      if (model_short == 0) num_model = model_bad;
    end
    for (int p = 0; p < SlowClks; p++) begin
      pins.delete();
      start_round();
      add_frame(tag, len);
      add_pairs(1'b0, 2'd0, GapPairs);
      align_line(p);
      drive_pins(1);
      accept_bad(1);
      num_seen += bad_seen;
      check_events();
      add_good_frame();
      add_pairs(1'b0, 2'd0, GapPairs);
      drive_pins(div);
      end_round(1);
    end
    check("bad over alignments", 32'(num_seen), 32'(num_model));
  endtask  // Automatic

  task automatic test_line_slower(input int len);
    start_round();
    add_frame(LineTag, len);
    add_pairs(1'b0, 2'd0, GapPairs);
    model_pins(SlowClks, 1, 0);
    check("one bad modelled", 32'(model_bad), 32'(1));
    check("no good frame modelled", 32'(model_good), 32'(0));
    expect_bad(1);
    drive_pins(SlowClks);
    check_events();
    add_good_frame();
    add_pairs(1'b0, 2'd0, GapPairs);
    drive_pins(div);
    end_round(1);
  endtask  // Automatic

  // Whole frames other speed
  task automatic test_wrong_speed();
    set_line(1'b0, SlowClks, 2'b10, 1'b1);
    test_line_faster(300);
    test_line_faster(500);
    set_line(1'b0, 1, 2'b10, 1'b1);
    run_round(0);
    test_line_slower(60);
    test_line_slower(600);
    set_line(1'b0, SlowClks, 2'b10, 1'b1);
    run_round(0);
  endtask  // Automatic

  // Line frame ends last
  task automatic loop_frame(input int tag, input int len, input logic kept);
    start_round();
    if (kept) expect_frame(tag, len, 1'b0);
    exp_flags |= TxDoneFlag;
    add_frame(StationTag, 2 * len + 61);
    add_pairs(1'b0, 2'd0, GapPairs);
    fork
      drive_pins(div);
      send_burst(tag, len);
    join
    wait_line();
    end_round(int'(kept && len <= MaxLenBytes - 4));
  endtask  // Automatic

  task automatic test_loop_filter(input int new_div);
    for (int m = 0; m < 3; m++) begin
      set_line(1'b1, new_div, 2'(m), 1'b1);
      loop_frame(StationTag, 60, 1'b1);
      loop_frame(StationTag + 2, 61, m[1]);
      loop_frame(GroupTag, 62, m != 0);
      loop_frame(BroadcastTag, 63, 1'b1);
      loop_frame(StationTag, 64, 1'b1);
    end
    if (new_div == 1) begin
      set_line(1'b1, new_div, 2'b00, 1'b1);
      for (int n = 0; n < 5; n++) begin
        loop_frame(StationTag, MaxLenBytes - 4 + n, 1'b1);
        loop_frame(StationTag + 2, MaxLenBytes - 4 + n, 1'b0);
      end
      loop_frame(StationTag, 60, 1'b1);
    end
  endtask  // Automatic

  // Address never written
  task automatic test_station_zero(input int new_div);
    @(posedge hclk);
    do_host_reset();
    set_line(1'b0, new_div, 2'b00, 1'b0);
    check_reg("station low unset", StationLowAddr, 32'(0));
    check_reg("station high unset", StationHighAddr, 32'(0));
    start_round();
    receive_frame(ZeroTag, 60, 1'b0);
    end_round(1);
    start_round();
    reject_frame(StationTag, 60, 1'b0);
    reject_frame(GroupTag, 60, 1'b0);
    end_round(0);
    start_round();
    receive_frame(BroadcastTag, 60, 1'b0);
    receive_frame(ZeroTag, 61, 1'b0);
    receive_frame(ZeroTag, 61, 1'b1);
    end_round(2);
  endtask  // Automatic

  // Thirty words left
  task automatic fill_fifo();
    int tag = filter_on ? StationTag : LineTag;
    receive_frame(tag, MaxLenBytes - 4, 1'b0);
    receive_frame(tag, 4 * (RxRoomWords - 30 - words_waiting - 1), 1'b0);
    check("room left", 32'(RxRoomWords - words_waiting), 32'(30));
    clear_events();
  endtask  // Automatic

  task automatic test_last_words();
    start_round();
    fill_fifo();
    for (int over = 1; over < 4; over++) begin
      for (int b = 1; b < 5; b++) begin
        receive_frame(LineTag, 4 * (30 + over - 1) + b, 1'b0);
        check("full past room", exp_flags, RxFullFlag);
        clear_events();
        line_rounds++;
      end
    end
    receive_frame(LineTag + 1, 60, 1'b0);
    end_round(3);
    for (int over = -1; over < 1; over++) begin
      for (int b = 1; b < 5; b++) begin
        start_round();
        fill_fifo();
        receive_frame(LineTag, 4 * (30 + over - 1) + b, 1'b0);
        check("room for frame", exp_flags, RxDoneFlag);
        end_round(3);
      end
    end
  endtask  // Automatic

  // Room comes too late
  task automatic test_room_frees(input int wait_clks);
    start_round();
    fill_fifo();
    expect_frame(LineTag, MaxLenBytes - 4, 1'b0);
    check("full modelled", exp_flags, RxFullFlag);
    add_frame(LineTag, MaxLenBytes - 4);
    add_gap();
    fork
      drive_pins(div);
      begin
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        read_good_frames();
      end
    join
    line_rules = GapRule;
    add_good_frame();
    add_pairs(1'b0, 2'd0, GapPairs);
    drive_pins(div);
    end_round(3);
  endtask  // Automatic

  task automatic giant_frame(input int num_bytes, input int tag, input logic wanted,
                             input logic filled);
    int num_good = 1 + 2 * int'(filled);
    start_round();
    if (filled) fill_fifo();
    if (wanted) expect_bad(1);
    add_frame(tag, num_bytes - 4);
    add_gap();
    drive_pins(div);
    line_rules = GapRule;
    add_good_frame();
    add_pairs(1'b0, 2'd0, GapPairs);
    drive_pins(div);
    end_round(num_good);
  endtask  // Automatic

  task automatic test_giants();
    for (int m = 0; m < 3; m++) begin
      int tag = (m == 1) ? StationTag + 2 : StationTag;
      set_line(1'b0, 1, {m == 2, 1'b0}, 1'b1);
      for (int f = 0; f < 2; f++) begin
        giant_frame(1519, tag, m != 1, f[0]);
        giant_frame(2049, tag, m != 1, f[0]);
      end
      giant_frame(2047 + m, tag, m != 1, 1'b1);
      giant_frame(3000, tag, m != 1, 1'b0);
    end
    giant_frame(9000, StationTag, 1'b1, 1'b1);
    for (int m = 0; m < 4; m++) begin
      set_line(1'b0, 1, 2'(m), 1'b1);
      for (int f = 0; f < 2; f++) begin
        giant_frame(f[0] ? 2049 : 1519, GroupTag, m != 0, f[0]);
        giant_frame(f[0] ? 1519 : 2049, BroadcastTag, 1'b1, f[0]);
      end
      if (m[0]) begin
        giant_frame(1519, StationTag, 1'b1, 1'b0);
        giant_frame(2049, StationTag, 1'b1, 1'b0);
        giant_frame(1519, StationTag, 1'b1, 1'b1);
      end
    end
  endtask  // Automatic

  // Read before length arrives
  task automatic test_length_edge();
    logic [31:0] data;
    int num_early = 0;
    int num_late = 0;
    for (int k = 0; k < 2 * NumSkipEnds; k++) begin
      start_round();
      exp_flags |= RxDoneFlag;
      add_frame(LineTag + k, 60 + k);
      add_pairs(1'b0, 2'd0, GapPairs);
      fork
        drive_pins(div);
        begin
          data = '0;
          if (k < NumSkipEnds) begin
            while (!events[RxDoneEvent]) @(posedge clk);
            repeat (k) @(posedge hclk);
            read_reg(RxDataAddr, data);
          end else begin
            repeat (QuietClks) if (data == '0) read_reg(RxDataAddr, data);
          end
          num_early += int'(data == '0);
          num_late += int'(data != '0);
          if (data == '0) begin
            wait_status(AvailBit, 1'b1);
            read_reg(RxDataAddr, data);
          end
          check("length word", data, 32'(60 + k));
          read_words(LineTag + k, 60 + k, 1, read_count(60 + k) - 1);
        end
      join
      end_round(1);
    end
    check("read before length", 32'(num_early > 0), 32'(1));
    check("read at length", 32'(num_late > NumSkipEnds), 32'(1));
  endtask  // Automatic

  task automatic test_line_errors();
    test_length_fields();
    test_start_missing();
    test_carrier_drop();
    test_data_replaced(-1);
    for (int k = 0; k < 96; k += 6) test_data_replaced(k);
    test_joined_midway();
    test_line_stops();
    test_random_carrier();
    test_length_ranges();
    test_short_fragments();
    test_phases();
    test_reset_phases();
    test_gaps();
  endtask  // Automatic

  // Errors a line makes
  task automatic test_line();
    set_line(1'b0, SlowClks, 2'b10, 1'b1);
    test_line_errors();
    test_wrong_speed();
    set_line(1'b0, 1, 2'b10, 1'b1);
    test_line_errors();
    test_length_edge();
    test_last_words();
    for (int k = 700; k < 4000; k += 1100) test_room_frees(k);
    test_giants();
    for (int s = 0; s < 2; s++) begin
      set_line(1'b0, s[0] ? 1 : SlowClks, 2'b00, 1'b1);
      test_fragments(1'b0);
      test_fragments(1'b1);
      test_loop_filter(s[0] ? 1 : SlowClks);
      test_station_zero(s[0] ? 1 : SlowClks);
    end
    check_quiet(32'(0));
  endtask  // Automatic

  task automatic set_receive(input logic receive_on);
    write_reg(CtrlAddr, KeepAll | 32'({receive_on, 2'b01}));
  endtask  // Automatic

  // Change while receiving
  task automatic test_receive_change(input logic receive_on, input int wait_clks);
    logic [31:0] status;
    set_receive(!receive_on);
    fork
      peer_frame(60, 100);
      begin
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        set_receive(receive_on);
      end
    join
    @(posedge hclk);
    read_reg(StatusAddr, status);
    if (wait_clks <= PreambleClks) check("early change", 32'(status[1]), 32'(receive_on));
    if (wait_clks >= FirstWordClks) check("late change", 32'(status[1]), 32'(!receive_on));
    if (status[1]) read_burst(60, 100);
    check_reg("whole or nothing", StatusAddr, 32'(5));
    peer_frame(61, 64);
    @(posedge hclk);
    if (receive_on) read_burst(61, 64);
    check_reg("next frame", StatusAddr, 32'(5));
  endtask  // Automatic

  // Many changes each frame
  task automatic test_receive_random();
    logic [31:0] status;
    fork
      peer_frame(62, 300);
      repeat (NumChanges) begin
        repeat (int'(4'($urandom))) @(posedge hclk);
        set_receive(1'($urandom));
      end
    join
    @(posedge hclk);
    read_reg(StatusAddr, status);
    if (status[1]) read_burst(62, 300);
    check_reg("whole or nothing", StatusAddr, 32'(5));
  endtask  // Automatic

  task automatic test_receive_enable();
    set_mode(1'b0, 1);

    // Between frames
    for (int i = 0; i < 6; i++) begin
      set_receive(i[0]);
      for (int k = 0; k < 2; k++) peer_frame(63 + k, 64 + i);
      @(posedge hclk);
      for (int k = 0; k < 2; k++) if (i[0]) read_burst(63 + k, 64 + i);
      check_reg("receive between frames", StatusAddr, 32'(5));
    end

    for (int c = 0; c <= FrameClks; c += ClkStep) begin
      test_receive_change(1'b0, c);
      test_receive_change(1'b1, c);
    end
    repeat (NumRandomFrames) test_receive_random();

    // Waiting frame survives
    set_receive(1'b1);
    peer_frame(65, 90);
    @(posedge hclk);
    set_receive(1'b0);
    peer_frame(66, 90);
    @(posedge hclk);
    read_burst(65, 90);
    check_quiet(32'(0));
  endtask  // Automatic

  task automatic set_trigger(input logic trigger_on);
    write_reg(CtrlAddr, KeepAll | 32'({trigger_on, 3'b101}));
  endtask  // Automatic

  task automatic check_pulses(input string name, input int first_cnt, input int exp);
    repeat (IdleWaitClks) @(posedge hclk);
    check(name, 32'(trigger_cnt - first_cnt), 32'(exp));
  endtask  // Automatic

  // One read per pulse
  task automatic read_on_trigger(input int tag, input int len, input int first_cnt);
    int polls = 0;
    for (int k = 0; k < read_count(len); k++) begin
      while (trigger_cnt - first_cnt <= k && polls < MaxPolls) begin
        @(posedge hclk);
        polls++;
      end
      if (polls < MaxPolls) read_words(tag, len, k, 1);
    end
    check("pulse for every read", 32'(polls < MaxPolls), 32'(1));
  endtask  // Automatic

  task automatic test_trigger_frame(input int tag, input int len);
    int first_cnt = trigger_cnt;
    fork
      peer_frame(tag, len);
      read_on_trigger(tag, len, first_cnt);
    join
    check_pulses("pulses per frame", first_cnt, read_count(len));
  endtask  // Automatic

  // Frame gone before enable
  task automatic test_trigger_gone(input int len, input int words_read);
    int first_cnt;
    set_trigger(1'b0);
    first_cnt = trigger_cnt;
    peer_frame(86, len);
    @(posedge hclk);
    read_words(86, len, 0, words_read);
    if (words_read < read_count(len)) write_reg(RxSkipAddr, 32'(1));
    set_trigger(1'b1);
    repeat (SettleClks) @(posedge hclk);
    check_pulses("pulses for gone frame", first_cnt, 0);
  endtask  // Automatic

  // Frame gone while enabled
  task automatic test_trigger_skip(input int len, input int on_clks);
    int first_cnt = trigger_cnt;
    peer_frame(88, len);
    wait_status(1, 1'b1);
    repeat (on_clks) @(posedge hclk);
    read_words(88, len, 0, 1);
    write_reg(RxSkipAddr, 32'(1));
    repeat (SettleClks) @(posedge hclk);
    check("pulses at most", 32'(trigger_cnt - first_cnt <= read_count(len)), 32'(1));
  endtask  // Automatic

  // Reset between pulses
  task automatic test_trigger_reset(input int on_clks);
    int first_cnt;
    set_mode(1'b0, 1);
    set_trigger(1'b1);
    first_cnt = trigger_cnt;
    peer_frame(89, 1000);
    wait_status(1, 1'b1);
    repeat (4 + on_clks) @(posedge hclk);
    check("pulses before reset", 32'(trigger_cnt != first_cnt), 32'(1));
    do_reset();
    div = 10;
    check_reg("trigger off after reset", CtrlAddr, 32'(0));
    set_mode(1'b0, 1);
    set_trigger(1'b1);
    test_trigger_frame(90, 61);
    set_trigger(1'b0);
  endtask  // Automatic

  task automatic test_trigger();
    int first_cnt;
    set_mode(1'b0, 1);
    set_trigger(1'b1);
    for (int len = PadToBytes; len < PadToBytes + 5; len++) test_trigger_frame(80, len);
    test_trigger_frame(81, MaxLenBytes - 4);
    repeat (NumTriggerFrames) test_trigger_frame(82, $urandom_range(MaxLenBytes - 4, PadToBytes));

    // All pulses before reads
    first_cnt = trigger_cnt;
    peer_frame(83, 200);
    repeat (SettleClks) @(posedge hclk);
    check_pulses("pulses before reads", first_cnt, read_count(200));
    read_burst(83, 200);
    check_pulses("pulses after reads", first_cnt, read_count(200));

    // Two frames before enable
    set_trigger(1'b0);
    first_cnt = trigger_cnt;
    peer_frame(84, 70);
    peer_frame(85, 90);
    check_pulses("pulses while off", first_cnt, 0);
    set_trigger(1'b1);
    read_on_trigger(84, 70, first_cnt);
    read_on_trigger(85, 90, first_cnt + read_count(70));
    check_pulses("pulses for both", first_cnt, read_count(70) + read_count(90));

    for (int n = 1; n <= read_count(61); n++) test_trigger_gone(61, n);
    test_trigger_gone(1000, 1);
    for (int n = 0; n < 4; n++) test_trigger_skip(1000, n);
    test_trigger_frame(87, 61);
    set_trigger(1'b0);
    check_reg("every frame gone", StatusAddr, 32'(5));
    for (int n = 0; n < 4; n++) test_trigger_reset(n);
  endtask  // Automatic

  // Status between every write
  task automatic test_idle_writes(input int len);
    check_reg("idle before frame", StatusAddr, 32'(5));
    len_queue.push_back(len);
    write_reg(TxLenAddr, 32'(len));
    check_reg("busy after length", StatusAddr, 32'(1));
    for (int k = 0; k < (len + 3) / 4; k++) begin
      write_reg(TxDataAddr, test_word(70, k));
      check_reg("busy after word", StatusAddr, 32'(1));
    end
    wait_status(2, 1'b1);
    check("idle after wire", 32'({line_seen, len_queue.size() != 0}), 32'(0));
  endtask  // Automatic

  // Frames just after idle
  task automatic test_idle_frames(input int num_rounds);
    for (int i = 0; i < num_rounds; i++) begin
      repeat (int'(3'($urandom))) @(posedge clk);
      @(posedge hclk);
      repeat (1 + i % 4) send_burst(71, 1 + int'(3'($urandom)));
      check_reg("busy after frames", StatusAddr, 32'(1));
      wait_status(2, 1'b1);
      check("every frame left", 32'({line_seen, len_queue.size() != 0}), 32'(0));
    end
  endtask  // Automatic

  // Dropped before sending
  task automatic test_idle_drops();
    write_reg(TxLenAddr, 32'(0));
    check_reg("idle after zero length", StatusAddr, 32'(5));
    write_reg(TxLenAddr, 32'(MaxLenBytes + 1));
    check_reg("idle after long length", StatusAddr, 32'(5));
    write_reg(TxDataAddr, 32'(1));
    check_reg("idle after extra word", StatusAddr, 32'(5));

    for (int n = 0; n < 12; n += 3) begin
      write_burst(72, 100, n);
      check_reg("busy while open", StatusAddr, 32'(1));
      repeat (QuietClks) @(posedge clk);
      @(posedge hclk);
      check_reg("busy until dropped", StatusAddr, 32'(1));
      write_reg(TxLenAddr, 32'(0));
      wait_status(2, 1'b1);
      check_reg("idle after drop", StatusAddr, 32'(5));
    end

    write_burst(72, 100, 5);
    send_burst(73, 40);
    check_reg("busy after cut", StatusAddr, 32'(1));
    wait_status(2, 1'b1);
    check("cut frame left", 32'({line_seen, len_queue.size() != 0}), 32'(0));
    clear_flags();
  endtask  // Automatic

  // Bus outruns the line
  function automatic int overflow_div();
    int num_written;
    int num_sent;
    num_written = 2 * (MaxLenBytes / 4) - 10;
    num_sent = (num_written + 10) * 2 * hclk_half / (4 * PairsPerByte * ClkPeriod);
    overflow_div = (num_written - num_sent > FIFO_DEPTH / 4) ? 1 : SlowClks;
  endfunction

  // Second frame overflows
  task automatic test_idle_overflow();
    int num_words = MaxLenBytes / 4;
    int frame_was = line_frame;
    int waited = 0;
    send_burst(74, 4 * num_words);
    write_burst(75, 4 * num_words, num_words - 10);
    check_reg("no room for frame", FlagsAddr, 32'(2));
    while (line_frame == frame_was && waited < MaxPolls * div) begin
      @(posedge clk);
      waited++;
    end
    wait_line();
    check_reg("busy until last word", StatusAddr, 32'(1));
    repeat (10) write_reg(TxDataAddr, 32'(3));
    wait_status(2, 1'b1);
    check_reg("idle after overflow", StatusAddr, 32'(5));
    clear_flags();
  endtask  // Automatic

  // Reset while sending
  task automatic test_idle_reset(input logic host);
    send_burst(76, 400);
    write_burst(77, 100, 10);
    repeat (100 + int'(8'($urandom))) @(posedge clk);
    check("sending before reset", 32'(phy_tx_en), 32'(1));
    @(posedge hclk);
    #1 if (host) hrst_n = 1'b0;
    else rst_n = 1'b0;
    repeat (QuietClks) @(posedge clk);
    @(posedge hclk);
    check_reg("not idle in reset", StatusAddr, 32'(0));
    #1 hrst_n = 1'b1;
    rst_n = 1'b1;
    wait_status(2, 1'b1);
    write_reg(CtrlAddr, 32'(1));
    repeat (4) @(posedge clk);
    @(posedge hclk);
    check_reg("idle after reset", StatusAddr, 32'(5));
    test_idle_writes(7);
  endtask  // Automatic

  // Last pointer step trails idle
  task automatic test_idle_one_word();
    repeat (NumOneWordFrames) begin
      send_burst(72, 1 + int'(2'($urandom)));
      wait_status(2, 1'b1);
    end
  endtask  // Automatic

  task automatic test_tx_idle(input int new_div, input int num_rounds);
    int handovers_was = handovers;
    set_mode(1'b0, new_div);
    write_reg(CtrlAddr, 32'(new_div == 1));
    for (int len = 1; len <= 9; len++) test_idle_writes(len);
    test_idle_frames(num_rounds);
    test_idle_drops();
    check("handovers seen", 32'(handovers - handovers_was >= num_rounds), 32'(1));
    if (new_div == 1) begin
      test_idle_one_word();
      for (int i = 0; i < 4; i++) test_idle_reset(i[0]);
    end
    if (new_div == overflow_div()) test_idle_overflow();
    check_quiet(32'(0));
  endtask  // Automatic

  // Bus answers in reset
  task automatic check_hold(input logic [31:0] exp_flags);
    logic [31:0] ctrl;
    @(posedge hclk);
    repeat (HoldPolls) begin
      ctrl = 32'(6'($urandom));
      check_reg("status in reset", StatusAddr, 32'(0));
      check_reg("data in reset", RxDataAddr, 32'(0));
      write_reg(CtrlAddr, ctrl);
      check_reg("ctrl in reset", CtrlAddr, ctrl);
    end
    check_reg("flags in reset", FlagsAddr, exp_flags);
    clear_flags();
    write_reg(TxLenAddr, 32'(64));
    check_reg("length in reset", FlagsAddr, 32'(0));
    write_reg(TxDataAddr, 32'(7));
    check_reg("word in reset", FlagsAddr, 32'(1));
    clear_flags();
    write_reg(CtrlAddr, KeepAll | 32'(5));
    reset_rounds++;
  endtask  // Automatic

  // Both ways
  task automatic check_new_frames(input int tag);
    int len = 1 + int'(7'($urandom));
    div = 1;
    wait_status(0, 1'b1);
    wait_status(2, 1'b1);
    check_reg("empty after reset", StatusAddr, 32'(5));
    write_reg(CtrlAddr, KeepAll | 32'(5));
    repeat (4) @(posedge clk);
    @(posedge hclk);
    send_burst(tag, len);
    send_burst(tag + 1, 61);
    wait_line();
    read_burst(tag, len);
    read_burst(tag + 1, 61);
    peer_frame(tag + 2, PadToBytes + len);
    @(posedge hclk);
    wait_status(1, 1'b1);
    read_burst(tag + 2, PadToBytes + len);
    check_reg("no more frames", StatusAddr, 32'(5));
    reset_rounds++;
  endtask  // Automatic

  // Received frame stays unread
  task automatic fill_before_reset(input int tag, input logic sending);
    div = 1;
    write_reg(CtrlAddr, KeepAll | 32'(5));
    wait_status(0, 1'b1);
    send_burst(tag, 80);
    wait_line();
    write_reg(TxDataAddr, 32'(0));
    check_reg("flag before reset", FlagsAddr, 32'(1));
    if (sending) begin
      send_burst(tag + 1, 200);
      send_burst(tag + 2, 200);
      write_burst(tag + 3, 200, 10);
      repeat (100 + int'(9'($urandom))) @(posedge clk);
      check("sending before reset", 32'(phy_tx_en), 32'(1));
      @(posedge hclk);
    end
    check_reg("frame before reset", StatusAddr, sending ? 32'(3) : 32'(7));
  endtask  // Automatic

  // Old frames stay gone
  task automatic check_after_reset(input int tag, input logic sending);
    wait_status(0, 1'b1);
    if (sending) begin
      for (int k = 10; k < 50; k++) write_reg(TxDataAddr, test_word(tag + 3, k));
      check_reg("rest of old frame", FlagsAddr, 32'(1));
      clear_flags();
    end
    check_quiet(32'(0));
    check_new_frames(tag + 4);
  endtask  // Automatic

  // Line clock starts late
  task automatic test_power_up();
    check_reg("ctrl after reset", CtrlAddr, 32'(0));
    check_hold(32'(0));
    clk_run = 1'b1;
    repeat (5) @(posedge clk);
    @(posedge hclk);
    check_hold(32'(0));
    check("pins in reset", 32'({phy_tx_en, phy_txd}), 32'(0));
    @(posedge clk);
    #1 rst_n = 1'b1;
    @(posedge hclk);
    check_after_reset(100, 1'b0);
  endtask  // Automatic

  // Both resets without clk
  task automatic test_stopped_clock(input logic missed, input logic sending, input int wait_clks);
    fill_before_reset(110, sending);
    @(negedge clk);
    clk_run = 1'b0;
    repeat (wait_clks) @(posedge hclk);
    #1 rst_n = 1'b0;
    hrst_n = 1'b0;
    repeat (4) @(posedge hclk);
    #1 hrst_n = 1'b1;
    if (missed) rst_n = 1'b1;
    check_hold(32'(0));
    clk_run = 1'b1;
    if (!missed) begin
      repeat (3) @(posedge clk);
      @(posedge hclk);
      check_hold(32'(0));
      @(posedge clk);
      #1 rst_n = 1'b1;
    end
    @(posedge hclk);
    check_after_reset(110, sending);
  endtask  // Automatic

  // Line reset without hclk
  task automatic test_stopped_host(input logic missed, input logic sending);
    fill_before_reset(110, sending);
    hclk_run = 1'b0;
    @(posedge clk);
    #1 rst_n = 1'b0;
    repeat (4) @(posedge clk);
    if (missed) #1 rst_n = 1'b1;
    repeat (StoppedClks) begin
      @(posedge clk);
      #1 check("pins without hclk", 32'({phy_tx_en, phy_txd}), 32'(0));
    end
    hclk_run = 1'b1;
    repeat (4) @(posedge hclk);
    if (missed) begin
      clear_flags();
    end else begin
      check_hold(32'(1));
      @(posedge clk);
      #1 rst_n = 1'b1;
      @(posedge hclk);
    end
    check_after_reset(110, sending);
  endtask  // Automatic

  task automatic do_line_reset();
    @(posedge clk);
    #1 rst_n = 1'b0;
    repeat (4) @(posedge clk);
    @(posedge hclk);
    check_hold(32'(1));
    check("pins in reset", 32'({phy_tx_en, phy_txd}), 32'(0));
    @(posedge clk);
    #1 rst_n = 1'b1;
    @(posedge hclk);
    check_reg("ctrl kept", CtrlAddr, KeepAll | 32'(5));
  endtask  // Automatic

  task automatic do_host_reset();
    @(posedge hclk);
    #1 hrst_n = 1'b0;
    repeat (6) @(posedge hclk);
    check_reg("status in reset", StatusAddr, 32'(0));
    check("pins in reset", 32'({phy_tx_en, phy_txd}), 32'(0));
    #1 hrst_n = 1'b1;
    @(posedge hclk);
    check_reg("ctrl after reset", CtrlAddr, 32'(0));
  endtask  // Automatic

  // Other side stays up
  task automatic test_one_side(input logic host, input logic sending, input logic receiving);
    fill_before_reset(120, sending);
    fork
      if (receiving) peer_frame(130, 400);
      begin
        if (receiving) begin
          repeat (200 + int'(9'($urandom))) @(posedge clk);
          check("receiving before reset", 32'(peer_crs_dv), 32'(1));
        end
        if (host) do_host_reset();
        else do_line_reset();
      end
    join
    @(posedge hclk);
    check_after_reset(120, sending);
  endtask  // Automatic

  // Runs through stopped clocks
  initial if (COLD_START) forever #3 step_clk = ~step_clk;

  task automatic pulse_line();
    repeat (int'(5'($urandom))) @(posedge step_clk);
    #1 rst_n = 1'b0;
    if (2'($urandom) == 2'd0) clk_run = 1'b0;
    repeat (1 + int'(5'($urandom))) @(posedge step_clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  task automatic pulse_host();
    repeat (int'(5'($urandom))) @(posedge step_clk);
    #1 hrst_n = 1'b0;
    if (2'($urandom) == 2'd0) hclk_run = 1'b0;
    repeat (1 + int'(5'($urandom))) @(posedge step_clk);
    #1 hrst_n = 1'b1;
  endtask  // Automatic

  // Any order and spacing
  task automatic test_random_resets();
    logic [1:0] sides;
    for (int i = 0; i < NumRandomResets; i++) begin
      send_burst(200 + 8 * i, 100);
      if (i[0]) wait_status(1, 1'b1);
      send_burst(201 + 8 * i, 100);
      write_burst(202 + 8 * i, 100, int'(4'($urandom)));
      repeat (int'(9'($urandom))) @(posedge clk);
      repeat (1 + int'(2'($urandom))) begin
        sides = 2'($urandom_range(1, 3));
        fork
          if (sides[0]) pulse_line();
          if (sides[1]) pulse_host();
        join
      end
      repeat (int'(5'($urandom))) @(posedge step_clk);
      clk_run = 1'b1;
      repeat (int'(5'($urandom))) @(posedge step_clk);
      hclk_run = 1'b1;
      @(posedge clk);
      @(posedge hclk);
      clear_flags();
      check_new_frames(203 + 8 * i);
    end
    check_quiet(32'(0));
  endtask  // Automatic

  // Status on every clock
  task automatic test_skip_status(input int words_left, input logic next);
    peer_frame(SkipTag, SkipBytes);
    if (next) peer_frame(SkipTag + 1, PadToBytes);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    read_words(SkipTag, SkipBytes, 0, read_count(SkipBytes) - words_left);
    write_reg(RxSkipAddr, 32'(1));
    for (int k = 1; k < words_left; k++) check_reg("status in skip", StatusAddr, SkipStatus);
    check_reg("status after skip", StatusAddr, next ? 32'(7) : 32'(5));
    if (next) read_burst(SkipTag + 1, PadToBytes);
  endtask  // Automatic

  // RX_DONE cleared before status
  task automatic test_skip_done(input int words_left, input int wait_clks);
    logic [31:0] data = '0;
    int polls = 0;
    peer_frame(SkipTag, SkipBytes);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    read_words(SkipTag, SkipBytes, 0, read_count(SkipBytes) - words_left);
    write_reg(ClearAddr, RxDoneFlag);
    fork
      peer_frame(SkipTag + 1, PadToBytes);
      begin
        while (!events[RxDoneEvent]) @(posedge clk);
        repeat (1 + wait_clks) @(posedge hclk);
        write_reg(RxSkipAddr, 32'(1));
        while ((data & RxDoneFlag) == '0) read_reg(FlagsAddr, data);
        write_reg(ClearAddr, RxDoneFlag);
        read_reg(StatusAddr, data);
        skip_hits += int'(!data[AvailBit]);
        while (data[SkipBit] && polls < MaxPolls) begin
          read_reg(StatusAddr, data);
          polls++;
        end
        check("frame after skip", data, 32'(7));
      end
    join
    @(posedge hclk);
    read_burst(SkipTag + 1, PadToBytes);
  endtask  // Automatic

  task automatic test_skip_bit();
    int hits_was = skip_hits;
    set_mode(1'b0, 1);
    for (int n = 0; n < NumSkipEnds; n++) begin
      for (int i = 0; i < 2; i++) test_skip_status(n, i[0]);
      test_skip_done(1 + n, n % NumSkipWaits);
    end
    for (int n = 0; n < NumSkipWaits; n++) test_skip_done(read_count(SkipBytes) - 1, n);
    check("frame hidden by skip", 32'(skip_hits - hits_was >= NumSkipWaits), 32'(1));
    test_skip_reset();
    check_quiet(32'(0));
  endtask  // Automatic

  // Reset ends a skip
  task automatic test_skip_reset();
    logic [31:0] ctrl;
    read_reg(CtrlAddr, ctrl);
    peer_frame(SkipTag, SkipBytes);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    read_words(SkipTag, SkipBytes, 0, 1);
    write_reg(RxSkipAddr, 32'(1));
    check_reg("skip before reset", StatusAddr, SkipStatus);
    write_reg(CtrlAddr, ctrl | ResetBit);
    repeat (HoldPolls) check_reg("no skip in reset", StatusAddr, 32'(0));
    write_reg(CtrlAddr, ctrl);
    repeat (HoldPolls) begin
      read_reg(StatusAddr, ctrl);
      check("no skip after reset", 32'(ctrl[SkipBit]), 32'(0));
    end
    wait_status(0, 1'b1);
    soft_dead = 1'b0;
    clear_flags();
  endtask  // Automatic

  // One write each cycle
  task automatic write_resets(input logic [31:0] ctrl, input logic [15:0] levels,
                              input int num_writes);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    for (int k = 0; k < num_writes; k++) begin
      #1 wen = 1'b1;
      addr   = CtrlAddr;
      wdata  = ctrl | (levels[k] ? ResetBit : '0);
      strobe = 4'hF;
      @(posedge hclk);
    end
    #1 wen = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  // Values when reset began
  task automatic check_kept();
    logic [31:0] data;
    read_reg(FlagsAddr, data);
    check("flags kept", data, kept_flags);
    read_reg(RxFullCntAddr, data);
    check("full count kept", data, kept_full_cnt);
    read_reg(RxBadCntAddr, data);
    check("bad count kept", data, kept_bad_cnt);
    check_reg("station low kept", StationLowAddr, kept_station[31:0]);
    check_reg("station high kept", StationHighAddr, 32'(kept_station[47:32]));
    check("no pulse from reset", 32'(trigger_cnt), 32'(kept_trigger_cnt));
  endtask  // Automatic

  // Bus still answers
  task automatic check_soft_hold(input logic [31:0] ctrl);
    logic [31:0] clear = $urandom;
    if (1'($urandom)) check_reg("status at once", StatusAddr, 32'(0));
    for (int i = 0; i < HoldPolls; i++) begin
      case (3'($urandom))
        3'd0: write_reg(TxLenAddr, 32'(64));
        3'd1: write_reg(TxLenAddr, 32'(0));
        3'd2: write_reg(TxDataAddr, $urandom);
        3'd3: write_reg(RxSkipAddr, 32'(1));
        3'd4: check_reg("ctrl in soft reset", CtrlAddr, ctrl | ResetBit);
        default: check_reg("data in soft reset", RxDataAddr, 32'(0));
      endcase
      check_reg("status in soft reset", StatusAddr, 32'(0));
    end
    check_kept();
    write_reg(ClearAddr, clear);
    kept_flags &= ~clear;
    check_kept();
  endtask  // Automatic

  // Held reset stops pins
  task automatic check_soft_pins();
    repeat (2) @(posedge clk);
    #1 check("pins in soft reset", 32'({phy_tx_en, phy_txd}), 32'(0));
    @(posedge hclk);
  endtask  // Automatic

  // Released without line clock
  task automatic check_soft_wait();
    repeat (HoldPolls) begin
      write_reg(TxLenAddr, 32'(64));
      check_reg("status before line clock", StatusAddr, 32'(0));
      check_reg("data before line clock", RxDataAddr, 32'(0));
    end
    check_kept();
    write_reg(TxDataAddr, 32'(0));
    kept_flags |= 32'(1);
    check_kept();
  endtask  // Automatic

  // Every way to reset
  task automatic do_soft_reset(input int way, input logic [31:0] ctrl);
    if (way >= StopWays) begin
      repeat (int'(3'($urandom))) @(negedge clk);
      clk_run = 1'b0;
      @(posedge hclk);
    end
    case (way)
      0, 4: write_resets(ctrl, 16'h1, 2);
      1, 5: write_resets(ctrl, 16'h5, 4);
      2: begin
        write_resets(ctrl, 16'h1, 1);
        check_soft_pins();
        check_soft_hold(ctrl);
        repeat (int'(9'($urandom))) @(posedge clk);
        @(posedge hclk);
        write_resets(ctrl, 16'h0, 1);
      end
      6: begin
        write_resets(ctrl, 16'h1, 1);
        check_soft_hold(ctrl);
        clk_run = 1'b1;
        check_soft_pins();
        check_soft_hold(ctrl);
        write_resets(ctrl, 16'h0, 1);
      end
      7: begin
        write_resets(ctrl, 16'h1, 1);
        check_soft_hold(ctrl);
        write_resets(ctrl, 16'h0, 1);
      end
      default: write_resets(ctrl, {1'b0, 15'($urandom) | 15'h1}, 16);
    endcase
    if (!clk_run) begin
      check_soft_wait();
      clk_run = 1'b1;
      check_soft_pins();
    end
  endtask  // Automatic

  function automatic logic [31:0] soft_ctrl(input logic loop_on, input int new_div);
    soft_ctrl = KeepAll | 32'({2'b11, loop_on, new_div == 1});
  endfunction

  // Every buffer holds something
  task automatic fill_before_soft(input logic loop_on, input int new_div, input logic sending);
    kept_station = {16'($urandom), $urandom};
    set_mode(loop_on, new_div);
    write_reg(StationLowAddr, kept_station[31:0]);
    write_reg(StationHighAddr, 32'(kept_station[47:32]));
    write_reg(CtrlAddr, soft_ctrl(loop_on, new_div));
    send_burst(300, 64);
    wait_line();
    send_burst(301, 64);
    wait_line();
    read_words(300, 64, 0, 3);
    write_reg(TxDataAddr, 32'(0));
    if (sending) begin
      send_burst(302, 200);
      send_burst(303, 200);
      write_burst(304, 200, 10);
      wait (phy_tx_en);
      repeat (int'(12'($urandom))) @(posedge clk);
      @(posedge hclk);
    end
  endtask  // Automatic

  // Old frames are gone
  task automatic check_soft_quiet();
    wait_status(0, 1'b1);
    wait_status(2, 1'b1);
    check_kept();
    check_quiet(kept_flags & ~LineFlags);
    check_kept();
    clear_flags();
    kept_flags = '0;
    check_kept();
  endtask  // Automatic

  // Both ways exactly
  task automatic check_soft_traffic(input logic loop_on);
    int len = 1 + int'(7'($urandom));
    int first_cnt;
    wait_status(0, 1'b1);
    soft_dead = 1'b0;
    first_cnt = trigger_cnt;
    kept_flags |= RxDoneFlag | TxDoneFlag;
    send_burst(305, len);
    send_burst(306, 61);
    wait_line();
    repeat (2 * read_count(len) + IdleWaitClks) @(posedge hclk);
    check_pulses("pulses of new frame", first_cnt, read_count(len));
    kept_trigger_cnt = trigger_cnt;
    check_kept();
    read_burst(305, len);
    read_burst(306, 61);
    if (!loop_on) begin
      peer_frame(307, PadToBytes + len);
      @(posedge hclk);
      wait_status(1, 1'b1);
      read_burst(307, PadToBytes + len);
    end
    repeat (SettleClks) @(posedge hclk);
    kept_trigger_cnt = trigger_cnt;
    check_kept();
    check_reg("no more frames", StatusAddr, 32'(5));
  endtask  // Automatic

  task automatic test_soft_case(input int way, input logic loop_on, input int old_div,
                                input int new_div, input logic sending, input logic receiving);
    fill_before_soft(loop_on, old_div, sending);
    // Peer never cuts gap
    if (receiving) @(negedge clk);
    while (receiving && !phy_tx_en && low_clk < GapPairs * div) @(negedge clk);
    fork
      if (receiving) peer_frame(308, 400);
      begin
        if (receiving) repeat ((8 + int'(11'($urandom_range(1600)))) * div) @(posedge clk);
        @(posedge hclk);
        fork
          do_soft_reset(way, soft_ctrl(loop_on, new_div));
          begin
            @(posedge soft_reset);
            div = new_div;
          end
        join
      end
    join
    if (2'($urandom) != 2'd0) check_soft_quiet();
    check_soft_traffic(loop_on);
    reset_rounds++;
  endtask  // Automatic

  // Reset just after event
  task automatic test_soft_event(input int index, input int wait_clks);
    set_mode(1'b0, 1);
    write_reg(CtrlAddr, soft_ctrl(1'b0, 1));
    soft_dead = 1'b0;
    if (index == RxFullEvent) repeat (2) peer_frame(311, HalfRoomBytes);
    fork
      if (index == TxDoneEvent) send_burst(311, 64);
      else peer_send(311, 64, index == RxBadEvent, 7, GapPairs);
      begin
        while (!events[index]) @(posedge clk);
        repeat (wait_clks) @(posedge hclk);
        write_resets(soft_ctrl(1'b0, 1), 16'h1, 1);
        check_soft_hold(soft_ctrl(1'b0, 1));
      end
    join
    @(posedge hclk);
    write_resets(soft_ctrl(1'b0, 1), 16'h0, 1);
    wait_status(0, 1'b1);
    wait_status(2, 1'b1);
    check_kept();
    reset_rounds++;
  endtask  // Automatic

  // Mixed with line resets
  task automatic test_soft_random(input logic loop_on);
    logic [31:0] ctrl = soft_ctrl(loop_on, 1);
    fill_before_soft(loop_on, 1, 1'b1);
    write_resets(ctrl, 16'h1, 1);
    repeat (1 + int'(3'($urandom))) begin
      write_resets(ctrl, 16'($urandom), 1 + int'(4'($urandom)));
      repeat (int'(6'($urandom))) @(posedge hclk);
      if (2'($urandom) == 2'd0) begin
        clk_run = 1'b0;
        repeat (int'(4'($urandom))) @(posedge hclk);
      end
      if (2'($urandom) == 2'd0) begin
        #1 rst_n = 1'b0;
        repeat (int'(4'($urandom))) @(posedge hclk);
        #1 rst_n = 1'b1;
      end
      if (1'($urandom)) clk_run = 1'b1;
    end
    write_resets(ctrl, 16'h0, 1);
    clk_run = 1'b1;
    check_soft_quiet();
    check_soft_traffic(loop_on);
    reset_rounds++;
  endtask  // Automatic

  // Transmitter stuck until reset
  task automatic test_soft_stuck();
    int frame_was;
    set_mode(1'b0, 1);
    @(posedge clk);
    #1;
`ifdef VCS
    force dut.u_line.u_tx.next_state = UnusedState;
    force dut.u_line.u_tx.state = UnusedState;
    @(negedge clk);
    release dut.u_line.u_tx.next_state;
    release dut.u_line.u_tx.state;
`elsif VERILATOR
`else
    $deposit(dut.u_line.u_tx.next_state, UnusedState);
    $deposit(dut.u_line.u_tx.state, UnusedState);
`endif
    repeat (4) begin
      @(posedge clk);
      #1 check("unused state", 32'(dut.u_line.u_tx.state), 32'(UnusedState));
    end
    @(posedge hclk);
    frame_was = line_frame;
    send_burst(309, 64);
    repeat (QuietClks) @(posedge clk);
    @(posedge hclk);
    check("stuck without reset", 32'({phy_tx_en, line_frame != frame_was}), 32'(0));
    check_reg("busy while stuck", StatusAddr, 32'(1));
    do_soft_reset(2, soft_ctrl(1'b0, 1));
    check_soft_quiet();
    check_soft_traffic(1'b0);
    reset_rounds++;
  endtask  // Automatic

  // Filter needs no rewrite
  task automatic test_soft_filter();
    set_filter(tag_addr(StationTag), 1'b0, 1'b0);
    write_resets(32'(5), 16'h1, 2);
    wait_status(0, 1'b1);
    soft_dead = 1'b0;
    peer_frame(StationTag + 2, 64);
    peer_frame(StationTag, 64);
    @(posedge hclk);
    wait_status(1, 1'b1);
    read_burst(StationTag, 64);
    check_reg("other station rejected", StatusAddr, 32'(5));
    clear_flags();
    reset_rounds++;
  endtask  // Automatic

  // Bus reset ends hold
  task automatic test_soft_host_reset();
    fill_before_soft(1'b0, 1, 1'b1);
    write_resets(soft_ctrl(1'b0, 1), 16'h1, 1);
    repeat (int'(3'($urandom))) @(posedge hclk);
    do_host_reset();
    soft_dead = 1'b0;
    check_new_frames(310);
    clear_flags();
  endtask  // Automatic

  task automatic test_soft_reset();
    logic [31:0] pick;
    soft_dead = 1'b0;
    for (int i = 0; i < NumSoftCases; i++) begin
      pick = $urandom;
      test_soft_case(i % 8, pick[0], (pick[2:1] == 2'd0) ? 10 : 1,
                     (pick[4:3] == 2'd0) ? 10 : 1, i[3], !pick[0] && i[4]);
    end
    for (int i = 0; i < NumRandomSoft; i++) test_soft_random(i[0]);
    for (int e = 0; e < NumEvents; e++) begin
      for (int k = 0; k < NumEventClks; k++) test_soft_event(e, k);
    end
`ifndef VERILATOR
    test_soft_stuck();
`endif
    test_soft_filter();
    for (int i = 0; i < 4; i++) test_soft_host_reset();
    check_quiet(32'(0));
  endtask  // Automatic

  // Software meets hardware
  typedef enum int {
    RACE_CLEAR,
    RACE_FLAGS,
    RACE_FULL_CNT,
    RACE_BAD_CNT,
    RACE_STATUS,
    RACE_READ_ONLY,  // Write without effect
    RACE_RESET_ON,
    RACE_RESET_OFF,
    RACE_RX_ON,
    RACE_RX_OFF,
    RACE_TRIGGER_ON,
    RACE_TRIGGER_OFF,
    RACE_LEN,
    RACE_WORD,
    RACE_READ,
    RACE_SKIP
  } race_access_t;

  // First six are flags
  typedef enum int {
    EVENT_TX_ERR,
    EVENT_TX_OVF,
    EVENT_RX_DONE,
    EVENT_TX_DONE,
    EVENT_RX_FULL,
    EVENT_RX_BAD,
    EVENT_LAST_READ,
    EVENT_SKIP_END,
    EVENT_RX_VALID,
    EVENT_PULSE,
    EVENT_LAST_PULSE,
    EVENT_ROOM_GONE,
    EVENT_ROOM_BACK,
    EVENT_IDLE,
    EVENT_HOST_UP
  } race_event_t;

  localparam int NumRaceAccesses = 16;
  localparam int NumRaceEvents = 15;
  localparam int NumFlags = 6;
  localparam int RaceReach = 2;  // Clocks before and after
  localparam int RaceSpan = 2 * RaceReach + 1;
  localparam int NumRaceCells = NumRaceAccesses * NumRaceEvents * RaceSpan;
  localparam int MaxRaceTries = 160;
  localparam int RaceDelays = 8;
  localparam int RaceOffsets = 16;  // Longest crossing and reach
  localparam int MaxSweepTries = 16 * RaceOffsets;
  localparam int RaceLeadClks = 4;  // Bus clocks before event
  localparam int ReleaseDelays = 24;
  localparam int MaxReleaseTries = 40 * ReleaseDelays;
  localparam int RoomTries = 40;  // Before the line stops
  localparam int WordClks = 4 * PairsPerByte * SlowRate;
  localparam int RoomLeadClks = WordClks / 4;
  localparam int RaceWindow = 12;
  localparam int RaceCauseAt = 4;
  localparam int RaceSkipWords = 4;
  localparam int RaceStartClks = 8;  // Receiver sees idle line
  localparam int RaceFrameWords = 1 + PadToBytes / 4;
  localparam int RaceFirstTag = 600;
  localparam int NumRaceTags = 256;
  localparam int NumStorms = 4;
  localparam int NumStormFrames = 150;
  localparam int MaxStormBytes = 400;
  localparam int TxWords = FIFO_DEPTH / 4;
  localparam int MaxFrameWords = (MaxLenBytes + 3) / 4;
  localparam int FitWords = TxWords - MaxFrameWords - 1;  // Most with TX_FITS set
  localparam int TxErrBit = 0;
  localparam int TxOvfBit = 1;
  localparam int RxDoneBit = 2;
  localparam int TxDoneBit = 3;
  localparam int RxFullBit = 4;
  localparam int RxBadBit = 5;
  localparam int CtrlRxBit = 2;
  localparam int CtrlTriggerBit = 3;
  localparam int CtrlResetBit = 6;

  int race_checks = 0;
  int race_wake_checks = 0;
  int race_doubles = 0;
  int race_cells = 0;
  int race_hits[NumRaceCells];
  logic race_on = 1'b0;
  logic race_known = 1'b0;
  logic race_was_reset = 1'b0;

  logic [NumRaceAccesses-1:0] race_now;
  logic [NumRaceEvents-1:0] race_events;
  logic [NumRaceAccesses-1:0] race_now_q[RaceSpan];
  logic [NumFlags-1:0] race_clear_q[RaceSpan];
  logic [NumRaceEvents-1:0] race_events_q[RaceSpan];
  logic [NumFlags-1:0] race_clear;
  logic [NumFlags-1:0] race_flags;
  logic [31:0] race_full_cnt;
  logic [31:0] race_bad_cnt;
  logic [6:0] race_ctrl = '0;
  logic race_up = 1'b0;
  logic race_up_q = 1'b0;
  logic race_valid_q = 1'b0;
  logic race_fits_q = 1'b0;
  logic race_idle_q = 1'b0;

  int race_words = 0;  // Still to be written
  int race_len = 0;
  logic race_last = 1'b0;
  logic race_lost = 1'b0;
  logic race_wrote = 1'b0;
  logic race_wrote_q = 1'b0;

  int race_sent[$];  // On the line
  int race_good[$];  // Stored and unread
  int race_tag = 0;
  int race_word = 0;
  int race_skip_left = 0;
  int race_start = 0;
  int race_event_clks[2];  // From start of frame
  int race_read_at = 0;
  int race_read_clks = 0;
  int race_tx_at = 0;
  int race_waiting = 0;
  int race_pulses = 0;
  int race_old_pulses = 0;
  int race_old_words = 0;
  logic race_popped = 1'b0;
  int race_tx_events = 0;
  int race_tx_sets = 0;
  logic race_tx_quiet = 1'b0;
  logic race_tx_seen = 1'b0;

  // Nothing met before start
  initial begin
    for (int i = 0; i < RaceSpan; i++) begin
      race_now_q[i] = '0;
      race_clear_q[i] = '0;
      race_events_q[i] = '0;
    end
  end

  // Written and still unread
  function automatic int race_tx_fill();
    race_tx_fill = int'(PtrBits'(dut.u_tx_fifo.wr_ptr - dut.u_tx_fifo.rd_ptr));
  endfunction

  // Counted apart from others
  task automatic race_check(input string name, input logic [31:0] got, input logic [31:0] exp);
    race_checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  // Bad frames are negative
  function automatic int race_code(input int tag, input int len);
    race_code = tag * FIFO_DEPTH + len;
  endfunction

  // Length word included
  function automatic int race_front_words();
    race_front_words = (race_good.size() == 0) ? 0 : read_count(race_good[0] % FIFO_DEPTH);
  endfunction

  function automatic int race_cell(input int s, input int e, input int d);
    race_cell = (s * NumRaceEvents + e) * RaceSpan + d + RaceReach;
  endfunction

  function automatic logic from_line(input int e);
    from_line = e >= int'(EVENT_RX_DONE) && e <= int'(EVENT_RX_BAD);
  endfunction

  // Every other pair meets
  function automatic logic can_meet(input int s, input int e, input int d);
    logic tx_write;
    logic pulse;
    logic on_bus;
    tx_write = s == int'(RACE_LEN) || s == int'(RACE_WORD);
    pulse = e == int'(EVENT_PULSE) || e == int'(EVENT_LAST_PULSE);
    on_bus = e == int'(EVENT_TX_ERR) || e == int'(EVENT_LAST_READ);
    can_meet = 1'b1;

    // One access per clock
    if (e == int'(EVENT_TX_ERR) && d == 0 && !tx_write) can_meet = 1'b0;
    if (e == int'(EVENT_TX_OVF) && d == -1 && !tx_write) can_meet = 1'b0;
    if (e == int'(EVENT_ROOM_GONE) && d == -1 && !tx_write) can_meet = 1'b0;
    if (e == int'(EVENT_LAST_READ) && d == 0 && s != int'(RACE_READ)) can_meet = 1'b0;

    // Reset stops the event
    if (s == int'(RACE_RESET_ON) && d < (from_line(e) ? -1 : 0)) can_meet = 1'b0;
    if (s == int'(RACE_RESET_OFF) && d < (from_line(e) ? 0 : on_bus ? 2 : 1)) can_meet = 1'b0;
    if (e == int'(EVENT_TX_ERR) && ((s == int'(RACE_RESET_ON) && d == -2) ||
        (s == int'(RACE_RESET_OFF) && d < 0))) begin
      can_meet = 1'b1;
    end

    // Nothing left to happen
    if (s == int'(RACE_SKIP) && e == int'(EVENT_LAST_READ) && d < 0) can_meet = 1'b0;
    if (s == int'(RACE_TRIGGER_OFF) && pulse && d == -2) can_meet = 1'b0;
    if (s == int'(RACE_TRIGGER_ON) && pulse && d == -1) can_meet = 1'b0;
  endfunction

  function automatic logic race_covered(input int s, input int e);
    int d;
    race_covered = 1'b1;
    for (d = -RaceReach; d <= RaceReach; d++) begin
      if (can_meet(s, e, d) && race_hits[race_cell(s, e, d)] == 0) race_covered = 1'b0;
    end
  endfunction

  task automatic race_decode();
    race_now   = '0;
    race_clear = '0;
    if (wen && strobe[0]) begin
      case (addr)
        ClearAddr: begin
          race_clear = wdata[NumFlags-1:0];
          race_now[RACE_CLEAR] = 1'b1;
        end
        StatusAddr, FlagsAddr, RxFullCntAddr, RxBadCntAddr: race_now[RACE_READ_ONLY] = 1'b1;
        CtrlAddr: begin
          race_now[RACE_RESET_ON] = wdata[CtrlResetBit] && !race_ctrl[CtrlResetBit];
          race_now[RACE_RESET_OFF] = !wdata[CtrlResetBit] && race_ctrl[CtrlResetBit];
          race_now[RACE_RX_ON] = wdata[CtrlRxBit] && !race_ctrl[CtrlRxBit];
          race_now[RACE_RX_OFF] = !wdata[CtrlRxBit] && race_ctrl[CtrlRxBit];
          race_now[RACE_TRIGGER_ON] = wdata[CtrlTriggerBit] && !race_ctrl[CtrlTriggerBit];
          race_now[RACE_TRIGGER_OFF] = !wdata[CtrlTriggerBit] && race_ctrl[CtrlTriggerBit];
        end
        TxLenAddr: race_now[RACE_LEN] = 1'b1;
        TxDataAddr: race_now[RACE_WORD] = 1'b1;
        RxSkipAddr: race_now[RACE_SKIP] = 1'b1;
        default: ;
      endcase
    end
    if (ren) begin
      case (addr)
        StatusAddr: race_now[RACE_STATUS] = 1'b1;
        FlagsAddr: race_now[RACE_FLAGS] = 1'b1;
        RxFullCntAddr: race_now[RACE_FULL_CNT] = 1'b1;
        RxBadCntAddr: race_now[RACE_BAD_CNT] = 1'b1;
        RxDataAddr: race_now[RACE_READ] = 1'b1;
        default: ;
      endcase
    end
  endtask  // Automatic

  // Frame written by software
  task automatic race_transmit();
    logic len_good = wdata != '0 && wdata <= 32'(MaxLenBytes);
    if (dut.set_tx_ovf) race_lost = 1'b1;
    if (race_on && race_last && !race_lost) len_queue.push_back(race_len);
    race_last = 1'b0;
    race_wrote_q = race_wrote;
    race_wrote = race_up && (race_now[RACE_LEN] || race_now[RACE_WORD]);
    race_events[EVENT_TX_OVF] = dut.set_tx_ovf;
    if (wen && (&strobe) && addr == TxLenAddr) begin
      race_events[EVENT_TX_ERR] = !race_ctrl[CtrlResetBit] && (!len_good || race_words != 0);
      race_len   = int'(wdata);
      race_words = len_good ? (int'(wdata) + 3) / 4 : 0;
      race_lost  = 1'b0;
    end else if (wen && (&strobe) && addr == TxDataAddr) begin
      race_events[EVENT_TX_ERR] = !race_ctrl[CtrlResetBit] && race_words == 0;
      race_last = race_words == 1;
      if (race_words != 0) race_words--;
    end
    if (!race_up) begin
      race_words = 0;
      race_last  = 1'b0;
    end
  endtask  // Automatic

  task automatic race_pop();
    race_old_pulses = race_pulses;
    race_old_words  = race_front_words();
    race_pulses = 0;
    race_word   = 0;
    race_popped = 1'b1;
    race_waiting--;
    void'(race_good.pop_front());
  endtask  // Automatic

  // Old frame ends late
  task automatic race_pulse();
    race_events[EVENT_PULSE] = 1'b1;
    if (race_popped) begin
      race_old_pulses++;
      race_events[EVENT_LAST_PULSE] = race_old_pulses == race_old_words;
      race_check("pulse past old frame", 32'(race_old_pulses <= race_old_words), 32'(1));
    end else begin
      race_pulses++;
      race_events[EVENT_LAST_PULSE] = race_pulses == race_front_words();
      race_check("pulse past frame", 32'(race_pulses <= race_front_words()), 32'(1));
    end
  endtask  // Automatic

  // Each word once
  task automatic race_receive();
    logic missed;
    int len;
    missed = race_waiting > 0 && !race_flags[RxDoneBit] && race_skip_left == 0;
    if (rx_trigger) race_pulse();
    race_popped = 1'b0;
    if (ren && addr == StatusAddr) begin
      race_check("RX_SKIPPING", 32'(rdata[SkipBit]), 32'(race_skip_left != 0));
      if (race_word != 0) race_check("RX_VALID in frame", 32'(rdata[AvailBit]), 32'(1));
      else if (race_skip_left != 0) race_check("RX_VALID in skip", 32'(rdata[AvailBit]), 32'(0));
      else if (race_good.size() == 0) race_check("RX_VALID empty", 32'(rdata[AvailBit]), 32'(0));
      else if (missed) race_check("frame without flag", 32'(rdata[AvailBit]), 32'(1));
      if (missed) race_wake_checks++;
      if (race_tx_quiet && race_tx_seen && !race_flags[TxDoneBit]) begin
        race_check("sent without flag", 32'(rdata[2]), 32'(1));
      end
    end
    if (ren && addr == RxDataAddr) begin
      len = (race_good.size() == 0) ? 0 : race_good[0] % FIFO_DEPTH;
      if (race_skip_left != 0) begin
        race_check("read in skip", rdata, 32'(0));
      end else if (race_word != 0) begin
        race_check("frame word", rdata & byte_mask(len - 4 * (race_word - 1)),
                   test_word(race_good[0] / FIFO_DEPTH, race_word - 1) &
                   byte_mask(len - 4 * (race_word - 1)));
        race_word++;
        if (race_word == race_front_words()) begin
          race_events[EVENT_LAST_READ] = 1'b1;
          race_pop();
        end
      end else if (rdata != '0) begin
        race_check("length word", rdata, 32'(len));
        race_word = 1;
      end else begin
        race_check("length without flag", 32'(missed), 32'(0));
      end
    end
    if (race_now[RACE_SKIP] && race_word != 0) begin
      race_skip_left = race_front_words() - race_word;
      race_pop();
    end
    race_events[EVENT_SKIP_END] = race_skip_left == 1;
    if (race_skip_left != 0) race_skip_left--;
    race_waiting += int'(sets[RxDoneEvent]);
  endtask  // Automatic

  task automatic race_flush();
    race_sent.delete();
    race_good.delete();
    race_word = 0;
    race_skip_left = 0;
    race_waiting = 0;
    race_pulses = 0;
    race_popped = 1'b0;
    race_tx_sets = race_tx_events;
    race_tx_seen = 1'b0;
    if (ren && addr == RxDataAddr) race_check("read in reset", rdata, 32'(0));
    if (ren && addr == StatusAddr) race_check("status in reset", rdata, 32'(0));
  endtask  // Automatic

  // Every pair within reach
  task automatic race_count();
    logic clear_near;
    for (int i = RaceSpan - 1; i > 0; i--) begin
      race_now_q[i] = race_now_q[i-1];
      race_clear_q[i] = race_clear_q[i-1];
      race_events_q[i] = race_events_q[i-1];
    end
    race_now_q[0] = race_now;
    race_clear_q[0] = race_clear;
    race_events_q[0] = race_events;
    if (!race_wrote_q) race_events_q[0][EVENT_TX_OVF] = 1'b0;
    for (int e = 0; e < NumRaceEvents; e++) begin
      if (race_events_q[RaceReach][e] === 1'b1) begin
        clear_near = 1'b0;
        for (int i = 0; i < RaceSpan; i++) begin
          for (int s = 0; s < NumRaceAccesses; s++) begin
            if (race_now_q[i][s] === 1'b1 &&
                (s != int'(RACE_CLEAR) || e >= NumFlags || race_clear_q[i][e%NumFlags])) begin
              race_hits[race_cell(s, e, RaceReach-i)]++;
              if (s == int'(RACE_CLEAR)) clear_near = 1'b1;
            end
          end
        end
        if (e < NumFlags && clear_near && ((race_events_q[RaceReach-1][NumFlags-1:0] != '0) ||
            $countones(race_events_q[RaceReach][NumFlags-1:0]) > 1)) begin
          race_doubles++;
        end
      end
    end
  endtask  // Automatic

  // Event wins over clear
  always @(posedge hclk) begin
    logic fits;
    race_up = dut.host_rst_n && !race_ctrl[CtrlResetBit];
    race_decode();
    fits = dut.tx_fits || (race_fits_q && race_now[RACE_LEN] && !race_wrote);  // Bus is busy
    race_events = '0;
    race_transmit();
    for (int i = 0; i < NumEvents; i++) race_events[i+RxDoneBit] = sets[i];
    if (race_known && hrst_n) begin
      race_check("flag pins", 32'({irq_drop, irq_tx_done, irq_rx_done}),
                 32'({(32'(race_flags) & LostFlags) != '0, race_flags[TxDoneBit],
                      race_flags[RxDoneBit]}));
      if (ren && addr == FlagsAddr) begin
        race_check("flags now", rdata, 32'(race_flags) |
                   ((dut.set_tx_ovf && !race_ctrl[CtrlResetBit]) ? 32'd1 << TxOvfBit : 32'(0)));
      end
      if (ren && addr == RxFullCntAddr) race_check("full count now", rdata, race_full_cnt);
      if (ren && addr == RxBadCntAddr) race_check("bad count now", rdata, race_bad_cnt);
    end
    if (race_on) begin
      if (race_up) race_receive();
      else race_flush();
      race_tx_sets += int'(race_up && sets[TxDoneEvent]);
      race_tx_seen |= race_up && sets[TxDoneEvent];
      if (race_up && race_up_q) begin
        race_events[EVENT_RX_VALID] = dut.rx_valid && !race_valid_q;
        race_events[EVENT_ROOM_GONE] = !fits && race_fits_q;
        race_events[EVENT_ROOM_BACK] = fits && !race_fits_q;
        race_events[EVENT_IDLE] = dut.tx_idle && !race_idle_q;
      end
      race_events[EVENT_HOST_UP] = race_up && !race_up_q;
      race_count();
    end
    race_up_q = race_up;
    race_valid_q = dut.rx_valid;
    race_fits_q = fits;
    race_idle_q = dut.tx_idle;

    // After this clock
    if (!hrst_n) begin
      race_known = 1'b1;
      race_flags = '0;
      race_full_cnt = '0;
      race_bad_cnt = '0;
      race_ctrl = '0;
    end else begin
      race_flags &= ~race_clear;
      if (!race_ctrl[CtrlResetBit]) begin
        race_flags |= race_events[NumFlags-1:0];
        race_full_cnt += 32'(race_events[RxFullBit]);
        race_bad_cnt += 32'(race_events[RxBadBit]);
      end
      if (wen && strobe[0] && addr == CtrlAddr) race_ctrl = wdata[6:0];
      race_was_reset |= race_ctrl[CtrlResetBit];
    end
  end

  // One event each frame
  always @(posedge clk) begin
    if (race_on && dut.line_rst_n) begin
      if (events[TxDoneEvent] === 1'b1) race_tx_events++;
      if (events[RxDoneEvent] === 1'b1 || events[RxFullEvent] === 1'b1) begin
        race_check("good frame known", 32'(race_sent.size() != 0 && race_sent[0] >= 0), 32'(1));
      end
      if (events[RxBadEvent] === 1'b1) begin
        race_check("bad frame known", 32'(race_sent.size() != 0 && race_sent[0] < 0), 32'(1));
      end
      if (events[RxDoneEvent] === 1'b1) race_good.push_back(race_sent.pop_front());
      if ((events[RxFullEvent] | events[RxBadEvent]) === 1'b1) void'(race_sent.pop_front());
    end
  end

  // Next word comes later
  always @(dut.u_tx_fifo.rd_ptr) begin
    race_read_clks = clk_cnt - race_read_at;
    race_read_at   = clk_cnt;
  end

  always @(posedge phy_tx_en) race_tx_at = clk_cnt;

  // Nothing owed to line
  always @(negedge hclk) begin
    race_tx_quiet = race_up && race_words == 0 && !race_last && !last_written &&
        words_due == 0 && frames_due == line_frame && !phy_tx_en && len_queue.size() == 0 &&
        race_tx_sets == race_tx_events;
  end

  // Line stays with peer
  task automatic race_peer(input int len, input logic bad, input int preamble, input int gap);
    race_tag = (race_tag + 1) % NumRaceTags;
    race_sent.push_back(bad ? -1 : race_code(RaceFirstTag + race_tag, len));
    peer_send(RaceFirstTag + race_tag, len, bad, preamble, gap);
    peer_on = 1'b1;
  endtask  // Automatic

  task automatic race_frame();
    race_peer(PadToBytes, 1'b0, 7, GapPairs);
  endtask  // Automatic

  function automatic logic [31:0] race_base();
    race_base = KeepAll | 32'({1'b1, 1'b0, div == 1});
  endfunction

  function automatic logic [31:0] race_pulses_on();
    race_pulses_on = race_base() | (32'd1 << CtrlTriggerBit);
  endfunction

  // Reads without effect
  task automatic race_look();
    logic [31:0] data;
    case (2'($urandom))
      2'd0: read_reg(RxFullCntAddr, data);
      2'd1: read_reg(RxBadCntAddr, data);
      2'd2: read_reg(StatusAddr, data);
      default: drive_bus(1'b0, 1'b1, FlagsAddr, 32'(0), 4'h0);
    endcase
  endtask  // Automatic

  task automatic race_access(input race_access_t s, input logic [NumFlags-1:0] mine);
    logic [31:0] data;
    logic [31:0] ctrl = 32'(race_ctrl);
    case (s)
      RACE_CLEAR: write_reg(ClearAddr, 1'($urandom) ? 32'(mine) : '1);
      RACE_FLAGS: drive_bus(1'b0, 1'b1, FlagsAddr, 32'(0), 4'h0);
      RACE_FULL_CNT: read_reg(RxFullCntAddr, data);
      RACE_BAD_CNT: read_reg(RxBadCntAddr, data);
      RACE_STATUS: read_reg(StatusAddr, data);
      RACE_READ_ONLY: begin
        case (2'($urandom))
          2'd0: write_reg(StatusAddr, '1);
          2'd1: write_reg(FlagsAddr, '1);
          2'd2: write_reg(RxFullCntAddr, '1);
          default: write_reg(RxBadCntAddr, '1);
        endcase
      end
      RACE_RESET_ON: write_reg(CtrlAddr, ctrl | ResetBit);
      RACE_RESET_OFF: begin
        write_reg(CtrlAddr, ctrl | ResetBit);
        write_reg(CtrlAddr, ctrl);
      end
      RACE_RX_ON: begin
        if (ctrl[CtrlRxBit]) write_reg(CtrlAddr, ctrl ^ (32'd1 << CtrlRxBit));
        write_reg(CtrlAddr, ctrl | (32'd1 << CtrlRxBit));
      end
      RACE_RX_OFF: write_reg(CtrlAddr, ctrl & ~(32'd1 << CtrlRxBit));
      RACE_TRIGGER_ON: begin
        if (ctrl[CtrlTriggerBit]) write_reg(CtrlAddr, ctrl ^ (32'd1 << CtrlTriggerBit));
        write_reg(CtrlAddr, ctrl | (32'd1 << CtrlTriggerBit));
      end
      RACE_TRIGGER_OFF: write_reg(CtrlAddr, ctrl & ~(32'd1 << CtrlTriggerBit));
      RACE_LEN: write_reg(TxLenAddr, 1'($urandom) ? 32'(0) : 32'(1 + int'(3'($urandom))));
      RACE_WORD: write_reg(TxDataAddr, $urandom);
      RACE_READ: read_reg(RxDataAddr, data);
      default: write_reg(RxSkipAddr, $urandom);
    endcase
  endtask  // Automatic

  // Settings back to normal
  task automatic race_settle();
    @(posedge hclk);
    if (32'(race_ctrl) != race_base()) write_reg(CtrlAddr, race_base());
    if (race_was_reset) begin
      wait_status(0, 1'b1);
      repeat (RaceStartClks) @(posedge clk);
      @(posedge hclk);
      soft_dead = 1'b0;
      race_was_reset = 1'b0;
    end
  endtask  // Automatic

  task automatic race_restart(input int new_div);
    write_reg(CtrlAddr, race_base() | ResetBit);
    div = new_div;
    write_reg(CtrlAddr, race_base() | ResetBit);
    repeat (4) @(posedge clk);
    race_settle();
  endtask  // Automatic

  task automatic race_drain();
    logic [31:0] data;
    int polls = 0;
    read_reg(StatusAddr, data);
    while ((data[AvailBit] || data[SkipBit]) && polls < MaxPolls) begin
      read_reg(RxDataAddr, data);
      read_reg(StatusAddr, data);
      polls++;
    end
  endtask  // Automatic

  // Everything counted and read
  task automatic race_finish();
    int waited = 0;
    race_settle();
    while (race_words != 0) write_reg(TxDataAddr, $urandom);
    repeat (3) @(posedge hclk);
    while ((len_queue.size() != 0 || line_seen) && waited < 2 * MaxPolls) begin
      @(posedge clk);
      waited++;
    end
    wait_events();
    race_drain();
    check("every frame counted", 32'(race_sent.size()), 32'(0));
    check_reg("race over", StatusAddr, 32'(5));
    for (int i = 0; i < 4; i++) race_look();
  endtask  // Automatic

  // Frame partly read
  task automatic race_open_read(input int words_left);
    logic [31:0] data;
    int polls = 0;
    if (race_good.size() == 0) race_frame();
    wait_status(AvailBit, 1'b1);
    while (race_front_words() - race_word > words_left && polls < MaxPolls) begin
      read_reg(RxDataAddr, data);
      polls++;
    end
  endtask  // Automatic

  // No room for more
  task automatic race_fill_rx();
    int room = TxWords - 1 - int'(dut.u_rx_fifo.wr_fill_cnt);
    int polls = 0;
    while (room >= PadToBytes / 4 && polls < MaxRaceTries) begin
      race_peer((4 * room > MaxLenBytes - 4) ? MaxLenBytes - 4 : 4 * room, 1'b0, 7, GapPairs);
      wait_events();
      room = TxWords - 1 - int'(dut.u_rx_fifo.wr_fill_cnt);
      polls++;
    end
  endtask  // Automatic

  task automatic race_wait_event(input int index);
    int waited = 0;
    while (events[index] !== 1'b1 && waited < MaxPolls) begin
      @(posedge clk);
      waited++;
    end
    @(negedge hclk);
  endtask  // Automatic

  // Line clocks in lead
  function automatic int race_lead();
    race_lead = (RaceLeadClks * hclk_half + 4) / 5;
  endfunction

  // Access after last read
  function automatic int room_lead();
    room_lead = (race_lead() < RoomLeadClks) ? race_lead() : RoomLeadClks;
  endfunction

  // Same clocks every try
  task automatic race_learn(input int index, input logic twice);
    int waited = 0;
    for (int i = 0; i <= int'(twice); i++) begin
      while (events[index] !== 1'b1 && waited < MaxPolls) begin
        @(negedge clk);
        waited++;
      end
      race_event_clks[i] = clk_cnt - race_start;
      @(negedge clk);
    end
  endtask  // Automatic

  // Ahead of the event
  task automatic race_aim(input int offset, input logic second, input logic look);
    while (clk_cnt - race_start < race_event_clks[second] - race_lead()) @(negedge clk);
    @(posedge hclk);
    repeat (offset - int'(look && offset != 0)) @(posedge hclk);
    if (look && offset != 0) race_look();
  endtask  // Automatic

  // Frame already accepted
  task automatic race_receive_off(input race_event_t e);
    int waited = 0;
    while (e != EVENT_TX_DONE && !dut.rx_words_open && waited < MaxPolls) begin
      @(posedge clk);
      waited++;
    end
    @(negedge hclk);
    race_access(RACE_RX_OFF, '0);
  endtask  // Automatic

  // Access swept across event
  task automatic race_line(input race_event_t e, input race_access_t s, input int tries);
    logic rx_access = s == RACE_READ || s == RACE_SKIP;
    logic resets = s == RACE_RESET_ON || s == RACE_RESET_OFF;
    logic twice = e == EVENT_RX_BAD && !resets && s != RACE_RX_ON && s != RACE_RX_OFF;
    int extra = tries / RaceOffsets;
    logic [2:0] more = 3'(tries ^ extra);
    int waited = 0;
    if (e == EVENT_RX_FULL) race_fill_rx();
    if (rx_access && !extra[0]) begin
      if (race_word == 0) race_open_read((e == EVENT_RX_FULL) ? FIFO_DEPTH : RaceDelays);
      if (race_word == 0) race_access(RACE_READ, '0);
    end
    if (s == RACE_TRIGGER_OFF) race_access(RACE_TRIGGER_ON, '0);
    if (e == EVENT_TX_DONE) begin
      write_reg(TxLenAddr, 32'(8));
      repeat (2) write_reg(TxDataAddr, $urandom);
    end
    if (s == RACE_WORD && extra[0]) write_reg(TxLenAddr, 32'(8));
    short_gaps = twice;
    @(negedge clk) race_start = clk_cnt;
    fork
      if (e != EVENT_TX_DONE) begin
        repeat (race_lead()) @(negedge clk);
        if (e == EVENT_RX_DONE || e == EVENT_RX_FULL) race_frame();
        // Frame open before access
        if (e == EVENT_RX_BAD && (s == RACE_RX_ON || s == RACE_RX_OFF)) begin
          race_peer(PadToBytes, 1'b1, 7, GapPairs);
        end else if (e == EVENT_RX_BAD) race_peer(1, 1'b1, 0, RuntGapPairs);
        if (twice) race_peer(1, 1'b1, 0, RuntGapPairs);
      end
      begin
        if (s == RACE_RX_ON) race_receive_off(e);
        while (e == EVENT_TX_DONE && phy_tx_en !== 1'b1 && waited < MaxPolls) begin
          @(negedge clk);
          waited++;
        end
        if (e == EVENT_TX_DONE) race_start = race_tx_at;
        if (tries == 0) race_learn(int'(e) - RxDoneBit, twice);
        race_aim(tries % RaceOffsets, twice && extra[1], more[1]);
        race_access(s, NumFlags'(1) << int'(e));
        if (more[0]) race_look();
        if (more[2]) race_access(RACE_CLEAR, NumFlags'(1) << int'(e));
      end
    join
    if (e == EVENT_RX_FULL) begin
      race_settle();
      while (race_words != 0) write_reg(TxDataAddr, $urandom);
      wait_events();
    end else begin
      race_finish();
    end
    short_gaps = 1'b0;
  endtask  // Automatic

  task automatic race_cause(input race_event_t e);
    case (e)
      EVENT_TX_ERR: write_reg((race_words != 0) ? TxLenAddr : TxDataAddr, 32'(0));
      EVENT_LAST_READ: race_access(RACE_READ, '0);
      EVENT_SKIP_END: race_access(RACE_SKIP, '0);
      default: write_reg((race_words != 0) ? TxDataAddr : TxLenAddr, 32'(8));
    endcase
  endtask  // Automatic

  // Event at known clock
  task automatic race_bus(input race_event_t e, input race_access_t s, input int d,
                          input logic twice, input logic look, input int more);
    int first = RaceCauseAt + d;
    if (e == EVENT_TX_OVF || e == EVENT_ROOM_GONE) first += 1;
    if (e == EVENT_SKIP_END) first += RaceSkipWords - 1;
    if (s == RACE_RESET_OFF) first -= 1;
    @(posedge hclk);
    for (int c = 0; c < RaceWindow; c++) begin
      if (c == first) begin
        if (s == RACE_RESET_ON && d < 0) race_access(RACE_RESET_OFF, '0);
        else race_access(s, NumFlags'(1) << (int'(e) % NumFlags));
        if (s == RACE_RESET_OFF || (s == RACE_RESET_ON && d < 0)) c++;
      end else if ((c >= RaceCauseAt - more && c <= RaceCauseAt) ||
                   (twice && c == RaceCauseAt + 1)) begin
        race_cause(e);
      end else if (look) begin
        race_look();
      end else begin
        @(posedge hclk);
      end
    end
  endtask  // Automatic

  // Settings that must change
  task automatic race_before(input race_access_t s);
    logic [31:0] ctrl = race_base();
    if (s == RACE_TRIGGER_OFF) ctrl = race_pulses_on();
    if (s == RACE_RX_ON) ctrl[CtrlRxBit] = 1'b0;
    if (32'(race_ctrl) != ctrl) write_reg(CtrlAddr, ctrl);
  endtask  // Automatic

  task automatic test_race_errors(input race_access_t s);
    for (int d = -RaceReach; d <= RaceReach; d++) begin
      for (int v = 0; v < 4; v++) begin
        if (can_meet(int'(s), int'(EVENT_TX_ERR), d)) begin
          race_before(s);
          race_bus(EVENT_TX_ERR, s, d, v[0], v[1], 0);
          race_finish();
        end
      end
    end
  endtask  // Automatic

  // Next frame may wait
  task automatic test_race_ends(input race_event_t e, input race_access_t s);
    for (int d = -RaceReach; d <= RaceReach; d++) begin
      for (int v = 0; v < 2; v++) begin
        if (can_meet(int'(s), int'(e), d)) begin
          race_frame();
          if (v[0]) race_frame();
          if (e == EVENT_SKIP_END) race_open_read(RaceSkipWords);
          else race_open_read((s == RACE_READ && d < 0) ? 2 : 1);
          race_before(s);
          race_bus(e, s, d, 1'b0, v[0] ^ d[0], 0);
          race_finish();
        end
      end
    end
  endtask  // Automatic

  // Whole frames fill it
  task automatic race_fill_tx();
    int room = 1;
    int polls = 0;
    while (room != 0 && polls < MaxPolls) begin
      repeat (3) @(posedge hclk);
      room = TxWords - int'(dut.u_tx_fifo.wr_fill_cnt);
      if (room > MaxFrameWords) room = MaxFrameWords;
      if (room >= 2) begin
        write_reg(TxLenAddr, 32'(4 * (room - 1)));
        for (int k = 1; k < room; k++) write_reg(TxDataAddr, $urandom);
      end
      polls++;
    end
  endtask  // Automatic

  task automatic test_race_overflow(input race_access_t s);
    int e = int'(EVENT_TX_OVF);
    for (int d = -RaceReach; d <= RaceReach; d++) begin
      for (int v = 0; v < MaxRaceTries && can_meet(int'(s), e, d) &&
          (v < 4 || race_hits[race_cell(int'(s), e, d)] == 0); v++) begin
        race_settle();
        if (race_words != 0) write_reg(TxLenAddr, 32'(0));
        race_fill_tx();
        race_before(s);
        race_bus(EVENT_TX_OVF, s, d, v[0], v[1], v / 4 % RaceCauseAt);
      end
    end
    race_settle();
  endtask  // Automatic

  // Words waiting for line
  task automatic race_fill_to(input int target, input logic open);
    int need;
    int polls = 0;
    if (!open && race_words != 0) write_reg(TxLenAddr, 32'(0));
    repeat (3) @(posedge hclk);
    need = target - int'(dut.u_tx_fifo.wr_fill_cnt);
    if (need > 100) begin
      write_reg(TxLenAddr, 32'(400));
      repeat (100) write_reg(TxDataAddr, $urandom);
      repeat ($urandom_range(WordClks)) @(posedge clk);  // Line already sending
    end
    while (need != 0 && polls < MaxPolls) begin
      repeat (3) @(posedge hclk);
      need = target - int'(dut.u_tx_fifo.wr_fill_cnt);
      if (open) begin
        for (int k = 0; k < need; k++) begin
          if (race_words == 0) write_reg(TxLenAddr, 32'(MaxLenBytes));
          else write_reg(TxDataAddr, $urandom);
        end
      end else if (need >= 2) begin
        write_reg(TxLenAddr, 32'(4 * (need - 1)));
        for (int k = 1; k < need; k++) write_reg(TxDataAddr, $urandom);
      end
      polls++;
    end
  endtask  // Automatic

  // Room for one frame
  task automatic test_race_room(input race_access_t s);
    int e = int'(EVENT_ROOM_GONE);
    int waited;
    int aim_at;
    logic early;
    logic ahead;
    logic [31:0] ptr;
    race_restart(SlowRate);
    for (int d = -RaceReach; d <= RaceReach; d++) begin
      for (int v = 0; v < MaxRaceTries && can_meet(int'(s), e, d) &&
          (v < 2 || race_hits[race_cell(int'(s), e, d)] == 0); v++) begin
        race_settle();
        race_fill_to(FitWords, v[0]);
        race_before(s);
        race_bus(EVENT_ROOM_GONE, s, d, 1'b0, v[1], v / 4 % RaceCauseAt);
      end
    end
    for (int v = 0; v < MaxSweepTries && !race_covered(int'(s), int'(EVENT_ROOM_BACK)); v++) begin
      race_settle();
      if (v % RoomTries == RoomTries - 1) race_restart(SlowRate);
      ahead = v >= 2 * RaceOffsets && 1'(v / RaceOffsets);
      if (ahead) race_fill_to(FitWords + 4, 1'b0);
      else race_fill_to((v / RaceOffsets % 4 == 3) ? FitWords : FitWords + 1, 1'(v / RaceOffsets));
      race_before(s);
      waited = 0;
      // Read before the event
      while (ahead && race_tx_fill() > FitWords + 1 && waited < MaxPolls) begin
        @(negedge clk);
        waited++;
      end
      ptr = 32'(dut.u_tx_fifo.rd_ptr);
      waited = 0;
      aim_at = race_read_at + WordClks - room_lead();
      early = race_read_clks == WordClks && clk_cnt < aim_at;  // Next read known
      while (32'(dut.u_tx_fifo.rd_ptr) == ptr && !(early && clk_cnt >= aim_at) &&
          waited < MaxPolls) begin
        @(negedge clk);
        waited++;
      end
      repeat (1 + v % RaceOffsets) @(posedge hclk);
      race_access(s, '0);
      race_look();
      repeat (4) @(posedge hclk);
    end
    race_settle();
  endtask  // Automatic

  task automatic test_race_release(input race_access_t s);
    for (int v = 0; v < MaxReleaseTries && !race_covered(int'(s), int'(EVENT_HOST_UP)); v++) begin
      race_before(s);
      race_access(RACE_RESET_OFF, '0);
      repeat ($urandom_range(ReleaseDelays - 1)) @(posedge hclk);
      race_access(s, '0);
      if (v[0]) race_look();
      race_finish();
    end
  endtask  // Automatic

  // Pulse for every word
  task automatic race_all_pulses();
    write_reg(CtrlAddr, race_pulses_on());
    repeat (3 * RaceFrameWords) @(posedge hclk);
    if (race_good.size() != 0) begin
      check("pulse for every word", 32'(race_pulses), 32'(race_front_words()));
    end
  endtask  // Automatic

  task automatic test_race_pulses(input race_access_t s);
    int waited;
    logic rx_access = s == RACE_READ || s == RACE_SKIP;
    for (int v = 0; v < MaxRaceTries && (v < RaceDelays ||
        !race_covered(int'(s), int'(EVENT_PULSE)) ||
        !race_covered(int'(s), int'(EVENT_LAST_PULSE))); v++) begin
      logic early = s == RACE_SKIP && v[4];  // No frame open
      write_reg(CtrlAddr, race_pulses_on());
      fork
        race_frame();
        begin
          race_wait_event(RxDoneEvent);
          waited = 0;
          while (rx_access && !early && race_word == 0 && waited < MaxPolls) begin
            race_access(RACE_READ, '0);
            waited++;
          end
          while (v[3] && race_pulses < RaceFrameWords - 3 && waited < MaxPolls) begin
            @(posedge hclk);
            #1 waited++;
          end
          repeat (v % RaceDelays) @(posedge hclk);
          race_access(s, '0);
          if (v[0]) race_look();
        end
      join
      waited = int'(race_was_reset);
      race_settle();
      if (s == RACE_SKIP && !early) begin
        wait_events();
        write_reg(CtrlAddr, race_pulses_on());
        race_frame();
      end
      if (waited == 0) race_all_pulses();
      race_finish();
    end
  endtask  // Automatic

  // Everything at any time
  task automatic test_race_storm(input int read_one_in);
    race_access_t s;
    logic sending = 1'b1;
    short_gaps = 1'b1;
    fork
      begin
        repeat (NumStormFrames) begin
          case (3'($urandom))
            3'd0: race_peer($urandom_range(MaxStormBytes, PadToBytes), 1'b1, 7, GapPairs);
            3'd1, 3'd2, 3'd3: race_peer(1, 1'b1, 0, RuntGapPairs);
            default: race_peer($urandom_range(MaxStormBytes, PadToBytes), 1'b0, 7, GapPairs);
          endcase
        end
        sending = 1'b0;
      end
      while (sending) begin
        s = race_access_t'(int'(4'($urandom)));
        if (s == RACE_SKIP && 4'($urandom) != 4'd0) s = RACE_CLEAR;
        if (s == RACE_LEN && race_words != 0) s = RACE_WORD;
        if (s == RACE_RESET_ON || s == RACE_RESET_OFF || s == RACE_RX_OFF) s = RACE_READ;
        if (s == RACE_RX_ON) s = RACE_FLAGS;
        if (s == RACE_READ && $urandom_range(read_one_in, 1) != 1) s = RACE_STATUS;
        race_access(s, NumFlags'($urandom));
      end
    join
    race_finish();
    short_gaps = 1'b0;
  endtask  // Automatic

  task automatic check_race_cells();
    for (int s = 0; s < NumRaceAccesses; s++) begin
      for (int e = 0; e < NumRaceEvents; e++) begin
        for (int d = -RaceReach; d <= RaceReach; d++) begin
          check($sformatf("access %0d met event %0d at %0d", s, e, d),
                32'(race_hits[race_cell(s, e, d)] != 0), 32'(can_meet(s, e, d)));
          race_cells++;
        end
      end
    end
  endtask  // Automatic

  task automatic test_race();
    race_access_t s;
    race_event_t e;
    set_mode(1'b0, 1);
    peer_on = 1'b1;
    race_on = 1'b1;
    race_restart(1);
    for (int i = 0; i < NumRaceAccesses; i++) begin
      s = race_access_t'(i);
      test_race_errors(s);
      test_race_ends(EVENT_LAST_READ, s);
      test_race_ends(EVENT_SKIP_END, s);
      test_race_release(s);
      test_race_pulses(s);
      for (int k = int'(EVENT_RX_DONE); k <= int'(EVENT_RX_BAD); k++) begin
        e = race_event_t'(k);
        for (int v = 0; v < MaxSweepTries && (!race_covered(i, k) ||
            (e == EVENT_RX_DONE && !race_covered(i, int'(EVENT_RX_VALID))) ||
            (e == EVENT_TX_DONE && !race_covered(i, int'(EVENT_IDLE)))); v++) begin
          race_line(e, s, v);
        end
        if (e == EVENT_RX_FULL) race_restart(1);
      end
      race_restart(10);
      test_race_overflow(s);
      test_race_room(s);
      race_restart(1);
    end
    for (int i = 0; i < NumStorms; i++) test_race_storm(1 << (2 * i));
    race_restart(1);
    race_on = 1'b0;
    peer_on = 1'b0;
    check_race_cells();
    clear_flags();
    check_quiet(32'(0));
  endtask  // Automatic

  task automatic check_receive(input int tag, input int len, input logic keep);
    if (keep) begin
      exp_flags |= RxDoneFlag;
    end else begin
      exp_flags |= RxBadFlag;
      exp_bad_cnt++;
    end
    check_events();
    check_reg("kept or not", StatusAddr, keep ? 32'(7) : 32'(5));
    if (keep) read_burst(tag, len);
    clear_events();
    cov_checks++;
  endtask  // Automatic

  // Tag allows four more bytes
  task automatic test_tagged();
    int max_tagged = MaxLenBytes;
    int max_plain = MaxLenBytes - 4;
    for (int i = 0; i < 3; i++) begin
      for (int k = 0; k < 2; k++) begin
        peer_frame(VlanTag + i, max_plain + k);
        check_receive(VlanTag + i, max_plain + k, i == 0 || k == 0);
        peer_frame(VlanTag + i, max_tagged + k);
        check_receive(VlanTag + i, max_tagged + k, i == 0 && k == 0);
      end
      peer_frame(VlanTag + i, PadToBytes);
      check_receive(VlanTag + i, PadToBytes, 1'b1);
      peer_frame(VlanTag + i, PadToBytes - 1);
      check_receive(VlanTag + i, PadToBytes - 1, 1'b0);
    end
  endtask  // Automatic

  // Good length after wrap
  task automatic test_long_frames();
    int lens[4] = '{2100, 2048 + 100, 4096 + 104, 4096 + 1000};
    for (int i = 0; i < 4; i++) begin
      peer_frame(720, lens[i] - 4);
      check_receive(720, lens[i] - 4, 1'b0);
      peer_frame(721, 64);
      check_receive(721, 64, 1'b1);
    end
  endtask  // Automatic

  // Pairs after the checksum
  task automatic peer_extra(input int tag, input int len, input int extra, input logic bad);
    logic [31:0] crc = '1;
    logic [31:0] word;
    peer_on = 1'b1;
    repeat (7) peer_byte(8'h55);
    peer_byte(8'hD5);
    for (int k = 0; k < len; k++) begin
      word = test_word(tag, k / 4) >> (8 * (k % 4));
      crc  = crc_byte(crc, word[7:0]);
      peer_byte(word[7:0]);
    end
    if (!bad) crc = ~crc;
    for (int k = 0; k < 4 && len != 0; k++) peer_byte(8'(crc >> (8 * k)));
    repeat (extra) begin
      repeat (div) @(negedge clk);
      peer_rxd = 2'($urandom);
    end
    repeat (div) @(negedge clk);
    peer_crs_dv = 1'b0;
    peer_rxd = 2'b00;
    repeat (div * GapPairs) @(negedge clk);
    peer_on = 1'b0;
  endtask  // Automatic

  task automatic test_extra_pairs();
    line_rules = NibbleRule;
    for (int extra = 0; extra < PairsPerByte; extra++) begin
      for (int i = 0; i < 2; i++) begin
        peer_extra(722, 61 + extra, extra, i[0]);
        check_receive(722, 61 + extra, !i[0]);
      end
    end
    line_rules = '0;
  endtask  // Automatic

  // No room for a checksum
  task automatic test_short_carrier();
    line_rules = NibbleRule;
    for (int pairs = 0; pairs < 5 * PairsPerByte; pairs++) begin
      peer_extra(723, 0, pairs, 1'b0);
      check_events();
      check_reg("no fragment stored", StatusAddr, 32'(5));
      peer_frame(724, 64);
      check_receive(724, 64, 1'b1);
    end
    line_rules = '0;
  endtask  // Automatic

  // Reset inside the padding
  task automatic test_pad_reset(input int way, input int num_bytes);
    set_mode(1'b0, 1);
    send_burst(725, 1);
    wait (phy_tx_en);
    repeat (num_bytes * PairsPerByte) @(posedge clk);
    #1 check("sending padding", 32'({phy_tx_en, phy_txd}), 32'(4));
    if (way == 0) begin
      rst_n = 1'b0;
      repeat (5) @(posedge clk);
      #1 check("pins in reset", 32'({phy_tx_en, phy_txd}), 32'(0));
      rst_n = 1'b1;
      @(posedge hclk);
    end else if (way == 1) begin
      do_host_reset();
    end else begin
      @(posedge hclk);
      write_resets(soft_ctrl(1'b0, 1), 16'h1, 1);
      repeat (2) @(posedge clk);
      check_soft_pins();
      write_resets(soft_ctrl(1'b0, 1), 16'h0, 1);
      soft_dead = 1'b0;
    end
    wait_status(0, 1'b1);
    wait_status(2, 1'b1);
    set_mode(1'b0, 1);
    check_quiet(32'(0));
    send_burst(726, 2);
    wait_line();
    read_burst(726, 2);
    clear_flags();
    cov_checks++;
  endtask  // Automatic

  // Interrupt one clock behind
  task automatic read_flags_at_once(output logic [31:0] data);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
    wait_bus_edge();
    #1 ren = 1'b1;
    addr = FlagsAddr;
    #1 data = rdata;
    @(posedge hclk);
    #1 ren = 1'b0;
    check("irq_drop after flag", 32'(irq_drop), 32'((data & LostFlags) != '0));
    bus_busy = 1'b0;
  endtask  // Automatic

  // Last word meets full
  task automatic test_last_word_full();
    logic [31:0] flags;
    int fits = 100;
    int lost = 250;
    int num_words;
    int last_lost = 0;
    for (int i = 0; i < NumFullRounds; i++) begin
      num_words = (lost - fits > 1) ? (lost + fits) / 2 : lost - 2 + i % 4;
      send_burst(727, MaxLenBytes - 4);
      write_burst(728, 4 * num_words, num_words);
      read_flags_at_once(flags);
      flags &= ~LineFlags;
      check_reg("flag stays", FlagsAddr, flags);
      check("only overflow", flags & ~32'(2), 32'(0));
      if (flags == '0) begin
        len_queue.push_back(4 * num_words);
        if (num_words > fits) fits = num_words;
      end else begin
        if (num_words < lost) lost = num_words;
        check("no early overflow", 32'(FullLeadWords + num_words > FIFO_DEPTH / 4), 32'(1));
      end
      clear_flags();
      wait_status(1, 1'b1);
      read_burst(727, MaxLenBytes - 4);
      wait_line();
      if (flags == '0) read_burst(728, 4 * num_words);
      if (last_word_full_cnt != last_lost) check("lost at last word", flags, 32'(2));
      last_lost = last_word_full_cnt;
      check_quiet(32'(0));
      cov_checks++;
    end
    check("last word met full", 32'(last_word_full_cnt != 0), 32'(1));
    first_full_word = lost;
  endtask  // Automatic

  // Lost frame cut later
  task automatic test_cut_lost();
    send_burst(729, MaxLenBytes - 4);
    write_burst(730, MaxLenBytes - 4, first_full_word + 20);
    check_reg("frame lost", FlagsAddr, 32'(2));
    clear_flags();
    wait_line();
    check_reg("room again", StatusAddr, 32'(3));
    send_burst(731, 90);
    check_reg("lost frame cut", FlagsAddr, 32'(1));
    clear_flags();
    wait_line();
    read_burst(729, MaxLenBytes - 4);
    read_burst(731, 90);
    check_quiet(32'(0));
    cov_checks++;
  endtask  // Automatic

  // Open frame cut at full
  task automatic test_cut_full(input int num_words, input int wait_clks);
    logic [31:0] flags;
    send_burst(732, MaxLenBytes - 4);
    write_burst(733, MaxLenBytes - 4, num_words);
    repeat (wait_clks) @(posedge hclk);
    send_burst(734, 90);
    read_reg(FlagsAddr, flags);
    check("cut is an error", 32'(flags[0]), 32'(1));
    clear_flags();
    wait_line();
    read_burst(732, MaxLenBytes - 4);
    read_burst(734, 90);
    check_quiet(32'(0));
    cov_checks++;
  endtask  // Automatic

  // Pulses owed at next length
  task automatic test_trigger_burst(input int wait_clks);
    int first_cnt;
    set_trigger(1'b0);
    peer_frame(735, 100);
    peer_frame(736, 90);
    @(posedge hclk);
    set_trigger(1'b1);
    repeat (wait_clks) @(posedge hclk);
    read_burst(735, 100);
    @(posedge hclk);
    #1 first_cnt = trigger_cnt;
    repeat (4 * read_count(90)) @(posedge hclk);
    check("pulses of next frame", 32'(trigger_cnt - first_cnt), 32'(read_count(90)));
    read_burst(736, 90);
    check_pulses("no more pulses", first_cnt, read_count(90));
    set_trigger(1'b0);
    cov_checks++;
  endtask  // Automatic

  // Frame counters pass zero
  task automatic test_many_frames();
    set_mode(1'b1, 1);
    start_events();
    send_burst(740, 40);
    for (int i = 1; i <= NumCountFrames; i++) begin
      if (i < NumCountFrames) send_burst(740 + i % 8, 40 + i % 21);
      wait_status(1, 1'b1);
      read_burst(740 + (i - 1) % 8, 40 + (i - 1) % 21);
      cov_checks++;
    end
    wait_line();
    exp_flags = RxDoneFlag | TxDoneFlag;
    check_events();
    clear_events();
    check_quiet(32'(0));
    set_mode(1'b0, 1);
  endtask  // Automatic

  // Counters carry and wrap
  task automatic test_drop_counts();
`ifndef VERILATOR
    for (int i = 0; i < 2; i++) begin
      count_end = i[0] ? '1 : 32'h7FFF_FFFF;
      force dut.u_regs.rx_full_cnt = count_end;
      force dut.u_regs.rx_bad_cnt = count_end;
      release dut.u_regs.rx_full_cnt;
      release dut.u_regs.rx_bad_cnt;
      {race_full_cnt, race_bad_cnt} = {2{count_end}};
      start_events();
      check("full count set", exp_full_cnt, count_end);
      receive_frame(750, HalfRoomBytes, 1'b0);
      receive_frame(751, HalfRoomBytes + 1, 1'b0);
      receive_frame(752, 100, 1'b1);
      check("full count carried", exp_full_cnt, count_end + 32'(1));
      check("bad count carried", exp_bad_cnt, count_end + 32'(1));
      clear_events();
      read_good_frames();
      cov_checks++;
    end
`endif
  endtask  // Automatic

  task automatic test_cov();
    for (int i = 0; i < 2; i++) begin
      set_mode(1'b0, i[0] ? 1 : 10);
      start_events();
      test_extra_pairs();
      test_short_carrier();
    end
    test_tagged();
    test_long_frames();
    test_drop_counts();
    for (int way = 0; way < 3; way++) begin
      for (int k = 20; k <= 50; k += 5) test_pad_reset(way, k);
    end
    for (int i = 0; i < 8; i++) test_trigger_burst(i);
    test_last_word_full();
    test_cut_lost();
    for (int i = 0; i < 12; i++) test_cut_full(first_full_word - 2 + i / 4, i % 4);
    test_many_frames();
  endtask  // Automatic

  // By the register document
  function automatic logic accepts(input int tag);
    logic [47:0] dest;
    dest = tag_addr(tag);
    accepts = (now_ctrl & ReceiveBit) != '0 && ((now_ctrl & KeepAll) != '0 ||
        dest == now_station || dest == '1 || (dest[0] && now_ctrl[4]));
  endfunction

  function automatic int rx_class();
    if (!dut.u_line.u_rx.idle_seen) rx_class = RxQuiet;
    else if (dut.u_line.u_rx.in_frame) rx_class = (dut.u_line.u_rx.byte_cnt < 5) ? RxStart : 4;
    else rx_class = dut.u_line.u_rx.crs_dv ? 2 : 1;
  endfunction

  // Clock or pair number
  function automatic int phase_now();
    phase_now = (div == 1) ? line_pair : int'(($time - pair_at) / 10) % NumPhases;
  endfunction

  function automatic int tx_state();
    tx_state = int'(dut.u_line.u_tx.state);
  endfunction

  // Line rate given apart
  task automatic line_byte(input logic [7:0] data, input int rate);
    for (int p = 0; p < PairsPerByte; p++) begin
      repeat (rate) @(negedge clk);
      pair_at   = $time;
      line_pair = p;
      if (!pins_away) begin
        peer_crs_dv = 1'b1;
        peer_rxd = data[2*p+:2];
      end
    end
  endtask  // Automatic

  task automatic line_send(input int tag, input int len, input int rate);
    logic [31:0] crc = '1;
    logic [31:0] word;
    sent_tags.push_back(tag);
    sent_lens.push_back(len);
    line_clks = rate;
    line_sending = 1'b1;
    repeat (7) line_byte(8'h55, rate);
    line_byte(8'hD5, rate);
    for (int k = 0; k < len; k++) begin
      word = test_word(tag, k / 4) >> (8 * (k % 4));
      crc  = crc_byte(crc, word[7:0]);
      line_byte(word[7:0], rate);
    end
    crc = ~crc;
    for (int k = 0; k < 4; k++) line_byte(8'(crc >> (8 * k)), rate);
    repeat (rate) @(negedge clk);
    peer_crs_dv = 1'b0;
    peer_rxd = 2'b00;
    line_sending = 1'b0;
    repeat (rate * GapPairs) @(negedge clk);
    line_clks = 0;
  endtask  // Automatic

  task automatic send_set(input int tag, input int len);
    wait_tx_fits();
    due_tags.push_back(tag);
    due_lens.push_back(len);
    sent_tags.push_back(tag);
    sent_lens.push_back(len);
    send_burst(tag, len);
  endtask  // Automatic

  // Padding is zero
  function automatic logic words_match(input int tag, input int len, input int got_len);
    int k;
    words_match = (got_len == line_bytes(len));
    for (k = 0; words_match && 4 * k < got_len; k++) begin
      words_match = (got_words[k] & byte_mask(got_len - 4 * k)) ===
          (test_word(tag, k) & byte_mask(len - 4 * k));
    end
  endfunction

  function automatic logic pins_match(input int tag, input int len);
    int k;
    pins_match = (pin_len == line_bytes(len));
    for (k = 0; pins_match && k < pin_len; k++) begin
      pins_match = pin_bytes[k] === ((k < len) ? 8'(test_word(tag, k / 4) >> (8 * (k % 4))) : '0);
    end
  endfunction

  // Far end samples pins
  task automatic decode_pins(input int rate);
    logic [31:0] crc = '1;
    logic [7:0] shift = '0;
    logic started = 1'b0;
    int num_pairs = 0;
    pin_len = 0;
    for (int i = rate / 2; i < far_pins.size(); i += rate) begin
      shift = {far_pins[i], shift[7:2]};
      if (!started) begin
        started = (shift == 8'hD5);
      end else begin
        num_pairs++;
        if (num_pairs % PairsPerByte == 0 && pin_len < 2048) begin
          pin_bytes[pin_len] = shift;
          crc = crc_byte(crc, shift);
          pin_len++;
        end
      end
    end
    pin_good = started && pin_len > 4 && crc == CrcGood;
    pin_len -= 4;
  endtask  // Automatic

  task automatic check_pins();
    logic found;
    if (pins_free) begin
      for (int rate = 1; rate <= SlowRate; rate += SlowRate - 1) begin
        decode_pins(rate);
        found = !pin_good;
        for (int i = 0; !found && i < due_tags.size(); i++) begin
          found = pins_match(due_tags[i], due_lens[i]);
        end
        check("no false frame on pins", 32'(found), 32'(1));
      end
    end else begin
      decode_pins(div);
      check("frame on pins due", 32'(due_tags.size() != 0), 32'(1));
      if (due_tags.size() != 0) begin
        check("frame on pins", 32'(pin_good && pins_match(due_tags[0], due_lens[0])), 32'(1));
        due_tags.delete(0);
        due_lens.delete(0);
      end
    end
  endtask  // Automatic

  // Any frame that was sent
  task automatic read_free();
    logic [31:0] data;
    logic found;
    int len;
    read_reg(StatusAddr, data);
    while (data[AvailBit]) begin
      read_reg(RxDataAddr, data);
      len = (data <= 32'(MaxLenBytes)) ? int'(data) : 0;
      check("legal length", 32'(len != 0), 32'(1));
      for (int k = 0; 4 * k < len; k++) begin
        read_reg(RxDataAddr, data);
        got_words[k] = data;
      end
      found = 1'b0;
      for (int i = 0; !found && i < sent_tags.size(); i++) begin
        found = words_match(sent_tags[i], sent_lens[i], len);
      end
      check("no false frame", 32'(found), 32'(1));
      free_frames++;
      if (len == 0) break;
      read_reg(StatusAddr, data);
    end
  endtask  // Automatic

  task automatic return_line();
    pins_away = 1'b0;
    peer_crs_dv = 1'b0;
    peer_rxd = 2'b00;
    clk_run = 1'b1;
  endtask  // Automatic

  task automatic write_station(input logic [47:0] station);
    logic high_first = 1'($urandom);
    for (int i = 0; i < 2; i++) begin
      if (i[0] ^ high_first) write_reg(StationHighAddr, {16'($urandom), station[47:32]});
      else write_reg(StationLowAddr, station[31:0]);
    end
  endtask  // Automatic

  // Settings change in reset
  task automatic restart(input logic [31:0] ctrl, input logic [47:0] station);
    int way = int'(2'($urandom));
    @(posedge hclk);
    write_reg(CtrlAddr, ((way == 0) ? ctrl : now_ctrl) | ResetBit);
    div = ctrl[0] ? 1 : SlowRate;
    old_station = now_station;
    now_ctrl = ctrl;
    now_station = station;
    repeat (int'(4'($urandom))) @(posedge hclk);
    if (!clk_run && 1'($urandom)) return_line();
    if (way == 3) begin
      repeat (int'(3'($urandom))) begin
        if (1'($urandom)) write_station({16'($urandom), $urandom});
        write_reg(CtrlAddr, (32'(6'($urandom)) & SettingBits) | ResetBit);
      end
    end
    write_station(station);
    if (way[0]) write_reg(CtrlAddr, ctrl | ResetBit);
    check_reg("status in restart", StatusAddr, 32'(0));
    write_reg(CtrlAddr, ctrl);
    if (!clk_run) return_line();
    wait_status(0, 1'b1);
    soft_dead = 1'b0;
    line_odd  = 1'b0;
    pins_free = 1'b0;
    due_tags.delete();
    due_lens.delete();
    sent_tags.delete();
    sent_lens.delete();
    clear_flags();
    check_reg("ctrl after restart", CtrlAddr, ctrl);
    check_reg("station low after restart", StationLowAddr, station[31:0]);
    check_reg("station high after restart", StationHighAddr, 32'(station[47:32]));
    repeat (4 * SlowRate) @(posedge clk);
    check("line side settings", 32'({dut.rx_en, dut.loopback, dut.speed_100}), 32'(3'(ctrl)));
    check("line side filter", 32'({dut.promiscuous, dut.all_multicast}), 32'(ctrl[5:4]));
    check("line side station", 32'(dut.station_addr === station), 32'(1));
    @(posedge hclk);
  endtask  // Automatic

  // Leaves the bus free
  task automatic wait_frame();
    logic [31:0] data;
    int polls = 0;
    read_reg(StatusAddr, data);
    while (!data[AvailBit] && polls < MaxPolls) begin
      repeat (1 + int'(2'($urandom))) @(posedge hclk);
      read_reg(StatusAddr, data);
      polls++;
    end
    check("frame waiting", 32'(data[AvailBit]), 32'(1));
  endtask  // Automatic

  task automatic read_wanted();
    for (int i = 0; i < want_tags.size(); i++) begin
      wait_frame();
      if (1'($urandom)) read_burst(want_tags[i], want_lens[i]);
      else read_slowly(want_tags[i], want_lens[i]);
    end
  endtask  // Automatic

  // Every frame both ways
  task automatic check_traffic();
    int order = $urandom_range(2);
    int num_line = (div == 1) ? NumSetLine : NumSlowLine;
    int first = (div == 1) ? 1 : $urandom_range(NumSetLine - 1, 1);
    logic [31:0] bad_was;
    logic [31:0] full_was;
    aim_station   = now_station;
    prior_station = old_station;
    @(posedge hclk);
    read_reg(RxBadCntAddr, bad_was);
    read_reg(RxFullCntAddr, full_was);
    want_tags.delete();
    want_lens.delete();
    for (int i = 0; i < num_line; i++) begin
      case ((i == 0) ? 0 : first + i - 1)
        0: line_tags[i] = AimTag;
        1: line_tags[i] = OldTag;
        2: line_tags[i] = BroadcastTag;
        3: line_tags[i] = GroupTag;
        default: line_tags[i] = OtherTag;
      endcase
      line_lens[i] = PadToBytes + int'(5'($urandom));
      if (!now_ctrl[1] && accepts(line_tags[i])) begin
        want_tags.push_back(line_tags[i]);
        want_lens.push_back(line_lens[i]);
      end
    end
    for (int i = 0; i < NumSetSends; i++) begin
      send_tags[i] = (i == 0) ? AimTag : OtherTag;
      send_lens[i] = ((i == 0) ? AddrBytes : 1) + int'(6'($urandom));
      if (now_ctrl[1] && accepts(send_tags[i])) begin
        want_tags.push_back(send_tags[i]);
        want_lens.push_back(send_lens[i]);
      end
    end
    sends_done = 1'b0;
    line_done  = 1'b0;
    fork
      begin
        while (order == 1 && !sends_done) @(posedge clk);
        for (int i = 0; i < num_line; i++) line_send(line_tags[i], line_lens[i], div);
        line_done = 1'b1;
      end
      begin
        while (order == 2 && !line_done) @(posedge clk);
        for (int i = 0; i < NumSetSends; i++) send_set(send_tags[i], send_lens[i]);
        wait_line();
        sends_done = 1'b1;
      end
      read_wanted();
    join
    wait_events();
    check("every frame on pins", 32'(due_tags.size()), 32'(0));
    read_reg(FlagsAddr, flags_now);
    check("flags after traffic", flags_now,
          TxDoneFlag | ((want_tags.size() != 0) ? RxDoneFlag : '0));
    check_reg("no bad frame", RxBadCntAddr, bad_was);
    check_reg("no full frame", RxFullCntAddr, full_was);
    check_reg("no frame left", StatusAddr, 32'(5));
    if (order == 1) begin
      if (div == 1) send_first_fast++;
      else send_first_slow++;
    end
    clear_flags();
    set_rounds++;
  endtask  // Automatic

  // Lands inside a frame
  task automatic test_change(input set_kind_e kind, input logic legal, input int wait_clks,
                             input int wait_state, input logic sending, input logic receiving);
    logic [31:0] ctrl = OpenCtrl | 32'(1);
    logic [31:0] next_ctrl;
    logic [47:0] station = tag_addr(StationTag + 2 * int'(3'($urandom)));
    logic [47:0] next_station;
    logic [31:0] bad_was;
    logic [31:0] full_was;
    logic [31:0] data;
    logic [31:0] full_now;
    int num_ends;
    int rate;
    int num_line = 1 + int'(1'($urandom));
    int num_sends = 1 + int'(1'($urandom));
    int waited = 0;
    next_station = station;
    next_ctrl = ctrl;
    cross_station = station;
    case (kind)
      SET_STATION: begin
        ctrl = ReceiveBit | 32'(1);
        next_ctrl = ctrl;
        next_station = station ^ {16'h0, 32'hFFFF_FFFE};
        station[47:32] = ~station[47:32];
      end
      SET_ENABLE: next_ctrl = 32'(1);
      SET_SLOW: next_ctrl = OpenCtrl;
      SET_FAST: ctrl = OpenCtrl;
      SET_LOOP_ON: next_ctrl = ctrl | LoopBit;
      SET_LOOP_OFF: ctrl = ctrl | LoopBit;
      default: begin
        ctrl = 32'(6'($urandom)) | ReceiveBit;
        next_ctrl = 32'(6'($urandom)) | ReceiveBit;
        next_station = {16'($urandom), $urandom};
      end
    endcase
    restart(ctrl, station);
    rate = div;
    aim_station = station;
    sends_ready = !sending;
    read_reg(RxBadCntAddr, bad_was);
    read_reg(RxFullCntAddr, full_was);
    free_frames = 0;
    fork
      if (sending) begin
        for (int i = 0; i < num_sends; i++) begin
          send_set(OtherTag + 2 * i, 20 + int'(6'($urandom)));
        end
        if (legal && 1'($urandom)) write_burst(OtherTag, 100, 5);
        sends_ready = 1'b1;
      end
      if (receiving) begin
        for (int i = 0; i < num_line; i++) begin
          if (!legal || i == 0) begin
            case (kind)
              SET_STATION: line_send(1'($urandom) ? CrossTag : AimTag, 64, rate);
              default: line_send(OtherTag + 10 + i, 64 + int'(5'($urandom)), rate);
            endcase
          end
        end
      end
      begin
        while (!sends_ready) @(posedge clk);
        while (wait_state >= 0 && tx_state() != wait_state && waited < ForeverClks) begin
          @(posedge clk);
          waited++;
        end
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        if (legal) begin
          restart(next_ctrl, next_station);
        end else begin
          if (kind == SET_SLOW || kind == SET_FAST) {line_odd, pins_free} = 2'b11;
          if (kind == SET_STATION) write_station(next_station);
          else write_reg(CtrlAddr, next_ctrl);
          old_station = now_station;
          now_ctrl = next_ctrl;
          now_station = next_station;
        end
      end
    join
    if (!legal) begin
      if (1'($urandom)) begin
        wait_status(2, 1'b1);
        repeat (SettleClks) @(posedge clk);
        @(posedge hclk);
        read_free();
        read_reg(RxBadCntAddr, data);
        if (kind == SET_STATION || kind == SET_ENABLE) check("no good frame bad", data, bad_was);
        read_reg(RxFullCntAddr, full_now);
        num_ends = free_frames + int'(data - bad_was) + int'(full_now - full_was);
        check("one end for each frame", 32'(num_ends <= sent_tags.size() + 1), 32'(1));
      end
      restart(next_ctrl, next_station);
    end
    check_traffic();
    if (kind == SET_ENABLE) begin
      restart(ctrl, station);
      check_traffic();
    end
  endtask  // Automatic

  task automatic test_changes();
    int clks;
    for (int k = 0; k < int'(NUM_SETS); k++) begin
      for (int i = 0; i < 6; i++) begin
        clks = $urandom_range(600) * ((k == int'(SET_FAST)) ? SlowRate : 1);
        test_change(set_kind_e'(k), 1'b1, clks, -1, i % 3 != 1, i % 3 != 2);
      end
    end
    for (int c = FirstAddrClks; c < LastAddrClks; c += 3) begin
      test_change(SET_STATION, 1'b0, c, -1, 1'($urandom), 1'b1);
      test_change(SET_ENABLE, 1'b0, c, -1, 1'($urandom), 1'b1);
    end
    for (int i = 0; i < 100 && (station_hits == 0 || enable_hits == 0); i++) begin
      test_change(SET_STATION, 1'b0, $urandom_range(LastAddrClks), -1, 1'b0, 1'b1);
      test_change(SET_ENABLE, 1'b0, $urandom_range(LastAddrClks), -1, 1'b0, 1'b1);
    end
    for (int s = 0; s < NumTxStates; s++) begin
      test_change(SET_FAST, 1'b0, int'(3'($urandom)), s, s != 0, 1'($urandom));
      test_change(SET_SLOW, 1'b0, int'(3'($urandom)), s, s != 0, 1'($urandom));
    end
    for (int s = 0; s < NumTxStates; s++) begin
      for (int i = 0; i < 20 && speed_state_hits[s] == 0; i++) begin
        test_change(SET_FAST, 1'b0, int'(3'($urandom)), s, s != 0, 1'b1);
      end
    end
    for (int i = 0; i < 6; i++) begin
      test_change(SET_FAST, 1'b0, 400 + $urandom_range(2400), -1, i[0], 1'b1);
      test_change(SET_SLOW, 1'b0, 40 + $urandom_range(240), -1, i[0], 1'b1);
    end
    for (int i = 0; i < 12; i++) begin
      test_change(SET_LOOP_ON, 1'b0, 60 + $urandom_range(300), -1, i % 3 != 1, i % 3 != 2);
      test_change(SET_LOOP_OFF, 1'b0, 60 + $urandom_range(300), -1, i % 3 != 1, i % 3 != 2);
    end
    check("address written in frame", 32'(station_hits != 0), 32'(1));
    check("filter off in address", 32'(enable_hits != 0), 32'(1));
    check("slower in frame", 32'(slow_hits != 0), 32'(1));
    check("faster in frame", 32'(fast_hits != 0), 32'(1));
    for (int s = 0; s < NumTxStates; s++) begin
      check("speed in each state", 32'(speed_state_hits[s] != 0), 32'(1));
    end
    for (int i = 0; i < 2; i++) begin
      check("loopback while sending", 32'(loop_send_hits[i] != 0), 32'(1));
      check("loopback while receiving", 32'(loop_receive_hits[i] != 0), 32'(1));
    end
  endtask  // Automatic

  // Whole frames other rate
  task automatic test_host_speed(input logic fast);
    logic [31:0] ctrl = OpenCtrl | 32'(fast);
    restart(ctrl, now_station);
    free_frames = 0;
    for (int i = 0; i < 3; i++) begin
      line_send(OtherTag + i, 61 + int'(4'($urandom)), fast ? SlowRate : 1);
    end
    wait_events();
    read_free();
    check("no frame at wrong speed", 32'(free_frames), 32'(0));
    restart(ctrl ^ 32'(1), now_station);
    check_traffic();
  endtask  // Automatic

  // Line clock stops midway
  task automatic test_line_away(input int state, input logic away, input logic in_reset);
    int waited = 0;
    restart(OpenCtrl | 32'(1), now_station);
    sends_ready = 1'b0;
    line_rules = StrayRules;
    fork
      begin
        for (int i = 0; i < 2; i++) send_set(OtherTag + 2 * i, 40 + int'(4'($urandom)));
        sends_ready = 1'b1;
      end
      line_send(OtherTag + 10, 90, 1);
      begin
        while (tx_state() != state && waited < ForeverClks) begin
          @(posedge clk);
          waited++;
        end
        repeat ($urandom_range(9)) #1;
        clk_run = 1'b0;
        if (away) begin
          pins_away = 1'b1;
          {peer_crs_dv, peer_rxd} = 3'($urandom);
        end
        repeat (1 + int'(6'($urandom))) @(posedge hclk);
        while (!sends_ready) @(posedge hclk);
        if (!in_reset) begin
          clk_run = 1'b1;
          repeat (int'(6'($urandom))) @(posedge clk);
          pins_away = 1'b0;
          if (!line_sending) {peer_crs_dv, peer_rxd} = 3'b000;
          repeat (int'(8'($urandom))) @(posedge clk);
          @(posedge hclk);
        end
        restart(OpenCtrl | 32'(1), now_station);
      end
    join
    pins_away  = 1'b0;
    line_rules = '0;
    check_traffic();
  endtask  // Automatic

  // Left alone then reset
  task automatic test_line_back(input logic away);
    restart(OpenCtrl | 32'(1), now_station);
    free_frames = 0;
    line_rules = StrayRules;
    fork
      for (int i = 0; i < 2; i++) send_set(OtherTag + 2 * i, 40 + int'(4'($urandom)));
      for (int i = 0; i < 2; i++) line_send(OtherTag + 10 + i, 90, 1);
      begin
        repeat (60 + $urandom_range(300)) @(posedge clk);
        clk_run = 1'b0;
        if (away) begin
          pins_away = 1'b1;
          {peer_crs_dv, peer_rxd} = 3'($urandom);
        end
        repeat (1 + int'(6'($urandom))) @(posedge hclk);
        clk_run = 1'b1;
        repeat (int'(6'($urandom))) @(posedge clk);
        pins_away = 1'b0;
      end
    join
    line_rules = '0;
    wait_line();
    read_free();
    restart(OpenCtrl | 32'(1), now_station);
    check_traffic();
  endtask  // Automatic

  task automatic test_host_line_stops();
    for (int s = 0; s < NumTxStates; s++) begin
      for (int i = 0; i < 4; i++) test_line_away(s, i[0], i[1]);
    end
    for (int i = 0; i < 4; i++) test_line_back(i[0]);
  endtask  // Automatic

  task automatic run_sends();
    logic [31:0] data;
    int len;
    while (traffic_on) begin
      read_reg(StatusAddr, data);
      if (traffic_on && data[0]) begin
        len = 40 + int'(3'($urandom));
        due_tags.push_back(OtherTag);
        due_lens.push_back(len);
        send_burst(OtherTag, len);
      end
      repeat (int'(6'($urandom))) @(posedge hclk);
      if (3'($urandom) == '0) repeat (300) @(posedge clk);
    end
  endtask  // Automatic

  task automatic run_line(input int rate);
    while (traffic_on) begin
      line_send(OtherTag + 10, PadToBytes, rate);
      repeat (int'(5'($urandom))) @(posedge clk);
    end
  endtask  // Automatic

  // Reset pins in each state
  task automatic test_reset_state(input int state, input int class_now);
    int waited = 0;
    restart(OpenCtrl | 32'(1), now_station);
    pins_free  = 1'b1;
    traffic_on = 1'b1;
    fork
      if (class_now == RxQuiet) line_send(OtherTag + 10, MaxLenBytes - 4, 1);
      else run_line(1);
      begin
        if (class_now == RxQuiet) begin
          repeat (100) @(posedge clk);
          restart(OpenCtrl | 32'(1), now_station);
          pins_free = 1'b1;
        end
        fork
          run_sends();
          begin
            @(posedge clk);
            #1;
            while ((tx_state() != state || rx_class() != class_now) && waited < ForeverClks) begin
              @(posedge clk);
              #1 waited++;
            end
            rst_n = 1'b0;
            hrst_n = 1'b0;
            traffic_on = 1'b0;
            if (tx_state() == state && rx_class() == class_now) reset_hits[state][class_now]++;
            repeat (3) @(posedge clk);
            check("pins in reset state", 32'({phy_tx_en, phy_txd}), 32'(0));
            repeat (3) @(posedge hclk);
            #1 rst_n = 1'b1;
            hrst_n = 1'b1;
          end
        join
      end
    join
    now_ctrl = '0;
    now_station = '0;
    @(posedge hclk);
    check_reg("ctrl after reset state", CtrlAddr, 32'(0));
    check_reg("station after reset state", StationLowAddr, 32'(0));
    check_reg("bad count after reset state", RxBadCntAddr, 32'(0));
    check_reg("full count after reset state", RxFullCntAddr, 32'(0));
    read_reg(FlagsAddr, flags_now);
    check("flags after reset state", flags_now & LineFlags, 32'(0));
    restart(OpenCtrl | 32'(1), tag_addr(StationTag));
    check_traffic();
  endtask  // Automatic

  // Software reset in each state
  task automatic test_soft_state(input int state, input int class_now, input logic slow);
    int rate = (state == TxStart || state == TxCrc || class_now == RxStart || slow) ? SlowRate : 1;
    int waited = 0;
    move_hclk();
    restart(OpenCtrl | 32'(rate == 1), now_station);
    pins_free  = 1'b1;
    traffic_on = 1'b1;
    fork
      if (class_now == RxQuiet) line_send(OtherTag + 10, 600, rate);
      else run_line(rate);
      begin
        if (class_now == RxQuiet) begin
          repeat (100) @(posedge clk);
          restart(OpenCtrl | 32'(rate == 1), now_station);
          pins_free = 1'b1;
        end
        fork
          if (state != 0) run_sends();
          begin
            // Restart ends inside states
            repeat (int'(6'($urandom))) @(posedge clk);
            while ((bus_busy || (state >= 0 && tx_state() != state) ||
                    (class_now >= 0 && rx_class() != class_now)) && waited < ForeverClks) begin
              @(posedge clk);
              waited++;
            end
            traffic_on = 1'b0;
            traffic_stops = 1'b1;
            write_resets(now_ctrl, 16'h1, 1);
            traffic_stops = 1'b0;
          end
        join
      end
    join
    restart(OpenCtrl | 32'(1), now_station);
    check_traffic();
  endtask  // Automatic

  task automatic test_reset_states();
    for (int s = 0; s < NumTxStates; s++) begin
      for (int c = 0; c < NumRxClasses; c++) begin
        test_reset_state(s, c);
        check("reset in both states", 32'(reset_hits[s][c] != 0), 32'(1));
      end
    end
    for (int s = 0; s < NumTxStates; s++) begin
      for (int i = 0; i < MaxStateTries && soft_tx_hits[s] == 0; i++) begin
        test_soft_state(s, -1, i >= FastTries);
      end
      check("soft reset in send state", 32'(soft_tx_hits[s] != 0), 32'(1));
    end
    for (int c = 0; c < NumRxClasses; c++) begin
      for (int i = 0; i < MaxStateTries && soft_rx_hits[c] == 0; i++) begin
        test_soft_state(-1, c, i >= FastTries);
      end
      check("soft reset in receive state", 32'(soft_rx_hits[c] != 0), 32'(1));
    end
  endtask  // Automatic

  // Reset ends at each phase
  task automatic test_release_phase(input logic fast, input int wait_clks);
    int rate = fast ? 1 : SlowRate;
    int len = 60 + int'(2'($urandom));
    logic released = 1'b0;
    int idle_clks = 0;
    move_hclk();
    restart(OpenCtrl | 32'(fast), now_station);
    fork
      begin
        repeat (int'(4'($urandom))) @(negedge clk);
        // Still open at release
        line_send(OtherTag, 8 + hclk_half / (2 * rate), rate);
        while (idle_clks < 2 * rate) begin
          @(negedge clk);
          idle_clks = (released && dut.line_rst_n) ? idle_clks + 1 : 0;
        end
        line_send(OtherTag + 2, len, rate);
      end
      begin
        repeat (30 * rate) @(posedge clk);
        @(posedge hclk);
        write_resets(now_ctrl, 16'h1, 1);
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        phase_on = 1'b1;
        write_reg(CtrlAddr, now_ctrl);
        released = 1'b1;
        wait_status(0, 1'b1);
        phase_on  = 1'b0;
        soft_dead = 1'b0;
        pins_free = 1'b0;
        clear_flags();
      end
    join
    wait_events();
    read_reg(FlagsAddr, flags_now);
    check("only the whole frame", flags_now, RxDoneFlag);
    read_burst(OtherTag + 2, len);
    check_reg("one frame after release", StatusAddr, 32'(5));
    set_rounds++;
  endtask  // Automatic

  task automatic test_release_phases();
    int missing;
    for (int f = 0; f < 2; f++) begin
      missing = 1;
      for (int i = 0; i < 200 && missing != 0; i++) begin
        test_release_phase(f[0], i % 60);
        missing = 0;
        for (int p = 0; p < (f[0] ? PairsPerByte : NumPhases); p++) begin
          missing += int'(phase_hits[f][p] == 0);
        end
      end
      check("release phases missing", 32'(missing), 32'(0));
    end
  endtask  // Automatic

  // Room left in words
  task automatic test_room_words(input int words_over, input int last_bytes);
    if (words_waiting == 0) begin
      receive_frame(OtherTag, 4 * FillWords, 1'b0);
      receive_frame(OtherTag + 2, 4 * (RxRoomWords - FillWords - 1 - LeftWords), 1'b0);
    end
    receive_frame(OtherTag + 4, 4 * (LeftWords + words_over - 1) + last_bytes, 1'b0);
    check("last word needs room", exp_flags & LostFlags, (words_over > 0) ? RxFullFlag : '0);
    clear_events();
    if (words_over <= 0) begin
      read_good_frames();
      receive_frame(OtherTag + 6, 60 + last_bytes, 1'b0);
      read_good_frames();
      clear_events();
    end
    set_rounds++;
  endtask  // Automatic

  // Reads before frame ends
  function automatic int room_reads(input int len);
    int words_left;
    words_left = (len + 3) / 4 - (RxRoomWords - read_count(FirstRoomBytes) + 1);
    room_reads = words_left * 4 * PairsPerByte * ClkStep / hclk_half - SpareReads;
    if (room_reads > read_count(FirstRoomBytes)) room_reads = read_count(FirstRoomBytes);
  endfunction

  // Dropped frame stays dropped
  task automatic test_host_room(input int len);
    int num_words = room_reads(len);
    int words_after = read_count(FirstRoomBytes) - num_words;
    receive_frame(OtherTag, FirstRoomBytes, 1'b0);
    clear_events();
    fork
      peer_send(OtherTag + 2, len, 1'b0, 7, GapPairs);
      begin
        while (!dut.u_rx_fifo.ignore_frame) @(posedge clk);
        @(posedge hclk);
        read_words(OtherTag, FirstRoomBytes, 0, num_words);
        check("room before the end", 32'(dut.u_rx_fifo.ignore_frame), 32'(1));
        if (words_after != 0) read_words(OtherTag, FirstRoomBytes, num_words, words_after);
      end
    join
    good_tags.delete();
    good_lens.delete();
    words_waiting = 0;
    exp_flags |= RxFullFlag;
    exp_full_cnt++;
    check_events();
    check_reg("dropped with room", StatusAddr, 32'(5));
    clear_events();
    receive_frame(OtherTag + 4, 61, 1'b0);
    read_good_frames();
    clear_events();
    set_rounds++;
  endtask  // Automatic

  task automatic test_receive_room();
    restart(OpenCtrl | 32'(1), now_station);
    start_events();
    for (int n = 2; n >= -1; n--) begin
      for (int b = 1; b <= 4; b++) test_room_words(n, b);
    end
    test_host_room(1500);
    test_host_room(1400);
    peer_on = 1'b1;
  endtask  // Automatic

  // Partial writes change nothing
  task automatic test_data_strobes(input logic data_too);
    int len = 4 * 15 + 1 + int'(2'($urandom));
    restart(OpenCtrl | 32'(1), now_station);
    len_queue.push_back(len);
    due_tags.push_back(OtherTag);
    due_lens.push_back(len);
    for (int s = 0; s < 15; s++) begin
      if (s == 0) write_reg(TxLenAddr, 32'(len));
      drive_bus(1'b1, 1'b0, data_too ? TxDataAddr : TxLenAddr, $urandom, 4'(s));
      write_reg(TxDataAddr, test_word(OtherTag, s));
      check_reg("frame still open", StatusAddr, 32'(1));
    end
    drive_bus(1'b1, 1'b0, data_too ? TxDataAddr : TxLenAddr, $urandom, 4'($urandom_range(14)));
    write_reg(TxDataAddr, test_word(OtherTag, 15));
    wait_line();
    check("strobed frame sent", 32'(due_tags.size()), 32'(0));
    read_reg(FlagsAddr, flags_now);
    check("flags after strobes", flags_now, TxDoneFlag);
    set_rounds++;
  endtask  // Automatic

  // Read strobes change nothing
  task automatic test_read_strobes();
    restart(OpenCtrl | 32'(1), now_station);
    line_send(OtherTag, PadToBytes, 1);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    for (int k = 0; k < read_count(PadToBytes); k++) begin
      strobe = 4'(k);
      read_words(OtherTag, PadToBytes, k, 1);
    end
    strobe = 4'h0;
    check_reg("nothing after strobes", StatusAddr, 32'(5));
    set_rounds++;
  endtask  // Automatic

  // Read or cleared apart
  task automatic test_done_alone(input int len);
    restart(OpenCtrl | 32'(1), now_station);
    line_send(OtherTag, len, 1);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    read_burst(OtherTag, len);
    read_reg(FlagsAddr, flags_now);
    check("done with no frame", flags_now, RxDoneFlag);
    check_reg("no frame with done", StatusAddr, 32'(5));
    check_reg("no data with done", RxDataAddr, 32'(0));
    line_send(OtherTag + 2, len, 1);
    wait_events();
    clear_flags();
    check_reg("frame with no done", StatusAddr, 32'(7));
    read_burst(OtherTag + 2, len);
    set_rounds++;
  endtask  // Automatic

  // Receive enable inside frames
  task automatic test_enable_edge(input logic turn_on, input int wait_clks);
    int lens[2];
    logic [31:0] data;
    logic inside_frame = wait_clks >= FirstInsideClks && wait_clks < LastInsideClks;
    for (int i = 0; i < 2; i++) lens[i] = PadToBytes + int'(2'($urandom));
    restart(turn_on ? KeepAll | 32'(1) : OpenCtrl | 32'(1), now_station);
    fork
      for (int i = 0; i < 2; i++) line_send(OtherTag + 2 * i, lens[i], 1);
      begin
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        now_ctrl = turn_on ? OpenCtrl | 32'(1) : KeepAll | 32'(1);
        write_reg(CtrlAddr, now_ctrl);
      end
    join
    wait_events();
    if (inside_frame) begin
      wait_frame();
      read_burst(OtherTag + (turn_on ? 2 : 0), lens[turn_on]);
    end else begin
      free_frames = 0;
      read_free();
      check("whole frames only",
            32'(free_frames == 32'(turn_on) || free_frames == 32'(turn_on) + 1), 32'(1));
    end
    check_reg("one side of enable", StatusAddr, 32'(5));
    read_reg(FlagsAddr, data);
    check("no lost frame", data & LostFlags, 32'(0));
    clear_flags();
    set_rounds++;
  endtask  // Automatic

  // Read near frame arrival
  task automatic test_host_length(input int wait_clks, input int pause_clks);
    logic [31:0] data;
    logic valid_now;
    fork
      line_send(OtherTag, PadToBytes, 1);
      begin
        while (!dut.count_rx_frame) @(posedge clk);
        repeat (wait_clks) @(posedge hclk);
        while (bus_busy) @(posedge hclk);
        bus_busy = 1'b1;
        wait_bus_edge();
        #1 ren = 1'b1;
        addr = RxDataAddr;
        #1 data = rdata;
        valid_now = dut.rx_valid;
        if (!valid_now && dut.rx_rd_en) edge_hits[0]++;
        if (valid_now && valid_age == 0) edge_hits[1]++;
        if (valid_now && valid_age == 1) edge_hits[2]++;
        @(posedge hclk);
        #1 ren = 1'b0;
        bus_busy = 1'b0;
        check("length or nothing", data, valid_now ? 32'(PadToBytes) : 32'(0));
        if (!valid_now) begin
          wait_status(AvailBit, 1'b1);
          read_words(OtherTag, PadToBytes, 0, 1);
        end
        for (int k = 1; k < read_count(PadToBytes); k++) begin
          repeat (pause_clks) @(posedge hclk);
          read_words(OtherTag, PadToBytes, k, 1);
        end
        check_reg("nothing after edge", StatusAddr, 32'(5));
      end
    join
    set_rounds++;
  endtask  // Automatic

  // Skip near both ends
  task automatic test_skip_end(input int words_left, input int wait_clks);
    int len = PadToBytes + int'(2'($urandom));
    line_send(OtherTag, PadToBytes, 1);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    read_words(OtherTag, PadToBytes, 0, read_count(PadToBytes) - words_left);
    fork
      line_send(OtherTag + 2, len, 1);
      begin
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        write_reg(RxSkipAddr, 32'(1));
      end
    join
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    read_burst(OtherTag + 2, len);
    check_reg("nothing after skip", StatusAddr, 32'(5));
    set_rounds++;
  endtask  // Automatic

  function automatic logic edge_missing();
    edge_missing = edge_hits[0] == 0 || edge_hits[1] == 0 || edge_hits[2] == 0;
  endfunction

  task automatic test_host_side();
    for (int i = 0; i < 2; i++) test_data_strobes(i[0]);
    test_read_strobes();
    for (int i = 0; i < 4; i++) test_done_alone(60 + i);
    for (int c = 0; c < LastInsideClks; c += EnableStepClks) begin
      for (int i = 0; i < 2; i++) test_enable_edge(i[0], c + int'(3'($urandom)));
    end
    restart(OpenCtrl | 32'(1), now_station);
    for (int i = 0; i < 16; i++) test_host_length(i % 8, i);
    for (int i = 0; i < 100 && edge_missing(); i++) begin
      test_host_length(i % 16, 0);
    end
    for (int i = 0; i < 3; i++) begin
      check("reads around arrival", 32'(edge_hits[i] != 0), 32'(1));
    end
    for (int c = 270; c < 340; c += 4) begin
      for (int n = 0; n < 3; n++) test_skip_end(n, c);
    end
  endtask  // Automatic

  // Credits like the DMA
  assign ring_rise = ring_pulse_q[1] && !ring_pulse_q[2];
  assign ring_take = ring_armed && ring_credit != 0 && ring_asked - ring_done < RingQueueItems;

  always @(posedge hclk) begin
    ring_pulse_q <= {ring_pulse_q[1:0], rx_trigger};
    ring_credit  <= ring_armed ? ring_credit + int'(ring_rise) - int'(ring_take) : 0;
    ring_asked   <= ring_asked + int'(ring_take);
  end

  task automatic read_ring_word();
    logic [31:0] data;
    repeat ($urandom_range(ring_gap)) @(posedge hclk);
    read_reg(RxDataAddr, data);
    ring.push_back(data);
    ring_done++;
  endtask  // Automatic

  initial begin
    while (SETTINGS_ONLY) begin
      if (ring_asked == ring_done) @(posedge hclk);
      else read_ring_word();
    end
  end

  task automatic wait_ring_quiet();
    int waited = 0;
    int quiet = 0;
    while (quiet < IdleWaitClks && waited < MaxPolls) begin
      @(posedge hclk);
      quiet = (ring_rise || ring_credit != 0 || ring_asked != ring_done) ? 0 : quiet + 1;
      waited++;
    end
    check("ring gone quiet", 32'(waited < MaxPolls), 32'(1));
  endtask  // Automatic

  // Disarm then reset then arm
  task automatic restart_ring();
    ring_armed = 1'b0;
    @(posedge hclk);
    while (ring_asked != ring_done) @(posedge hclk);
    write_reg(CtrlAddr, now_ctrl | ResetBit);
    ring.delete();
    repeat ($bits(ring_pulse_q)) @(posedge hclk);
    if (1'($urandom)) ring_armed = 1'b1;
    restart(OpenCtrl | TriggerBit | 32'(1), now_station);
    ring_armed = 1'b1;
    ring_gap   = $urandom_range(MaxRingGap);
  endtask  // Automatic

  // Length word is first
  task automatic check_ring(input int tag, input int len, input int num_words);
    int exp_len = line_bytes(len);
    int waited = 0;
    logic [31:0] mask;
    logic [31:0] exp;
    for (int k = -1; k < num_words - 1; k++) begin
      while (ring.size() == 0 && waited < MaxPolls) begin
        @(posedge hclk);
        waited++;
      end
      mask = (k < 0) ? '1 : byte_mask(exp_len - 4 * k);
      exp  = (k < 0) ? 32'(exp_len) : test_word(tag, k) & byte_mask(len - 4 * k);
      check("word in ring", 32'(ring.size() != 0), 32'(1));
      if (ring.size() != 0) check("ring word", ring.pop_front() & mask, exp);
    end
  endtask  // Automatic

  task automatic send_ring_frames(input int num_frames);
    for (int f = 0; f < num_frames; f++) begin
      ring_lens[f] = $urandom_range((f == 1) ? RunBytes : 100, PadToBytes);
    end
    for (int f = 0; f < num_frames; f++) line_send(OtherTag + 2 * f, ring_lens[f], 1);
  endtask  // Automatic

  // Host reads other registers
  task automatic test_ring_run();
    int first_cnt = trigger_cnt;
    int exp_pulses = 0;
    logic [31:0] data;
    fork
      send_ring_frames(NumRingFrames);
      begin
        repeat (FirstWordClks) @(posedge clk);
        for (int f = 0; f < NumRingFrames; f++) begin
          read_reg(StatusAddr, data);
          read_reg(FlagsAddr, data);
          check_ring(OtherTag + 2 * f, ring_lens[f], read_count(ring_lens[f]));
          exp_pulses += read_count(ring_lens[f]);
        end
      end
    join
    wait_ring_quiet();
    check("no extra ring word", 32'(ring.size()), 32'(0));
    check("one pulse for each word", 32'(trigger_cnt - first_cnt), 32'(exp_pulses));
    check_reg("no frame out of ring", StatusAddr, 32'(5));
    read_reg(FlagsAddr, data);
    check("flags after ring", data, RxDoneFlag);
    clear_flags();
    set_rounds++;
  endtask  // Automatic

  // Stopped at any word
  task automatic test_ring_stop(input int wait_clks);
    int f = 0;
    int words_in;
    restart_ring();
    fork
      send_ring_frames(NumRingFrames);
      begin
        repeat (wait_clks) @(posedge clk);
        @(posedge hclk);
        ring_armed = 1'b0;
        @(posedge hclk);
        while (ring_asked != ring_done) @(posedge hclk);
        words_in = ring.size();
        while (words_in > 0) begin
          check_ring(OtherTag + 2 * f, ring_lens[f],
                     (words_in < read_count(ring_lens[f])) ? words_in : read_count(ring_lens[f]));
          words_in -= read_count(ring_lens[f]);
          f++;
        end
        restart_ring();
      end
    join
    wait_ring_quiet();

    // Whole frames since then
    f = NumRingFrames;
    words_in = ring.size();
    while (f > 0 && words_in > 0) begin
      f--;
      words_in -= read_count(ring_lens[f]);
    end
    check("whole frames after restart", 32'(words_in), 32'(0));
    for (; f < NumRingFrames && words_in == 0; f++) begin
      check_ring(OtherTag + 2 * f, ring_lens[f], read_count(ring_lens[f]));
    end
    clear_flags();
    test_ring_run();
  endtask  // Automatic

  // Out of step then reset
  task automatic test_ring_lost(input ring_way_e way, input int num_words);
    int first_cnt;
    int len = $urandom_range(200, PadToBytes);
    logic [31:0] data;
    restart_ring();
    if (way == RING_LATE_TRIGGER) restart(OpenCtrl | 32'(1), now_station);
    if (way != RING_SKIPPED && way != RING_SHARED && way != RING_REARMED) ring_armed = 1'b0;
    first_cnt = trigger_cnt;
    fork
      begin
        line_send(OtherTag, len, 1);
        line_send(OtherTag + 2, PadToBytes, 1);
      end
      case (way)
        RING_LATE_TRIGGER: begin
          wait_status(AvailBit, 1'b1);
          read_words(OtherTag, len, 0, num_words);
          ring_armed = 1'b1;
          write_reg(CtrlAddr, now_ctrl | TriggerBit);
          now_ctrl |= TriggerBit;
        end
        RING_LATE_ARM: begin
          wait_status(AvailBit, 1'b1);
          repeat (2 * read_count(len) + IdleWaitClks) @(posedge hclk);
          ring_armed = 1'b1;
          check_pulses("no pulse sent again", first_cnt, read_count(len));
        end
        RING_REARMED: begin
          while (ring_done == ring_asked) @(posedge hclk);
          repeat (num_words) @(posedge hclk);
          ring_armed = 1'b0;
          repeat (num_words) @(posedge hclk);
          ring_armed = 1'b1;
        end
        RING_SKIPPED: begin
          while (ring_done == ring_asked) @(posedge hclk);
          repeat (num_words) @(posedge hclk);
          write_reg(RxSkipAddr, 32'(1));
        end
        default: begin
          while (ring_done == ring_asked) @(posedge hclk);
          repeat (num_words) read_reg(RxDataAddr, data);
        end
      endcase
    join
    repeat (IdleWaitClks) @(posedge hclk);
    if (way == RING_LATE_ARM) begin
      check_pulses("later frame waits", first_cnt, read_count(len));
      check("nothing in ring", 32'(ring.size()), 32'(0));
      check_reg("frame still waits", StatusAddr, 32'(7));
    end
    restart_ring();
    test_ring_run();
  endtask  // Automatic

  // One pulse for each word
  task automatic test_trigger_once(input int words_read);
    int first_cnt;
    int lens[2];
    logic [31:0] ctrl = OpenCtrl | TriggerBit | 32'(1);
    for (int i = 0; i < 2; i++) lens[i] = PadToBytes + int'(6'($urandom));
    restart(ctrl, now_station);
    first_cnt = trigger_cnt;
    for (int i = 0; i < 2; i++) line_send(OtherTag + 2 * i, lens[i], 1);
    @(posedge hclk);
    wait_status(AvailBit, 1'b1);
    repeat (QuietClks) @(posedge hclk);
    check_pulses("pulses of first frame", first_cnt, read_count(lens[0]));
    write_reg(CtrlAddr, ctrl & ~ReceiveBit);
    repeat (SettleClks) @(posedge hclk);
    write_reg(CtrlAddr, ctrl);
    write_reg(ClearAddr, RxDoneFlag);
    write_reg(RxSkipAddr, 32'(1));
    repeat (QuietClks) @(posedge hclk);
    check_pulses("no pulse repeated", first_cnt, read_count(lens[0]));
    read_words(OtherTag, lens[0], 0, words_read);
    if (words_read < read_count(lens[0])) write_reg(RxSkipAddr, 32'(1));
    repeat (SettleClks) @(posedge hclk);
    check_pulses("pulses of second frame", first_cnt, read_count(lens[0]) + read_count(lens[1]));
    wait_status(AvailBit, 1'b1);
    read_burst(OtherTag + 2, lens[1]);
    check_pulses("no pulse when read", first_cnt, read_count(lens[0]) + read_count(lens[1]));
    set_rounds++;
  endtask  // Automatic

  task automatic test_ring();
    for (int i = 0; i < 4; i++) test_trigger_once((i == 3) ? read_count(PadToBytes) : 1 + 5 * i);
    restart_ring();
    repeat (NumRingRuns) test_ring_run();
    for (int i = 0; i < NumRingStops; i++) test_ring_stop(FirstWordClks + $urandom_range(900));
    for (int w = 0; w < int'(NUM_RING_WAYS); w++) begin
      for (int i = 0; i < NumRingLosses; i++) begin
        test_ring_lost(ring_way_e'(w), 1 + i * (1 + int'(2'($urandom))));
      end
    end
    ring_armed = 1'b0;
    while (ring_asked != ring_done) @(posedge hclk);
    restart(OpenCtrl | 32'(1), now_station);
    check_traffic();
  endtask  // Automatic

  task automatic test_settings();
    peer_on = 1'b1;
    restart(OpenCtrl | 32'(1), '0);
    check_traffic();
    restart(ReceiveBit | 32'(1), '0);
    check_traffic();
    restart(ReceiveBit | LoopBit | 32'(1), tag_addr(StationTag));
    check_traffic();
    test_host_side();
    test_changes();
    for (int i = 0; i < 4; i++) test_host_speed(i[0]);
    test_host_line_stops();
    test_reset_states();
    test_release_phases();
    test_receive_room();
    test_ring();
    check("send first at both speeds", 32'(send_first_fast != 0 && send_first_slow != 0), 32'(1));
    check("receive writes during reads", 32'(rx_overlap != 0), 32'(1));
    check("send reads during writes", 32'(tx_overlap != 0), 32'(1));
    check("flag after idle", 32'(done_lags[0] + done_lags[1] + done_lags[2] != 0), 32'(1));
    check_quiet(32'(0));
  endtask  // Automatic

  // Whole frames on pins
  always @(posedge clk) begin
    if (SETTINGS_ONLY && line_known) begin
      if (phy_tx_en === 1'b1) begin
        far_pins.push_back(phy_txd);
      end else if (far_pins.size() != 0) begin
        check_pins();
        far_pins.delete();
      end
    end
  end

  always @(dut.speed_100) begin
    if (dut.line_rst_n === 1'b1) begin
      speed_state_hits[tx_state()]++;
      if (dut.u_line.u_rx.in_frame && dut.speed_100) fast_hits++;
      if (dut.u_line.u_rx.in_frame && !dut.speed_100) slow_hits++;
    end
  end

  always @(dut.loopback) begin
    if (dut.line_rst_n === 1'b1) begin
      if (phy_tx_en) loop_send_hits[dut.loopback]++;
      if (dut.u_line.u_rx.in_frame) loop_receive_hits[dut.loopback]++;
    end
  end

  always @(dut.station_addr) begin
    if (dut.line_rst_n === 1'b1 && dut.u_addr_filter.byte_cnt != 0 &&
        dut.u_addr_filter.byte_cnt < 6)
      station_hits++;
  end

  always @(dut.promiscuous) begin
    if (dut.line_rst_n === 1'b1 && !dut.promiscuous &&
        dut.u_addr_filter.byte_cnt != 0 && dut.u_addr_filter.byte_cnt < 6)
      enable_hits++;
  end

  always @(posedge clk) begin
    if (dut.line_rst_n === 1'b1) tx_overlap += int'(dut.tx_rd_en && dut.tx_frame_open);
  end

  always @(posedge dut.line_rst_n) begin
    if (phase_on && peer_crs_dv) phase_hits[div == 1][phase_now()]++;
  end

  always @(posedge hclk) begin
    if (dut.host_rst_n === 1'b1) begin
      rx_overlap += int'(dut.rx_rd_en && dut.rx_words_open);
    end
  end

  // Clocks from idle to flag
  always @(posedge hclk) begin
    if (irq_tx_done && !tx_done_seen && dut.tx_idle && dut.host_rst_n) begin
      check("flag soon after idle", 32'(idle_age <= MaxDoneLag), 32'(1));
      if (idle_age <= MaxDoneLag) done_lags[idle_age]++;
    end
    valid_age <= dut.rx_valid ? valid_age + 1 : 0;
    idle_age <= dut.tx_idle ? idle_age + 1 : 0;
    tx_done_seen <= irq_tx_done;
  end

  initial begin
    $readmemh("tb/eth_mac_counts.hex", count_mem);
    num_out = int'(LOOPBACK ? count_mem[3] : count_mem[4]);
    if (!IDLE_ONLY) begin
      $readmemh("tb/eth_mac_words.hex", word_mem, 0, int'(count_mem[2]) - 1);
      $readmemh("tb/eth_mac_frames.hex", frame_mem);
      $readmemh(EXPECT_FILE, expect_mem, 0, num_out - 1);
    end
    $readmemh("tb/eth_mac_packets.hex", packet_mem, 0, int'(count_mem[5]) - 1);
    packet_at[0] = 0;
    for (int i = 1; i < NumPackets; i++) begin
      packet_at[i] = packet_at[i-1] + read_count(packet_len(i - 1));
    end
    word_offset[0] = 0;
    for (int f = 1; f < NUM_FRAMES; f++) begin
      word_offset[f] = word_offset[f-1] + int'(frame_mem[f-1][15:0]);
    end
    #1;  // Both resets fall
    if (COLD_START) do_cold_reset();
    else do_reset();
    if (!COLD_START && !IDLE_ONLY) begin
      write_ctrl();

      for (int f = 0; f < NUM_FRAMES; f++) send_frame(f);

      wait (pin_frame == NUM_FRAMES);
      wait (mon_out == num_out);
      repeat (SettleClks) @(posedge clk);
      check("outputs", 32'(mon_out), 32'(num_out));
      check_idle();
    end

    auto_read = 1'b0;
    directed_checks = -checks;
    if (!COLD_START) repeat (ReaderClks) @(posedge hclk);
    if (!LOOPBACK && !COLD_START && !EVENTS_ONLY) begin
      test_tx_idle(10, NumSlowHandovers);
      test_tx_idle(1, NumHandovers);
    end
    if (SETTINGS_ONLY) test_settings();
    if (!LOOPBACK && !COLD_START && !SETTINGS_ONLY) begin
      test_skip_bit();
      event_checks = -checks;
      test_events();
      event_checks += checks;
    end
    if (EVENTS_ONLY && !SETTINGS_ONLY) begin
      test_line();
      test_race();
    end
    if (!LOOPBACK && !COLD_START && !IDLE_ONLY) begin
      test_decode();
      test_send_errors();
      test_overflow();
      test_skip();
      test_packets();
      test_receive_enable();
      test_trigger();
      test_bursts(1'b0, 1);
      test_bursts(1'b1, 10);
      test_bursts(1'b0, 10);
      test_bursts(1'b1, 1);
      test_cov();
      for (int i = 0; i < NumResets; i++) test_reset(i[0], i[1]);
      // Write late in cycle
      @(negedge hclk);
      write_reg(CtrlAddr, 32'(2));
      check_reg("late write", CtrlAddr, 32'(2));
    end
    directed_checks += checks;

    reset_checks = -checks;
    if (COLD_START) begin
      test_power_up();
      for (int i = 0; i < 4; i++) test_stopped_clock(i[0], i[1], 1);
      for (int i = 0; i < 2; i++) test_stopped_clock(i[0], 1'b1, 8);
      for (int i = 0; i < 4; i++) test_stopped_host(i[0], i[1]);
      for (int i = 0; i < 8; i++) test_one_side(i[0], i[1], i[2]);
      test_random_resets();
    end
    if (COLD_START || (IDLE_ONLY && !EVENTS_ONLY)) test_soft_reset();
    if (COLD_START || IDLE_ONLY) begin
      clk_run  = 1'b0;
      hclk_run = 1'b0;
    end
    reset_checks += checks;
    done = 1'b1;
  end

  initial begin
    wait (hrst_n === 1'b0);
    wait (hrst_n === 1'b1);
    forever begin
      if (auto_read) read_frame();
      else @(posedge hclk);
    end
  end

  always begin
    @(posedge clk);
    if (line_known && dut.u_line.tick) begin
      #1;
      if (phy_tx_en) pin_pair = en_seen ? pin_pair + 1 : 0;
      else if (en_seen) pin_frame++;
      en_seen = phy_tx_en;
    end
  end

  always @(posedge hclk) begin
    if (rx_more) check("rx back to back", 32'(dut.rx_valid), 32'(1));
    rx_more <= !soft_reset && dut.read_rx_data && !dut.rx_empty;
  end

  // Counted apart from others
  task automatic check_port(input string name, input logic [31:0] got, input logic [31:0] exp);
    port_checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  // Words against packets sent
  task automatic check_packet_word();
    int num = packets_due[0];
    logic [31:0] exp = packet_mem[packet_at[num]+port_word];
    if (port_word != 0) exp &= byte_mask(packet_len(num) - 4 * (port_word - 1));
    check_port("packet word", dut.rx_rd_data, exp);
    if (dut.rx_rd_last) begin
      void'(packets_due.pop_front());
      packets_read++;
    end
  endtask  // Automatic

  // FIFO word format
  always @(posedge hclk) begin
    if (dut.host_rst_n === 1'b0) begin
      port_known = 1'b1;
      port_word  = 0;
    end else if (port_known && dut.rx_rd_valid && dut.take_rx_word) begin
      if (port_word == 0) begin
        check_port("length word", 32'({dut.rx_rd_last, dut.rx_rd_data[31:11]}), 32'(0));
        check_port("some bytes", 32'(dut.rx_rd_data != '0), 32'(1));
        port_left = (int'(dut.rx_rd_data) + 3) / 4;
      end else begin
        check_port("last word", 32'(dut.rx_rd_last), 32'(port_left == 1));
        port_left--;
      end
      if (packets_due.size() != 0) check_packet_word();
      port_word = dut.rx_rd_last ? 0 : port_word + 1;
    end
  end

  always @(posedge hclk) begin
    if (host_known) begin
      if (!trigger_en_q) check("pulse while off", 32'(rx_trigger), 32'(0));
      if (!rx_valid_q) check("pulse without frame", 32'(rx_trigger), 32'(0));
      if (!host_rst_q) check("pulse in reset", 32'(rx_trigger), 32'(0));
      if (!host_rst_q) check("event in reset", 32'(sets), 32'(0));
    end
    if (rx_trigger && !trigger_q) trigger_cnt++;
    trigger_q <= rx_trigger;
    trigger_en_q <= dut.rx_trigger_en;
    rx_valid_q <= dut.rx_valid;
    host_rst_q <= dut.host_rst_n;
  end

  assign events = {
    dut.u_rx_bad_sync.src_pulse,
    dut.u_rx_full_sync.src_pulse,
    dut.u_tx_done_sync.src_pulse,
    dut.u_rx_done_sync.src_pulse
  };
  assign event_levels = {
    dut.u_rx_bad_sync.src_level,
    dut.u_rx_full_sync.src_level,
    dut.u_tx_done_sync.src_level,
    dut.u_rx_done_sync.src_level
  };
  assign sets = {
    dut.u_rx_bad_sync.dst_pulse,
    dut.u_rx_full_sync.dst_pulse,
    dut.u_tx_done_sync.dst_pulse,
    dut.u_rx_done_sync.dst_pulse
  };

  // Rising edges only
  always @(posedge clk) clk_rise = $time;
  always @(posedge hclk) hclk_rise = $time;
  always @(event_levels) check("level edge", 32'($time - clk_rise), 32'(0));
  always @(sets) check("pulse edge", 32'($time - hclk_rise), 32'(0));

  // Same order in simulators
  always @(wen, ren, addr, wdata, strobe) bus_at = $time;

  always @(posedge hclk) begin
    #1;
    if (host_known && dut.host_rst_n) check("bus moved early", 32'(bus_at != hclk_at), 32'(1));
  end

  // On own clock edge
  always @(dut.speed_100, dut.loopback, dut.rx_en, dut.station_addr, dut.all_multicast,
           dut.promiscuous, dut.line_tx_idle, dut.tx_rd_data, dut.rx_word_valid,
           dut.rx_word_data, dut.rx_words_open, dut.rx_en_q) begin
    check("line flop edge", 32'($time - clk_rise), 32'(0));
  end

  // Resets release only then
  always @(posedge dut.line_rst_n) check("line release edge", 32'($time - clk_rise), 32'(0));
  always @(posedge dut.host_rst_n) check("host release edge", 32'($time - hclk_rise), 32'(0));

  // One clock per event
  always @(posedge clk) begin
    for (int i = 0; i < NumEvents; i++) begin
      if (line_known && events[i] !== 1'b0) begin
        check("event spacing", 32'(event_age[i] >= MinEventClks), 32'(1));
        if (event_age[i] < min_event_clks) min_event_clks = event_age[i];
        event_age[i] = 0;
        event_cnt[i]++;
      end
      event_age[i]++;
    end
  end

  always @(posedge hclk) begin
    for (int i = 0; i < NumEvents; i++) if (host_known && sets[i] !== 1'b0) set_cnt[i]++;
  end

  always @(posedge clk) begin
    if (tx_more) check("tx read ahead", 32'(dut.tx_word_valid), 32'(1));
    tx_more <= !cut && !dut.tx_empty && (!dut.tx_word_valid || dut.tx_word_ready);
  end

  // Frames not yet sent
  always @(posedge hclk) begin
    if (!host_known || !dut.host_rst_n) begin
      words_due = 0;
      frames_due = line_frame;
      last_written = 1'b0;
      frame_lost = 1'b0;
      quiet_clks = 0;
    end else begin
      if (dut.set_tx_ovf) frame_lost = 1'b1;
      if (last_written && !frame_lost) frames_due++;
      last_written = 1'b0;
      tx_busy = words_due != 0 || frames_due != line_frame || phy_tx_en;
      quiet_clks = (tx_busy || !clk_run) ? 0 : quiet_clks + 1;
      if (dut.tx_idle) check("idle with nothing owed", 32'(tx_busy), 32'(0));
      if (quiet_clks >= IdleWaitClks) check("idle in time", 32'(dut.tx_idle), 32'(1));
      if (frames_due != line_frame && dut.tx_drained) begin
        if (dut.tx_drained_q) check("line busy once drained", 32'(dut.line_tx_idle_sync), 32'(0));
        handovers++;
      end
      if (wen && (&strobe) && addr == TxLenAddr) begin
        words_due  = (wdata <= 32'(MaxLenBytes)) ? (int'(wdata) + 3) / 4 : 0;
        frame_lost = 1'b0;
      end else if (wen && (&strobe) && addr == TxDataAddr && words_due != 0) begin
        words_due--;
        last_written = (words_due == 0);
      end
    end
  end

  // Last word meets full
  always @(posedge hclk) begin
    if (dut.tx_full && dut.tx_wr_en && dut.tx_wr_last && !dut.tx_wr_bad &&
        !dut.u_tx_fifo.ignore_frame) begin
      last_word_full_cnt++;
    end
  end

  // Idle falls first
  always @(posedge clk) begin
    if (line_known && dut.line_tx_idle) check("no word while idle", 32'(dut.tx_word_valid), 32'(0));
  end

  // Not idle in reset
  always @(posedge clk) begin
    if (line_known && !line_rst_q) check("idle in reset", 32'(dut.line_tx_idle), 32'(0));
    line_rst_q <= dut.line_rst_n;
  end

  // Reset cuts the line
  always @(negedge rst_n, negedge hrst_n) cuts++;

  always @(posedge clk) begin
    cuts_ff   <= cuts;
    cuts_seen <= cuts_ff;
  end

  assign cut = !rst_n || cuts != cuts_seen;

  // Reset bit as written
  always @(posedge hclk) begin
    if (!hrst_n) soft_reset <= 1'b0;
    else if (wen && strobe[0] && addr == CtrlAddr) soft_reset <= wdata[6];
  end

  always @(posedge soft_reset) begin
    cuts++;
    restart_pairs = GapPairs;
    pins_free = 1'b1;
    if (traffic_stops) begin
      soft_tx_hits[tx_state()]++;
      soft_rx_hits[rx_class()]++;
    end
    #1;
    if (!soft_dead) begin
      kept_flags = 32'(dut.u_regs.flags_q);
      kept_full_cnt = dut.u_regs.rx_full_cnt;
      kept_bad_cnt = dut.u_regs.rx_bad_cnt;
      kept_trigger_cnt = trigger_cnt;
      soft_dead = 1'b1;
    end
  end

  // Gap before each frame
  always @(posedge clk) begin
    clk_cnt++;
    if (!phy_crs_dv) begin
      low_pins++;
    end else begin
      if (train_on && low_pins % div == 0 && low_pins / div < GapPairs) begin
        gap_hits[low_pins/div]++;
      end
      low_pins = 0;
    end
  end

  always @(posedge hclk) begin
    if (train_on && dut.read_rx_data && dut.rx_words_open) overlap_hits++;
  end

  // Pair rate on pins
  always @(posedge clk) begin
    if (cut) begin
      len_queue.delete();
      line_seen = 1'b0;
      gap_clks  = 0;
      low_clk   = 0;
    end else begin
      if (phy_tx_en) begin
        if (!line_seen) begin
          check("gap", 32'(line_odd || low_clk >= gap_clks), 32'(1));
          check("gap after reset", 32'(line_odd || low_clk >= restart_pairs * div), 32'(1));
          restart_pairs = 0;
          check("frame expected", 32'(len_queue.size() != 0), 32'(1));
          frame_clk = 0;
        end
        if (!line_odd && frame_clk % div != 0) check("pair held", 32'(phy_txd), 32'(pair_seen));
        if (auto_read) line_checks++;
        pair_seen = phy_txd;
        frame_clk++;
        low_clk = 0;
      end else begin
        check("idle pins", 32'(phy_txd), 32'(0));
        if (line_seen) begin
          exp_bytes = line_bytes(len_queue.pop_front()) + LineExtraBytes;
          if (!line_odd) begin
            check("frame clocks", 32'(frame_clk), 32'(exp_bytes * PairsPerByte * div));
          end
          line_frame++;
          gap_clks = GapPairs * div;
        end
        low_clk++;
      end
      line_seen = phy_tx_en;
    end
  end

  // Reset moves after edge
  always @(rst_n) rst_pin_n <= rst_n;

  // Bits crossing between clocks
  assign ctrl_src = {dut.reg_rx_en, dut.reg_loopback, dut.reg_speed_100};
  assign ctrl_out = {dut.rx_en, dut.loopback, dut.speed_100};
  assign filter_src = {dut.reg_promiscuous, dut.reg_all_multicast, dut.reg_station_addr};
  assign filter_out = {dut.promiscuous, dut.all_multicast, dut.station_addr};
  assign setting_out = {ctrl_out, filter_out};
  assign setting_ff = {dut.u_ctrl_sync.ff, dut.u_filter_sync.ff};
  assign line_src = {dut.u_tx_fifo.wr_frame_cnt_gray, dut.u_rx_fifo.rd_gray};
  assign line_out = {dut.u_tx_fifo.wr_frame_cnt_sync, dut.u_rx_fifo.rd_gray_sync};
  assign line_ff = {dut.u_tx_fifo.u_frames_sync.ff, dut.u_rx_fifo.u_rd_gray_sync.ff};
  assign pin_out = {dut.u_line.u_rx.crs_low, dut.u_line.u_rx.rxd};
  assign host_src = {
    event_levels, dut.line_tx_idle, dut.u_rx_fifo.wr_frame_cnt_gray, dut.u_tx_fifo.rd_gray
  };
  assign host_out = {
    dut.u_rx_bad_sync.dst_level,
    dut.u_rx_full_sync.dst_level,
    dut.u_tx_done_sync.dst_level,
    dut.u_rx_done_sync.dst_level,
    dut.line_tx_idle_sync,
    dut.u_rx_fifo.wr_frame_cnt_sync,
    dut.u_tx_fifo.rd_gray_sync
  };
  assign host_ff = {
    dut.u_rx_bad_sync.u_level_sync.ff,
    dut.u_rx_full_sync.u_level_sync.ff,
    dut.u_tx_done_sync.u_level_sync.ff,
    dut.u_rx_done_sync.u_level_sync.ff,
    dut.u_tx_idle_sync.ff,
    dut.u_rx_fifo.u_frames_sync.ff,
    dut.u_tx_fifo.u_rd_gray_sync.ff
  };

  crossing_model #(
      .WIDTH(CtrlBits + FilterBits)
  ) u_setting_model (
      .clk(clk),
      .rst_n(rst_pin_n),
      .src({ctrl_src, filter_src}),
      .late_limit(ClkPeriod),
      .hold(setting_hold),
      .missed(setting_missed),
      .exp(setting_exp)
  );

  crossing_model #(
      .WIDTH(2 * PtrBits)
  ) u_line_model (
      .clk(clk),
      .rst_n(dut.line_rst_n),
      .src(line_src),
      .late_limit(ClkPeriod),
      .hold(line_hold),
      .missed(line_missed),
      .exp(line_exp)
  );

  crossing_model #(
      .WIDTH(IdleBit + 1),
      .KEPT ((IdleBit + 1)'(1) << IdleBit)
  ) u_host_model (
      .clk(hclk),
      .rst_n(dut.host_rst_n),
      .src(host_src[IdleBit:0]),
      .late_limit(ClkPeriod),
      .hold(host_hold[IdleBit:0]),
      .missed(host_missed[IdleBit:0]),
      .exp(host_exp[IdleBit:0])
  );

  // One bit each
  crossing_model #(
      .WIDTH(NumEvents)
  ) u_event_model (
      .clk(hclk),
      .rst_n(dut.host_rst_n),
      .src(host_src[HostBits-1:IdleBit+1]),
      .late_limit(event_late_limit),
      .hold(host_hold[HostBits-1:IdleBit+1]),
      .missed(host_missed[HostBits-1:IdleBit+1]),
      .exp(host_exp[HostBits-1:IdleBit+1])
  );

  crossing_model #(
      .WIDTH (PinBits),
      .RANDOM(1'b0)
  ) u_pin_model (
      .clk(clk),
      .rst_n(dut.line_rst_n),
      .src({!dut.u_line.u_rx.phy_crs_dv, dut.u_line.u_rx.phy_rxd}),
      .late_limit(ClkPeriod),
      .hold(),
      .missed(),
      .exp(pin_exp)
  );

  // Flops known after reset
  always @(posedge clk) begin
    if (!rst_pin_n) setting_known <= 1'b1;
    if (!dut.line_rst_n && !(rst_pin_n && hrst_n)) line_known <= 1'b1;
  end

  always @(posedge hclk) if (!dut.host_rst_n && !(rst_pin_n && hrst_n)) host_known <= 1'b1;

  // Late bits reach the model
  always @(posedge clk) begin
    #1;
    if (setting_missed != '0) begin
      setting_late_cnt++;
      setting_late_bits |= setting_missed;
    end
    if (line_missed != '0) line_late_cnt++;
  end

  always @(posedge hclk) #1 if (host_missed != '0) host_late_cnt++;

`ifdef VERILATOR
  // Random start needs edge
  initial begin
    force dut.u_fifo_reset.both_rst_n = 1'b1;
    wait (!rst_n);
    release dut.u_fifo_reset.both_rst_n;
  end

  // Late bits hold old values
  initial begin
    force dut.u_ctrl_sync.d = ctrl_src ^ setting_hold[FilterBits+:CtrlBits];
    force dut.u_filter_sync.d = filter_src ^ setting_hold[0+:FilterBits];
    force dut.u_tx_fifo.u_frames_sync.d = line_src[PtrBits+:PtrBits] ^ line_hold[PtrBits+:PtrBits];
    force dut.u_rx_fifo.u_rd_gray_sync.d = line_src[0+:PtrBits] ^ line_hold[0+:PtrBits];
    force dut.u_rx_bad_sync.u_level_sync.d = host_src[IdleBit+4] ^ host_hold[IdleBit+4];
    force dut.u_rx_full_sync.u_level_sync.d = host_src[IdleBit+3] ^ host_hold[IdleBit+3];
    force dut.u_tx_done_sync.u_level_sync.d = host_src[IdleBit+2] ^ host_hold[IdleBit+2];
    force dut.u_rx_done_sync.u_level_sync.d = host_src[IdleBit+1] ^ host_hold[IdleBit+1];
    force dut.u_tx_idle_sync.d = host_src[IdleBit] ^ host_hold[IdleBit];
    force dut.u_rx_fifo.u_frames_sync.d = host_src[PtrBits+:PtrBits] ^ host_hold[PtrBits+:PtrBits];
    force dut.u_tx_fifo.u_rd_gray_sync.d = host_src[0+:PtrBits] ^ host_hold[0+:PtrBits];
  end
`else
  // First flop misses late bits
  always @(posedge clk) begin
    #1;
    if (setting_missed != '0) begin
      {ctrl_ff, filter_ff} = setting_ff ^ setting_missed;
      force dut.u_ctrl_sync.ff = ctrl_ff;
      force dut.u_filter_sync.ff = filter_ff;
      release dut.u_ctrl_sync.ff;
      release dut.u_filter_sync.ff;
    end
  end

  always @(posedge clk) begin
    #1;
    if (line_missed != '0) begin
      {tx_frames_ff, rx_ptr_ff} = line_ff ^ line_missed;
      force dut.u_tx_fifo.u_frames_sync.ff = tx_frames_ff;
      force dut.u_rx_fifo.u_rd_gray_sync.ff = rx_ptr_ff;
      release dut.u_tx_fifo.u_frames_sync.ff;
      release dut.u_rx_fifo.u_rd_gray_sync.ff;
    end
  end

  always @(posedge hclk) begin
    #1;
    if (host_missed != '0) begin
      {rx_bad_ff, rx_full_ff, tx_done_ff, rx_done_ff, idle_ff, rx_frames_ff, tx_ptr_ff} =
          host_ff ^ host_missed;
      force dut.u_rx_bad_sync.u_level_sync.ff = rx_bad_ff;
      force dut.u_rx_full_sync.u_level_sync.ff = rx_full_ff;
      force dut.u_tx_done_sync.u_level_sync.ff = tx_done_ff;
      force dut.u_rx_done_sync.u_level_sync.ff = rx_done_ff;
      force dut.u_tx_idle_sync.ff = idle_ff;
      force dut.u_rx_fifo.u_frames_sync.ff = rx_frames_ff;
      force dut.u_tx_fifo.u_rd_gray_sync.ff = tx_ptr_ff;
      release dut.u_rx_bad_sync.u_level_sync.ff;
      release dut.u_rx_full_sync.u_level_sync.ff;
      release dut.u_tx_done_sync.u_level_sync.ff;
      release dut.u_rx_done_sync.u_level_sync.ff;
      release dut.u_tx_idle_sync.ff;
      release dut.u_rx_fifo.u_frames_sync.ff;
      release dut.u_tx_fifo.u_rd_gray_sync.ff;
    end
  end
`endif

  // Two edges after source
  always @(posedge clk) begin
    if (setting_known && (setting_out !== setting_exp || setting_exp !== setting_q)) begin
      check("ctrl crossing", 32'(ctrl_out), 32'(setting_exp[FilterBits+:CtrlBits]));
      check("filter crossing", 32'(filter_out !== setting_exp[0+:FilterBits]), 32'(0));
    end
    if (line_known && (line_out !== line_exp || line_exp !== line_q)) begin
      check("line crossing", 32'(line_out), 32'(line_exp));
    end
    if (line_known && (pin_out !== pin_exp || pin_exp !== pin_q)) begin
      check("pin crossing", 32'(pin_out), 32'(pin_exp));
    end
    setting_q <= setting_exp;
    line_q <= line_exp;
    pin_q <= pin_exp;
  end

  always @(posedge hclk) begin
    if (host_known && (host_out !== host_exp || host_exp !== host_q)) begin
      check("host crossing", 32'(host_out), 32'(host_exp));
    end
    host_q <= host_exp;
  end

  // Pointers change one bit
  always @(line_src) begin
    line_diff = line_src ^ line_was;
    line_was  = line_src;
    if (host_known && dut.host_rst_n) begin
      check("tx frame count step", 32'($countones(line_diff[PtrBits+:PtrBits]) > 1), 32'(0));
      check("rx read pointer step", 32'($countones(line_diff[0+:PtrBits]) > 1), 32'(0));
    end
  end

  always @(host_src) begin
    host_diff = host_src ^ host_was;
    host_was  = host_src;
    if (line_known && dut.line_rst_n) begin
      check("rx frame count step", 32'($countones(host_diff[PtrBits+:PtrBits]) > 1), 32'(0));
      check("tx read pointer step", 32'($countones(host_diff[0+:PtrBits]) > 1), 32'(0));
    end
  end

  // Outputs move after posedge
  always @(posedge clk) #4 pins_mid = {phy_tx_en, phy_txd};
  always @(posedge hclk) begin
    pause(hclk_half);
    {mid_at, rdata_mid} = {$time, rdata};
    #1 if (read_at >= mid_at) {mid_at, rdata_mid} = {$time, rdata};
    ren_mid = ren;
  end

  // Read settled before sample
  always @(posedge ren) read_at = $time;

  always @(posedge clk) begin
    if (rst_n) check("pins steady", 32'({phy_tx_en, phy_txd}), 32'(pins_mid));
  end

  always @(posedge hclk) begin
    if (ren && ren_mid && read_at < mid_at) check("rdata steady", rdata, rdata_mid);
  end

endmodule

// Changed bits arrive now or later
module crossing_model #(
    parameter int   WIDTH  = 1,
    parameter logic RANDOM = 1'b1,
    parameter logic [WIDTH-1:0] KEPT = '0  // Late until next clock
) (
    input wire clk,
    input wire rst_n,

    input wire [WIDTH-1:0] src,
    input wire [31:0] late_limit,  // Before the clock edge

    output logic [WIDTH-1:0] hold,  // Not yet arrived
    output logic [WIDTH-1:0] missed,
    output logic [WIDTH-1:0] exp
);

  localparam int ClkPeriod = 10;
  localparam int StressClks = 4;

  int seed;
  logic stress;
  int num_changes = 0;
  int num_arrived = 0;
  time change_at = 0;
  logic [63:0] picks;
  logic [WIDTH-1:0] src_now;
  logic [WIDTH-1:0] src_was;
  logic [WIDTH-1:0] late = '0;
  logic [WIDTH-1:0] late_now;
  logic [WIDTH-1:0] ff;

  initial begin
    if (!$value$plusargs("delay_seed=%d", seed)) seed = 1;
    picks = {seed, $urandom} | 64'd1;
  end

  // Last source change only
  always @(src) begin
    if ($time != change_at) src_was = src_now;
    change_at = $time;
    src_now   = src;
    if (RANDOM) begin
      picks ^= picks << 13;
      picks ^= picks >> 7;
      picks ^= picks << 17;
      late = (late & KEPT & ~(src_was ^ src)) |
          ((src_was ^ src) & WIDTH'(picks));
    end
    num_changes++;
    fork
      arrive(num_changes);
    join_none
  end

  // Count kept during delay
  task automatic arrive(input int count);
    if (stress) #(StressClks * ClkPeriod);
    else #(ClkPeriod);
    num_arrived <= count;
  endtask

  assign stress = late_limit > 32'(ClkPeriod);
  assign hold   = (num_arrived == num_changes) ? '0 : late;

  always @(posedge clk) begin
    late_now = hold;
    late <= '0;
    if (!rst_n) begin
      missed <= '0;
      ff <= '0;
      exp <= '0;
    end else begin
      missed <= late_now;
      ff <= src ^ late_now;
      exp <= ff;
    end
  end

endmodule

`default_nettype wire
