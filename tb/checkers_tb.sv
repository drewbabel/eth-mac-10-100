`default_nettype none

// Every checker rule fires
module checkers_tb ();

  localparam int MinCases = 65;
  localparam int TimeoutClks = 1_000_000;
  localparam int GapPairs = 48;
  localparam int RxGapPairs = 23;
  localparam int IdlePairs = 60;
  localparam int PairsPerByte = 4;
  localparam int TagByte = 12;
  localparam int BlockBytes = 52;
  localparam int MaxStall = 16;
  localparam int NumRxRules = 9;
  localparam int GapRule = 8;
  localparam int NibbleRule = 6;
  localparam logic [31:0] CrcPoly = 32'hEDB8_8320;  // Reflected

  int cases = 0;
  int unseen = 0;
  int errors = 0;
  int max_errors = 0;

  logic clk = 0;
  logic rst_n = 0;

  logic [7:0] div = 8'd1;
  logic tx_en = 1'b0;
  logic [1:0] txd = 2'b00;
  logic tx_long = 1'b0;
  logic tx_cut = 1'b0;
  logic crs_dv = 1'b0;
  logic [1:0] rxd = 2'b00;
  logic [NumRxRules-1:0] rx_off = '0;

  logic valid = 1'b0;
  logic ready = 1'b0;
  logic [7:0] data = '0;
  logic last = 1'b0;
  logic bad = 1'b0;
  logic pause_off = 1'b0;

  logic wen = 1'b0;
  logic ren = 1'b0;
  logic [31:0] addr = '0;
  logic [31:0] wdata = '0;
  logic [3:0] strobe = '0;
  logic [31:0] rdata = '0;
  logic error = 1'b0;
  logic request_stall = 1'b0;
  logic addr_off = 1'b0;

  always #5 clk = ~clk;

  rmii_checker #(
      .SILENT(1'b1)
  ) u_rmii (
      .clk(clk),
      .clk_en(1'b1),
      .rst_n(rst_n),
      .tx_pair_clks(div),
      .tx_en(tx_en),
      .txd(txd),
      .tx_long(tx_long),
      .tx_cut(tx_cut),
      .rx_pair_clks(div),
      .crs_dv(crs_dv),
      .rxd(rxd),
      .rx_off(rx_off)
  );

  stream_checker #(
      .WIDTH(8),
      .NO_PAUSE(1'b1),
      .SILENT(1'b1)
  ) u_stream (
      .clk(clk),
      .rst_n(rst_n),
      .valid(valid),
      .ready(ready),
      .data(data),
      .last(last),
      .bad(bad),
      .flags_zero(1'b1),
      .pause_off(pause_off)
  );

  bus_checker #(
      .MAX_STALL_CLKS(MaxStall),
      .NUM_BYTES(BlockBytes),
      .SILENT(1'b1)
  ) u_bus (
      .clk(clk),
      .rst_n(rst_n),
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

  task automatic do_verdict();
    if (cases < MinCases - unseen) begin
      $fatal(1, "TB UNDER-RAN: %0d cases, expected at least %0d", cases, MinCases);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", cases, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d cases", errors, cases);
    end
    $finish;
  endtask  // Automatic

  // First rule broken
  task automatic expect_rule(input string name);
    string got;
    repeat (3) @(posedge clk);
    #1;
    got = u_rmii.broken;
    if (got == "") got = u_stream.broken;
    if (got == "") got = u_bus.broken;
`ifdef VERILATOR
    // No X on Verilator
    if (name.substr(0, 4) == "known") begin
      unseen++;
      cases--;
      got = name;
    end
`endif
    cases++;
    if (got != name) begin
      errors++;
      $error("t=%0t case %0d mismatch: got=%s, exp=%s", $time, cases, got, name);
    end
    u_rmii.broken = "";
    u_stream.broken = "";
    u_bus.broken = "";
  endtask  // Automatic

  function automatic logic [31:0] next_crc(input logic [31:0] crc, input logic [7:0] value);
    next_crc = crc ^ 32'(value);
    repeat (8) next_crc = next_crc[0] ? (next_crc >> 1) ^ CrcPoly : next_crc >> 1;
  endfunction

  task automatic tx_pair(input logic [1:0] value);
    tx_en = 1'b1;
    txd   = value;
    repeat (int'(div)) @(posedge clk);
    #1;
  endtask  // Automatic

  task automatic tx_idle(input int pairs);
    tx_en = 1'b0;
    txd   = 2'b00;
    repeat (pairs * int'(div)) @(posedge clk);
    #1;
  endtask  // Automatic

  // Length counts the checksum
  task automatic tx_frame(input int len, input logic tag, input logic bad_crc, input int bad_pair,
                          input int extra_pairs, input int gap);
    logic [31:0] crc = '1;
    logic [7:0] value;
    for (int p = 0; p < 32; p++) begin
      tx_pair((p == 31) != (p == bad_pair) ? 2'b11 : 2'b01);
    end
    for (int i = 0; i < len; i++) begin
      value = 8'($urandom);
      if (i == TagByte) value = tag ? 8'h81 : 8'h08;
      if (i == TagByte + 1) value = 8'h00;
      if (i >= len - 4) value = 8'(~crc >> (8 * (i - len + 4))) ^ 8'(bad_crc);
      else crc = next_crc(crc, value);
      for (int p = 0; p < PairsPerByte; p++) tx_pair(value[2*p+:2]);
    end
    repeat (extra_pairs) tx_pair(2'b00);
    tx_idle(gap);
  endtask  // Automatic

  task automatic test_transmit();
    tx_idle(IdlePairs);
    for (int fast = 0; fast < 2; fast++) begin
      div = (fast == 1) ? 8'd1 : 8'd10;
      tx_frame(64, 1'b0, 1'b0, -1, 0, GapPairs);
      expect_rule("");
      tx_frame(64, 1'b0, 1'b0, -1, 0, GapPairs - 1);
      tx_frame(64, 1'b0, 1'b0, -1, 0, IdlePairs);
      expect_rule("gap");
    end
    tx_frame(1518, 1'b0, 1'b0, -1, 0, GapPairs);
    tx_frame(1522, 1'b1, 1'b0, -1, 0, GapPairs);
    expect_rule("");
    tx_frame(1519, 1'b0, 1'b0, -1, 0, IdlePairs);
    expect_rule("longest frame");
    tx_frame(1523, 1'b1, 1'b0, -1, 0, IdlePairs);
    expect_rule("longest frame");
    tx_long = 1'b1;
    tx_frame(1519, 1'b0, 1'b0, -1, 0, IdlePairs);
    expect_rule("");
    tx_long = 1'b0;
    tx_frame(63, 1'b0, 1'b0, -1, 0, IdlePairs);
    expect_rule("shortest frame");
    tx_frame(64, 1'b0, 1'b1, -1, 0, IdlePairs);
    expect_rule("checksum");
    tx_cut = 1'b1;
    tx_frame(64, 1'b0, 1'b1, -1, 0, IdlePairs);
    expect_rule("");
    tx_frame(64, 1'b0, 1'b0, -1, 0, IdlePairs);
    expect_rule("checksum");
    tx_cut = 1'b0;
    tx_frame(64, 1'b0, 1'b0, 5, 0, IdlePairs);
    expect_rule("preamble");
    tx_frame(64, 1'b0, 1'b0, 29, 0, IdlePairs);
    expect_rule("start byte");
    tx_frame(64, 1'b0, 1'b0, 31, 0, IdlePairs);
    expect_rule("start byte");
    tx_frame(64, 1'b0, 1'b0, -1, 1, IdlePairs);
    expect_rule("whole bytes");

    txd = 2'b10;
    @(posedge clk);
    #1 tx_idle(1);
    expect_rule("idle zero");
    txd = 2'bxx;
    @(posedge clk);
    #1 tx_idle(1);
    expect_rule("known pins");

    // Pair changes half way
    div = 8'd10;
    tx_en = 1'b1;
    txd = 2'b01;
    repeat (5) @(posedge clk);
    #1 txd = 2'b11;
    repeat (5) @(posedge clk);
    #1 tx_idle(IdlePairs);
    expect_rule("pair held");

    // Gap runs through reset
    div = 8'd1;
    tx_pair(2'b01);
    rst_n = 1'b0;
    tx_idle(4);
    rst_n = 1'b1;
    tx_pair(2'b01);
    tx_idle(IdlePairs);
    expect_rule("gap");
  endtask  // Automatic

  task automatic rx_pairs(input logic carrier, input logic [1:0] value, input int pairs);
    crs_dv = carrier;
    rxd = value;
    repeat (pairs * int'(div)) @(posedge clk);
    #1;
  endtask  // Automatic

  // Carrier low on first pairs
  task automatic rx_frame(input int data_pairs, input int toggles, input int gap);
    rx_pairs(1'b1, 2'b00, 2);
    rx_pairs(1'b1, 2'b01, 31);
    rx_pairs(1'b1, 2'b11, 1);
    for (int i = 0; i < data_pairs; i++) begin
      rx_pairs(!(i >= data_pairs - 2 * toggles && i % 2 == 0), 2'($urandom), 1);
    end
    rx_pairs(1'b0, 2'b00, gap);
  endtask  // Automatic

  task automatic test_receive();
    for (int fast = 0; fast < 2; fast++) begin
      div = (fast == 1) ? 8'd1 : 8'd10;
      rx_pairs(1'b0, 2'b00, IdlePairs);
      rx_frame(40, 0, RxGapPairs - 2);
      rx_frame(40, 3, IdlePairs);
      expect_rule("");
      rx_frame(40, 0, RxGapPairs - 4);
      rx_frame(40, 0, IdlePairs);
      expect_rule("receive gap");
      rx_frame(41, 0, IdlePairs);
      expect_rule("carrier lost on nibble");
      rx_frame(41, 0, IdlePairs);
      expect_rule("carrier lost on nibble");

      // Carrier back too long
      rx_frame(40, 0, 0);
      rx_pairs(1'b0, 2'b01, 1);
      rx_pairs(1'b1, 2'b01, 2);
      rx_pairs(1'b0, 2'b00, IdlePairs);
      expect_rule("carrier toggles");
    end

    rx_off[GapRule] = 1'b1;
    rx_frame(40, 0, 2);
    rx_frame(40, 0, IdlePairs);
    expect_rule("");
    rx_off = '0;
    rx_off[NibbleRule] = 1'b1;
    rx_frame(41, 0, IdlePairs);
    expect_rule("");
    rx_off = '0;

    rx_pairs(1'b1, 2'b10, 9);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("");
    rx_pairs(1'b1, 2'b10, 3);
    rx_pairs(1'b1, 2'b01, 1);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("false carrier");
    rx_pairs(1'b1, 2'b11, 1);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("first pair");
    rx_pairs(1'b1, 2'b01, 3);
    rx_pairs(1'b1, 2'b10, 1);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("receive preamble");
    rx_pairs(1'b0, 2'b01, 3);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("receive idle zero");
    rxd = 2'bxx;
    @(posedge clk);
    #1 rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("known receive pins");

    div = 8'd10;
    rx_pairs(1'b0, 2'b00, IdlePairs);
    rx_pairs(1'b1, 2'b10, 3);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("first pair");
    rx_pairs(1'b1, 2'b01, 1);
    repeat (5) @(posedge clk);
    #1 rx_pairs(1'b1, 2'b11, 1);
    repeat (5) @(posedge clk);
    #1 rx_pairs(1'b1, 2'b01, 1);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("");
    rx_pairs(1'b1, 2'b01, 2);
    rxd = 2'b11;
    repeat (4) @(posedge clk);
    #1 rx_pairs(1'b1, 2'b01, 1);
    rx_pairs(1'b0, 2'b00, IdlePairs);
    expect_rule("receive pair held");
    div = 8'd1;
  endtask  // Automatic

  task automatic item(input logic is_valid, input logic is_ready, input logic [7:0] value,
                      input logic is_last, input logic is_bad);
    valid = is_valid;
    ready = is_ready;
    data  = value;
    last  = is_last;
    bad   = is_bad;
    @(posedge clk);
    #1;
  endtask  // Automatic

  task automatic end_item();
    item(1'b1, 1'b1, 8'h5A, 1'b1, 1'b0);
    item(1'b0, 1'b1, 8'h00, 1'b0, 1'b0);
  endtask  // Automatic

  task automatic test_stream();
    item(1'b0, 1'b0, 8'hxx, 1'b0, 1'b0);
    item(1'b1, 1'b0, 8'h12, 1'b0, 1'b0);
    item(1'b1, 1'b1, 8'h12, 1'b0, 1'b0);
    item(1'b0, 1'b0, 8'hxx, 1'b0, 1'b0);
    item(1'b1, 1'b1, 8'h34, 1'b1, 1'b1);
    end_item();
    expect_rule("");
    item(1'bx, 1'b0, 8'h00, 1'b0, 1'b0);
    end_item();
    expect_rule("known handshake");
    item(1'b1, 1'b0, 8'h12, 1'b0, 1'b0);
    end_item();
    expect_rule("item held");
    item(1'b1, 1'b0, 8'h12, 1'b0, 1'b0);
    item(1'b0, 1'b0, 8'h12, 1'b0, 1'b0);
    end_item();
    expect_rule("item held");
    item(1'b1, 1'b1, 8'h12, 1'bx, 1'b0);
    end_item();
    expect_rule("known flags");
    item(1'b1, 1'b1, 8'h12, 1'b0, 1'b1);
    end_item();
    expect_rule("bad only with last");
    item(1'b1, 1'b1, 8'hxx, 1'b0, 1'b0);
    end_item();
    expect_rule("known data");
    item(1'b0, 1'b1, 8'h00, 1'b1, 1'b0);
    end_item();
    expect_rule("flags only with valid");
    item(1'b1, 1'b1, 8'h12, 1'b0, 1'b0);
    item(1'b0, 1'b1, 8'h12, 1'b0, 1'b0);
    end_item();
    expect_rule("no pause in frame");
    pause_off = 1'b1;
    item(1'b1, 1'b1, 8'h12, 1'b0, 1'b0);
    item(1'b0, 1'b1, 8'h12, 1'b0, 1'b0);
    end_item();
    expect_rule("");
    pause_off = 1'b0;
  endtask  // Automatic

  task automatic bus(input logic is_write, input logic is_read, input logic [31:0] at,
                     input logic [31:0] value, input logic stall, input logic fault);
    wen = is_write;
    ren = is_read;
    addr = at;
    wdata = value;
    strobe = '1;
    rdata = value;
    request_stall = stall;
    error = fault;
    @(posedge clk);
    #1;
  endtask  // Automatic

  task automatic end_bus(input string name);
    bus(1'b0, 1'b0, 32'h0, 32'h0, 1'b0, 1'b0);
    expect_rule(name);
  endtask  // Automatic

  task automatic test_bus();
    bus(1'b1, 1'b0, 32'h30, 32'h1234, 1'b1, 1'b0);
    bus(1'b1, 1'b0, 32'h30, 32'h1234, 1'b0, 1'b0);
    bus(1'b0, 1'b1, 32'h30, 32'h1234, 1'b0, 1'b0);
    bus(1'b0, 1'b1, 32'h30, 'x, 1'b0, 1'b1);
    end_bus("");
    repeat (MaxStall) bus(1'b0, 1'b1, 32'h4, 32'h0, 1'b1, 1'b0);
    bus(1'b0, 1'b1, 32'h4, 32'h0, 1'b0, 1'b0);
    end_bus("");
    repeat (MaxStall + 1) bus(1'b0, 1'b1, 32'h4, 32'h0, 1'b1, 1'b0);
    bus(1'b0, 1'b1, 32'h4, 32'h0, 1'b0, 1'b0);
    end_bus("stall ends");
    bus(1'b0, 1'b0, 32'h0, 32'h0, 1'bx, 1'b0);
    end_bus("known answer");
    bus(1'b0, 1'b1, 32'h0, 32'h0, 1'b1, 1'b1);
    bus(1'b0, 1'b1, 32'h0, 32'h0, 1'b0, 1'b0);
    end_bus("error without stall");
    bus(1'b0, 1'b1, 32'h0, 'x, 1'b0, 1'b0);
    end_bus("known read");
    bus(1'bx, 1'b0, 32'h0, 32'h0, 1'b0, 1'b0);
    end_bus("known request");
    bus(1'b1, 1'b1, 32'h0, 32'h0, 1'b0, 1'b0);
    end_bus("one request");
    bus(1'b1, 1'b0, 32'h4, 32'h0, 1'b1, 1'b0);
    bus(1'b1, 1'b0, 32'h8, 32'h0, 1'b0, 1'b0);
    end_bus("request held");
    bus(1'b1, 1'b0, 'x, 32'h0, 1'b0, 1'b0);
    end_bus("known address");
    bus(1'b1, 1'b0, 32'h0, 'x, 1'b0, 1'b0);
    end_bus("known write");
    bus(1'b0, 1'b1, 32'h2, 32'h0, 1'b0, 1'b0);
    end_bus("word in block");
    bus(1'b0, 1'b1, 32'(BlockBytes), 32'h0, 1'b0, 1'b0);
    end_bus("word in block");
    addr_off = 1'b1;
    bus(1'b0, 1'b1, 32'(BlockBytes), 32'h0, 1'b0, 1'b0);
    end_bus("");
    addr_off = 1'b0;
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, checkers_tb);
    repeat (3) @(posedge clk);
    #1 rst_n = 1'b1;
    test_transmit();
    test_receive();
    test_stream();
    test_bus();
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge clk);
    $fatal(1, "TB TIMEOUT: %0d cases", cases);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

endmodule

`default_nettype wire
