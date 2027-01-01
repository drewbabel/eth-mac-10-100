`default_nettype none

`ifdef FORMAL
`ifndef RMII_PHY_IF_COVER
`define RMII_PHY_IF_LINK
`endif
`endif

module rmii_phy_if #(
    parameter int PREAMBLE_BYTES = 7,
    parameter int PAD_TO_BYTES = 60,
    parameter int GAP_BYTES = 12,
    parameter int MIN_FRAME_BYTES = 64,
    parameter int MAX_FRAME_BYTES = 1518,
    parameter int MAX_TAGGED_FRAME_BYTES = 1522
) (
    input wire clk,
    input wire rst_n,

    input wire speed_100,
    input wire loopback,

    input wire tx_valid,
    output logic tx_ready,
    input wire [7:0] tx_data,
    input wire tx_last,

    output logic [7:0] rx_data,
    output logic rx_valid,
    output logic rx_last,
    output logic rx_bad,

    output logic phy_tx_en,
    output logic [1:0] phy_txd,
    input wire phy_crs_dv,
    input wire [1:0] phy_rxd
);

  localparam int SlowDivisor = 10;

  logic tick_10;
  logic tick;
  logic rx_crs_dv;
  logic [$bits(phy_rxd)-1:0] rx_rxd;

`ifdef RMII_PHY_IF_LINK
  logic [7:0] f_cnt;
  logic [2:0] f_txstate;
  logic [1:0] f_txp;
  logic [7:0] f_txb;
  logic [7:0] f_txdb;
  logic f_txdl;
  logic f_txu;
  logic [31:0] f_txcrc;
  logic [15:0] f_txlow;
  logic f_txtq;
  logic [15:0] f_txticks;
  logic f_rif;
  logic [1:0] f_rxp;
  logic [15:0] f_rxb;
  logic [7:0] f_rnb;
  logic [39:0] f_rhb;
  logic [2:0] f_rmid;
  logic f_rcrs;
  logic [1:0] f_rrxd;
  logic f_rcrs_last;
  logic [1:0] f_rrxd_last;
  logic [31:0] f_rxcrc;
  logic f_rtag;
  logic f_ridle;
`endif

  tick_gen #(
      .DIVISOR(SlowDivisor)
  ) u_tick_gen (
`ifdef RMII_PHY_IF_LINK
      .f_cnt(f_cnt),
`endif
      .clk  (clk),
      .rst_n(rst_n),
      .clr  (1'b0),
      .tick (tick_10)
  );

  assign tick = speed_100 ? 1'b1 : tick_10;
  assign rx_crs_dv = loopback ? phy_tx_en : phy_crs_dv;
  assign rx_rxd = loopback ? phy_txd : phy_rxd;

  rmii_tx #(
      .PREAMBLE_BYTES(PREAMBLE_BYTES),
      .PAD_TO_BYTES(PAD_TO_BYTES),
      .GAP_BYTES(GAP_BYTES)
  ) u_tx (
`ifdef RMII_PHY_IF_LINK
      .f_state(f_txstate),
      .f_pair_cnt(f_txp),
      .f_byte_cnt(f_txb),
      .f_data_byte(f_txdb),
      .f_data_last(f_txdl),
      .f_underrun(f_txu),
      .f_crc_out(f_txcrc),
      .f_low_cnt(f_txlow),
      .f_tick_seen(f_txtq),
      .f_state_ticks(f_txticks),
`endif
      .clk(clk),
      .rst_n(rst_n),
      .tick(tick),
      .tx_valid(tx_valid),
      .tx_ready(tx_ready),
      .tx_data(tx_data),
      .tx_last(tx_last),
      .phy_tx_en(phy_tx_en),
      .phy_txd(phy_txd)
  );

  rmii_rx #(
      .MIN_FRAME_BYTES(MIN_FRAME_BYTES),
      .MAX_FRAME_BYTES(MAX_FRAME_BYTES),
      .MAX_TAGGED_FRAME_BYTES(MAX_TAGGED_FRAME_BYTES)
  ) u_rx (
`ifdef RMII_PHY_IF_LINK
      .f_in_frame(f_rif),
      .f_pair_cnt(f_rxp),
      .f_byte_cnt(f_rxb),
      .f_new_byte(f_rnb),
      .f_held_bytes(f_rhb),
      .f_mid(f_rmid),
      .f_crs_dv(f_rcrs),
      .f_rxd(f_rrxd),
      .f_crs_dv_last(f_rcrs_last),
      .f_rxd_last(f_rrxd_last),
      .f_crc_out(f_rxcrc),
      .f_has_tag(f_rtag),
      .f_idle_seen(f_ridle),
`endif
      .clk(clk),
      .rst_n(rst_n),
      .tick(tick),
      .phy_crs_dv(rx_crs_dv),
      .phy_rxd(rx_rxd),
      .rx_data(rx_data),
      .rx_valid(rx_valid),
      .rx_last(rx_last),
      .rx_bad(rx_bad)
  );

`ifdef FORMAL
  localparam int CrcBytes = 4;
  localparam int MaxData = MAX_TAGGED_FRAME_BYTES - CrcBytes;  // Largest TX_LEN
  localparam int PosBits = 12;
  localparam int MaxWait = 3;  // Clocks between words

  (* anyconst *) logic [PosBits-1:0] f_idx;  // Any byte position

  logic f_past_valid = 1'b0;
  logic f_in_frame;
  logic f_have;
  logic [1:0] f_wait_cnt;
  logic [1:0] f_tx_frames;
  logic [1:0] f_rx_frames;
  logic [PosBits-1:0] f_tx_cnt;
  logic [PosBits-1:0] f_rx_cnt;
  logic [PosBits-1:0] f_nd;  // Data bytes so far
  logic [7:0] f_byte;
  logic f_tx_xfer;

  assign f_tx_xfer = tx_valid && tx_ready;

  initial assume (!rst_n);

  always_comb begin
    // Changed only in reset
    assume (loopback);
`ifdef LINE_SPEED_10
    assume (!speed_100);
`else
    assume (speed_100);
`endif
    // From word_to_bytes
    if (f_past_valid && f_in_frame) assume (f_wait_cnt < 2'(MaxWait));
    if (tx_valid && f_tx_cnt == PosBits'(MaxData - 1)) assume (tx_last);
`ifdef RMII_PHY_IF_COVER
    if (f_past_valid) assume (rst_n && tx_valid && tx_data == f_idx[7:0]);  // Shorter search only
`endif
  end

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (f_past_valid && $past(rst_n) && rst_n && $past(tx_valid && !tx_ready)) begin
      assume (tx_valid && tx_data == $past(tx_data) && tx_last == $past(tx_last));
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      f_in_frame <= 1'b0;
      f_have <= 1'b0;
      f_wait_cnt <= '0;
      f_tx_frames <= '0;
      f_rx_frames <= '0;
      f_tx_cnt <= '0;
      f_rx_cnt <= '0;
      f_nd <= '0;
    end else begin
      f_wait_cnt <= (f_in_frame && !tx_valid) ? f_wait_cnt + 1'b1 : '0;
      if (f_tx_xfer) begin
        f_in_frame <= !tx_last;
        f_tx_cnt <= tx_last ? '0 : f_tx_cnt + 1'b1;
        f_nd <= f_tx_cnt + 1'b1;
        if (f_tx_cnt == '0) f_tx_frames <= f_tx_frames + 1'b1;
        if (f_tx_cnt == f_idx) f_byte <= tx_data;
        f_have <= (f_tx_cnt == f_idx) || (f_have && f_tx_cnt != '0);
      end
      if (rx_valid) begin
        f_rx_cnt <= rx_last ? '0 : f_rx_cnt + 1'b1;
        if (rx_last) f_rx_frames <= f_rx_frames + 1'b1;
      end
    end
  end

`ifdef RMII_PHY_IF_LINK
  // Expected line signal
  localparam logic [2:0] SIdle = 3'd0, SPre = 3'd1, SStart = 3'd2, SData = 3'd3, SPad = 3'd4,
      SCrc = 3'd5, SGap = 3'd6;

  typedef struct packed {
    logic [2:0] st;
    logic [1:0] pr;
    logic [7:0] bc;
    logic [PosBits-1:0] bp;  // Bytes since start byte
    logic [7:0] db;
    logic [31:0] crc;
  } line_t;

  function automatic logic [7:0] f_line_byte(input line_t s);
    logic [31:0] fcs;
    for (int i = 0; i < 32; i++) fcs[i] = ~s.crc[31-i];
    case (s.st)
      SPre: f_line_byte = 8'h55;
      SStart: f_line_byte = 8'hD5;
      SData: f_line_byte = s.db;
      SCrc: f_line_byte = fcs[8*s.bc[1:0]+:8];
      default: f_line_byte = '0;
    endcase
  endfunction

  function automatic logic [1:0] f_pair(input line_t s);
    logic [7:0] b;
    b = f_line_byte(s);
    f_pair = b[2*s.pr+:2];
  endfunction

  function automatic logic f_send(input logic [2:0] st);
    f_send = (st == SPre) || (st == SStart) || (st == SData) || (st == SPad) || (st == SCrc);
  endfunction

  localparam int MaxFrameTicks =
      4 * (PREAMBLE_BYTES + 1 + MaxData + CrcBytes + GAP_BYTES);  // Longest frame and gap

  logic f_rst_gap;  // Gap after reset
  logic f_gap_end;
  logic [2:0] f_txs;
  logic [PosBits-1:0] f_bpos;
  logic [PosBits-1:0] f_body;
  line_t f_now;
  line_t g0;
  line_t g1;
  line_t g2;
  line_t g3;
  line_t d;  // Pair at receiver
  logic [15:0] f_busy_ticks;  // Since leaving idle

  assign f_gap_end = f_txstate == SGap && f_txp == 2'd3 && f_txb == 8'(GAP_BYTES - 1);
  assign f_txs = f_rst_gap ? SIdle : f_txstate;
  assign f_body = (f_nd < PosBits'(PAD_TO_BYTES)) ? PosBits'(PAD_TO_BYTES) : f_nd;
  assign f_now = {f_txs, f_txp, f_txb, f_bpos, f_txdb, f_txcrc};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      f_rst_gap <= 1'b1;
      f_bpos <= '0;
      g0 <= '0;
      g1 <= '0;
      g2 <= '0;
      g3 <= '0;
      f_busy_ticks <= '0;
    end else if (tick) begin
      f_busy_ticks <= (f_txstate == SIdle || f_gap_end) ? '0 : f_busy_ticks + 1'b1;
      g0 <= f_now;
      g1 <= g0;
      g2 <= g1;
      g3 <= g2;
      if (f_txs == SStart) f_bpos <= '0;
      else if ((f_txs == SData || f_txs == SPad || f_txs == SCrc) && f_txp == 2'd3) begin
        f_bpos <= f_bpos + 1'b1;
      end
      if (f_gap_end) f_rst_gap <= 1'b0;
    end
  end

`ifdef LINE_SPEED_10
  assign d = g1;
  wire f_phase0 = (f_cnt == 8'd0);
  wire [9:0] f_flush = 10'd0;  // Ticks to empty
`else
  assign d = g3;
  wire f_phase0 = 1'b1;
  wire [9:0] f_flush = 10'd2;  // Ticks to empty
`endif

  // Residue after k pairs
  logic [5:0] f_kidx;
  logic [31:0] f_kval;

  assign f_kidx = {1'b0, d.bc[1:0], d.pr, 1'b0};
  assign f_kval =
      (f_kidx == 6'd0) ? 32'h00000000 :
      (f_kidx == 6'd2) ? 32'h0D4326D9 :
      (f_kidx == 6'd4) ? 32'h384FBDBD :
      (f_kidx == 6'd6) ? 32'hEC7DD02D :
      (f_kidx == 6'd8) ? 32'hB1F740B4 :
      (f_kidx == 6'd10) ? 32'hC31C1F67 :
      (f_kidx == 6'd12) ? 32'h0C707D9C :
      (f_kidx == 6'd14) ? 32'h3C82D0A9 :
      (f_kidx == 6'd16) ? 32'hFF48647D :
      (f_kidx == 6'd18) ? 32'hFD2191F4 :
      (f_kidx == 6'd20) ? 32'hF48647D0 :
      (f_kidx == 6'd22) ? 32'hD2191F40 :
      (f_kidx == 6'd24) ? 32'h48647D00 :
      (f_kidx == 6'd26) ? 32'h2813CF6E :
      (f_kidx == 6'd28) ? 32'hAD0C1B61 :
      32'hB0F17033;

  // Type bytes of frame
  logic [7:0] f_type_high;
  logic [7:0] f_type_low;
  logic f_tagged;
  logic f_too_long;

  always_ff @(posedge clk) begin
    if (tick && (d.st == SData || d.st == SPad) && d.pr == 2'd3) begin
      if (d.bp == PosBits'(12)) f_type_high <= f_line_byte(d);
      if (d.bp == PosBits'(13)) f_type_low <= f_line_byte(d);
    end
  end

  assign f_tagged = f_type_high == 8'h81 && f_type_low == 8'h00;
  assign f_too_long = 32'(f_body) + CrcBytes >
      ((f_tagged && f_body > PosBits'(13)) ? MAX_TAGGED_FRAME_BYTES : MAX_FRAME_BYTES);

  wire f_exp_in = d.st == SData || d.st == SPad || d.st == SCrc ||
      (d.st == SGap && d.bc == '0 && d.pr == 2'd0);
  wire f_end = d.st == SGap && d.bc == '0 && d.pr == 2'd1;
  wire [9:0] f_tpos = {f_txb, f_txp};
  wire [9:0] f_dpos = {d.bc, d.pr};
  wire [7:0] f_dbyte = f_line_byte(d);
  wire [7:0] f_want = f_have ? f_byte : 8'h00;  // Padding is zero
  wire f_idx_in = f_idx < ((d.st == SCrc || d.st == SGap) ? f_body : d.bp);

  always_comb begin
    if (f_past_valid && rst_n) begin
      // Transmitter
      assert (!f_txu);
      assert (f_txstate <= SGap);
      if (f_rst_gap) assert (f_txstate == SGap && f_tx_frames == '0);
      if (f_txstate == SIdle) assert (f_tpos == '0);
      if (f_txs == SPre) assert (f_txb < 8'(PREAMBLE_BYTES));
      if (f_txs == SStart) assert (f_txb == '0);
      if (f_txstate == SGap) assert (f_txb < 8'(GAP_BYTES));
      if (f_txs == SPre || f_txs == SStart) assert (tx_valid);
      assert (f_in_frame == (f_txs == SData && !f_txdl));
      assert (f_tx_cnt == (f_in_frame ? f_nd : '0));
      if (f_txs == SData) begin
        assert (f_nd == f_bpos + 1'b1 && f_nd <= PosBits'(MaxData));
        if (f_in_frame) assert (f_nd < PosBits'(MaxData));
        assert (f_txb == ((f_bpos >= PosBits'(PAD_TO_BYTES - 1)) ?
                          8'(PAD_TO_BYTES - 1) : f_bpos[7:0]));
      end
      if (f_txs == SPad) begin
        assert (f_txb == f_bpos[7:0] && f_bpos < PosBits'(PAD_TO_BYTES));
        assert (f_nd != '0 && f_bpos >= f_nd);
        assert (f_txticks == 16'({f_bpos - f_nd, f_txp}));
      end
      if (f_txs == SCrc) begin
        assert (f_txb < 8'(CrcBytes) && f_bpos == f_body + PosBits'(f_txb));
      end
      if (f_txs == SGap) assert (f_bpos == f_body + PosBits'(CrcBytes));
      if (f_txs == SCrc || f_txs == SGap) assert (f_nd != '0 && f_nd <= PosBits'(MaxData));
      if (f_txs == SData || f_txs == SPad || f_txs == SCrc || f_txs == SGap) begin
        assert (f_have == (f_idx < f_nd));
      end
      if (f_txs == SData && f_bpos == f_idx) assert (f_txdb == f_byte);
      if (f_txs == SPre || f_txs == SStart || f_txs == SCrc || f_txstate == SGap) begin
        assert (f_txticks == 16'(f_tpos));
      end
      if (f_in_frame && f_wait_cnt != '0) begin
`ifdef LINE_SPEED_10
        assert (f_txp == 2'd0 && f_cnt == 8'(f_wait_cnt));
`else
        assert (f_txp == f_wait_cnt);
`endif
      end

      // Every frame ends
      assert (f_busy_ticks < 16'(MaxFrameTicks));
      if (f_txs == SIdle || f_txs == SPre) assert (f_busy_ticks == 16'(f_tpos));
      if (f_txs == SStart) assert (f_busy_ticks == 16'(4 * PREAMBLE_BYTES) + 16'(f_tpos));
      if (f_txs == SData || f_txs == SPad || f_txs == SCrc) begin
        assert (f_busy_ticks == 16'(4 * PREAMBLE_BYTES + 4) + 16'({f_bpos, f_txp}));
      end
      if (f_txs == SGap) begin
        assert (f_busy_ticks == 16'(4 * PREAMBLE_BYTES + 4) + 16'({f_bpos, 2'd0}) + 16'(f_tpos));
      end

      // Gap counter
      if (f_rst_gap) assert (17'(f_txlow) + 17'(f_txtq) >= 17'(f_tpos));
      if (f_txstate == SIdle) assert (f_txlow >= 16'(4 * GAP_BYTES - 1) + 16'(!f_txtq));
      if (f_txs == SPre && f_tpos == '0) begin
        assert (f_txlow >= 16'(4 * GAP_BYTES) + 16'(!f_txtq));
      end
      if (f_txs == SPre && f_tpos == 10'd1) begin
        assert (f_txtq ? f_txlow >= 16'(4 * GAP_BYTES) : f_txlow == '0);
      end
      if ((f_txs == SPre && f_tpos >= 10'd2) || f_txs == SStart || f_txs == SData ||
          f_txs == SPad || f_txs == SCrc || (f_txs == SGap && f_tpos == '0)) begin
        assert (f_txlow == '0);
      end
      if (f_txs == SGap && f_tpos != '0) begin
        assert (f_txlow == 16'(f_tpos) - 16'd1 + 16'(!f_txtq));
      end

      // Pins and synchronizer
      assert (phy_tx_en == f_send(g0.st));
      assert (phy_txd == f_pair(g0));
      assert (f_rcrs_last == (f_send(d.st) || (f_rst_gap && f_tpos <= f_flush)));
      assert (f_ridle == !(f_rst_gap && f_tpos <= f_flush + 10'd1));
      assert (f_rrxd_last == f_pair(d));
`ifdef LINE_SPEED_10
      assert (f_cnt <= 8'd9);
      assert (f_rmid == ((f_cnt == '0) ? {f_rcrs_last, f_rrxd_last} : {phy_tx_en, phy_txd}));
      assert ({f_rcrs, f_rrxd} ==
              ((f_cnt <= 8'd1) ? {f_rcrs_last, f_rrxd_last} : {phy_tx_en, phy_txd}));
`else
      assert (f_rmid == {f_send(g1.st) || (f_rst_gap && f_tpos == '0), f_pair(g1)});
      assert ({f_rcrs, f_rrxd} == {f_send(g2.st) || (f_rst_gap && f_tpos <= 10'd1), f_pair(g2)});
`endif

      // Receiver framing
      assert (f_rif == f_exp_in);
      assert (f_rxp == (f_exp_in ? d.pr : 2'd0));
      if (f_exp_in) assert (f_rxb == 16'(d.bp));
      if (d.st == SPre) begin
        if (f_dpos == 10'd0) assert (f_rnb[7:6] == 2'b00);
        else if (f_dpos == 10'd1) assert (f_rnb[7:4] == 4'b0100);
        else if (f_dpos == 10'd2) assert (f_rnb[7:2] == 6'b010100);
        else if (f_dpos == 10'd3) assert (f_rnb == 8'h54);
        else assert (f_rnb == 8'h55);
      end
      if (d.st == SStart) assert (f_rnb == 8'h55);
      if (d.st == SGap && d.bc == '0) assert (d.bp == f_body + PosBits'(CrcBytes));
      if (d.st == SCrc) assert (d.bp == f_body + PosBits'(d.bc));

      // Checksum link
      if (d.st == SData || d.st == SPad) assert (f_rxcrc == d.crc);
      if (d.st == SCrc) assert (f_rxcrc == ((d.crc << f_kidx) ^ f_kval));
      if (d.st == SGap && f_dpos == '0) assert (f_rxcrc == 32'hC704DD7B);

      // Byte being received
      if (d.st == SData || d.st == SPad || d.st == SCrc) begin
        if (d.pr == 2'd1) assert (f_rnb[7:6] == f_dbyte[1:0]);
        if (d.pr == 2'd2) assert (f_rnb[7:4] == f_dbyte[3:0]);
        if (d.pr == 2'd3) assert (f_rnb[7:2] == f_dbyte[5:0]);
      end
      if (d.st == SData && d.bp == f_idx) assert (f_have && d.db == f_byte);
      if (f_exp_in) begin
        for (int i = 0; i < 5; i++) begin
          if (f_idx_in && d.bp + PosBits'(i) == f_idx + PosBits'(5)) begin
            assert (f_rhb[8*i+:8] == f_want);
          end
        end
        if (d.bp == PosBits'(13)) assert (f_rhb[39:32] == f_type_high);
        assert (f_rtag == (f_tagged && d.bp > PosBits'(13)));
      end

      // Receiver outputs
      assert (rx_valid == (f_phase0 && ((f_exp_in && d.pr == '0 && d.bp >= PosBits'(6)) || f_end)));
      if (f_exp_in || (f_end && rx_valid)) begin
        assert (f_rx_cnt == ((d.bp >= PosBits'(6)) ?
                             d.bp - PosBits'(5) - PosBits'(rx_valid && !f_end) : '0));
        assert (f_tx_frames == f_rx_frames + 1'b1);
      end else begin
        assert (f_rx_cnt == '0);
        assert (f_tx_frames == f_rx_frames + 2'(f_txs == SData || f_txs == SPad || f_txs == SCrc));
      end
    end
  end

  // Enable covers the frame
  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      if (f_tx_xfer || f_in_frame) assert (phy_tx_en);
      if ($past(rst_n && f_tx_xfer)) assert (phy_tx_en);
    end
  end

  // Waiting frame starts
  always_ff @(posedge clk) begin
    if (f_past_valid && $past(rst_n && tick && tx_valid && f_txstate == 3'd0)) begin
      assert (f_txstate == 3'd1);
    end
  end
`endif

  // Received as sent
  always_comb begin
    if (f_past_valid && rst_n) begin
`ifdef RMII_PHY_IF_LINK
      assert (rx_last == (rx_valid && f_rx_cnt == f_body - 1'b1 && !f_in_frame));
      assert (rx_bad == (rx_last && f_too_long));
      if (rx_valid && f_rx_cnt == f_idx) assert (rx_data == f_want);
`endif
      // Before the next frame
      if (f_tx_xfer && f_tx_cnt == '0) assert (f_tx_frames == f_rx_frames);
      if (rx_valid) assert (f_tx_frames == f_rx_frames + 1'b1);
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      cover (rx_last && !rx_bad && f_rx_frames == 2'd1);
      cover (rx_last && rx_bad);
      cover (rx_valid && f_rx_frames == 2'd1 && f_rx_cnt == f_idx && f_have && f_idx == 1);
    end
  end
`endif

endmodule

`default_nettype wire
