`default_nettype none

module addr_filter_tb ();

  int seed = read_seed();

  function automatic int read_seed();
    int state;
    if (!$value$plusargs("seed=%d", state)) state = 1;
    read_seed = state;
    $display("seed %0d", read_seed);
    void'($urandom(state));
  endfunction

  localparam int NumFrames = 10;
  localparam int FrameBytes = 60;
  localparam int AddrBytes = 6;
  localparam int ByteClks = 4;
  localparam int NumRandom = 500;
  localparam int MinChecks = 90_000;
  localparam int MinFrames = 692;  // Same for every seed
  localparam int TimeoutClks = 200_000;

  // First byte lowest
  localparam logic [47:0] StationAddr = 48'h5634_1200_0002;
  localparam logic [47:0] OtherAddr = 48'hDEBC_9A00_0002;
  localparam logic [47:0] GroupAddr = 48'h0100_005E_0001;
  localparam logic [47:0] BroadcastAddr = '1;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;

  logic clk = 0;
  logic rst_n = 0;
  logic byte_valid;
  logic [7:0] byte_data;
  logic byte_last;
  logic [47:0] station_addr;
  logic all_multicast;
  logic promiscuous;
  logic reject;

  int sent_cnt = 0;
  logic exp_reject;
  logic exp_now;
  logic random_gap = 1'b0;

  always #5 clk = ~clk;

  addr_filter dut (
      .clk(clk),
      .rst_n(rst_n),
      .byte_valid(byte_valid),
      .byte_data(byte_data),
      .byte_last(byte_last),
      .station_addr(station_addr),
      .all_multicast(all_multicast),
      .promiscuous(promiscuous),
      .reject(reject)
  );

  stream_checker #(
      .WIDTH(8)
  ) u_rules (
      .clk(clk),
      .rst_n(rst_n),
      .valid(byte_valid),
      .ready(1'b1),
      .data(byte_data),
      .last(byte_last),
      .bad(1'b0),
      .flags_zero(1'b1),
      .pause_off(1'b0)
  );

  task automatic do_reset();
    rst_n = 1'b0;
    byte_valid = 1'b0;
    byte_data = '0;
    byte_last = 1'b0;
    station_addr = StationAddr;
    all_multicast = 1'b0;
    promiscuous = 1'b0;
    repeat (3) @(posedge clk);
    #1 rst_n = 1'b1;
  endtask  // Automatic

  task automatic do_verdict();
    repeat (3) @(posedge clk);
    errors += u_rules.errors;
    if (u_rules.frames < MinFrames) begin
      $fatal(1, "TB UNDER-RAN: rules saw %0d frames", u_rules.frames);
    end else if (checks < MinChecks) begin
      $fatal(1, "TB UNDER-RAN: %0d checks, expected at least %0d", checks, MinChecks);
    end else if (errors == 0) begin
      $display("PASS: %0d checks, %0d mismatches", checks, errors);
    end else begin
      $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    end
    $finish;
  endtask  // Automatic

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %s mismatch: got=%h, exp=%h", $time, name, got, exp);
    end
  endtask  // Automatic

  task automatic send_byte(input logic [7:0] data, input logic last);
    byte_valid = 1'b1;
    byte_data  = data;
    byte_last  = last;
    @(posedge clk);
    #1 byte_valid = 1'b0;
    byte_last = 1'b0;
    repeat (random_gap ? $urandom_range(ByteClks - 1) : ByteClks - 1) @(posedge clk);
    #1;
  endtask  // Automatic

  task automatic send_frame(input logic [47:0] addr, input int num_bytes, input logic wrong);
    exp_reject = wrong;
    for (int i = 0; i < num_bytes; i++) begin
      send_byte((i < AddrBytes) ? addr[8*i+:8] : 8'($urandom), i == num_bytes - 1);
    end
  endtask  // Automatic

  task automatic test_every_other();
    for (int i = 0; i < NumFrames; i++) begin
      send_frame(1'(i) ? OtherAddr : StationAddr, FrameBytes, 1'(i));
    end
  endtask  // Automatic

  // Each address bit matters
  task automatic test_one_bit_wrong();
    for (int i = 0; i < 48; i++) begin
      send_frame(StationAddr ^ (48'd1 << i), AddrBytes + 2, 1'b1);
      send_frame(BroadcastAddr ^ (48'd1 << i), AddrBytes + 2, 1'b1);
      send_frame(StationAddr, AddrBytes + 2, 1'b0);
    end
  endtask  // Automatic

  task automatic test_broadcast();
    send_frame(BroadcastAddr, FrameBytes, 1'b0);
  endtask  // Automatic

  task automatic test_multicast();
    send_frame(GroupAddr, FrameBytes, 1'b1);
    all_multicast = 1'b1;
    send_frame(GroupAddr, FrameBytes, 1'b0);
    send_frame(OtherAddr, FrameBytes, 1'b1);
    all_multicast = 1'b0;
  endtask  // Automatic

  task automatic test_promiscuous();
    promiscuous = 1'b1;
    send_frame(OtherAddr, FrameBytes, 1'b0);
    send_frame(GroupAddr, FrameBytes, 1'b0);
    promiscuous = 1'b0;
  endtask  // Automatic

  // Frame ends inside address
  task automatic test_cut_off();
    for (int i = 1; i <= AddrBytes; i++) begin
      send_frame(OtherAddr, i, 1'b1);
      send_frame(StationAddr, FrameBytes, 1'b0);
      send_frame(StationAddr, i, 1'b0);
      send_frame(OtherAddr, FrameBytes, 1'b1);
    end
  endtask  // Automatic

  task automatic test_reset();
    for (int i = 1; i <= AddrBytes + 2; i++) begin
      exp_reject = 1'b1;
      for (int j = 0; j < i; j++) send_byte(8'hA4, 1'b0);
      do_reset();
      send_frame(1'(i) ? StationAddr : BroadcastAddr, FrameBytes, 1'b0);
    end
  endtask  // Automatic

  task automatic test_random();
    logic [47:0] addr;
    logic keep;
    random_gap = 1'b1;
    repeat (NumRandom) begin
      all_multicast = 1'($urandom);
      promiscuous   = ($urandom_range(3) == 0);
      station_addr  = {16'($urandom), $urandom} & ~48'd1;
      case ($urandom_range(3))
        0: addr = station_addr;
        1: addr = BroadcastAddr;
        2: addr = {16'($urandom), $urandom};
        default: addr = station_addr ^ (48'd1 << $urandom_range(47));
      endcase
      keep = promiscuous || addr == station_addr || addr == BroadcastAddr;
      if (addr[0] && all_multicast) keep = 1'b1;
      send_frame(addr, $urandom_range(FrameBytes, 1), !keep);
    end
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, addr_filter_tb);
    do_reset();

    test_every_other();
    test_one_bit_wrong();
    test_broadcast();
    test_multicast();
    test_promiscuous();
    test_cut_off();
    test_reset();
    test_random();

    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge clk);
    $fatal(1, "TB TIMEOUT: %0d checks done", checks);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors + u_rules.errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors + u_rules.errors);
    end
  end

  // Reference model
  always @(posedge clk) begin
    if (!rst_n) sent_cnt <= 0;
    else if (byte_valid) sent_cnt <= byte_last ? 0 : sent_cnt + 1;
  end

  // Low until sixth byte
  assign exp_now = (sent_cnt >= AddrBytes) && exp_reject;

  always @(negedge clk) begin
    if (rst_n) check("reject", 32'(reject), 32'(exp_now));
  end

  // Sampled where users sample
  always @(posedge clk) begin
    if (rst_n) check("reject at posedge", 32'(reject), 32'(exp_now));
  end

endmodule

`default_nettype wire
