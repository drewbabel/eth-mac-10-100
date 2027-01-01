`default_nettype none

module eth_mac_regs_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int NumOps = 20000;
  localparam int OpChecks = 14;
  localparam int HeldChecks = 203;
  localparam int DirectedChecks = 2111 + HeldChecks;
  localparam int NumMixed = 20000;
  localparam int NumRegs = 12;
  localparam int BusChecks = 11;
  localparam int AliasSteps = 7;
  localparam int ResetSteps = 4;
  localparam int EdgeChecks = 8;
  localparam int WrapChecks = 33 * (6 * BusChecks + 2);
  localparam int AliasChecks = NumRegs * 32 * AliasSteps * BusChecks;
  localparam int MixedChecks = (NumMixed + ResetSteps) * BusChecks;
  localparam int WindowClks = 5;
  localparam int NumOrders = 4 ** WindowClks;  // Four accesses each clock
  localparam int NumPatterns = 3;
  localparam int WindowSteps = 1 + WindowClks + 2;
  localparam int NumWindows = 2 * 6 * NumPatterns * NumOrders;
  localparam int WindowChecks = NumWindows * WindowSteps * BusChecks;
  localparam int MinChecks =
      NumOps * OpChecks + DirectedChecks + AliasChecks + MixedChecks + EdgeChecks + WindowChecks +
      WrapChecks;
  localparam int NumReads = 16;
  localparam int HoldClks = 4;
  localparam int BlockBytes = 52;  // Whole registers

  localparam logic [31:0] StatusAddr = 32'h04;
  localparam logic [31:0] FlagsAddr = 32'h08;
  localparam logic [31:0] ClearAddr = 32'h10;
  localparam logic [31:0] TxLenAddr = 32'h14;
  localparam logic [31:0] TxDataAddr = 32'h18;
  localparam logic [31:0] RxDataAddr = 32'h1C;
  localparam logic [31:0] LaterAddr = 32'h0C;
  localparam logic [31:0] RxSkipAddr = 32'h20;
  localparam logic [31:0] RxFullCntAddr = 32'h24;
  localparam logic [31:0] RxBadCntAddr = 32'h28;
  localparam logic [31:0] StationLowAddr = 32'h2C;
  localparam logic [31:0] StationHighAddr = 32'h30;
  localparam logic [31:0] PastAddr = 32'h34;

  localparam int CtrlBits = 7;
  localparam int ResetBit = 6;

  localparam int FlagBits = 6;
  localparam int RxDoneBit = 2;
  localparam int TxDoneBit = 3;
  localparam int RxFullBit = 4;
  localparam int RxBadBit = 5;
  localparam int NumEvents = 1500;
  localparam logic [FlagBits-1:0] AllFlags = '1;
  localparam logic [FlagBits-1:0] LostFlags = 6'b110011;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;
  int rule_errors;
  logic addr_off = 1'b0;

  logic hclk = 0;
  logic hrst_n;
  logic wen;
  logic ren;
  logic [31:0] addr;
  logic [31:0] wdata;
  logic [3:0] strobe;
  logic [31:0] rdata;
  logic error;
  logic request_stall;
  logic speed_100;
  logic loopback;
  logic rx_en;
  logic rx_trigger_en;
  logic all_multicast;
  logic promiscuous;
  logic reset;
  logic [47:0] station_addr;
  logic [CtrlBits-1:0] ctrl;
  logic tx_fits;
  logic tx_idle;
  logic rx_valid;
  logic rx_skipping;
  logic rx_in_frame;
  logic [31:0] rx_data;
  logic [FlagBits-1:0] set_flags;
  logic irq_rx_done;
  logic irq_tx_done;
  logic irq_drop;
  logic write_tx_len;
  logic write_tx_data;
  logic read_rx_data;
  logic skip_rx_frame;

  logic [CtrlBits-1:0] model;
  logic [47:0] model_station;
  logic [CtrlBits-1:0] ref_ctrl;
  logic [47:0] ref_station;
  logic [FlagBits-1:0] ref_flags;
  logic [31:0] ref_full_cnt;
  logic [31:0] ref_bad_cnt;
  logic [31:0] count_end;

  always #5 hclk = ~hclk;

  assign ctrl = {
    reset, promiscuous, all_multicast, rx_trigger_en, rx_en, loopback, speed_100
  };

  eth_mac_regs dut (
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
      .speed_100(speed_100),
      .loopback(loopback),
      .rx_en(rx_en),
      .rx_trigger_en(rx_trigger_en),
      .all_multicast(all_multicast),
      .promiscuous(promiscuous),
      .reset(reset),
      .station_addr(station_addr),
      .tx_fits(tx_fits),
      .tx_idle(tx_idle),
      .rx_valid(rx_valid),
      .rx_skipping(rx_skipping),
      .rx_in_frame(rx_in_frame),
      .rx_data(rx_data),
      .set_tx_err(set_flags[0]),
      .set_tx_ovf(set_flags[1]),
      .set_rx_done(set_flags[RxDoneBit]),
      .set_tx_done(set_flags[TxDoneBit]),
      .set_rx_full(set_flags[RxFullBit]),
      .set_rx_bad(set_flags[RxBadBit]),
      .irq_rx_done(irq_rx_done),
      .irq_tx_done(irq_tx_done),
      .irq_drop(irq_drop),
      .write_tx_len(write_tx_len),
      .write_tx_data(write_tx_data),
      .read_rx_data(read_rx_data),
      .skip_rx_frame(skip_rx_frame)
  );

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
      .any_lanes(1'b0),
      .addr_off(addr_off)
  );

  assign rule_errors = u_bus_rules.mac_errors + u_bus_rules.bench_errors;

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic do_verdict();
    errors += rule_errors;
    if (checks < MinChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, MinChecks);
    end else if (u_bus_rules.writes < NumOps || u_bus_rules.reads < NumOps / 2) begin
      $fatal(1, "TB UNDER-RAN: rules saw %0d writes and %0d reads", u_bus_rules.writes,
             u_bus_rules.reads);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic do_reset();
    hrst_n = 1'b0;
    wen = 1'b0;
    ren = 1'b0;
    addr = '0;
    wdata = '0;
    strobe = '0;
    tx_fits = 1'b0;
    tx_idle = 1'b0;
    rx_valid = 1'b0;
    rx_skipping = 1'b0;
    rx_in_frame = 1'b0;
    rx_data = '0;
    set_flags = '0;
    model = '0;
    model_station = '0;
    repeat (3) @(posedge hclk);
    #1 hrst_n = 1'b1;
  endtask  // Automatic

  function automatic logic [31:0] model_rdata();
    model_rdata = '0;
    if (ren) begin
      case (addr)
        32'h00: model_rdata = 32'(model);
        StationLowAddr: model_rdata = model_station[31:0];
        StationHighAddr: model_rdata = 32'(model_station[47:32]);
        default: model_rdata = '0;
      endcase
    end
  endfunction  // Automatic

  task automatic bus_op();
    logic is_write = 1'($urandom);
    logic is_read = !is_write && (2'($urandom) != 2'b00);
    #1 wen = is_write;
    ren = is_read;
    addr = (2'($urandom) == 2'b00) ? 32'($urandom) & 32'hFC : '0;
    wdata = $urandom;
    strobe = 1'($urandom) ? 4'hF : 4'($urandom);
    #1;
    check("rdata", rdata, model_rdata());
    check("error", 32'(error), 32'(0));
    check("stall", 32'(request_stall), 32'(0));
    @(posedge hclk);
    check("station low held", station_addr[31:0], model_station[31:0]);
    check("station high held", 32'(station_addr[47:32]), 32'(model_station[47:32]));
    if (wen && addr == '0 && strobe[0]) model = wdata[CtrlBits-1:0];
    if (wen && addr == StationLowAddr && strobe == 4'hF) model_station[31:0] = wdata;
    if (wen && addr == StationHighAddr && strobe == 4'hF) model_station[47:32] = wdata[15:0];
    #1;
    check("speed_100", 32'(speed_100), 32'(model[0]));
    check("loopback", 32'(loopback), 32'(model[1]));
    check("rx_en", 32'(rx_en), 32'(model[2]));
    check("rx_trigger_en", 32'(rx_trigger_en), 32'(model[3]));
    check("all_multicast", 32'(all_multicast), 32'(model[4]));
    check("promiscuous", 32'(promiscuous), 32'(model[5]));
    check("reset held", 32'(reset), 32'(model[ResetBit]));
    check("station low", station_addr[31:0], model_station[31:0]);
    check("station high", 32'(station_addr[47:32]), 32'(model_station[47:32]));
  endtask  // Automatic

  task automatic drive_bus(input logic is_write, input logic is_read, input logic [31:0] a,
                           input logic [31:0] d, input logic [3:0] s);
    @(negedge hclk);
    wen = is_write;
    ren = is_read;
    addr = a;
    wdata = d;
    strobe = s;
  endtask  // Automatic

  task automatic bus_idle();
    drive_bus(1'b0, 1'b0, '0, '0, '0);
  endtask  // Automatic

  task automatic bus_write(input logic [31:0] a, input logic [31:0] d, input logic [3:0] s);
    drive_bus(1'b1, 1'b0, a, d, s);
    @(posedge hclk);
  endtask  // Automatic

  task automatic check_irqs(input logic [FlagBits-1:0] flags);
    check("irq_rx_done", 32'(irq_rx_done), 32'(flags[RxDoneBit]));
    check("irq_tx_done", 32'(irq_tx_done), 32'(flags[TxDoneBit]));
    check("irq_drop", 32'(irq_drop), 32'((flags & LostFlags) != '0));
  endtask  // Automatic

  task automatic check_read(input string name, input logic [31:0] a, input logic [31:0] exp);
    drive_bus(1'b0, 1'b1, a, '0, '0);
    @(posedge hclk);
    check(name, rdata, exp);
    if (a == FlagsAddr) check_irqs(FlagBits'(exp));
  endtask  // Automatic

  task automatic pulse_flags(input logic [FlagBits-1:0] flags);
    bus_idle();
    set_flags = flags;
    bus_idle();
    set_flags = '0;
  endtask  // Automatic

  task automatic test_status();
    for (int i = 0; i < 16; i++) begin
      bus_idle();
      {rx_skipping, tx_idle, rx_valid, tx_fits} = 4'(i);
      check_read("status", StatusAddr, 32'(i));
      bus_write(StatusAddr, ~32'(i), '1);
      check_read("status after write", StatusAddr, 32'(i));
    end
    bus_idle();
    {rx_skipping, tx_idle, rx_valid, tx_fits} = 4'b0000;
  endtask  // Automatic

  task automatic test_flags();
    for (int i = 0; i < FlagBits; i++) begin
      logic [FlagBits-1:0] mine = FlagBits'(1 << i);
      logic [FlagBits-1:0] other = ~mine;
      pulse_flags(mine);
      check_read("flag set", FlagsAddr, 32'(mine));
      bus_idle();
      repeat (HoldClks) @(posedge hclk);
      check_read("flag held", FlagsAddr, 32'(mine));
      bus_write(ClearAddr, ~32'(mine), '1);
      check_read("flag kept", FlagsAddr, 32'(mine));
      pulse_flags(other);
      check_read("all flags set", FlagsAddr, 32'(AllFlags));
      bus_write(ClearAddr, 32'(mine), '1);
      check_read("flag cleared", FlagsAddr, 32'(other));
      bus_write(ClearAddr, 32'(other), 4'b0001);
      check_read("all flags cleared", FlagsAddr, 32'(0));
    end
    bus_idle();
  endtask  // Automatic

  task automatic test_clear_strobe();
    pulse_flags(AllFlags);
    for (int i = 0; i < 16; i += 2) begin
      bus_write(ClearAddr, '1, 4'(i));
      check_read("clear without strobe", FlagsAddr, 32'(AllFlags));
    end
    bus_write(ClearAddr, '1, '1);
    bus_idle();
  endtask  // Automatic

  // Set beats clear
  task automatic test_set_and_clear();
    for (int i = 1; i <= int'(AllFlags); i++) begin
      for (int j = 0; j < 2; j++) begin
        if (j == 1) pulse_flags(AllFlags);
        drive_bus(1'b1, 1'b0, ClearAddr, '1, '1);
        set_flags = FlagBits'(i);
        bus_idle();
        set_flags = '0;
        check_read("set with clear", FlagsAddr, 32'(i));
        bus_write(ClearAddr, '1, '1);
      end
    end
    bus_idle();
  endtask  // Automatic

  task automatic test_flags_write();
    for (int i = 0; i <= int'(AllFlags); i++) begin
      pulse_flags(FlagBits'(i));
      bus_write(FlagsAddr, '1, '1);
      check_read("flags after ones", FlagsAddr, 32'(i));
      bus_write(FlagsAddr, '0, '1);
      check_read("flags after zeros", FlagsAddr, 32'(i));
      bus_write(ClearAddr, '1, '1);
    end
    bus_idle();
  endtask  // Automatic

  task automatic test_tx_outputs();
    for (int a = 0; a <= int'(PastAddr); a += 4) begin
      for (int s = 0; s < 16; s++) begin
        logic whole = (s == 15);
        bus_write(32'(a), $urandom, 4'(s));
        check("write_tx_len", 32'(write_tx_len), 32'(32'(a) == TxLenAddr && whole));
        check("write_tx_data", 32'(write_tx_data), 32'(32'(a) == TxDataAddr && whole));
        drive_bus(1'b0, 1'b1, 32'(a), $urandom, 4'(s));
        @(posedge hclk);
        check("write_tx_len on read", 32'(write_tx_len), 32'(0));
        check("write_tx_data on read", 32'(write_tx_data), 32'(0));
        drive_bus(1'b0, 1'b0, 32'(a), $urandom, 4'(s));
        @(posedge hclk);
        check("write_tx_len idle", 32'(write_tx_len), 32'(0));
        check("write_tx_data idle", 32'(write_tx_data), 32'(0));
      end
    end
    bus_write(32'h00, '0, '1);
    bus_idle();
  endtask  // Automatic

  task automatic test_zero_reads();
    logic [31:0] addrs[6] = '{ClearAddr, TxLenAddr, TxDataAddr, RxSkipAddr, LaterAddr, PastAddr};
    pulse_flags(AllFlags);
    {rx_skipping, tx_idle, rx_valid, tx_fits} = 4'b1111;
    rx_data = '1;
    for (int i = 0; i < 6; i++) begin
      check_read("zero read", addrs[i], 32'(0));
      bus_write(addrs[i], '1, '1);
      check_read("zero read after write", addrs[i], 32'(0));
    end
    bus_write(ClearAddr, '1, '1);
    bus_idle();
    {rx_skipping, tx_idle, rx_valid, tx_fits} = 4'b0000;
    rx_data = '0;
  endtask  // Automatic

  task automatic test_rx_data();
    for (int i = 0; i < NumReads; i++) begin
      bus_idle();
      rx_data  = $urandom | 32'(1);
      rx_valid = 1'b1;
      check_read("rx_data", RxDataAddr, rx_data);
      check("read_rx_data", 32'(read_rx_data), 32'(1));
      bus_write(RxDataAddr, '1, '1);
      check("read_rx_data on write", 32'(read_rx_data), 32'(0));
      check_read("rx_data after write", RxDataAddr, rx_data);
      check_read("status with rx_data", StatusAddr, 32'(2));
      check("read_rx_data elsewhere", 32'(read_rx_data), 32'(0));
      bus_idle();
      rx_valid = 1'b0;
      check_read("rx_data with none", RxDataAddr, 32'(0));
      check("read_rx_data with none", 32'(read_rx_data), 32'(0));
    end
    bus_idle();
  endtask  // Automatic

  // Any data, low strobe
  task automatic test_rx_skip();
    for (int v = 0; v < 2; v++) begin
      for (int a = 0; a <= int'(PastAddr); a += 4) begin
        for (int s = 0; s < 16; s++) begin
          bus_idle();
          rx_in_frame = 1'(v);
          rx_valid = !rx_in_frame;
          bus_write(32'(a), $urandom, 4'(s));
          check("skip_rx_frame", 32'(skip_rx_frame), 32'(32'(a) == RxSkipAddr && s[0] && v == 1));
          drive_bus(1'b0, 1'b1, 32'(a), '1, 4'(s));
          @(posedge hclk);
          check("skip_rx_frame on read", 32'(skip_rx_frame), 32'(0));
          drive_bus(1'b0, 1'b0, 32'(a), '1, 4'(s));
          @(posedge hclk);
          check("skip_rx_frame idle", 32'(skip_rx_frame), 32'(0));
        end
      end
    end
    bus_idle();
    rx_in_frame = 1'b0;
    rx_valid = 1'b0;
  endtask  // Automatic

  // Registers keep their values
  task automatic test_held_reset();
    logic [31:0] full_cnt;
    logic [31:0] bad_cnt;
    logic [FlagBits-1:0] kept;
    for (int i = 0; i <= FlagBits; i++) begin
      kept = AllFlags >> i;
      bus_write(32'h00, '0, '1);
      pulse_flags(kept);
      bus_write(StationLowAddr, 32'(i), '1);
      drive_bus(1'b0, 1'b1, RxFullCntAddr, '0, '0);
      @(posedge hclk) full_cnt = rdata;
      drive_bus(1'b0, 1'b1, RxBadCntAddr, '0, '0);
      @(posedge hclk) bad_cnt = rdata;
      bus_write(32'h00, 32'(1) << ResetBit, 4'b1110);
      check_read("reset needs strobe", 32'h00, 32'(0));
      bus_write(32'h00, 32'(1) << ResetBit, 4'b0001);

      // Every event in reset
      bus_idle();
      {rx_skipping, tx_idle, rx_valid, tx_fits} = 4'b1111;
      rx_data = '1;
      repeat (HoldClks) pulse_flags(AllFlags);
      for (int r = 0; r < 2; r++) begin
        check_read("ctrl in reset", 32'h00, (r == 0) ? 32'(1) << ResetBit : 32'(0));
        check_read("flags in reset", FlagsAddr, 32'(kept));
        check_read("full count in reset", RxFullCntAddr, full_cnt);
        check_read("bad count in reset", RxBadCntAddr, bad_cnt);
        check_read("station in reset", StationLowAddr, 32'(i));
        check_read("status in reset", StatusAddr, (r == 0) ? 32'(0) : 32'(15));
        check_read("rx_data in reset", RxDataAddr, (r == 0) ? 32'(0) : '1);
        if (r == 0) bus_write(32'h00, 32'(0), '1);
      end

      // Clear works in reset
      bus_write(32'h00, 32'(1) << ResetBit, '1);
      bus_write(ClearAddr, 32'(1), '1);
      check_read("cleared in reset", FlagsAddr, 32'(kept) & ~32'(1));
      bus_write(ClearAddr, '1, '1);
      check_read("all cleared in reset", FlagsAddr, 32'(0));
    end
    bus_write(32'h00, '0, '1);
    bus_idle();
    {rx_skipping, tx_idle, rx_valid, tx_fits} = 4'b0000;
    rx_data = '0;
  endtask  // Automatic

  function automatic logic [31:0] ref_rdata();
    logic [31:0] value = '0;
    if (ren) begin
      case (addr)
        32'h00: value[CtrlBits-1:0] = ref_ctrl;
        StatusAddr: if (!ref_ctrl[ResetBit]) value[3:0] = {rx_skipping, tx_idle, rx_valid, tx_fits};
        FlagsAddr: begin
          value[FlagBits-1:0] = ref_flags;
          value[1] |= set_flags[1] && !ref_ctrl[ResetBit];
        end
        RxDataAddr: if (rx_valid && !ref_ctrl[ResetBit]) value = rx_data;
        RxFullCntAddr: value = ref_full_cnt;
        RxBadCntAddr: value = ref_bad_cnt;
        StationLowAddr: value = ref_station[31:0];
        StationHighAddr: value[15:0] = ref_station[47:32];
        default: value = '0;
      endcase
    end
    return value;
  endfunction  // Automatic

  task automatic ref_clock();
    logic low_write = wen && strobe[0];
    for (int i = 0; i < FlagBits; i++) begin
      if (!hrst_n) ref_flags[i] = 1'b0;
      else if (set_flags[i] && !ref_ctrl[ResetBit]) ref_flags[i] = 1'b1;
      else if (low_write && addr == ClearAddr && wdata[i]) ref_flags[i] = 1'b0;
    end
    if (!hrst_n) begin
      ref_full_cnt = '0;
      ref_bad_cnt  = '0;
    end else if (!ref_ctrl[ResetBit]) begin
      if (set_flags[RxFullBit]) ref_full_cnt++;
      if (set_flags[RxBadBit]) ref_bad_cnt++;
    end
    if (!hrst_n) ref_ctrl = '0;
    else if (low_write && addr == 32'h00) ref_ctrl = wdata[CtrlBits-1:0];
    if (!hrst_n) ref_station = '0;
    else if (wen && strobe == 4'hF && addr == StationLowAddr) ref_station[31:0] = wdata;
    else if (wen && strobe == 4'hF && addr == StationHighAddr) ref_station[47:32] = wdata[15:0];
  endtask  // Automatic

  task automatic check_bus();
    check("bus rdata", rdata, ref_rdata());
    check("bus write_tx_len", 32'(write_tx_len),
          32'(wen && addr == TxLenAddr && strobe == 4'hF));
    check("bus write_tx_data", 32'(write_tx_data),
          32'(wen && addr == TxDataAddr && strobe == 4'hF));
    check("bus read_rx_data", 32'(read_rx_data), 32'(ren && addr == RxDataAddr && rx_valid));
    check("bus skip_rx_frame", 32'(skip_rx_frame),
          32'(wen && addr == RxSkipAddr && strobe[0] && rx_in_frame));
    check("bus control", 32'(ctrl), 32'(ref_ctrl));
    check("bus station low", station_addr[31:0], ref_station[31:0]);
    check("bus station high", 32'(station_addr[47:32]), 32'(ref_station[47:32]));
    check_irqs(ref_flags);
  endtask  // Automatic

  task automatic bus_step(input logic is_write, input logic is_read, input logic [31:0] a,
                          input logic [31:0] d, input logic [3:0] s,
                          input logic [FlagBits-1:0] flags, input logic [3:0] status);
    drive_bus(is_write, is_read, a, d, s);
    set_flags = flags;
    {rx_skipping, tx_idle, rx_valid, tx_fits} = status;
    rx_data = $urandom;
    @(posedge hclk);
    if (hrst_n) check_bus();
    ref_clock();
  endtask  // Automatic

  // Reset beats set
  task automatic reset_step();
    @(negedge hclk);
    hrst_n = 1'b0;
    bus_step(1'b1, 1'b0, 32'h00, '1, '1, AllFlags, 4'b1111);
    bus_idle();
    hrst_n = 1'b1;
    set_flags = '0;
  endtask  // Automatic

  task automatic read_all();
    for (int a = 0; a <= int'(PastAddr); a += 4) begin
      bus_step(1'b0, 1'b1, 32'(a), '0, '0, '0, 4'b0000);
    end
  endtask  // Automatic

  task automatic test_flags_reset();
    reset_step();
    bus_step(1'b1, 1'b0, 32'h00, '1, '1, AllFlags, 4'b0000);
    read_all();
    reset_step();
    read_all();
  endtask  // Automatic

  // Any access around event
  task automatic test_windows();
    logic [WindowClks-1:0] event_clks[NumPatterns] = '{5'b00100, 5'b01100, 5'b10100};
    logic [FlagBits-1:0] mine;
    logic [FlagBits-1:0] flags;
    logic [31:0] cnt_addr;
    reset_step();
    for (int w = 0; w < NumWindows; w++) begin
      logic [2*WindowClks-1:0] order = (2 * WindowClks)'(w);
      int which = w / NumOrders;
      mine = FlagBits'(1) << (which / 2 % FlagBits);
      cnt_addr = mine[RxFullBit] ? RxFullCntAddr : RxBadCntAddr;
      bus_step(1'b1, 1'b0, ClearAddr, '1, '1, which[0] ? mine : '0, 4'b0000);
      for (int c = 0; c < WindowClks; c++) begin
        flags = event_clks[which/(2*FlagBits)][c] ? mine : '0;
        case (order[2*c+:2])
          2'd0: bus_step(1'b0, 1'b0, ClearAddr, '1, '1, flags, 4'b0000);
          2'd1: bus_step(1'b1, 1'b0, ClearAddr, 32'(mine), '1, flags, 4'b0000);
          2'd2: bus_step(1'b1, 1'b0, ClearAddr, ~32'(mine), '1, flags, 4'b0000);
          default: bus_step(1'b0, 1'b1, c[0] ? cnt_addr : FlagsAddr, '1, '1, flags, 4'b0000);
        endcase
      end
      bus_step(1'b0, 1'b1, FlagsAddr, '0, '0, '0, 4'b0000);
      bus_step(1'b0, 1'b1, cnt_addr, '0, '0, '0, 4'b0000);
    end
    bus_step(1'b1, 1'b0, ClearAddr, '1, '1, '0, 4'b0000);
  endtask  // Automatic

  // Events in every clock
  task automatic test_counts();
    logic [FlagBits-1:0] flags;
    reset_step();
    for (int i = 0; i < NumEvents; i++) begin
      flags = (i < NumEvents / 3) ? AllFlags : FlagBits'($urandom);
      bus_step(1'b0, 1'b1, i[0] ? RxFullCntAddr : RxBadCntAddr, '1, '1, flags, 4'b0000);
    end
    if (ref_full_cnt == ref_bad_cnt) begin
      bus_step(1'b0, 1'b1, RxFullCntAddr, '1, '1, FlagBits'(1) << RxFullBit, 4'b0000);
    end
    check("counts differ", 32'(ref_full_cnt != ref_bad_cnt), 32'(1));

    // Writes change nothing
    bus_step(1'b1, 1'b0, RxFullCntAddr, $urandom, '1, '0, 4'b0000);
    bus_step(1'b1, 1'b0, RxBadCntAddr, $urandom, '1, '0, 4'b0000);
    bus_step(1'b1, 1'b0, ClearAddr, '1, '1, '0, 4'b0000);
    repeat (2) read_all();
    reset_step();
    read_all();
  endtask  // Automatic

  // Every bit carries
  task automatic test_count_wrap();
`ifndef VERILATOR
    reset_step();
    for (int b = 0; b <= 32; b++) begin
      count_end = 32'((33'd1 << b) - 33'd1);
      force dut.rx_full_cnt = count_end;
      force dut.rx_bad_cnt = count_end;
      release dut.rx_full_cnt;
      release dut.rx_bad_cnt;
      ref_full_cnt = count_end;
      ref_bad_cnt  = count_end;
      for (int i = 0; i < 2; i++) begin
        bus_step(1'b0, 1'b1, RxFullCntAddr, '1, '1, FlagBits'(1) << (i[0] ? RxBadBit : RxFullBit),
                 4'b0000);
        bus_step(1'b0, 1'b1, RxFullCntAddr, '1, '1, '0, 4'b0000);
        bus_step(1'b0, 1'b1, RxBadCntAddr, '1, '1, '0, 4'b0000);
      end
      check("full count carry", ref_full_cnt, count_end + 32'd1);
      check("bad count carry", ref_bad_cnt, count_end + 32'd1);
    end
`endif
  endtask  // Automatic

  // One address bit wrong
  task automatic test_alias();
    logic [31:0] addrs[NumRegs] = '{
        32'h00,
        StatusAddr,
        FlagsAddr,
        ClearAddr,
        TxLenAddr,
        TxDataAddr,
        RxDataAddr,
        RxSkipAddr,
        RxFullCntAddr,
        RxBadCntAddr,
        StationLowAddr,
        StationHighAddr
    };
    rx_in_frame = 1'b1;
    for (int i = 0; i < NumRegs; i++) begin
      for (int b = 0; b < 32; b++) begin
        logic [31:0] near = addrs[i] ^ (32'(1) << b);
        bus_step(1'b1, 1'b0, 32'h00, '0, '1, AllFlags, 4'b1111);
        bus_step(1'b1, 1'b0, near, '1, '1, '0, 4'b1111);
        bus_step(1'b0, 1'b1, FlagsAddr, '1, '1, '0, 4'b1111);
        bus_step(1'b0, 1'b1, 32'h00, '1, '1, '0, 4'b1111);
        bus_step(1'b1, 1'b0, 32'h00, '1, '1, AllFlags, 4'b1111);
        bus_step(1'b0, 1'b1, near, '1, '1, '0, 4'b1111);
        bus_step(1'b0, 1'b0, near, '1, '1, '0, 4'b1111);
      end
    end
  endtask  // Automatic

  task automatic test_mixed();
    for (int i = 0; i < NumMixed; i++) begin
      logic is_write = 1'($urandom);
      logic is_read = !is_write && (2'($urandom) != 2'b00);
      logic [31:0] a = 32'($urandom_range(int'(PastAddr) / 4)) << 2;
      logic [3:0] s = 1'($urandom) ? 4'hF : 4'($urandom);
      logic [FlagBits-1:0] flags = (2'($urandom) == 2'b00) ? FlagBits'($urandom) : '0;
      if (2'($urandom) == 2'b00) a ^= 32'(1) << 5'($urandom);
      if (8'($urandom) == 8'd0) reset_step();
      rx_in_frame = 1'($urandom);
      bus_step(is_write, is_read, a, $urandom, s, flags, 4'($urandom));
    end
  endtask  // Automatic

  // Pulse between rising edges
  task automatic test_clock_edge();
    reset_step();
    for (int i = 0; i < EdgeChecks / 2; i++) begin
      @(posedge hclk);
      wen <= 1'b1;
      addr <= 32'h00;
      wdata <= '1;
      strobe <= '1;
      set_flags <= AllFlags;
      @(negedge hclk);
      wen <= 1'b0;
      set_flags <= '0;
      @(posedge hclk);
      check("control between edges", 32'(ctrl), 32'(0));
      check_read("flags between edges", FlagsAddr, 32'(0));
      check_read("full count between edges", RxFullCntAddr, 32'(0));
      check_read("bad count between edges", RxBadCntAddr, 32'(0));
    end
    bus_idle();
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, eth_mac_regs_tb);
    do_reset();
    check("reset", 32'(ctrl), 32'(0));
    addr_off = 1'b1;
    for (int i = 0; i < NumOps; i++) begin
      bus_op();
      if (12'($urandom) == 12'd0) do_reset();
    end
    do_reset();
    addr_off = 1'b0;
    test_status();
    test_flags();
    test_clear_strobe();
    test_set_and_clear();
    test_flags_write();
    test_rx_data();
    test_held_reset();
    test_clock_edge();

    // Addresses past the block
    addr_off = 1'b1;
    test_tx_outputs();
    test_zero_reads();
    test_rx_skip();
    test_flags_reset();
    test_counts();
    test_windows();
    test_count_wrap();
    test_alias();
    test_mixed();
    do_verdict();
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors + rule_errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors + rule_errors);
    end
  end

endmodule

`default_nettype wire
