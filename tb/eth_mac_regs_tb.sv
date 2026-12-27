`default_nettype none

module eth_mac_regs_tb ();

  localparam int NumOps = 20000;
  localparam int OpChecks = 7;
  localparam int DirectedChecks = 2111;
  localparam int NumMixed = 20000;
  localparam int NumRegs = 8;
  localparam int BusChecks = 6;
  localparam int AliasSteps = 7;
  localparam int ResetSteps = 4;
  localparam int EdgeChecks = 8;
  localparam int AliasChecks = NumRegs * 32 * AliasSteps * BusChecks;
  localparam int MixedChecks = (NumMixed + ResetSteps) * BusChecks;
  localparam int MinChecks =
      NumOps * OpChecks + DirectedChecks + AliasChecks + MixedChecks + EdgeChecks;
  localparam int NumReads = 16;
  localparam int HoldClks = 4;

  localparam logic [31:0] StatusAddr = 32'h04;
  localparam logic [31:0] FlagsAddr = 32'h08;
  localparam logic [31:0] ClearAddr = 32'h10;
  localparam logic [31:0] TxLenAddr = 32'h14;
  localparam logic [31:0] TxDataAddr = 32'h18;
  localparam logic [31:0] RxDataAddr = 32'h1C;
  localparam logic [31:0] LaterAddr = 32'h0C;
  localparam logic [31:0] RxSkipAddr = 32'h20;
  localparam logic [31:0] PastAddr = 32'h24;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;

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
  logic rx_enable;
  logic rx_trigger_enable;
  logic tx_fits;
  logic tx_idle;
  logic rx_avail;
  logic rx_mid_frame;
  logic [31:0] rx_data;
  logic set_tx_err;
  logic set_tx_ovf;
  logic write_tx_len;
  logic write_tx_data;
  logic read_rx_data;
  logic skip_rx_frame;

  logic [3:0] model;
  logic [3:0] ref_ctrl;
  logic [1:0] ref_flags;

  always #5 hclk = ~hclk;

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
      .rx_enable(rx_enable),
      .rx_trigger_enable(rx_trigger_enable),
      .tx_fits(tx_fits),
      .tx_idle(tx_idle),
      .rx_avail(rx_avail),
      .rx_mid_frame(rx_mid_frame),
      .rx_data(rx_data),
      .set_tx_err(set_tx_err),
      .set_tx_ovf(set_tx_ovf),
      .write_tx_len(write_tx_len),
      .write_tx_data(write_tx_data),
      .read_rx_data(read_rx_data),
      .skip_rx_frame(skip_rx_frame)
  );

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic do_verdict();
    if (checks < MinChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, MinChecks);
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
    rx_avail = 1'b0;
    rx_mid_frame = 1'b0;
    rx_data = '0;
    set_tx_err = 1'b0;
    set_tx_ovf = 1'b0;
    model = '0;
    repeat (3) @(posedge hclk);
    #1 hrst_n = 1'b1;
  endtask  // Automatic

  task automatic bus_op();
    logic is_write = 1'($urandom);
    logic is_read = !is_write && (2'($urandom) != 2'b00);
    #1 wen = is_write;
    ren = is_read;
    addr = (2'($urandom) == 2'b00) ? 32'($urandom) & 32'hFC : '0;
    wdata = $urandom;
    strobe = 4'($urandom);
    #1;
    check("rdata", rdata, (ren && addr == '0) ? 32'(model) : 32'(0));
    check("error", 32'(error), 32'(0));
    check("stall", 32'(request_stall), 32'(0));
    @(posedge hclk);
    if (wen && addr == '0 && strobe[0]) model = wdata[3:0];
    #1;
    check("speed_100", 32'(speed_100), 32'(model[0]));
    check("loopback", 32'(loopback), 32'(model[1]));
    check("rx_enable", 32'(rx_enable), 32'(model[2]));
    check("rx_trigger_enable", 32'(rx_trigger_enable), 32'(model[3]));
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

  task automatic check_read(input string name, input logic [31:0] a, input logic [31:0] exp);
    drive_bus(1'b0, 1'b1, a, '0, '0);
    @(posedge hclk);
    check(name, rdata, exp);
  endtask  // Automatic

  task automatic pulse_flags(input logic [1:0] flags);
    bus_idle();
    {set_tx_ovf, set_tx_err} = flags;
    bus_idle();
    {set_tx_ovf, set_tx_err} = 2'b00;
  endtask  // Automatic

  task automatic test_status();
    for (int i = 0; i < 8; i++) begin
      bus_idle();
      {tx_idle, rx_avail, tx_fits} = 3'(i);
      check_read("status", StatusAddr, 32'(i));
      bus_write(StatusAddr, ~32'(i), '1);
      check_read("status after write", StatusAddr, 32'(i));
    end
    bus_idle();
    {tx_idle, rx_avail, tx_fits} = 3'b000;
  endtask  // Automatic

  task automatic test_flags();
    for (int i = 0; i < 2; i++) begin
      logic [1:0] mine = 2'(1 << i);
      logic [1:0] other = ~mine;
      pulse_flags(mine);
      check_read("flag set", FlagsAddr, 32'(mine));
      bus_idle();
      repeat (HoldClks) @(posedge hclk);
      check_read("flag held", FlagsAddr, 32'(mine));
      bus_write(ClearAddr, ~32'(mine), '1);
      check_read("flag kept", FlagsAddr, 32'(mine));
      pulse_flags(other);
      check_read("both flags set", FlagsAddr, 32'(3));
      bus_write(ClearAddr, 32'(mine), '1);
      check_read("flag cleared", FlagsAddr, 32'(other));
      bus_write(ClearAddr, 32'(other), 4'b0001);
      check_read("both flags cleared", FlagsAddr, 32'(0));
    end
    bus_idle();
  endtask  // Automatic

  task automatic test_clear_strobe();
    pulse_flags(2'b11);
    for (int i = 0; i < 16; i += 2) begin
      bus_write(ClearAddr, '1, 4'(i));
      check_read("clear without strobe", FlagsAddr, 32'(3));
    end
    bus_write(ClearAddr, '1, '1);
    bus_idle();
  endtask  // Automatic

  // Set beats clear
  task automatic test_set_and_clear();
    for (int i = 1; i < 4; i++) begin
      for (int j = 0; j < 2; j++) begin
        if (j == 1) pulse_flags(2'b11);
        drive_bus(1'b1, 1'b0, ClearAddr, '1, '1);
        {set_tx_ovf, set_tx_err} = 2'(i);
        bus_idle();
        {set_tx_ovf, set_tx_err} = 2'b00;
        check_read("set with clear", FlagsAddr, 32'(i));
        bus_write(ClearAddr, '1, '1);
      end
    end
    bus_idle();
  endtask  // Automatic

  task automatic test_flags_write();
    for (int i = 0; i < 4; i++) begin
      pulse_flags(2'(i));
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
    bus_idle();
  endtask  // Automatic

  task automatic test_zero_reads();
    logic [31:0] addrs[6] = '{ClearAddr, TxLenAddr, TxDataAddr, RxSkipAddr, LaterAddr, PastAddr};
    pulse_flags(2'b11);
    {tx_idle, rx_avail, tx_fits} = 3'b111;
    rx_data = '1;
    for (int i = 0; i < 6; i++) begin
      check_read("zero read", addrs[i], 32'(0));
      bus_write(addrs[i], '1, '1);
      check_read("zero read after write", addrs[i], 32'(0));
    end
    bus_write(ClearAddr, '1, '1);
    bus_idle();
    {tx_idle, rx_avail, tx_fits} = 3'b000;
    rx_data = '0;
  endtask  // Automatic

  task automatic test_rx_data();
    for (int i = 0; i < NumReads; i++) begin
      bus_idle();
      rx_data  = $urandom | 32'(1);
      rx_avail = 1'b1;
      check_read("rx_data", RxDataAddr, rx_data);
      check("read_rx_data", 32'(read_rx_data), 32'(1));
      bus_write(RxDataAddr, '1, '1);
      check("read_rx_data on write", 32'(read_rx_data), 32'(0));
      check_read("rx_data after write", RxDataAddr, rx_data);
      check_read("status with rx_data", StatusAddr, 32'(2));
      check("read_rx_data elsewhere", 32'(read_rx_data), 32'(0));
      bus_idle();
      rx_avail = 1'b0;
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
          rx_mid_frame = 1'(v);
          rx_avail = !rx_mid_frame;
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
    rx_mid_frame = 1'b0;
    rx_avail = 1'b0;
  endtask  // Automatic

  function automatic logic [31:0] ref_rdata();
    logic [31:0] value = '0;
    if (ren) begin
      case (addr)
        32'h00: value[3:0] = ref_ctrl;
        StatusAddr: value[2:0] = {tx_idle, rx_avail, tx_fits};
        FlagsAddr: value[1:0] = ref_flags;
        RxDataAddr: if (rx_avail) value = rx_data;
        default: value = '0;
      endcase
    end
    return value;
  endfunction  // Automatic

  task automatic ref_clock();
    logic [1:0] set = {set_tx_ovf, set_tx_err};
    logic low_write = wen && strobe[0];
    for (int i = 0; i < 2; i++) begin
      if (!hrst_n) ref_flags[i] = 1'b0;
      else if (set[i]) ref_flags[i] = 1'b1;
      else if (low_write && addr == ClearAddr && wdata[i]) ref_flags[i] = 1'b0;
    end
    if (!hrst_n) ref_ctrl = '0;
    else if (low_write && addr == 32'h00) ref_ctrl = wdata[3:0];
  endtask  // Automatic

  task automatic check_bus();
    check("bus rdata", rdata, ref_rdata());
    check("bus write_tx_len", 32'(write_tx_len),
          32'(wen && addr == TxLenAddr && strobe == 4'hF));
    check("bus write_tx_data", 32'(write_tx_data),
          32'(wen && addr == TxDataAddr && strobe == 4'hF));
    check("bus read_rx_data", 32'(read_rx_data), 32'(ren && addr == RxDataAddr && rx_avail));
    check("bus skip_rx_frame", 32'(skip_rx_frame),
          32'(wen && addr == RxSkipAddr && strobe[0] && rx_mid_frame));
    check("bus control", 32'({rx_trigger_enable, rx_enable, loopback, speed_100}), 32'(ref_ctrl));
  endtask  // Automatic

  task automatic bus_step(input logic is_write, input logic is_read, input logic [31:0] a,
                          input logic [31:0] d, input logic [3:0] s, input logic [1:0] flags,
                          input logic [2:0] status);
    drive_bus(is_write, is_read, a, d, s);
    {set_tx_ovf, set_tx_err} = flags;
    {tx_idle, rx_avail, tx_fits} = status;
    rx_data = $urandom;
    @(posedge hclk);
    if (hrst_n) check_bus();
    ref_clock();
  endtask  // Automatic

  // Reset beats set
  task automatic reset_step();
    @(negedge hclk);
    hrst_n = 1'b0;
    bus_step(1'b1, 1'b0, 32'h00, '1, '1, 2'b11, 3'b111);
    bus_idle();
    hrst_n = 1'b1;
    {set_tx_ovf, set_tx_err} = 2'b00;
  endtask  // Automatic

  task automatic test_flags_reset();
    reset_step();
    bus_step(1'b1, 1'b0, 32'h00, '1, '1, 2'b11, 3'b000);
    bus_step(1'b0, 1'b1, FlagsAddr, '0, '0, 2'b00, 3'b000);
    reset_step();
    bus_step(1'b0, 1'b1, FlagsAddr, '0, '0, 2'b00, 3'b000);
    bus_step(1'b0, 1'b1, 32'h00, '0, '0, 2'b00, 3'b000);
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
        RxSkipAddr
    };
    rx_mid_frame = 1'b1;
    for (int i = 0; i < NumRegs; i++) begin
      for (int b = 0; b < 32; b++) begin
        logic [31:0] near = addrs[i] ^ (32'(1) << b);
        bus_step(1'b1, 1'b0, 32'h00, '0, '1, 2'b11, 3'b111);
        bus_step(1'b1, 1'b0, near, '1, '1, 2'b00, 3'b111);
        bus_step(1'b0, 1'b1, FlagsAddr, '1, '1, 2'b00, 3'b111);
        bus_step(1'b0, 1'b1, 32'h00, '1, '1, 2'b00, 3'b111);
        bus_step(1'b1, 1'b0, 32'h00, '1, '1, 2'b11, 3'b111);
        bus_step(1'b0, 1'b1, near, '1, '1, 2'b00, 3'b111);
        bus_step(1'b0, 1'b0, near, '1, '1, 2'b00, 3'b111);
      end
    end
  endtask  // Automatic

  task automatic test_mixed();
    for (int i = 0; i < NumMixed; i++) begin
      logic is_write = 1'($urandom);
      logic is_read = !is_write && (2'($urandom) != 2'b00);
      logic [31:0] a = 32'($urandom_range(NumRegs)) << 2;
      logic [3:0] s = 1'($urandom) ? 4'hF : 4'($urandom);
      logic [1:0] flags = (2'($urandom) == 2'b00) ? 2'($urandom) : 2'b00;
      if (2'($urandom) == 2'b00) a ^= 32'(1) << 5'($urandom);
      if (8'($urandom) == 8'd0) reset_step();
      rx_mid_frame = 1'($urandom);
      bus_step(is_write, is_read, a, $urandom, s, flags, 3'($urandom));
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
      {set_tx_ovf, set_tx_err} <= 2'b11;
      @(negedge hclk);
      wen <= 1'b0;
      {set_tx_ovf, set_tx_err} <= 2'b00;
      @(posedge hclk);
      check("control between edges",
            32'({rx_trigger_enable, rx_enable, loopback, speed_100}), 32'(0));
      check_read("flags between edges", FlagsAddr, 32'(0));
    end
    bus_idle();
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, eth_mac_regs_tb);
    do_reset();
    check("reset", 32'({rx_trigger_enable, rx_enable, loopback, speed_100}), 32'(0));
    for (int i = 0; i < NumOps; i++) begin
      bus_op();
      if (12'($urandom) == 12'd0) do_reset();
    end
    do_reset();
    test_status();
    test_flags();
    test_clear_strobe();
    test_set_and_clear();
    test_flags_write();
    test_tx_outputs();
    test_zero_reads();
    test_rx_data();
    test_rx_skip();
    test_clock_edge();
    test_flags_reset();
    test_alias();
    test_mixed();
    do_verdict();
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

endmodule

`default_nettype wire
