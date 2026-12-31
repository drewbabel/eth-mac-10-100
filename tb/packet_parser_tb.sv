`default_nettype none

module packet_parser_tb ();

  localparam int MaxFrames = 8192;
  localparam int MaxWords = 131072;
  localparam int MinChecks = 500_000;
  localparam int TimeoutClks = 4_000_000;
  localparam int SettleClks = 50;
  localparam int ResetWords = 14;  // Past the header
  localparam int ResetClks = 5;
  localparam int NotUdpFrame = 2;
  localparam int NumKinds = 13;
  localparam int CutBytes = 41;  // Header not whole
  localparam int Arrivals = 8;

  typedef enum logic [3:0] {
    Udp,
    EmptyUdp,
    Cut,
    VlanTag,
    OtherType,
    BadVersion,
    ShortLen,
    Options,
    BadSum,
    OtherProtocol,
    Fragment,
    BadIpLen,
    BadUdpLen
  } kind_t;

  typedef struct packed {
    logic gap;
    logic stall;
    logic back_to_back;
  } arrival_t;

  typedef struct packed {
    logic [31:0] first_word;
    logic [15:0] num_words;
    logic [9:0]  unused;
    logic [3:0]  kind;
    logic        is_udp;
    logic        ip_header_ok;
    logic [15:0] frame_len;
    logic [31:0] src_ip;
    logic [31:0] dst_ip;
    logic [15:0] src_port;
    logic [15:0] dst_port;
    logic [15:0] udp_len;
  } frame_t;

  typedef struct packed {
    logic [3:0]  gap;
    logic [3:0]  stall;
    logic [1:0]  unused;
    logic        fields_due;
    logic        last;
    logic [31:0] data;
  } word_t;

  int checks = 0;
  int errors = 0;
  int max_errors = 0;

  logic hclk = 0;
  logic host_rst_n = 0;
  logic rx_rd_valid;
  logic take_rx_word;
  logic [31:0] rx_rd_data;
  logic rx_rd_last;
  logic fields_valid;
  logic is_udp;
  logic ip_header_ok;
  logic [31:0] src_ip;
  logic [31:0] dst_ip;
  logic [15:0] src_port;
  logic [15:0] dst_port;
  logic [15:0] udp_len;
  logic [10:0] frame_len;

  logic [$bits(frame_t)-1:0] frame_mem[MaxFrames];
  logic [$bits(word_t)-1:0] word_mem[MaxWords];
  logic [31:0] count_mem[4];
  int num_frames;
  int num_udp;
  int seed;

  int sent_frame = 0;
  int due_frame = 0;
  int exp_frame = 0;
  logic fields_due = 1'b0;
  logic fields_due_q = 1'b0;
  logic exp_valid = 1'b0;
  logic exp_seen = 1'b0;
  frame_t exp_fields;
  logic [129:0] fields;
  logic [$bits(fields)-1:0] exp_all;
  int frames_out = 0;
  int udp_out = 0;

  logic in_frame = 1'b0;
  logic last_read = 1'b0;
  logic host_rst_n_q = 1'b0;
  arrival_t arrival;
  int words_in = 0;
  int kind_hits[NumKinds*Arrivals];
  int cut_hits[(CutBytes+1)*Arrivals];
  int reset_hits[ResetWords+1];
  frame_t read_frame;

  always #5 hclk = ~hclk;

  packet_parser dut (
      .hclk(hclk),
      .host_rst_n(host_rst_n),
      .rx_rd_valid(rx_rd_valid),
      .take_rx_word(take_rx_word),
      .rx_rd_data(rx_rd_data),
      .rx_rd_last(rx_rd_last),
      .fields_valid(fields_valid),
      .is_udp(is_udp),
      .ip_header_ok(ip_header_ok),
      .src_ip(src_ip),
      .dst_ip(dst_ip),
      .src_port(src_port),
      .dst_port(dst_port),
      .udp_len(udp_len),
      .frame_len(frame_len)
  );

  // Junk while nothing waits
  task automatic idle(input int clks);
    repeat (clks) begin
      rx_rd_valid  = 1'b0;
      take_rx_word = 1'($urandom);
      rx_rd_data   = $urandom;
      rx_rd_last   = 1'($urandom);
      @(posedge hclk);
      #1;
    end
  endtask  // Automatic

  task automatic do_reset();
    host_rst_n = 1'b0;
    idle(3);
    host_rst_n = 1'b1;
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

  task automatic check(input string name, input logic [31:0] got, input logic [31:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $error("t=%0t frame %0d %s mismatch: got=%h, exp=%h", $time, exp_frame, name, got, exp);
    end
  endtask  // Automatic

  task automatic send_word(input word_t word);
    idle(int'(word.gap));
    rx_rd_valid  = 1'b1;
    take_rx_word = 1'b1;
    rx_rd_data   = ~word.data;  // Settles before rising edge
    rx_rd_last   = !word.last;
    @(negedge hclk);
    #1 rx_rd_data = word.data;
    rx_rd_last   = word.last;
    take_rx_word = 1'b0;
    if (word.stall != '0) begin
      repeat (int'(word.stall)) @(posedge hclk);
      #1;
    end
    take_rx_word = 1'b1;
    fields_due   = word.fields_due;
    @(posedge hclk);
    #1 fields_due = 1'b0;
  endtask  // Automatic

  task automatic send_words(input int num, input int num_words);
    frame_t frame = frame_mem[num];
    sent_frame = num;
    for (int i = 0; i < num_words; i++) send_word(word_mem[int'(frame.first_word)+i]);
  endtask  // Automatic

  task automatic send_frame(input int num);
    frame_t frame = frame_mem[num];
    send_words(num, int'(frame.num_words));
  endtask  // Automatic

  task automatic test_every_frame();
    for (int i = 0; i < num_frames; i++) send_frame(i);
    idle(SettleClks);
    check("frames out", 32'(frames_out), 32'(num_frames));
    check("udp frames out", 32'(udp_out), 32'(num_udp));
  endtask  // Automatic

  // Words offered during reset
  task automatic test_reset(input int num_words, input int clks_before, input int clks);
    send_words(0, num_words);
    idle(clks_before);
    host_rst_n   = 1'b0;
    rx_rd_valid  = 1'b1;
    take_rx_word = 1'b1;
    rx_rd_last   = 1'b0;
    repeat (clks) @(posedge hclk);
    #1 host_rst_n = 1'b1;
    send_frame($urandom_range(num_frames - 1));
    send_frame((clks == 1) ? NotUdpFrame : $urandom_range(num_frames - 1));
    idle(ResetClks);
  endtask  // Automatic

  task automatic check_hit(input string name, input int bin, input int step, input int hits);
    checks++;
    if (hits == 0) begin
      errors++;
      $error("never saw %s %0d, arrival %b", name, bin / step, 3'(bin % step));
    end
  endtask  // Automatic

  task automatic test_covered();
    kind_t kind;
    for (int i = 0; i < NumKinds * Arrivals; i++) begin
      kind = kind_t'(i / Arrivals);
      check_hit(kind.name(), i, Arrivals, kind_hits[i]);
    end
    for (int i = Arrivals; i < (CutBytes + 1) * Arrivals; i++) begin
      check_hit("frame bytes", i, Arrivals, cut_hits[i]);
    end
    for (int i = 0; i <= ResetWords; i++) check_hit("reset after words", i, 1, reset_hits[i]);
  endtask  // Automatic

  initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, packet_parser_tb);
    $readmemh("tb/packet_parser_counts.hex", count_mem);
    num_frames = int'(count_mem[0]);
    num_udp = int'(count_mem[2]);
    seed = int'(count_mem[3]);
    void'($urandom(seed));
    $readmemh("tb/packet_parser_frames.hex", frame_mem, 0, num_frames - 1);
    $readmemh("tb/packet_parser_words.hex", word_mem, 0, int'(count_mem[1]) - 1);
    do_reset();

    test_every_frame();
    for (int i = 0; i <= ResetWords; i++) begin
      for (int j = 0; j < ResetClks; j++) begin
        test_reset(i, j, 1);
        test_reset(i, j, 3);
      end
    end

    test_covered();

    do_verdict();
  end

  initial begin
    repeat (TimeoutClks) @(posedge hclk);
    $fatal(1, "TB TIMEOUT: %0d of %0d frames out", frames_out, num_frames);
  end

  initial begin
    if ($value$plusargs("max_errors=%d", max_errors) && max_errors > 0) begin
      wait (errors >= max_errors);
      $fatal(1, "TB STOPPED: %0d mismatches", errors);
    end
  end

  assign read_frame = frame_mem[sent_frame];

  // Bins from the pins
  always @(posedge hclk) begin
    host_rst_n_q <= host_rst_n;
    if (!host_rst_n) begin
      if (host_rst_n_q && words_in <= ResetWords) reset_hits[words_in]++;
      in_frame  <= 1'b0;
      last_read <= 1'b0;
      words_in  <= 0;
    end else begin
      last_read <= rx_rd_valid && take_rx_word && rx_rd_last;
      if (in_frame && !rx_rd_valid) arrival.gap <= 1'b1;
      if (in_frame && rx_rd_valid && !take_rx_word) arrival.stall <= 1'b1;
      if (rx_rd_valid && take_rx_word) begin
        in_frame <= !rx_rd_last;
        words_in <= rx_rd_last ? 0 : words_in + 1;
        if (!in_frame) arrival <= {2'b00, last_read};
        if (fields_due) begin
          kind_hits[int'(read_frame.kind)*Arrivals+int'(arrival)]++;
          if (read_frame.kind == Cut) cut_hits[int'(read_frame.frame_len)*Arrivals+int'(arrival)]++;
        end
      end
    end
  end

  // Two clocks after read
  always @(posedge hclk) begin
    if (!host_rst_n) begin
      fields_due_q <= 1'b0;
      exp_valid <= 1'b0;
    end else begin
      fields_due_q <= fields_due;
      exp_valid <= fields_due_q;
      if (fields_due) due_frame <= sent_frame;
      if (fields_due_q) begin
        exp_seen   <= 1'b1;
        exp_frame  <= due_frame;
        exp_fields <= frame_mem[due_frame];
      end
    end
  end

  assign fields = {
    is_udp, ip_header_ok, src_ip, dst_ip, src_port, dst_port, udp_len, 16'(frame_len)
  };
  assign exp_all = {
    exp_fields.is_udp,
    exp_fields.ip_header_ok,
    exp_fields.src_ip,
    exp_fields.dst_ip,
    exp_fields.src_port,
    exp_fields.dst_port,
    exp_fields.udp_len,
    exp_fields.frame_len
  };

  // Fields hold between frames
  always @(hclk) begin
    if (host_rst_n || exp_seen) check("fields_valid", 32'(fields_valid), 32'(exp_valid));
    if (exp_seen) check("fields held", 32'(fields === exp_all), 32'(1));
  end

  always @(negedge hclk) begin
    if (exp_valid) begin
      check("is_udp", 32'(is_udp), 32'(exp_fields.is_udp));
      check("ip_header_ok", 32'(ip_header_ok), 32'(exp_fields.ip_header_ok));
      check("src_ip", src_ip, exp_fields.src_ip);
      check("dst_ip", dst_ip, exp_fields.dst_ip);
      check("src_port", 32'(src_port), 32'(exp_fields.src_port));
      check("dst_port", 32'(dst_port), 32'(exp_fields.dst_port));
      check("udp_len", 32'(udp_len), 32'(exp_fields.udp_len));
      check("frame_len", 32'(frame_len), 32'(exp_fields.frame_len));
    end
    if (fields_valid) begin
      frames_out++;
      udp_out += int'(is_udp);
    end
  end

endmodule

`default_nettype wire
