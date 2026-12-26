`default_nettype none

module eth_mac_tb ();

  localparam int NumFrames = 36;
  localparam int NumWords = 3635;
  localparam int NumOut = 2890;
  localparam int WireNumOut = 2024;
  localparam int TimeoutClks = 2_000_000;

  int checks;
  int errors;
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

  task automatic do_verdict();
    checks = loop_bench.checks + wire_bench.checks;
    errors = loop_bench.errors + wire_bench.errors;
    if (checks < NumOut + WireNumOut) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, NumOut + WireNumOut);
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
    wait (loop_bench.done && wire_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge loop_bench.clk);
    $fatal(1, "TB TIMEOUT: %0d and %0d of %0d outputs", loop_bench.mon_out, wire_bench.mon_out,
           NumOut);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (loop_bench.errors + wire_bench.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", loop_bench.errors + wire_bench.errors);
    end
  end

endmodule

module eth_mac_bench #(
    parameter logic LOOPBACK = 1'b1,
    parameter int FIFO_DEPTH = 2048,
    parameter int NUM_FRAMES = 1,
    parameter int NUM_WORDS = 1,
    parameter int NUM_OUT = 1,
    parameter string EXPECT_FILE = "tb/eth_mac_expect.hex"
) ();

  int checks = 0;
  int errors = 0;

  localparam int SettleClks = 400;
  localparam int LongPauseClks = 2000;

  localparam logic [31:0] CtrlAddr = 32'h00;
  localparam logic [31:0] StatusAddr = 32'h04;
  localparam logic [31:0] FlagsAddr = 32'h08;
  localparam logic [31:0] TxLenAddr = 32'h14;
  localparam logic [31:0] TxDataAddr = 32'h18;
  localparam logic [31:0] RxDataAddr = 32'h1C;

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
  logic bus_busy = 1'b0;
  logic phy_tx_en;
  logic [1:0] phy_txd;
  logic phy_crs_dv;
  logic [1:0] phy_rxd;

  logic [31:0] word_mem[NUM_WORDS];
  logic [71:0] frame_mem[NUM_FRAMES];
  logic [35:0] expect_mem[NUM_OUT];
  int word_offset[NUM_FRAMES];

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

  always #5 clk = ~clk;
  always #7 hclk = ~hclk;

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
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd),
      .phy_crs_dv(phy_crs_dv),
      .phy_rxd(phy_rxd)
  );

  assign flip_now = !LOOPBACK && phy_tx_en && pin_frame < NUM_FRAMES &&
      frame_mem[pin_frame][31:16] != '0 && pin_pair == int'(frame_mem[pin_frame][31:16]);
  assign phy_crs_dv = LOOPBACK ? 1'b0 : phy_tx_en;
  assign phy_rxd = LOOPBACK ? 2'b00 : phy_txd ^ {1'b0, flip_now};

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
    @(posedge hclk);
    #1 ren = 1'b0;
    bus_busy = 1'b0;
  endtask  // Automatic

  task automatic write_ctrl();
    logic [31:0] data;
    write_reg(CtrlAddr, 32'({LOOPBACK, speed_100}));
    read_reg(CtrlAddr, data);
    check("ctrl readback", data, 32'({LOOPBACK, speed_100}));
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
    read_reg(FlagsAddr, data);
    check("flags", data, 32'(0));
    read_reg(StatusAddr, data);
    check("status", data, 32'(1));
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

  initial begin
    $readmemh("tb/eth_mac_words.hex", word_mem);
    $readmemh("tb/eth_mac_frames.hex", frame_mem);
    $readmemh(EXPECT_FILE, expect_mem);
    word_offset[0] = 0;
    for (int f = 1; f < NUM_FRAMES; f++) begin
      word_offset[f] = word_offset[f-1] + int'(frame_mem[f-1][15:0]);
    end
    do_reset();
    write_ctrl();

    for (int f = 0; f < NUM_FRAMES; f++) send_frame(f);

    wait (pin_frame == NUM_FRAMES);
    wait (mon_out == NUM_OUT);
    repeat (SettleClks) @(posedge clk);
    check("outputs", 32'(mon_out), 32'(NUM_OUT));
    check_idle();
    done = 1'b1;
  end

  initial begin
    wait (hrst_n === 1'b0);
    wait (hrst_n === 1'b1);
    forever read_frame();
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
    if (rx_more) check("rx back to back", 32'(dut.rx_avail), 32'(1));
    rx_more <= dut.read_rx_data && !dut.rx_empty;
  end

  always @(posedge clk) begin
    if (tx_more) check("tx back to back", 32'(dut.tx_word_valid), 32'(1));
    tx_more <= dut.tx_word_valid && dut.tx_word_ready && !dut.tx_empty;
  end

endmodule

`default_nettype wire
