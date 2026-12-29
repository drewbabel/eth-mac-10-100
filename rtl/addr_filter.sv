`default_nettype none

module addr_filter (
    input wire clk,
    input wire rst_n,

    input wire       byte_valid,
    input wire [7:0] byte_data,
    input wire       byte_last,

    input wire [47:0] station_addr,
    input wire        all_multicast,
    input wire        promiscuous,

    output logic reject
);

  localparam int AddrBytes = $bits(station_addr) / $bits(byte_data);

  logic [$clog2(AddrBytes + 1)-1:0] byte_cnt;
  logic [$bits(byte_data)-1:0] station_byte;
  logic addr_match;
  logic next_addr_match;
  logic broadcast;
  logic next_broadcast;
  logic multicast;
  logic keep_frame;

  assign station_byte = $bits(byte_data)'(station_addr >> ($bits(byte_data) * byte_cnt));

  assign next_addr_match = addr_match && (byte_data == station_byte);
  assign next_broadcast = broadcast && (byte_data == '1);

  assign keep_frame = promiscuous || next_addr_match || next_broadcast ||
      (all_multicast && multicast);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      reject <= 1'b0;
      byte_cnt <= '0;
      addr_match <= 1'b1;
      broadcast <= 1'b1;
    end else if (byte_valid) begin
      if (byte_last) begin
        reject <= 1'b0;
        byte_cnt <= '0;
        addr_match <= 1'b1;
        broadcast <= 1'b1;
      end else if (byte_cnt < $bits(byte_cnt)'(AddrBytes)) begin
        byte_cnt <= byte_cnt + 1'b1;
        addr_match <= next_addr_match;
        broadcast <= next_broadcast;
        if (byte_cnt == '0) multicast <= byte_data[0];
        if (byte_cnt == $bits(byte_cnt)'(AddrBytes - 1)) reject <= !keep_frame;
      end
    end
  end

`ifdef FORMAL
  localparam logic [$bits(byte_cnt)-1:0] FullCnt = $bits(byte_cnt)'(AddrBytes);

  logic f_past_valid = 1'b0;
  logic [$bits(byte_cnt)-1:0] f_byte_cnt;
  logic [$bits(station_addr)-1:0] f_addr;
  logic [$bits(station_addr)-1:0] f_next_addr;
  logic f_match;
  logic f_broadcast;
  logic f_keep;
  logic f_keep_next;
  logic f_was_rejected;
  logic f_was_short;

  always_comb begin
    f_next_addr = f_addr;
    for (int i = 0; i < AddrBytes; i++) begin
      if (f_byte_cnt == $bits(byte_cnt)'(i)) begin
        f_next_addr[$bits(byte_data)*i+:$bits(byte_data)] = byte_data;
      end
    end
  end

  assign f_keep_next = promiscuous || (f_next_addr == station_addr) || (f_next_addr == '1) ||
      (all_multicast && f_next_addr[0]);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) begin
      f_byte_cnt <= '0;
      f_was_rejected <= 1'b0;
      f_was_short <= 1'b0;
    end else if (byte_valid) begin
      if (f_byte_cnt < FullCnt) f_addr <= f_next_addr;
      if (f_byte_cnt == FullCnt - 1'b1) f_keep <= f_keep_next;
      if (byte_last) begin
        f_byte_cnt <= '0;
        f_was_rejected <= (f_byte_cnt == FullCnt) && !f_keep;
        f_was_short <= (f_byte_cnt < FullCnt);
      end else if (f_byte_cnt < FullCnt) begin
        f_byte_cnt <= f_byte_cnt + 1'b1;
      end
    end
  end

  // Reset pin
  initial assume (!rst_n);

  // Own address holds still
  always_ff @(posedge clk) begin
    if (f_past_valid && f_byte_cnt != '0 && f_byte_cnt < FullCnt) begin
      assume ($stable(station_addr));
    end
  end

  always_comb begin
    f_match = 1'b1;
    f_broadcast = 1'b1;
    for (int i = 0; i < AddrBytes; i++) begin
      if ($bits(byte_cnt)'(i) < f_byte_cnt) begin
        if (f_addr[$bits(byte_data)*i+:$bits(byte_data)] !=
            station_addr[$bits(byte_data)*i+:$bits(byte_data)]) f_match = 1'b0;
        if (f_addr[$bits(byte_data)*i+:$bits(byte_data)] != '1) f_broadcast = 1'b0;
      end
    end
  end

  always_comb begin
    if (f_past_valid) begin
      assert (reject == (f_byte_cnt == FullCnt && !f_keep));

      // Induction helpers
      assert (byte_cnt == f_byte_cnt);
      if (f_byte_cnt < FullCnt) assert (addr_match == f_match);
      if (f_byte_cnt < FullCnt) assert (broadcast == f_broadcast);
      if (f_byte_cnt != '0) assert (multicast == f_addr[0]);
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n && byte_valid && byte_last && f_byte_cnt == FullCnt) begin
      cover (!reject && !promiscuous && !all_multicast && f_addr == station_addr);
      cover (!reject && !promiscuous && !all_multicast && f_addr == '1);
      cover (!reject && !promiscuous && f_addr[0] && f_addr != '1 && f_addr != station_addr);
      cover (!reject && !f_addr[0] && f_addr != station_addr);
      cover (reject && f_addr[0]);
      cover (reject && f_addr[$bits(f_addr)-$bits(byte_data)-1:0] ==
          station_addr[$bits(f_addr)-$bits(byte_data)-1:0]);
      cover (!reject && f_was_rejected);
      cover (!reject && f_was_short);
      cover (reject && f_was_short);
    end
  end
`endif

endmodule

`default_nettype wire
