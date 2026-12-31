`default_nettype none

module packet_parser (
    input wire hclk,
    input wire host_rst_n,

    // Receive FIFO read side
    input wire        rx_rd_valid,
    input wire        take_rx_word,
    input wire [31:0] rx_rd_data,
    input wire        rx_rd_last,

    output logic        fields_valid,  // One clock per frame
    output logic        is_udp,
    output logic        ip_header_ok,
    output logic [31:0] src_ip,
    output logic [31:0] dst_ip,
    output logic [15:0] src_port,
    output logic [15:0] dst_port,
    output logic [15:0] udp_len,
    output logic [10:0] frame_len
);

  localparam int EthAddrBytes = 12;  // Not stored
  localparam int EthHeaderBytes = 14;
  localparam int IpHeaderBytes = 20;
  localparam int UdpHeaderBytes = 8;

  localparam logic [15:0] EthTypeIpv4 = 16'h0800;
  localparam logic [3:0] IpVersion4 = 4'd4;
  localparam logic [7:0] IpProtocolUdp = 8'd17;

  // Wire order
  typedef struct packed {
    logic [15:0] eth_type;
    logic [3:0]  ip_version;
    logic [3:0]  ip_header_words;
    logic [7:0]  ip_service;
    logic [15:0] ip_total_len;
    logic [15:0] ip_id;
    logic        ip_reserved;
    logic        ip_dont_fragment;
    logic        ip_more_fragments;
    logic [12:0] ip_fragment_offset;
    logic [7:0]  ip_ttl;
    logic [7:0]  ip_protocol;
    logic [15:0] ip_checksum;
    logic [31:0] src_ip;
    logic [31:0] dst_ip;
    logic [15:0] src_port;
    logic [15:0] dst_port;
    logic [15:0] udp_len;
  } header_t;

  header_t header;

  localparam int ByteBits = 8;
  localparam int BytesPerWord = $bits(rx_rd_data) / ByteBits;
  localparam int StoredWords = $bits(header) / $bits(rx_rd_data);
  localparam int HeaderWords = EthAddrBytes / BytesPerWord + StoredWords;
  localparam int IpHeaderWords = IpHeaderBytes / BytesPerWord;

  localparam int HalfBits = 16;
  localparam int BytesPerHalf = HalfBits / ByteBits;
  localparam int HalvesPerWord = BytesPerWord / BytesPerHalf;
  localparam int IpFirstHalf = EthHeaderBytes / BytesPerHalf;
  localparam int IpHeaderHalves = IpHeaderBytes / BytesPerHalf;
  localparam int SumBits = HalfBits + $clog2(IpHeaderHalves);

  logic read_word;
  logic in_frame;
  logic read_len;
  logic read_header;
  logic header_done;
  logic last_header_word;
  logic [$clog2(HeaderWords+1)-1:0] words_left_cnt;
  logic [$bits(rx_rd_data)-1:0] wire_word;  // First byte highest
  logic [StoredWords-1:0][$bits(rx_rd_data)-1:0] header_words;
  logic [$bits(frame_len)-1:0] frame_len_next;

  int half_num;
  logic [SumBits-1:0] ip_sum;
  logic [SumBits-1:0] ip_sum_next;
  logic [HalfBits-1:0] ip_sum_folded;

  logic ip_header_ok_next;
  logic fragment;
  logic ip_len_fits;
  logic udp_len_fits;

  assign read_word = rx_rd_valid && take_rx_word;
  assign read_len = read_word && !in_frame;
  assign read_header = read_word && in_frame && (words_left_cnt != '0);
  assign last_header_word = rx_rd_last || (words_left_cnt == 1);
  assign header = header_words;

  always_comb begin
    for (int i = 0; i < BytesPerWord; i++) begin
      wire_word[ByteBits*(BytesPerWord-1-i)+:ByteBits] = rx_rd_data[ByteBits*i+:ByteBits];
    end
  end

  // Carries fold at end
  always_comb begin
    ip_sum_next = ip_sum;
    for (int i = 0; i < HalvesPerWord; i++) begin
      half_num = (HeaderWords - int'(words_left_cnt)) * HalvesPerWord + i;
      if (half_num >= IpFirstHalf && half_num < IpFirstHalf + IpHeaderHalves) begin
        ip_sum_next = ip_sum_next + SumBits'(wire_word[HalfBits*(HalvesPerWord-1-i)+:HalfBits]);
      end
    end
  end

  assign ip_sum_folded = ip_sum[HalfBits-1:0] + HalfBits'(ip_sum[SumBits-1:HalfBits]);

  assign ip_header_ok_next = (int'(frame_len_next) >= EthHeaderBytes + IpHeaderBytes) &&
      (header.eth_type == EthTypeIpv4) && (header.ip_version == IpVersion4) &&
      (int'(header.ip_header_words) == IpHeaderWords) && (ip_sum_folded == '1);

  assign fragment = header.ip_more_fragments || (header.ip_fragment_offset != '0);
  assign ip_len_fits = int'(header.ip_total_len) + EthHeaderBytes <= int'(frame_len_next);
  assign udp_len_fits = (int'(header.udp_len) >= UdpHeaderBytes) &&
      (int'(header.udp_len) + IpHeaderBytes <= int'(header.ip_total_len));

  always_ff @(posedge hclk) begin
    if (read_len) begin
      frame_len_next <= $bits(frame_len_next)'(rx_rd_data);
      words_left_cnt <= $bits(words_left_cnt)'(HeaderWords);
      ip_sum <= '0;
    end else if (read_header) begin
      words_left_cnt <= words_left_cnt - 1'b1;
      ip_sum <= ip_sum_next;
    end
  end

  // Unread words stay zero
  for (genvar i = 0; i < StoredWords; i++) begin : g_header_word
    always_ff @(posedge hclk) begin
      if (read_len) begin
        header_words[i] <= '0;
      end else if (read_header && int'(words_left_cnt) == i + 1) begin
        header_words[i] <= wire_word;
      end
    end
  end

  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      in_frame <= 1'b0;
      header_done <= 1'b0;
      fields_valid <= 1'b0;
    end else begin
      if (read_word) in_frame <= !rx_rd_last;
      header_done  <= read_header && last_header_word;
      fields_valid <= header_done;

      if (header_done) begin
        is_udp <= ip_header_ok_next && (header.ip_protocol == IpProtocolUdp) && !fragment &&
            ip_len_fits && udp_len_fits;
        ip_header_ok <= ip_header_ok_next;
        src_ip <= header.src_ip;
        dst_ip <= header.dst_ip;
        src_port <= header.src_port;
        dst_port <= header.dst_port;
        udp_len <= header.udp_len;
        frame_len <= frame_len_next;
      end
    end
  end

endmodule

`default_nettype wire
