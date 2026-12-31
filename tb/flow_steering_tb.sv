`default_nettype none

module flow_steering_tb ();

  localparam int Entries = 8;
  localparam int Queues = 4;
  localparam int AltEntries = 5;
  localparam int AltQueues = 8;
  localparam int SmallEntries = 2;
  localparam int SmallQueues = 2;
  localparam int MinChecks = 200_000;
  localparam int TimeoutClks = 200_000;

  int checks;
  int errors;
  int max_errors;

  flow_steering_bench #(
      .ENTRIES(Entries),
      .QUEUES(Queues),
      .COUNT_WORD(1),
      .VEC_FILE("tb/flow_steering_std.hex")
  ) std_bench ();

  flow_steering_bench #(
      .ENTRIES(AltEntries),
      .QUEUES(AltQueues),
      .COUNT_WORD(2),
      .VEC_FILE("tb/flow_steering_alt.hex")
  ) alt_bench ();

  flow_steering_bench #(
      .ENTRIES(SmallEntries),
      .QUEUES(SmallQueues),
      .COUNT_WORD(3),
      .VEC_FILE("tb/flow_steering_small.hex")
  ) small_bench ();

  flow_steering_bench #(
      .ENTRIES(Entries),
      .QUEUES(Queues),
      .WITH_PARSER(1),
      .COUNT_WORD(4),
      .VEC_FILE("tb/flow_steering_parser.hex")
  ) parser_bench ();

  task automatic do_verdict();
    checks = std_bench.checks + alt_bench.checks + small_bench.checks + parser_bench.checks;
    errors = std_bench.errors + alt_bench.errors + small_bench.errors + parser_bench.errors;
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
    $dumpvars(0, flow_steering_tb);
    wait (std_bench.done && alt_bench.done && small_bench.done && parser_bench.done);
    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge std_bench.hclk);
    $fatal(1, "TB TIMEOUT: %0d, %0d, %0d and %0d clocks in", std_bench.vec_num, alt_bench.vec_num,
           small_bench.vec_num, parser_bench.vec_num);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (std_bench.errors + alt_bench.errors + small_bench.errors + parser_bench.errors >=
            max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches",
             std_bench.errors + alt_bench.errors + small_bench.errors + parser_bench.errors);
    end
  end

endmodule

module flow_steering_bench #(
    parameter int ENTRIES = 8,
    parameter int QUEUES = 4,
    parameter int WITH_PARSER = 0,
    parameter int COUNT_WORD = 1,
    parameter string VEC_FILE = "tb/flow_steering_std.hex"
) ();

  localparam int MaxVecs = 65536;
  localparam int CountWords = 5;

  // One clock of pins
  typedef struct packed {
    logic [3:0]  unused_flags;
    logic        rx_rd_valid;
    logic        take_rx_word;
    logic        rx_rd_last;
    logic        exp_known;
    logic        exp_valid;
    logic        is_udp;
    logic        fields_valid;
    logic        entry_match_port;
    logic        entry_match_ip;
    logic        entry_wen;
    logic        host_rst_n;
    logic        hrst_n;
    logic [7:0]  entry_num;
    logic [7:0]  entry_queue;
    logic [31:0] entry_ip;
    logic [15:0] entry_port;
    logic [15:0] exp_queue;
    logic [31:0] rx_rd_data;
    logic [31:0] dst_ip;
    logic [15:0] dst_port;
    logic [15:0] unused;
  } vec_t;

  int checks = 0;
  int errors = 0;
  int vec_num = 0;
  logic done = 1'b0;

  logic hclk = 0;
  logic fields_valid;
  logic is_udp;
  logic [31:0] dst_ip;
  logic [15:0] dst_port;
  logic queue_valid;
  logic [$clog2(QUEUES)-1:0] queue_num;

  logic [$bits(vec_t)-1:0] vec_mem[MaxVecs];
  logic [31:0] count_mem[CountWords];
  vec_t vec;
  logic exp_ready = 1'b0;
  logic exp_known = 1'b0;
  logic exp_valid = 1'b0;
  logic [15:0] exp_queue = '0;

  always #5 hclk = ~hclk;

  flow_steering #(
      .ENTRIES(ENTRIES),
      .QUEUES (QUEUES)
  ) dut (
      .hclk(hclk),
      .hrst_n(vec.hrst_n),
      .host_rst_n(vec.host_rst_n),
      .entry_wen(vec.entry_wen),
      .entry_num($clog2(ENTRIES)'(vec.entry_num)),
      .entry_match_ip(vec.entry_match_ip),
      .entry_match_port(vec.entry_match_port),
      .entry_ip(vec.entry_ip),
      .entry_port(vec.entry_port),
      .entry_queue($clog2(QUEUES)'(vec.entry_queue)),
      .fields_valid(fields_valid),
      .is_udp(is_udp),
      .dst_ip(dst_ip),
      .dst_port(dst_port),
      .queue_valid(queue_valid),
      .queue_num(queue_num)
  );

  if (WITH_PARSER != 0) begin : g_parser
    packet_parser u_packet_parser (
        .hclk(hclk),
        .host_rst_n(vec.host_rst_n),
        .rx_rd_valid(vec.rx_rd_valid),
        .take_rx_word(vec.take_rx_word),
        .rx_rd_data(vec.rx_rd_data),
        .rx_rd_last(vec.rx_rd_last),
        .fields_valid(fields_valid),
        .is_udp(is_udp),
        .ip_header_ok(),
        .src_ip(),
        .dst_ip(dst_ip),
        .src_port(),
        .dst_port(dst_port),
        .udp_len(),
        .frame_len()
    );
  end else begin : g_direct
    assign fields_valid = vec.fields_valid;
    assign is_udp = vec.is_udp;
    assign dst_ip = vec.dst_ip;
    assign dst_port = vec.dst_port;
  end

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t %m clock %0d %s mismatch: got=%h, exp=%h", $time, vec_num, name, got, exp);
    end
  endtask  // Automatic

  task automatic send_vec(input int num);
    vec = vec_mem[num];
    @(posedge hclk);
    #1 vec_num = num + 1;
    exp_ready = 1'b1;
    exp_known = vec.exp_known;
    exp_valid = vec.exp_valid;
    exp_queue = vec.exp_queue;
  endtask  // Automatic

  initial begin
    $readmemh("tb/flow_steering_counts.hex", count_mem);
    $readmemh(VEC_FILE, vec_mem, 0, int'(count_mem[COUNT_WORD]) - 1);
    for (int i = 0; i < int'(count_mem[COUNT_WORD]); i++) send_vec(i);
    @(negedge hclk);
    #1 done = 1'b1;
  end

  // Checked at both edges
  always @(hclk) begin
    if (exp_ready && !done) begin
      check("queue_valid", 32'(queue_valid), 32'(exp_valid));
      if (exp_known) check("queue_num", 32'(queue_num), 32'(exp_queue));
    end
  end

endmodule

`default_nettype wire
