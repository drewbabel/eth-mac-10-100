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

endmodule

`default_nettype wire
