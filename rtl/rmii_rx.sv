`default_nettype none

module rmii_rx #(
    parameter int MIN_FRAME_BYTES = 64,
    parameter int MAX_FRAME_BYTES = 1518,
    parameter int MAX_TAGGED_FRAME_BYTES = 1522
) (
`ifdef FORMAL
    output logic f_in_frame,
    output logic [1:0] f_pair_cnt,
    output logic [7:0] f_byte_cnt,
    output logic [7:0] f_new_byte,
    output logic [39:0] f_held_bytes,
    output logic [2:0] f_mid,
    output logic f_crs_dv,
    output logic [1:0] f_rxd,
    output logic f_crs_dv_last,
    output logic [1:0] f_rxd_last,
    output logic [31:0] f_crc_out,
    output logic f_has_tag,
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

  logic crs_dv;
  logic crs_dv_last;
  logic pair_valid;
  logic line_end;
  logic [$bits(phy_rxd)-1:0] rxd;
  logic [$bits(phy_rxd)-1:0] rxd_last;
  logic [$bits(phy_rxd)-1:0] pair_in;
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

  synchronizer #(
      .WIDTH($bits({phy_crs_dv, phy_rxd}))
  ) u_sync (
`ifdef FORMAL
      .mid(f_mid),
`endif
      .clk(clk),
      .rst_n(rst_n),
      .d({phy_crs_dv, phy_rxd}),
      .q({crs_dv, rxd})
  );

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
  assign frame_start = tick && pair_valid && !in_frame && (next_data == StartByte);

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
      crs_dv_last <= 1'b0;
      rxd_last <= '0;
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
  assign f_byte_cnt = 8'(byte_cnt);
  assign f_new_byte = new_byte;
  assign f_held_bytes = held_bytes;
  assign f_crs_dv = crs_dv;
  assign f_rxd = rxd;
  assign f_crs_dv_last = crs_dv_last;
  assign f_rxd_last = rxd_last;
  assign f_crc_out = crc_out;
  assign f_has_tag = has_tag;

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

    if (f_past_valid && $past(rst_n) && rst_n && !$past(tick)) begin
      assert (!rx_valid);
      assert (rx_data == $past(rx_data));
    end

    if (f_past_valid && $past(rst_n) && rst_n) begin
      cover (rx_last && !rx_bad);
      cover (rx_last && rx_bad);
      cover (rx_valid && !f_open && f_closed);
    end
  end
`endif

endmodule

`default_nettype wire
