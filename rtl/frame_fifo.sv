`default_nettype none

module frame_fifo #(
    parameter int WIDTH = 8,
    parameter int DEPTH = 2048,
    parameter int LEN_ENTRIES = 0,
    parameter int AW = $clog2(DEPTH)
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

`ifndef QUARTUS
  if (LEN_ENTRIES > 1 || (LEN_ENTRIES == 1 && WIDTH < $bits(wr_len))) begin : g_len_check
    $error("LEN_ENTRIES is 0 or 1 and a length entry needs WIDTH as wide as wr_len");
  end

  // Gray code pointers
  if (DEPTH < 2 || (DEPTH & (DEPTH - 1)) != 0) begin : g_depth_check
    $error("DEPTH has to be a power of two, at least 2");
  end
`endif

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
`ifdef FRAME_FIFO_ANY_WORD
  localparam int MemPorts = 2;
`else
  localparam int MemPorts = DEPTH + 2;
`endif
  logic [MemPorts-1:0][AW-1:0] f_mem_addr;
  logic [MemPorts-1:0][WIDTH:0] f_mem;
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

  // Bad beats full
  assign end_frame = wr_en && wr_last;
  assign drop_full = end_frame && !wr_bad && (ignore_frame || full);
  assign drop_bad = end_frame && wr_bad;
  assign rd_ptr_wr = gray2bin(rd_gray_sync);
  assign wr_fill_cnt = wr_ptr - rd_ptr_wr;
  assign full = (wr_fill_cnt >= ($bits(wr_fill_cnt))'(DEPTH - LEN_ENTRIES));

  // +1 for length
  assign tx_fits = (DEPTH - 32'(wr_fill_cnt) >= MaxDataWords + 1 + 32'(wr_en));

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
`ifdef FORMAL
      .F_PORTS(MemPorts),
`endif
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
      .f_addr(f_mem_addr),
      .f_word(f_mem)
`endif
  );

`ifdef FORMAL
  localparam int MaxFrameWords = MaxDataWords + 1;  // Length word first

  (* gclk *) logic f_gclk;
  (* anyconst *) logic [AW:0] f_num;  // Any word position

  logic f_init = 1'b1;
  logic f_any_up;
  logic f_wr_held = 1'b0;
  logic f_rd_held = 1'b0;
  logic f_live;

  assign f_any_up = wr_rst_n || rd_rst_n;
  assign f_live   = f_any_up || (f_wr_held && f_rd_held);

  // From fifo_reset
  initial assume (!f_any_up);

  always_ff @(posedge f_gclk) begin
    f_init <= 1'b0;
    if (!f_init && $fell(wr_rst_n)) assume (!rd_rst_n);
    if (!f_init && $fell(rd_rst_n)) assume (!wr_rst_n);
  end

  always_ff @(posedge f_any_up) assume (f_wr_held && f_rd_held);

  always_ff @(posedge wr_clk, posedge f_any_up) begin
    if (f_any_up) f_wr_held <= 1'b0;
    else f_wr_held <= 1'b1;
  end

  always_ff @(posedge rd_clk, posedge f_any_up) begin
    if (f_any_up) f_rd_held <= 1'b0;
    else f_rd_held <= 1'b1;
  end

  // Gap after stored frame
  always_comb if (LEN_ENTRIES != 0 && write_frame_len) assume (!wr_en);

  // Expected write side
  logic f_end;
  logic f_full_seen;
  logic f_lost;
  logic f_good;
  logic f_good_last;
  logic f_store;
  logic [AW:0] f_kept;  // Words of kept frames
  logic [AW:0] f_open_cnt;  // Words of open frame
  logic [AW:0] f_wr_pos;
  logic [AW:0] f_wr_fill;
  logic [AW:0] f_frames;
  logic [AW:0] f_rd_mid;
  logic [AW:0] f_rd_seen;
  logic [WIDTH:0] f_open_word;
  logic [WIDTH:0] f_kept_word;

  // Expected read side
  logic f_read;
  logic f_read_last;
  logic f_got;
  logic f_mid;
  logic f_mid_now;  // Frame partly read
  logic [WIDTH:0] f_got_word;
  logic [AW:0] f_rd_cnt;
  logic [AW:0] f_rd_frames;
  logic [AW:0] f_rd_frames_now;
  logic [AW:0] f_frames_mid;
  logic [AW:0] f_frames_seen;

  assign f_end = wr_en && wr_last;
  assign f_lost = f_full_seen || full;
  assign f_good = f_end && !f_lost && !wr_bad;
  assign f_store = (LEN_ENTRIES != 0) ? f_good_last : f_good;
  assign f_wr_pos = f_kept + LenStep + f_open_cnt;
  assign f_wr_fill = f_wr_pos - f_rd_seen;

  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) begin
      f_full_seen <= 1'b0;
      f_good_last <= 1'b0;
      f_kept <= '0;
      f_open_cnt <= '0;
      f_frames <= '0;
      f_rd_mid <= '0;
      f_rd_seen <= '0;
    end else begin
      f_good_last <= f_good;
      f_frames <= f_frames + f_store;
      f_rd_mid <= f_rd_cnt;
      f_rd_seen <= f_rd_mid;
      if (wr_en) begin
        f_full_seen <= f_lost && !wr_last;
        f_open_cnt  <= (f_lost || wr_last) ? '0 : f_open_cnt + 1'b1;
        if (f_wr_pos == f_num) f_open_word <= {wr_last, wr_data};
      end
      if (f_good) begin
        f_kept <= f_wr_pos + 1'b1;
        if (LEN_ENTRIES != 0 && f_num == f_kept) f_kept_word <= {1'b0, WIDTH'(wr_len)};
        else if (f_num == f_wr_pos) f_kept_word <= {wr_last, wr_data};
        else if (f_num - f_kept < f_wr_pos - f_kept) f_kept_word <= f_open_word;
      end
    end
  end

  assign f_read = rd_en && !empty;
  assign f_rd_frames_now = f_rd_frames + (f_read_last && rd_last);
  assign f_mid_now = f_read_last ? !rd_last : f_mid;

  always_ff @(posedge rd_clk) begin
    if (!rd_rst_n) begin
      f_read_last <= 1'b0;
      f_mid <= 1'b0;
      f_got <= 1'b0;
      f_rd_cnt <= '0;
      f_rd_frames <= '0;
      f_frames_mid <= '0;
      f_frames_seen <= '0;
    end else begin
      f_read_last <= f_read;
      f_mid <= f_mid_now;
      f_rd_cnt <= f_rd_cnt + f_read;
      f_rd_frames <= f_rd_frames_now;
      f_frames_mid <= f_frames;
      f_frames_seen <= f_frames_mid;
      if (f_read) begin
        f_got <= (f_rd_cnt == f_num);
        f_got_word <= f_kept_word;
      end
    end
  end

  always_comb begin
    if (f_live) begin
      // Kept words in order
      if (f_read) assert (f_rd_cnt != f_kept);
      if (f_got) assert ({rd_last, rd_data} == f_got_word);

      // Whole frames only
      if (f_mid_now) assert (!empty);

      // Two edges to cross
      assert (empty == (f_frames_seen == f_rd_frames_now));
      assert ((f_rd_cnt == f_kept) == (f_frames + write_frame_len == f_rd_frames_now));
      if (!write_frame_len) begin
        assert (full == (32'(f_wr_fill) >= DEPTH - LEN_ENTRIES));
        assert (tx_drained == (f_kept == f_rd_seen && f_open_cnt == '0));
      end

      // One event per frame
      assert (drop_full == (f_end && f_lost && !wr_bad));
      assert (drop_bad == (f_end && wr_bad));
      assert (count_frame == f_store);
    end
  end

  // Longest frame fits
  logic [$clog2(MaxFrameWords+1)-1:0] f_fit_cnt;
  logic [$clog2(MaxFrameWords+1)-1:0] f_fit_now;

  assign f_fit_now = tx_fits ? $bits(f_fit_now)'(MaxFrameWords) : f_fit_cnt;

  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) f_fit_cnt <= '0;
    else if (tx_fits) f_fit_cnt <= $bits(f_fit_cnt)'(MaxFrameWords);
    else f_fit_cnt <= f_fit_cnt - (wr_en && f_fit_cnt != '0);
  end

  always_comb begin
    if (f_live && LEN_ENTRIES == 0) begin
      if (f_fit_now != '0) assert (!full);
      assert (32'(f_fit_cnt) <= DEPTH - 32'(wr_fill_cnt));
    end
  end

  // Accesses to one address
  logic f_mem_wr;
  logic f_num_wr;
  logic f_num_rd;
  logic f_wr_clk_q;
  logic f_rd_clk_q;
  logic f_num_wr_q;
  logic f_num_rd_q;
  logic f_wr_rose;
  logic f_rd_rose;
  logic f_wrote;  // Since last rd_clk edge
  logic f_wrote_q;
  logic f_took;  // Since last wr_clk edge
  logic f_took_q;

  assign f_mem_wr = mem_wr_en && (!full || write_frame_len);
  assign f_num_wr = wr_rst_n && f_mem_wr && (mem_wr_addr == f_num[AW-1:0]);
  assign f_num_rd = rd_rst_n && f_read && (rd_ptr == f_num);

  always_ff @(posedge f_gclk) begin
    f_wr_clk_q <= wr_clk;
    f_rd_clk_q <= rd_clk;
    f_num_wr_q <= f_num_wr;
    f_num_rd_q <= f_num_rd;
    f_wrote_q  <= f_wrote;
    f_took_q   <= f_took;
  end

  assign f_wr_rose = !f_init && wr_clk && !f_wr_clk_q;
  assign f_rd_rose = !f_init && rd_clk && !f_rd_clk_q;
  assign f_wrote = f_live && ((f_wr_rose && f_num_wr_q) || (!f_init && f_wrote_q && !f_rd_rose));
  assign f_took = f_live && ((f_rd_rose && f_num_rd_q) || (!f_init && f_took_q && !f_wr_rose));

  // Never one address together
  always_comb begin
    if (f_live) begin
      assert (!(f_num_wr && f_num_rd));
      if (f_num_rd) assert (!f_wrote);
      if (f_num_wr) assert (!f_took);
    end
  end

  // Single bit gray steps
  always_ff @(posedge f_gclk) begin
    if (!f_init && $past(f_live) && f_live && rd_rst_n && wr_rst_n) begin
      assert ($countones(rd_gray ^ $past(rd_gray)) <= 32'(f_rd_rose));
      assert ($countones(wr_frame_cnt_gray ^ $past(wr_frame_cnt_gray)) <= 32'(f_wr_rose));
    end
  end

  // Induction helpers
  logic [AW:0] f_start;
  logic [AW:0] f_used;
  logic [AW:0] f_num_off;
  logic [AW:0] o_rdmid;
  logic [AW:0] o_rptr;
  logic [AW:0] o_start;
  logic [AW:0] o_wptr;
  logic [AW:0] o_sync;
  logic [AW:0] o_mid;
  logic [AW:0] o_wrf;

  // Frame number per word
  logic [AW:0] f_tag[DEPTH];
  logic [AW:0] f_num_tag;
  logic [AW:0] f_num_tag_next;
  logic [AW:0] f_rd_tag;
  logic [AW:0] f_rd_tag_next;
  logic [AW-1:0] f_num_next;
  logic [AW-1:0] f_rd_next;

  assign f_num_next = f_num[AW-1:0] + 1'b1;
  assign f_rd_next = rd_ptr[AW-1:0] + 1'b1;
  assign f_num_tag = f_tag[f_num[AW-1:0]];
  assign f_num_tag_next = f_tag[f_num_next];
  assign f_rd_tag = f_tag[rd_ptr[AW-1:0]];
  assign f_rd_tag_next = f_tag[f_rd_next];

  always_ff @(posedge wr_clk) if (f_mem_wr) f_tag[mem_wr_addr] <= wr_frame_cnt;

  assign f_start = frame_start - LenStep;
  assign f_used = f_start - rd_ptr;
  assign f_num_off = f_num - rd_ptr;

  // Offsets from oldest view
  assign o_rdmid = f_rd_mid - f_rd_seen;
  assign o_rptr = rd_ptr - f_rd_seen;
  assign o_start = f_start - f_rd_seen;
  assign o_wptr = wr_ptr - f_rd_seen;
  assign o_sync = f_frames_seen - rd_frame_cnt_now;
  assign o_mid = f_frames_mid - rd_frame_cnt_now;
  assign o_wrf = wr_frame_cnt - rd_frame_cnt_now;

  // True of every word
  function automatic logic word_ok(input logic [AW:0] pos, input logic last, input logic [AW:0] tag,
                                   input logic [AW:0] tag_next);
    logic [AW:0] next;
    logic [AW:0] left;
    logic [AW:0] left_next;
    next = pos + 1'b1;
    left = wr_frame_cnt - tag;
    left_next = wr_frame_cnt - tag_next;
    word_ok = 1'b1;
    if (pos - rd_ptr < f_used) begin
      if (left == '0 || left > f_start - pos) word_ok = 1'b0;
      if (next == f_start) begin
        if (!last || left != 1) word_ok = 1'b0;
      end else begin
        if (left_next != left - last) word_ok = 1'b0;
        if (left_next == '0 || left_next > f_start - next) word_ok = 1'b0;
      end
    end
    if (pos - frame_start < wr_ptr - frame_start) begin
      if (left != '0 || last != (write_frame_len && next == wr_ptr)) word_ok = 1'b0;
    end
    if (next - frame_start < wr_ptr - frame_start && left_next != '0) word_ok = 1'b0;
  endfunction

`ifdef FRAME_FIFO_ANY_WORD
  // Asserted below for f_num
  assign f_mem_addr = {rd_ptr[AW-1:0], f_num[AW-1:0]};

  logic f_rd_ok = 1'b1;
  always_ff @(posedge f_gclk) begin
    f_rd_ok <= !f_live || word_ok(rd_ptr, f_mem[1][WIDTH], f_rd_tag, f_rd_tag_next);
  end
  always_comb assume (f_rd_ok);
`else
  // Asserted for every word
  logic [DEPTH-1:0][AW-1:0] f_all_addr;
  assign f_mem_addr = {f_all_addr, rd_ptr[AW-1:0], f_num[AW-1:0]};

  for (genvar i = 0; i < DEPTH; i++) begin : g_every_word
    logic [AW:0] pos;
    logic [AW-1:0] next_addr;
    assign pos = rd_ptr + (AW + 1)'(i);
    assign next_addr = pos[AW-1:0] + 1'b1;
    assign f_all_addr[i] = pos[AW-1:0];
    always_comb begin
      if (f_live) assert (word_ok(pos, f_mem[i+2][WIDTH], f_tag[pos[AW-1:0]], f_tag[next_addr]));
    end
  end
`endif

  always_comb begin
    // Start state after reset
    if (f_wr_held || (f_live && !wr_rst_n)) begin
      assert (wr_ptr == LenStep && frame_start == LenStep && !ignore_frame && !write_frame_len);
      assert (wr_frame_cnt == '0 && wr_frame_cnt_gray == '0);
      assert (frame_len_addr == '0 && frame_len_cnt == '0);
      assert (rd_gray_mid == '0 && rd_gray_sync == '0 && f_rd_mid == '0 && f_rd_seen == '0);
      assert (f_kept == '0 && f_open_cnt == '0 && !f_full_seen && !f_good_last);
      assert (f_frames == '0 && f_fit_cnt == '0);
    end
    if (f_rd_held || (f_live && !rd_rst_n)) begin
      assert (rd_ptr == '0 && rd_gray == '0 && rd_frame_cnt == '0 && !read_out);
      assert (frames_mid == '0 && wr_frame_cnt_sync == '0);
      assert (f_rd_cnt == '0 && f_rd_frames == '0 && !f_read_last && !f_mid && !f_got);
      assert (f_frames_mid == '0 && f_frames_seen == '0);
    end

    if (f_live) begin
      // Design against expected
      assert (rd_ptr == f_rd_cnt);
      assert (rd_frame_cnt == f_rd_frames);
      assert (read_out == f_read_last);
      assert (wr_frame_cnt == f_frames);
      assert (rd_gray_mid == bin2gray(f_rd_mid) && rd_gray_sync == bin2gray(f_rd_seen));
      assert (f_rd_seen == rd_ptr_wr);
      assert (frames_mid == bin2gray(f_frames_mid));
      assert (wr_frame_cnt_sync == bin2gray(f_frames_seen));
      assert (f_frames_seen == wr_frame_cnt_rd);
      assert (ignore_frame == f_full_seen);
      assert (write_frame_len == (LEN_ENTRIES != 0 && f_good_last));
      if (ignore_frame || write_frame_len) assert (f_open_cnt == '0);
      if (write_frame_len) begin
        assert (wr_ptr == f_kept && wr_ptr != frame_start && !ignore_frame);
      end else begin
        assert (f_start == f_kept && wr_ptr == f_wr_pos);
      end
      if (LEN_ENTRIES != 0) assert (frame_len_addr == f_start[AW-1:0]);

      // Gray copies
      assert (rd_gray == bin2gray(rd_ptr));
      assert (wr_frame_cnt_gray == bin2gray(wr_frame_cnt));

      // Ring order
      assert (o_rdmid <= o_rptr);
      assert (o_rptr <= o_start);
      assert (o_start <= o_wptr && o_start + LenStep <= o_wptr);
      assert (o_wptr <= DEPTH - write_frame_len);
      assert (o_sync <= o_mid);
      assert (o_mid <= o_wrf);
      assert (o_wrf <= f_used);
      if (f_used == '0) assert (o_wrf == '0);
      else assert (f_rd_tag == rd_frame_cnt_now);

      // Chosen word in memory
      assert (word_ok(f_num, f_mem[0][WIDTH], f_num_tag, f_num_tag_next));
      if (f_num_off < f_kept - rd_ptr) begin
        if (write_frame_len && f_num == f_start) begin
          assert (f_kept_word == {1'b0, WIDTH'(frame_len_cnt)});
        end else begin
          assert (f_kept_word == f_mem[0]);
        end
      end
      if (f_num - frame_start < f_open_cnt) assert (f_open_word == f_mem[0]);

      // Chosen word crossing
      if (f_wrote && f_num_off < f_used) assert (f_num_tag - rd_frame_cnt_now >= o_mid);
      if (f_took) assert (f_num - f_rd_mid < rd_ptr - f_rd_mid);
    end
  end

  // Drops and wraps
  logic f_dropped;
  logic f_wrapped;

  always_ff @(posedge wr_clk) begin
    if (!wr_rst_n) f_dropped <= 1'b0;
    else if (drop_full || drop_bad) f_dropped <= 1'b1;
  end

  always_ff @(posedge rd_clk) begin
    if (!rd_rst_n) f_wrapped <= 1'b0;
    else if (f_read && f_rd_cnt[AW-1:0] == '1) f_wrapped <= 1'b1;
  end

  always_ff @(posedge wr_clk) begin
    if (wr_rst_n) begin
      cover (drop_full && full && !wr_bad);
      cover (drop_full && !full);
      cover (drop_bad && f_lost);
      cover (drop_bad && f_open_cnt != '0);
      cover (remove_frame && full && !wr_last);
      cover (tx_drained && wr_frame_cnt != '0);
      cover (!tx_drained && f_kept == f_rd_cnt && f_open_cnt == '0);
      cover (LEN_ENTRIES == 0 || (write_frame_len && full));
    end
  end

  always_ff @(posedge rd_clk) begin
    if (rd_rst_n) begin
      cover (o_wrf == 2);
      cover (f_got && f_dropped && f_wrapped && rd_last && rd_data != '0);
      cover (f_got && f_wrapped && f_full_seen);
      cover (LEN_ENTRIES == 0 || (f_got && f_dropped && f_num == '0 && rd_data != '0));
    end
  end
`endif

endmodule

`default_nettype wire
