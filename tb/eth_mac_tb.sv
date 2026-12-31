`default_nettype none

module eth_mac_tb ();

  localparam int NumFrames = 36;
  localparam int NumWords = 3635;
  localparam int NumOut = 2890;
  localparam int WireNumOut = 2024;
  localparam int NumLineClks = 301552;
  localparam int MinLineChecks = 2 * NumLineClks;
  localparam int MinDirectedChecks = 2_000_000;
  localparam int MinIdleChecks = 390_000;
  localparam int MinResetChecks = 350_000;
  localparam int MinResetRounds = 49;
  localparam int MinEventChecks = 800_000;
  localparam int MinParserChecks = 50_000;
  localparam int TimeoutClks = 2_000_000;

  int event_checks;
  int checks;
  int line_checks;
  int directed_checks;
  int reset_checks;
  int reset_rounds;
  int errors;
  int all_errors;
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

  assign all_errors = loop_bench.errors + wire_bench.errors + cold_bench.errors +
      fast_bench.errors + slow_bench.errors + fast_event_bench.errors + slow_event_bench.errors;

  function automatic int least(input int a, input int b);
    least = (a < b) ? a : b;
  endfunction

  task automatic do_verdict();
    checks = loop_bench.checks + wire_bench.checks + cold_bench.checks;
    checks += fast_bench.checks + slow_bench.checks;
    checks += fast_event_bench.checks + slow_event_bench.checks;
    event_checks = least(fast_event_bench.event_checks, slow_event_bench.event_checks);
    event_checks = least(event_checks, least(fast_bench.event_checks, slow_bench.event_checks));
    event_checks = least(event_checks, wire_bench.event_checks);
    errors = all_errors;
    line_checks = loop_bench.line_checks + wire_bench.line_checks;
    directed_checks = wire_bench.directed_checks;
    reset_checks = cold_bench.reset_checks;
    reset_rounds = cold_bench.reset_rounds;
    if (line_checks < MinLineChecks || directed_checks < MinDirectedChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d line and %0d directed checks, expected at least %0d and %0d",
             line_checks, directed_checks, MinLineChecks, MinDirectedChecks);
    end else if (reset_checks < MinResetChecks || reset_rounds < MinResetRounds) begin
      $fatal(1, "TB UNDER-RAN: %0d reset checks and %0d rounds, expected at least %0d and %0d",
             reset_checks, reset_rounds, MinResetChecks, MinResetRounds);
    end else if (wire_bench.parser_checks < MinParserChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d parser checks, expected at least %0d", wire_bench.parser_checks,
             MinParserChecks);
    end else if (fast_bench.checks < MinIdleChecks || slow_bench.checks < MinIdleChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d fast and %0d slow checks, expected at least %0d each",
             fast_bench.checks, slow_bench.checks, MinIdleChecks);
    end else if (event_checks < MinEventChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d event checks, expected at least %0d each", event_checks,
             MinEventChecks);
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
    wait (fast_event_bench.done && slow_event_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge loop_bench.clk);
    $fatal(1, "TB TIMEOUT: %0d and %0d of %0d outputs", loop_bench.mon_out, wire_bench.mon_out,
           NumOut);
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
    parameter int HCLK_HALF = 7,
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
  int errors = 0;

  localparam int SettleClks = 400;
  localparam int LongPauseClks = 2000;
  localparam int ReaderClks = 40;
  localparam int QuietClks = 1000;
  localparam int MaxPolls = 50_000;
  localparam int NumResets = 8;
  localparam int PairsPerByte = 4;
  localparam int PadToBytes = 60;
  localparam int MaxLenBytes = 1518;
  localparam int LineExtraBytes = 12;  // Preamble start and checksum
  localparam int GapPairs = 48;
  localparam int HoldPolls = 12;
  localparam int NumRandomResets = 24;
  localparam int PreambleClks = 32;
  localparam int FirstWordClks = 80;
  localparam int FrameClks = 440;
  localparam int ClkStep = 5;
  localparam int NumChanges = 20;
  localparam int NumPackets = 17;
  localparam int NumPacketWords = 758;
  localparam int PacketHeadWords = 5;
  localparam int PacketTag = 1000;  // Tags from packets file
  localparam int ParserWords = 10;
  localparam int HeaderEndWords = 13;
  localparam int NumRandomFrames = 40;
  localparam int IdleWaitClks = 20;  // Both crossings done
  localparam int NumHandovers = 40;
  localparam int NumSlowHandovers = 10;
  localparam int NumTriggerFrames = 10;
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
  localparam int TxDoneEvent = 1;
  localparam int MinEventClks = 26;
  localparam int RxRoomWords = FIFO_DEPTH / 4 - 2;
  localparam int HalfRoomBytes = 4 * (RxRoomWords / 2);
  localparam int NumMixRounds = 3;
  localparam int NumMixFrames = 14;
  localparam int NumRunts = 40;
  localparam int RuntGapPairs = 2;

  logic [NumEvents-1:0] events;
  logic [NumEvents-1:0] event_levels;
  logic [NumEvents-1:0] sets;
  time clk_rise;
  time hclk_rise;
  int event_cnt[NumEvents];
  int event_age[NumEvents];
  int set_cnt[NumEvents];
  int event_cnt_was[NumEvents];
  int set_cnt_was[NumEvents];
  int line_frame_was = 0;
  int min_event_clks = MinEventClks + 1;
  int words_waiting = 0;
  int good_tags[$];
  int good_lens[$];
  logic [31:0] exp_flags = '0;
  logic [31:0] exp_full_cnt = '0;
  logic [31:0] exp_bad_cnt = '0;

  logic clk = 0;
  logic hclk = 0;
  logic rst_n;
  logic hrst_n;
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
  logic peer_on = 1'b0;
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
  logic fields_valid;
  logic is_udp;
  logic ip_header_ok;
  logic [111:0] parser_fields;
  logic [10:0] parser_len;
  logic [111:0] exp_fields[2];
  logic [10:0] exp_len[2];
  logic [319:0] parser_bytes;
  int parser_word = 0;
  int parser_left = 0;
  int parser_num = 0;
  int parser_checks = 0;
  logic parser_reset = 1'b0;
  logic parser_due = 1'b0;
  logic parser_due_q = 1'b0;
  time read_at = 0;
  time mid_at = 0;

  always #5 if (clk_run) clk = ~clk;
  always #(HCLK_HALF) if (hclk_run) hclk = ~hclk;

  eth_mac #(
      .FIFO_DEPTH(FIFO_DEPTH)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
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

  packet_parser parser (
      .hclk(hclk),
      .host_rst_n(dut.host_rst_n),
      .rx_rd_valid(dut.rx_rd_valid),
      .take_rx_word(dut.take_rx_word),
      .rx_rd_data(dut.rx_rd_data),
      .rx_rd_last(dut.rx_rd_last),
      .fields_valid(fields_valid),
      .is_udp(is_udp),
      .ip_header_ok(ip_header_ok),
      .src_ip(parser_fields[111:80]),
      .dst_ip(parser_fields[79:48]),
      .src_port(parser_fields[47:32]),
      .dst_port(parser_fields[31:16]),
      .udp_len(parser_fields[15:0]),
      .frame_len(parser_len)
  );

  assign flip_now = !LOOPBACK && auto_read && phy_tx_en && pin_frame < NUM_FRAMES &&
      frame_mem[pin_frame][31:16] != '0 && pin_pair == int'(frame_mem[pin_frame][31:16]);
  assign phy_crs_dv = LOOPBACK ? 1'b0 : peer_on ? peer_crs_dv : phy_tx_en;
  assign phy_rxd = LOOPBACK ? 2'b00 : peer_on ? peer_rxd : phy_txd ^ {1'b0, flip_now};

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

  // One bus access
  task automatic write_reg(input logic [31:0] reg_addr, input logic [31:0] data);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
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
      @(posedge hclk);
      read_reg(StatusAddr, status);
    end
  endtask  // Automatic

  task automatic check_idle();
    logic [31:0] data;
    int num_good = 0;
    int num_bad;
    for (int i = 0; i < NUM_OUT; i++) num_good += int'(expect_mem[i][35]);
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
    if (tag >= PacketTag) test_word = packet_mem[packet_at[tag-PacketTag]+PacketHeadWords+1+k];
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
    write_reg(CtrlAddr, {26'($urandom), 4'b1001, loop_on, new_div == 1});
    check_reg("mode", CtrlAddr, KeepAll | 32'({1'b1, loop_on, new_div == 1}));
    repeat (4) @(posedge clk);
    @(posedge hclk);
  endtask  // Automatic

  // One write each cycle
  task automatic write_burst(input int tag, input int len, input int num_words);
    while (bus_busy) @(posedge hclk);
    bus_busy = 1'b1;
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
      drive_bus(1'b1, 1'b0, CtrlAddr, {26'($urandom), 6'(v)}, 4'h1);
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
    for (int b = 0; b < 32; b++) begin
      near = RxSkipAddr ^ (32'd1 << b);
      if (!writable(near)) write_reg(near, '1);
    end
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
    if (words_waiting + num_words > RxRoomWords) begin
      exp_flags |= RxFullFlag;
      exp_full_cnt++;
    end else if (bad || len < PadToBytes) begin
      exp_flags |= RxBadFlag;
      exp_bad_cnt++;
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
    packet_len = int'(packet_mem[packet_at[num]+PacketHeadWords]);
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
    check("every packet parsed", 32'(packets_due.size()), 32'(0));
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
    for (int f = 0; f < NumRunts; f++) begin
      expect_frame(320, 1, 1'b1);
      peer_send(320, 1, 1'b1, 0, RuntGapPairs);
    end
    check_events();
  endtask  // Automatic

  // Last word fits exactly
  task automatic test_event_room();
    receive_frame(321, HalfRoomBytes, 1'b0);
    receive_frame(322, HalfRoomBytes + 1, 1'b0);
    check("full by one word", exp_flags, RxDoneFlag | RxFullFlag);
    clear_events();
    receive_frame(323, HalfRoomBytes + 1, 1'b1);
    check("full beats bad", exp_flags, RxFullFlag);
    clear_events();
    receive_frame(324, HalfRoomBytes, 1'b0);
    check("last word fits", exp_flags, RxDoneFlag);
    clear_events();
    test_event_runts();
    check("runts find no room", exp_flags, RxFullFlag);
    clear_events();
    read_good_frames();
    test_event_runts();
    check("runts are bad", exp_flags, RxBadFlag);
    check("closest events", 32'(min_event_clks), 32'(MinEventClks));
    clear_events();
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

  // Rejected bad and full
  task automatic test_filter_drops();
    set_filter(tag_addr(StationTag), 1'b0, 1'b0);
    reject_frame(StationTag + 2, 100, 1'b1);
    reject_frame(StationTag + 2, 30, 1'b0);
    receive_frame(StationTag, 30, 1'b0);
    receive_frame(StationTag, HalfRoomBytes, 1'b0);
    reject_frame(StationTag + 2, MaxLenBytes, 1'b0);
    reject_frame(StationTag + 2, MaxLenBytes, 1'b1);
    receive_frame(StationTag, MaxLenBytes, 1'b0);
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

  // Second frame overflows
  task automatic test_idle_overflow();
    int num_words = MaxLenBytes / 4;
    send_burst(74, 4 * num_words);
    write_burst(75, 4 * num_words, num_words - 10);
    check_reg("no room for frame", FlagsAddr, 32'(2));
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

  task automatic test_tx_idle(input int new_div, input int num_rounds);
    int handovers_was = handovers;
    set_mode(1'b0, new_div);
    write_reg(CtrlAddr, 32'(new_div == 1));
    for (int len = 1; len <= 9; len++) test_idle_writes(len);
    test_idle_frames(num_rounds);
    test_idle_drops();
    check("handovers seen", 32'(handovers - handovers_was >= num_rounds), 32'(1));
    if (new_div == 1) begin
      test_idle_overflow();
      for (int i = 0; i < 4; i++) test_idle_reset(i[0]);
    end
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
  task automatic test_stopped_clock(input logic missed, input logic sending);
    fill_before_reset(110, sending);
    @(negedge clk);
    clk_run = 1'b0;
    @(posedge hclk);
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

  initial begin
    if (!IDLE_ONLY) begin
      $readmemh("tb/eth_mac_words.hex", word_mem);
      $readmemh("tb/eth_mac_frames.hex", frame_mem);
      $readmemh(EXPECT_FILE, expect_mem);
    end
    $readmemh("tb/eth_mac_packets.hex", packet_mem);
    packet_at[0] = 0;
    for (int i = 1; i < NumPackets; i++) begin
      packet_at[i] = packet_at[i-1] + PacketHeadWords + read_count(packet_len(i - 1));
    end
    word_offset[0] = 0;
    for (int f = 1; f < NUM_FRAMES; f++) begin
      word_offset[f] = word_offset[f-1] + int'(frame_mem[f-1][15:0]);
    end
    if (IDLE_ONLY) begin
      do_reset();
    end else if (!COLD_START) begin
      do_reset();
      write_ctrl();

      for (int f = 0; f < NUM_FRAMES; f++) send_frame(f);

      wait (pin_frame == NUM_FRAMES);
      wait (mon_out == NUM_OUT);
      repeat (SettleClks) @(posedge clk);
      check("outputs", 32'(mon_out), 32'(NUM_OUT));
      check_idle();
    end

    auto_read = 1'b0;
    directed_checks = -checks;
    repeat (ReaderClks) @(posedge hclk);
    if (!LOOPBACK && !COLD_START && !EVENTS_ONLY) begin
      test_tx_idle(10, NumSlowHandovers);
      test_tx_idle(1, NumHandovers);
    end
    if (!LOOPBACK && !COLD_START) begin
      event_checks = -checks;
      test_events();
      event_checks += checks;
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
      for (int i = 0; i < NumResets; i++) test_reset(i[0], i[1]);
      // Write late in cycle
      @(negedge hclk);
      write_reg(CtrlAddr, 32'(2));
      check_reg("late write", CtrlAddr, 32'(2));
    end
    directed_checks += checks;

    reset_checks = -checks;
    if (COLD_START) begin
      do_cold_reset();
      test_power_up();
      for (int i = 0; i < 4; i++) test_stopped_clock(i[0], i[1]);
      for (int i = 0; i < 8; i++) test_one_side(i[0], i[1], i[2]);
      test_random_resets();
    end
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
    if (dut.u_line.tick) begin
      #1;
      if (phy_tx_en) pin_pair = en_seen ? pin_pair + 1 : 0;
      else if (en_seen) pin_frame++;
      en_seen = phy_tx_en;
    end
  end

  always @(posedge hclk) begin
    if (rx_more) check("rx back to back", 32'(dut.rx_valid), 32'(1));
    rx_more <= dut.read_rx_data && !dut.rx_empty;
  end

  // Counted apart from others
  task automatic check_parser(input string name, input logic [111:0] got, input logic [111:0] exp);
    parser_checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic check_fields();
    logic [31:0] head[PacketHeadWords];
    check_parser("fields", parser_fields, exp_fields[1]);
    check_parser("frame_len", 112'(parser_len), 112'(exp_len[1]));
    if (packets_due.size() == 0) begin
      check_parser("not a packet", 112'({is_udp, ip_header_ok}), 112'(0));
    end else begin
      parser_num = packets_due.pop_front();
      for (int i = 0; i < PacketHeadWords; i++) head[i] = packet_mem[packet_at[parser_num]+i];
      check_parser("packet verdict", 112'({is_udp, ip_header_ok}), 112'(head[0]));
      check_parser("packet sent", parser_fields, {head[1], head[2], head[3], head[4][15:0]});
      check_parser("length sent", 112'(parser_len), 112'(packet_len(parser_num)));
    end
  endtask  // Automatic

  // FIFO word format
  always @(posedge hclk) begin
    if (dut.host_rst_n === 1'b0) begin
      parser_reset = 1'b1;
      parser_word  = 0;
      parser_due   = 1'b0;
      parser_due_q = 1'b0;
    end else if (parser_reset) begin
      check_parser("fields_valid", 112'(fields_valid), 112'(parser_due_q));
      if (parser_due_q) check_fields();
      parser_due_q  = parser_due;
      parser_due    = 1'b0;
      exp_fields[1] = exp_fields[0];
      exp_len[1]    = exp_len[0];
      if (dut.rx_rd_valid && dut.take_rx_word) begin
        if (parser_word == 0) begin
          check_parser("length word", 112'({dut.rx_rd_last, dut.rx_rd_data[31:11]}), 112'(0));
          check_parser("some bytes", 112'(dut.rx_rd_data != '0), 112'(1));
          exp_len[0]  = dut.rx_rd_data[10:0];
          parser_left = (int'(dut.rx_rd_data) + 3) / 4;
        end else begin
          check_parser("last word", 112'(dut.rx_rd_last), 112'(parser_left == 1));
          parser_left--;
          for (int i = 0; i < 4; i++) begin
            parser_bytes = {parser_bytes[311:0], dut.rx_rd_data[8*i+:8]};
          end
          parser_due = (parser_word == ParserWords);
          if (parser_due) exp_fields[0] = parser_bytes[111:0];
        end
        parser_word = dut.rx_rd_last ? 0 : parser_word + 1;
      end
    end
  end

  always @(posedge hclk) begin
    if (!trigger_en_q) check("pulse while off", 32'(rx_trigger === 1'b1), 32'(0));
    if (!rx_valid_q) check("pulse without frame", 32'(rx_trigger === 1'b1), 32'(0));
    if (!host_rst_q) check("pulse in reset", 32'(rx_trigger === 1'b1), 32'(0));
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

  // One clock per event
  always @(posedge clk) begin
    for (int i = 0; i < NumEvents; i++) begin
      if (events[i] === 1'b1) begin
        check("event spacing", 32'(event_age[i] >= MinEventClks), 32'(1));
        if (event_age[i] < min_event_clks) min_event_clks = event_age[i];
        event_age[i] = 0;
        event_cnt[i]++;
      end
      event_age[i]++;
    end
  end

  always @(posedge hclk) begin
    for (int i = 0; i < NumEvents; i++) if (sets[i] === 1'b1) set_cnt[i]++;
  end

  always @(posedge clk) begin
    if (tx_more) check("tx back to back", 32'(dut.tx_word_valid), 32'(1));
    tx_more <= !cut && dut.tx_word_valid && dut.tx_word_ready && !dut.tx_empty;
  end

  // Frames not yet sent
  always @(posedge hclk) begin
    if (!dut.host_rst_n) begin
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
      quiet_clks = tx_busy ? 0 : quiet_clks + 1;
      if (dut.tx_idle) check("idle with nothing owed", 32'(tx_busy), 32'(0));
      if (quiet_clks >= IdleWaitClks) check("idle in time", 32'(dut.tx_idle), 32'(1));
      if (frames_due != line_frame && dut.tx_drained) begin
        check("line busy once drained", 32'(dut.line_tx_idle_sync), 32'(0));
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

  // Idle falls first
  always @(posedge clk) begin
    if (dut.line_tx_idle) check("no word while idle", 32'(dut.tx_word_valid), 32'(0));
  end

  // Reset cuts the line
  always @(negedge rst_n, negedge hrst_n) cuts++;

  always @(posedge clk) begin
    cuts_ff   <= cuts;
    cuts_seen <= cuts_ff;
  end

  assign cut = !rst_n || cuts != cuts_seen;

  // Pair rate on pins
  always @(posedge clk) begin
    if (cut) begin
      len_queue.delete();
      line_seen = 1'b0;
      gap_clks  = 0;
    end else begin
      if (phy_tx_en) begin
        if (!line_seen) begin
          check("gap", 32'(low_clk >= gap_clks), 32'(1));
          check("frame expected", 32'(len_queue.size() != 0), 32'(1));
          frame_clk = 0;
        end
        if (frame_clk % div != 0) check("pair held", 32'(phy_txd), 32'(pair_seen));
        if (auto_read) line_checks++;
        pair_seen = phy_txd;
        frame_clk++;
        low_clk = 0;
      end else begin
        check("idle pins", 32'(phy_txd), 32'(0));
        if (line_seen) begin
          exp_bytes = line_bytes(len_queue.pop_front()) + LineExtraBytes;
          check("frame clocks", 32'(frame_clk), 32'(exp_bytes * PairsPerByte * div));
          line_frame++;
          gap_clks = GapPairs * div;
        end
        low_clk++;
      end
      line_seen = phy_tx_en;
    end
  end

  // Outputs move after posedge
  always @(posedge clk) #4 pins_mid = {phy_tx_en, phy_txd};
  always @(posedge hclk) begin
    #(HCLK_HALF) {mid_at, rdata_mid} = {$time, rdata};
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

`default_nettype wire
