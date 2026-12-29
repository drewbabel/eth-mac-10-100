`default_nettype none

module frame_fifo #(
    parameter int WIDTH = 8,
    parameter int DEPTH = 2048,
    parameter int LEN_ENTRIES = 0,
    localparam int AW = $clog2(DEPTH)
) (
    // Write
    input wire wr_clk,
    input wire wr_rst_n,

    input  wire              wr_en,
    input  wire  [WIDTH-1:0] wr_data,
    input  wire              wr_last,
    input  wire              wr_bad,
    input  wire  [     10:0] wr_len,
    output logic             full,
    output logic             tx_fits,
    output logic             tx_drained,
    output logic             count_frame,  // Good frame stored
    output logic             drop_full,    // At last word
    output logic             drop_bad,

    // Read
    input wire rd_clk,
    input wire rd_rst_n,

    input  wire              rd_en,
    output logic [WIDTH-1:0] rd_data,
    output logic             rd_last,
    output logic             empty
);

  localparam int MaxLenBytes = 1518;  // Ethernet maximum
  localparam int BytesPerWord = 4;
  localparam int MaxDataWords = (MaxLenBytes + BytesPerWord - 1) / BytesPerWord;

  localparam logic [AW:0] LenStep = (AW + 1)'(LEN_ENTRIES);

  if (LEN_ENTRIES > 1 || (LEN_ENTRIES == 1 && WIDTH < $bits(wr_len))) begin : g_len_check
    $error("LEN_ENTRIES is 0 or 1 and a length entry needs WIDTH as wide as wr_len");
  end

  // Gray code pointers
  if (DEPTH < 2 || (DEPTH & (DEPTH - 1)) != 0) begin : g_depth_check
    $error("DEPTH has to be a power of two, at least 2");
  end

  logic [             AW:0] wr_ptr;
  logic [             AW:0] wr_ptr_next;
  logic [             AW:0] wr_fill_cnt;
  logic [             AW:0] frame_start;
  logic                     ignore_frame;
  logic                     write_word;
  logic                     write_frame_len;
  logic [           AW-1:0] frame_len_addr;
  logic [$bits(wr_len)-1:0] frame_len_cnt;
  logic                     remove_frame;
  logic                     store_frame;
  logic                     end_frame;
  logic                     mem_wr_en;
  logic [           AW-1:0] mem_wr_addr;
  logic [          WIDTH:0] mem_wr_data;
  logic [             AW:0] wr_frame_cnt;
  logic [             AW:0] wr_frame_cnt_gray;
  logic [             AW:0] rd_gray_sync;
  logic [             AW:0] rd_ptr_wr;  // rd_ptr in wr clk

  logic [             AW:0] rd_ptr;
  logic [             AW:0] rd_ptr_next;
  logic [             AW:0] rd_gray;
  logic                     do_read;
  logic                     read_out;
  logic [             AW:0] rd_frame_cnt;
  logic [             AW:0] rd_frame_cnt_now;
  logic [             AW:0] wr_frame_cnt_sync;
  logic [             AW:0] wr_frame_cnt_rd;

`ifdef FORMAL
  logic [AW:0] rd_gray_mid;
  logic [AW:0] frames_mid;
  logic [DEPTH-1:0][WIDTH:0] f_mem;
`endif

  function automatic logic [AW:0] bin2gray(input logic [AW:0] b);
    bin2gray = b ^ (b >> 1);
  endfunction

  function automatic logic [AW:0] gray2bin(input logic [AW:0] g);
    for (int i = 0; i <= AW; i++) gray2bin[i] = ^(g >> i);
  endfunction

  // Write side
  assign write_word = wr_en && !full && !ignore_frame;
  assign remove_frame = wr_en && !ignore_frame && (full || (wr_last && wr_bad));
  assign store_frame = write_word && wr_last && !wr_bad;
  assign count_frame = (LEN_ENTRIES != 0) ? write_frame_len : store_frame;

  // Full beats bad
  assign end_frame = wr_en && wr_last;
  assign drop_full = end_frame && (ignore_frame || full);
  assign drop_bad = end_frame && wr_bad && !ignore_frame && !full;
  assign rd_ptr_wr = gray2bin(rd_gray_sync);
  assign wr_fill_cnt = wr_ptr - rd_ptr_wr;
  assign full = (wr_fill_cnt >= ($bits(wr_fill_cnt))'(DEPTH - LEN_ENTRIES));

  // +1 for length
  assign tx_fits = (DEPTH - 32'(wr_fill_cnt) >= MaxDataWords + 1);

  // Every word read out
  assign tx_drained = (wr_fill_cnt == LenStep);

  always_comb begin
    mem_wr_en = write_word || write_frame_len;
    if (write_frame_len) begin
      mem_wr_addr = frame_len_addr;
      mem_wr_data = {1'b0, WIDTH'(frame_len_cnt)};
    end else begin
      mem_wr_addr = wr_ptr[AW-1:0];
      mem_wr_data = {wr_last, wr_data};
    end
  end

  always_comb begin
    wr_ptr_next = wr_ptr;
    if (remove_frame) begin
      wr_ptr_next = frame_start;
    end else if (write_frame_len) begin
      wr_ptr_next = wr_ptr + LenStep;
    end else if (write_word) begin
      wr_ptr_next = wr_ptr + 1'b1;
    end
  end

  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      wr_ptr <= LenStep;
      frame_start <= LenStep;
      ignore_frame <= 1'b0;
      wr_frame_cnt <= '0;
      wr_frame_cnt_gray <= '0;
      write_frame_len <= 1'b0;
      frame_len_addr <= '0;
      frame_len_cnt <= '0;
    end else begin
      wr_ptr <= wr_ptr_next;
      write_frame_len <= store_frame && (LEN_ENTRIES != 0);

      if (store_frame) begin
        frame_len_cnt <= wr_len;
      end

      if (write_frame_len) begin  // Next length entry
        frame_len_addr <= wr_ptr[AW-1:0];
      end

      if (wr_en && wr_last) begin
        ignore_frame <= 1'b0;
      end else if (remove_frame) begin
        ignore_frame <= 1'b1;
      end

      if (count_frame) begin
        frame_start <= wr_ptr_next;
        wr_frame_cnt <= wr_frame_cnt + 1'b1;
        wr_frame_cnt_gray <= bin2gray(wr_frame_cnt + 1'b1);
      end
    end
  end

  // rd_gray into write domain
  synchronizer #(
      .WIDTH(AW + 1)
  ) u_rd_gray_sync (
      .clk(wr_clk),
      .rst_n(wr_rst_n),
      .d(rd_gray),
      .q(rd_gray_sync)
`ifdef FORMAL,
      .mid(rd_gray_mid)
`endif
  );

  // wr_frame_cnt_gray into read domain
  synchronizer #(
      .WIDTH(AW + 1)
  ) u_frames_sync (
      .clk(rd_clk),
      .rst_n(rd_rst_n),
      .d(wr_frame_cnt_gray),
      .q(wr_frame_cnt_sync)
`ifdef FORMAL,
      .mid(frames_mid)
`endif
  );

  // Read side
  assign wr_frame_cnt_rd = gray2bin(wr_frame_cnt_sync);
  assign rd_frame_cnt_now = rd_frame_cnt + (read_out && rd_last);
  assign empty = (wr_frame_cnt_rd == rd_frame_cnt_now);
  assign do_read = rd_en && !empty;
  assign rd_ptr_next = rd_ptr + do_read;

  always_ff @(posedge rd_clk) begin
    if (!rd_rst_n) begin
      rd_ptr <= '0;
      rd_gray <= '0;
      rd_frame_cnt <= '0;
      read_out <= 1'b0;
    end else begin
      rd_ptr <= rd_ptr_next;
      rd_gray <= bin2gray(rd_ptr_next);
      rd_frame_cnt <= rd_frame_cnt_now;
      read_out <= do_read;
    end
  end

  fifomem #(
      .WIDTH(WIDTH + 1),
      .DEPTH(DEPTH)
  ) u_mem (
      .wr_clk(wr_clk),
      .wr_en(mem_wr_en),
      .full(full && !write_frame_len),
      .wr_addr(mem_wr_addr),
      .wr_data(mem_wr_data),
      .rd_clk(rd_clk),
      .rd_en(rd_en),
      .empty(empty),
      .rd_addr(rd_ptr[AW-1:0]),
      .rd_data({rd_last, rd_data})
`ifdef FORMAL,
      .mem_q(f_mem)
`endif
  );


`ifdef FORMAL
  logic [  AW:0] f_start;
  logic [  AW:0] f_word_cnt;
  logic [  AW:0] f_rptr_wr;
  logic [  AW:0] o_rdmid;
  logic [  AW:0] o_rptr;
  logic [  AW:0] o_start;
  logic [  AW:0] o_wptr;
  logic [  AW:0] o_sync;
  logic [  AW:0] o_mid;
  logic [  AW:0] o_wrf;
  logic [  AW:0] f_fill;
  logic [  AW:0] f_used;
  logic [  AW:0] f_ends;
  logic [AW-1:0] f_idx;

  assign f_start = frame_start - LenStep;
  assign f_word_cnt = wr_ptr - frame_start - write_frame_len;
  assign f_fill = wr_ptr - rd_ptr;
  assign f_used = f_start - rd_ptr;
  assign f_rptr_wr = gray2bin(rd_gray_sync);

  // Offsets from the oldest view
  assign o_rdmid = gray2bin(rd_gray_mid) - f_rptr_wr;
  assign o_rptr = rd_ptr - f_rptr_wr;
  assign o_start = f_start - f_rptr_wr;
  assign o_wptr = wr_ptr - f_rptr_wr;
  assign o_sync = wr_frame_cnt_rd - rd_frame_cnt_now;
  assign o_mid = gray2bin(frames_mid) - rd_frame_cnt_now;
  assign o_wrf = wr_frame_cnt - rd_frame_cnt_now;

`ifdef FRAME_FIFO_RESET
  logic f_wr_rst;
  logic f_rd_rst;

  initial assume (!f_wr_rst && !f_rd_rst);

  always_ff @(posedge wr_clk) f_wr_rst <= !wr_rst_n;
  always_ff @(posedge rd_clk) f_rd_rst <= !rd_rst_n;

  // Start state after reset
  always_comb begin
    if (f_wr_rst) begin
      assert (wr_ptr == LenStep);
      assert (frame_start == LenStep);
      assert (!ignore_frame);
      assert (!write_frame_len);
      assert (frame_len_addr == '0);
      assert (frame_len_cnt == '0);
      assert (wr_frame_cnt == '0);
      assert (wr_frame_cnt_gray == '0);
      assert (rd_gray_mid == '0);
      assert (rd_gray_sync == '0);
    end
    if (f_rd_rst) begin
      assert (rd_ptr == '0);
      assert (rd_gray == '0);
      assert (rd_frame_cnt == '0);
      assert (!read_out);
      assert (frames_mid == '0);
      assert (wr_frame_cnt_sync == '0);
    end
  end
`else
  // Flops start at reset
  initial begin
    assume (wr_ptr == LenStep);
    assume (frame_start == LenStep);
    assume (!ignore_frame);
    assume (!write_frame_len);
    assume (frame_len_addr == '0);
    assume (frame_len_cnt == '0);
    assume (wr_frame_cnt == '0);
    assume (wr_frame_cnt_gray == '0);
    assume (rd_ptr == '0);
    assume (rd_gray == '0);
    assume (rd_frame_cnt == '0);
    assume (!read_out);
  end

  always_comb begin
    assume (wr_rst_n);
    assume (rd_rst_n);

    // Gap after stored frame
    if (LEN_ENTRIES != 0 && write_frame_len) assume (!wr_en);

    // Length entry
    if (LEN_ENTRIES == 0) assert (!write_frame_len);
    if (LEN_ENTRIES != 0) assert (frame_len_addr == f_start[AW-1:0]);

    // Gray copies
    assert (rd_gray == bin2gray(rd_ptr));
    assert (wr_frame_cnt_gray == bin2gray(wr_frame_cnt));

    // Ring order
    assert (o_rdmid <= o_rptr);
    assert (o_rptr <= o_start);
    assert (o_start <= o_wptr);
    assert (o_wptr <= DEPTH);
    assert (o_sync <= o_mid);
    assert (o_mid <= o_wrf);
    assert (o_wrf <= DEPTH);

    // Depth
    assert (f_fill <= DEPTH);
    if (f_fill == DEPTH) assert (full);

    // Frames
    assert ((rd_ptr == f_start) == (wr_frame_cnt == rd_frame_cnt_now));
    if (do_read) assert (rd_ptr != f_start);
    if (remove_frame) assert (wr_ptr_next == f_start + LenStep);
    if (remove_frame || ignore_frame) assert (!store_frame);
    if (read_out && !rd_last) assert (rd_ptr != f_start);

    // Drained means nothing unread
    if (tx_drained) assert (f_fill == LenStep && o_wrf == '0);
    if (f_fill == LenStep && o_rptr == '0) assert (tx_drained);

    // Last flags in memory
    f_ends = '0;
    for (int i = 0; i < DEPTH; i++) begin
      f_idx = AW'(i) - rd_ptr[AW-1:0];
      if (f_idx < f_used) f_ends = f_ends + f_mem[i][WIDTH];
      f_idx = AW'(i) - frame_start[AW-1:0];
      if (f_idx < f_word_cnt) assert (!f_mem[i][WIDTH]);
      if (f_used != 0 && AW'(i) == f_start[AW-1:0] - 1'b1) assert (f_mem[i][WIDTH]);
    end
    assert (f_ends == o_wrf);
  end

  logic f_end;
  logic f_full_seen;
  logic f_lost;
  logic f_good;
  logic f_good_last;

  assign f_end  = wr_en && wr_last;
  assign f_lost = f_full_seen || full;
  assign f_good = f_end && !f_lost && !wr_bad;

  initial assume (!f_full_seen && !f_good_last);

  always_ff @(posedge wr_clk) begin
    if (wr_en) f_full_seen <= f_lost && !wr_last;
    f_good_last <= f_good;
  end

  // One event per frame
  always_comb begin
    assert (drop_full == (f_end && f_lost));
    assert (drop_bad == (f_end && !f_lost && wr_bad));
    assert (count_frame == ((LEN_ENTRIES != 0) ? f_good_last : f_good));
    assert (ignore_frame == f_full_seen);
  end

  always @(posedge wr_clk) begin
    cover (drop_full && full && !wr_bad);
    cover (drop_full && !full);
    cover (drop_full && wr_bad);
    cover (drop_bad);
    cover (count_frame);
  end

  always @(posedge wr_clk) begin
    cover (full);
    cover (remove_frame && full);
    cover (remove_frame && wr_bad);
    cover (store_frame);
    cover (tx_drained && wr_frame_cnt != '0);
    cover (!tx_drained && f_fill == LenStep);
  end

  always @(posedge rd_clk) begin
    cover (read_out && rd_last);
    cover (o_wrf == 2);
  end

  if (LEN_ENTRIES != 0) begin : g_len_claims
    logic f_len_vld;
    logic [AW:0] f_len_ptr;
    logic [AW:0] f_len_off;
    logic [$bits(wr_len)-1:0] f_len_pend;
    logic [$bits(wr_len)-1:0] f_len_val;

    assign f_len_off = f_len_ptr - rd_ptr;

    initial assume (!f_len_vld);

    // Newest counted length
    always_ff @(posedge wr_clk) begin
      if (store_frame) f_len_pend <= wr_len;
      if (write_frame_len) begin
        f_len_vld <= 1'b1;
        f_len_ptr <= f_start;
        f_len_val <= f_len_pend;
      end
    end

    always_comb begin
      for (int i = 0; i < DEPTH; i++) begin
        if (f_len_vld && f_len_off < f_used && AW'(i) == f_len_ptr[AW-1:0]) begin
          assert (f_mem[i] == {1'b0, WIDTH'(f_len_val)});
        end
      end
    end

    always @(posedge wr_clk) begin
      cover (write_frame_len && full);
    end

    always @(posedge rd_clk) begin
      cover (f_len_vld && f_len_val != '0 && do_read && rd_ptr == f_len_ptr);
    end
  end
`endif
`endif

endmodule

`default_nettype wire
