`default_nettype none

module rmii_rx #(
    parameter int MIN_FRAME_BYTES = 64,
    parameter int MAX_FRAME_BYTES = 1518,
    parameter int MAX_TAGGED_FRAME_BYTES = 1522
) (
`ifdef FORMAL
    output logic f_in_frame,
    output logic [1:0] f_pair_cnt,
    output logic [15:0] f_byte_cnt,
    output logic [7:0] f_new_byte,
    output logic [39:0] f_held_bytes,
    output logic [2:0] f_mid,
    output logic f_crs_dv,
    output logic [1:0] f_rxd,
    output logic f_crs_dv_last,
    output logic [1:0] f_rxd_last,
    output logic [31:0] f_crc_out,
    output logic f_has_tag,
    output logic f_idle_seen,
`endif

    input wire clk,
    input wire rst_n,
    input wire tick,

    input wire phy_crs_dv,
    input wire [1:0] phy_rxd,

    output logic [7:0] rx_data,
    output logic rx_valid,
    output logic rx_last,
    output logic rx_bad
);

  // Ethernet spec
  localparam logic [7:0] StartByte = 8'hD5;
  localparam logic [15:0] TagType = 16'h8100;
  localparam int TagIndex = 12;  // First type byte
  localparam logic [31:0] CrcResidue = 32'hC704_DD7B;  // Good frame result

  localparam int PairsPerByte = $bits(rx_data) / $bits(phy_rxd);
  localparam int CrcBytes = 4;
  localparam int HoldBytes = CrcBytes + 1;  // Checksum plus last

  logic crs_low;
  logic crs_dv;
  logic crs_dv_last;
  logic pair_valid;
  logic line_end;
  logic [$bits(phy_rxd)-1:0] rxd;
  logic [$bits(phy_rxd)-1:0] rxd_last;
  logic [$bits(phy_rxd)-1:0] pair_in;
  logic idle_seen;  // Line quiet since reset
  logic frame_start;
  logic in_frame;
  logic [$clog2(PairsPerByte)-1:0] pair_cnt;  // Increments on each pair
  logic byte_done;
  logic [$clog2(MAX_TAGGED_FRAME_BYTES + 2)-1:0] byte_cnt;
  logic [$bits(rx_data)-1:0] new_byte;
  logic [$bits(rx_data)-1:0] next_data;
  logic [HoldBytes*$bits(rx_data)-1:0] held_bytes;
  logic hold_full;
  logic has_tag;
  logic crc_init;
  logic crc_en;
  logic [$bits(phy_rxd)-1:0] crc_din;
  logic [31:0] crc_out;
  logic crc_good;
  logic crc_match;
  logic frame_bad;

`ifdef FORMAL
  logic [$bits({phy_crs_dv, phy_rxd})-1:0] f_ff;
`endif

  // Busy out of reset
  synchronizer #(
      .WIDTH($bits({phy_crs_dv, phy_rxd}))
  ) u_sync (
`ifdef FORMAL
      .mid(f_ff),
`endif
      .clk(clk),
      .rst_n(rst_n),
      .d({!phy_crs_dv, phy_rxd}),
      .q({crs_low, rxd})
  );

  assign crs_dv = !crs_low;

  crc #(
      .DIN_W($bits(phy_rxd))
  ) u_crc (
      .clk(clk),
      .rst_n(rst_n),
      .init(crc_init),
      .en(crc_en),
      .din(crc_din),
      .crc_out(crc_out)
  );

  assign pair_valid = crs_dv_last || crs_dv;
  assign line_end = !crs_dv_last && !crs_dv;

  // Idle data ignored
  assign pair_in = (crs_dv_last || in_frame) ? rxd_last : '0;
  assign next_data = {pair_in, new_byte[$bits(new_byte)-1:$bits(pair_in)]};
  assign byte_done = in_frame && (pair_cnt == $bits(pair_cnt)'(PairsPerByte - 1));
  assign hold_full = (byte_cnt >= $bits(byte_cnt)'(HoldBytes));
  assign frame_start = tick && pair_valid && idle_seen && !in_frame && (next_data == StartByte);

  assign crc_init = frame_start;
  assign crc_en = tick && pair_valid && in_frame;
  assign crc_din = rxd_last;
  assign crc_match = (pair_cnt == '0) ? (crc_out == CrcResidue) : crc_good;

  assign frame_bad = !crc_match || (byte_cnt < $bits(
      byte_cnt
  )'(MIN_FRAME_BYTES)) || (byte_cnt > $bits(
      byte_cnt
  )'(has_tag ? MAX_TAGGED_FRAME_BYTES : MAX_FRAME_BYTES));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_valid <= 1'b0;
      rx_last <= 1'b0;
      rx_bad <= 1'b0;
      crs_dv_last <= 1'b1;
      rxd_last <= '0;
      idle_seen <= 1'b0;
      in_frame <= 1'b0;
      pair_cnt <= '0;
      byte_cnt <= '0;
      has_tag <= 1'b0;
    end else begin
      rx_valid <= 1'b0;
      rx_last  <= 1'b0;
      rx_bad   <= 1'b0;

      if (tick) begin
        crs_dv_last <= crs_dv;
        rxd_last <= rxd;
        if (line_end) idle_seen <= 1'b1;

        if (pair_valid) begin
          new_byte <= next_data;
          if (in_frame) pair_cnt <= pair_cnt + 1;
          if (in_frame && pair_cnt == '0) crc_good <= (crc_out == CrcResidue);
          if (byte_done) begin
            held_bytes <= {next_data, held_bytes[$bits(held_bytes)-1:$bits(rx_data)]};
            if (byte_cnt != '1) byte_cnt <= byte_cnt + 1;
            if (hold_full) begin
              rx_valid <= 1'b1;
              rx_data  <= held_bytes[$bits(rx_data)-1:0];
            end
            if (byte_cnt == $bits(byte_cnt)'(TagIndex + 1)) begin
              has_tag <= (held_bytes[$bits(held_bytes)-1-:$bits(rx_data)] == TagType[15:8]) &&
                  (next_data == TagType[7:0]);
            end
          end
        end

        // Start of frame
        if (frame_start) begin
          in_frame <= 1'b1;
          pair_cnt <= '0;
          byte_cnt <= '0;
          has_tag  <= 1'b0;
        end

        // End of frame
        if (line_end && in_frame) begin
          in_frame <= 1'b0;
          pair_cnt <= '0;
          if (hold_full) begin
            rx_valid <= 1'b1;
            rx_last  <= 1'b1;
            rx_bad   <= frame_bad;
            rx_data  <= held_bytes[$bits(rx_data)-1:0];
          end
        end
      end
    end
  end

`ifdef FORMAL
  assign f_in_frame = in_frame;
  assign f_pair_cnt = pair_cnt;
  assign f_byte_cnt = 16'(byte_cnt);
  assign f_new_byte = new_byte;
  assign f_held_bytes = held_bytes;
  assign f_crs_dv = crs_dv;
  assign f_rxd = rxd;
  assign f_crs_dv_last = crs_dv_last;
  assign f_rxd_last = rxd_last;
  assign f_crc_out = crc_out;
  assign f_has_tag = has_tag;
  assign f_idle_seen = idle_seen;
  assign f_mid = {!f_ff[$bits(f_ff)-1], f_ff[$bits(f_ff)-2:0]};

  logic f_past_valid = 1'b0;
  logic f_open = 1'b0;
  logic f_closed = 1'b0;

  initial assume (!rst_n);

  always @(posedge clk) begin
    f_past_valid <= 1'b1;

    if (!rst_n) begin
      f_open   <= 1'b0;
      f_closed <= 1'b0;
    end else if (rx_valid) begin
      f_open   <= !rx_last;
      f_closed <= rx_last;
    end
  end

  always @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      assert (rx_valid || !(rx_last || rx_bad));
      assert (rx_last || !rx_bad);
    end

    if (f_past_valid && !$past(rst_n)) assert (!rx_valid && !rx_last && !rx_bad);

    // Gap for length entry
    if (f_past_valid && $past(rst_n && rx_last)) assert (!rx_valid);

    if (f_past_valid && $past(rst_n) && rst_n && !$past(tick)) begin
      assert (!rx_valid);
      assert (rx_data == $past(rx_data));
    end

    // Nothing before line idle
    if (f_past_valid && !idle_seen) assert (!in_frame && !rx_valid);
    if (f_past_valid && !$past(idle_seen) && idle_seen) begin
      assert ($past(tick) && $past(!phy_crs_dv, 3));
    end

    // Carrier low ends frame
    if (f_past_valid && $past(rst_n && tick && line_end)) assert (!in_frame);
  end

  // Bytes and verdict from pairs
  localparam logic [31:0] ResidueReflected = 32'hDEBB_20E3;
  localparam int LenBits = 12;
  localparam int MinEndTicks = 23;  // Between two frame ends

  (* anyconst *) logic [10:0] f_idx;  // Any byte position

  logic [31:0] f_crc;  // Lowest bit first
  logic [31:0] f_crc_whole;  // After whole bytes
  logic [31:0] f_crc_end;
  logic [LenBits-1:0] f_out_cnt;  // Bytes given out
  logic [LenBits-1:0] f_len;
  logic [15:0] f_type;
  logic f_long_ok;
  logic f_bad;
  logic [4:0] f_gap_cnt;
  logic [15:0] f_cnt;  // Whole bytes received
  logic [7:0] f_shift;
  logic [7:0] f_line_byte;  // Byte at that position

  function automatic logic [31:0] add_bit(input logic [31:0] crc, input logic data);
    add_bit = (crc[0] ^ data) ? (crc >> 1) ^ 32'hEDB8_8320 : crc >> 1;
  endfunction

  assign f_len = f_out_cnt + 1'b1;
  assign f_long_ok = f_type == TagType;
  assign f_bad = f_crc_end != ResidueReflected || 32'(f_len) + CrcBytes < MIN_FRAME_BYTES ||
      32'(f_len) + CrcBytes > (f_long_ok ? MAX_TAGGED_FRAME_BYTES : MAX_FRAME_BYTES);

  always_ff @(posedge clk) begin
    if (tick && frame_start) begin
      f_crc <= '1;
      f_crc_whole <= '1;
    end else if (tick && pair_valid && in_frame) begin
      f_crc <= add_bit(add_bit(f_crc, rxd_last[0]), rxd_last[1]);
      f_shift <= {rxd_last, f_shift[7:2]};
      if (pair_cnt == '1 && f_cnt == 16'(f_idx)) f_line_byte <= {rxd_last, f_shift[7:2]};
      if (pair_cnt == '0) f_crc_whole <= f_crc;
    end
    f_crc_end <= (pair_cnt == '0) ? f_crc : f_crc_whole;

    if (!rst_n) begin
      f_out_cnt <= '0;
      f_gap_cnt <= '1;
    end else begin
      if (rx_valid && rx_last) f_out_cnt <= '0;
      else if (rx_valid && f_out_cnt != '1) f_out_cnt <= f_out_cnt + 1'b1;
      if (rx_last) f_gap_cnt <= 5'(tick);
      else if (tick && f_gap_cnt != '1) f_gap_cnt <= f_gap_cnt + 1'b1;
    end
    if (!rst_n || rx_last) f_type <= '0;
    else if (rx_valid && f_out_cnt == LenBits'(TagIndex)) f_type[15:8] <= rx_data;
    else if (rx_valid && f_out_cnt == LenBits'(TagIndex + 1)) f_type[7:0] <= rx_data;
  end

  always_comb begin
    if (f_past_valid && rst_n && rx_valid && f_out_cnt == LenBits'(f_idx)) begin
      assert (rx_data == f_line_byte);
    end
    if (f_past_valid && rst_n && rx_last) begin
      assert (rx_bad == f_bad);
      assert (f_gap_cnt >= 5'(MinEndTicks));
    end
  end

  // Induction helpers
  localparam logic [15:0] CntMax = 16'({$bits(byte_cnt) {1'b1}});
  localparam logic [15:0] CountedMax = 16'd4096;  // More always bad

  logic [15:0] f_seen;
  logic [1:0][7:0] f_type_now;

  always_ff @(posedge clk) begin
    if (tick && frame_start) f_cnt <= '0;
    else if (tick && pair_valid && byte_done && f_cnt != '1) f_cnt <= f_cnt + 1'b1;
  end

  assign f_seen = 16'(f_out_cnt) + 16'(rx_valid);

  always_comb begin
    for (int i = 0; i < 2; i++) begin
      f_type_now[i] = f_type[8*i+:8];
      if (rx_valid && f_out_cnt == LenBits'(TagIndex + 1 - i)) f_type_now[i] = rx_data;
      for (int j = 0; j < HoldBytes; j++) begin
        if (f_cnt + 16'(j) == 16'(TagIndex + 1 - i + HoldBytes)) begin
          f_type_now[i] = held_bytes[8*j+:8];
        end
      end
    end
  end

  always_comb begin
    if (f_past_valid && rst_n) begin
      if (in_frame) begin
        assert (!rx_last);
        for (int i = 0; i < 32; i++) assert (crc_out[i] == f_crc[31-i]);
        for (int i = 1; i < PairsPerByte; i++) begin
          if (32'(pair_cnt) >= i) assert (new_byte[8-2*i+:2] == f_shift[8-2*i+:2]);
        end
        if (pair_cnt != '0) assert (crc_good == (f_crc_whole == ResidueReflected));
        assert (16'(byte_cnt) == ((f_cnt < CntMax) ? f_cnt : CntMax));
        if (f_cnt < CountedMax) assert (f_seen == (hold_full ? f_cnt - 16'(HoldBytes) : '0));
        else assert (f_seen >= CountedMax - 16'(HoldBytes));
        assert (has_tag == (f_cnt > 16'(TagIndex + 1) && f_type_now == TagType));
        assert (f_gap_cnt >= (hold_full ? 5'(MinEndTicks - 1) : 5'({byte_cnt, pair_cnt}) + 5'd2));
      end else begin
        assert (pair_cnt == '0);
        assert (rx_valid == rx_last);
        if (!rx_last) assert (f_out_cnt == '0);
        else if (f_cnt < CountedMax) assert (hold_full && f_seen + 16'(CrcBytes) == f_cnt);
        else assert (f_seen >= CountedMax - 16'(HoldBytes));
        if (rx_last) assert (16'(byte_cnt) == ((f_cnt < CntMax) ? f_cnt : CntMax));
      end
      for (int j = 0; j < HoldBytes; j++) begin
        if ((in_frame || rx_last) && f_cnt + 16'(j) == 16'(f_idx) + 16'(HoldBytes)) begin
          assert (held_bytes[8*j+:8] == f_line_byte);
        end
      end
      if (rx_last || f_gap_cnt == '0) assert (!in_frame && !crs_dv_last);
      if (f_out_cnt <= LenBits'(TagIndex)) assert (f_type[15:8] == '0);
      if (f_out_cnt <= LenBits'(TagIndex + 1)) assert (f_type[7:0] == '0);
    end
  end

  always @(posedge clk) begin
    if (f_past_valid && $past(rst_n) && rst_n) begin
      cover (rx_last && !rx_bad);
      cover (rx_last && rx_bad);
      cover (rx_valid && !f_open && f_closed);
    end
  end
`endif

endmodule

`default_nettype wire
