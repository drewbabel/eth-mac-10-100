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

`ifdef FORMAL
  localparam int FEthTypeByte = 12;
  localparam int FVersionByte = 14;
  localparam int FTotalLenByte = 16;
  localparam int FFlagsByte = 20;
  localparam int FProtocolByte = 23;
  localparam int FSrcIpByte = 26;
  localparam int FDstIpByte = 30;
  localparam int FSrcPortByte = 34;
  localparam int FDstPortByte = 36;
  localparam int FUdpLenByte = 38;
  localparam int FFieldBytes = 40;
  localparam int FHeaderBytes = 42;  // With UDP checksum
  localparam int FFieldWords = FFieldBytes / BytesPerWord;

  logic f_past_valid = 1'b0;
  logic f_seen = 1'b0;
  logic f_in_frame;
  logic f_due;
  logic f_due_q;
  logic f_due_last;
  logic f_due_last_q;
  logic f_was_udp;
  logic f_was_short;
  logic f_was_reset;
  logic f_was_paused;
  logic [1:0] f_open_cnt;
  logic [1:0] f_idle_cnt;
  logic [$bits(frame_len)-1:0] f_word_cnt;
  logic [$bits(frame_len)-1:0] f_len;
  logic [FFieldBytes-1:0][ByteBits-1:0] f_byte;

  logic [15:0] f_eth_type;
  logic [15:0] f_total_len;
  logic [15:0] f_flags;
  logic [15:0] f_udp_len;
  logic [31:0] f_total;
  logic [31:0] f_fold;
  logic f_sum_ok;
  logic f_whole_ip;
  logic f_plain_ip;
  logic f_fragment;
  logic f_lens_ok;

  logic f_exp_udp;
  logic f_exp_ok;
  logic [31:0] f_exp_src_ip;
  logic [31:0] f_exp_dst_ip;
  logic [15:0] f_exp_src_port;
  logic [15:0] f_exp_dst_port;
  logic [15:0] f_exp_udp_len;
  logic [$bits(frame_len)-1:0] f_exp_len;

  // Reset pin
  initial assume (!host_rst_n);

  // Receive FIFO frame format
  always_comb begin
    if (rx_rd_valid && !f_in_frame) assume (!rx_rd_last);
    if (rx_rd_valid && f_in_frame) begin
      assume (rx_rd_last == ((32'(f_word_cnt) + 1) * BytesPerWord >= 32'(f_len)));
    end
  end

  always_ff @(posedge hclk) begin
    f_past_valid <= 1'b1;
    if (!host_rst_n) begin
      f_in_frame <= 1'b0;
      f_due <= 1'b0;
      f_due_q <= 1'b0;
      f_open_cnt <= '0;
      f_idle_cnt <= '0;
    end else begin
      f_due <= 1'b0;
      f_due_q <= f_due;
      f_due_last_q <= f_due_last;
      f_open_cnt <= f_open_cnt + (rx_rd_valid && take_rx_word && !f_in_frame) - fields_valid;
      if (f_in_frame) f_idle_cnt <= '0;
      else if (f_idle_cnt != '1) f_idle_cnt <= f_idle_cnt + 1'b1;
      if (rx_rd_valid && take_rx_word) begin
        if (!f_in_frame) begin
          f_in_frame <= 1'b1;
          f_word_cnt <= '0;
          f_len <= $bits(f_len)'(rx_rd_data);
          f_byte <= '0;
        end else begin
          f_in_frame <= !rx_rd_last;
          f_word_cnt <= f_word_cnt + 1'b1;
          f_due <= (32'(f_word_cnt) < FFieldWords) &&
              (rx_rd_last || 32'(f_word_cnt) == FFieldWords - 1);
          f_due_last <= rx_rd_last;
          for (int i = 0; i < FFieldBytes; i++) begin
            if (32'(f_word_cnt) == i / BytesPerWord) begin
              f_byte[i] <= rx_rd_data[ByteBits*(i%BytesPerWord)+:ByteBits];
            end
          end
        end
      end
    end
  end

  // RFC 791 header checksum
  always_comb begin
    f_total = '0;
    for (int i = EthHeaderBytes; i < EthHeaderBytes + IpHeaderBytes; i += 2) begin
      f_total = f_total + 32'({f_byte[i], f_byte[i+1]});
    end
    f_fold   = 32'(f_total[31:16]) + 32'(f_total[15:0]);
    f_fold   = 32'(f_fold[31:16]) + 32'(f_fold[15:0]);
    f_sum_ok = (f_fold == 32'h0000_FFFF);
  end

  assign f_eth_type = {f_byte[FEthTypeByte], f_byte[FEthTypeByte+1]};
  assign f_total_len = {f_byte[FTotalLenByte], f_byte[FTotalLenByte+1]};
  assign f_flags = {f_byte[FFlagsByte], f_byte[FFlagsByte+1]};
  assign f_udp_len = {f_byte[FUdpLenByte], f_byte[FUdpLenByte+1]};
  assign f_whole_ip = (32'(f_len) >= EthHeaderBytes + IpHeaderBytes);
  assign f_plain_ip = f_whole_ip && (f_eth_type == 16'h0800) && (f_byte[FVersionByte] == 8'h45);
  assign f_fragment = (f_flags[13:0] != '0);
  assign f_lens_ok = (32'(f_total_len) <= 32'(f_len) - EthHeaderBytes) &&
      (f_total_len >= 16'd28) && (f_udp_len >= 16'd8) && (f_udp_len <= f_total_len - 16'd20);

  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      f_was_udp <= 1'b0;
      f_was_short <= 1'b0;
      f_was_reset <= f_past_valid && f_in_frame && f_word_cnt != '0;
      f_was_paused <= 1'b0;
    end else begin
      if (fields_valid) f_was_udp <= is_udp;
      if (fields_valid) f_was_short <= f_due_last_q;
      if (f_in_frame && !(rx_rd_valid && take_rx_word)) f_was_paused <= 1'b1;
    end
    if (host_rst_n && f_due) begin
      f_seen <= 1'b1;
      f_exp_ok <= f_plain_ip && f_sum_ok;
      f_exp_udp <= f_plain_ip && f_sum_ok && !f_fragment && (f_byte[FProtocolByte] == 8'd17) &&
          (32'(f_len) >= FHeaderBytes) && f_lens_ok;
      f_exp_src_ip <= {
        f_byte[FSrcIpByte], f_byte[FSrcIpByte+1], f_byte[FSrcIpByte+2], f_byte[FSrcIpByte+3]
      };
      f_exp_dst_ip <= {
        f_byte[FDstIpByte], f_byte[FDstIpByte+1], f_byte[FDstIpByte+2], f_byte[FDstIpByte+3]
      };
      f_exp_src_port <= {f_byte[FSrcPortByte], f_byte[FSrcPortByte+1]};
      f_exp_dst_port <= {f_byte[FDstPortByte], f_byte[FDstPortByte+1]};
      f_exp_udp_len <= f_udp_len;
      f_exp_len <= f_len;
    end
  end

  always_comb begin
    if (f_past_valid) begin
      // Once per frame
      assert (fields_valid == f_due_q);
      if (fields_valid) assert (f_open_cnt != '0);
      if (!f_in_frame && f_idle_cnt >= 2'd2) assert (f_open_cnt == '0);

      if (f_seen) begin
        assert (is_udp == f_exp_udp);
        assert (ip_header_ok == f_exp_ok);
        assert (src_ip == f_exp_src_ip);
        assert (dst_ip == f_exp_dst_ip);
        assert (src_port == f_exp_src_port);
        assert (dst_port == f_exp_dst_port);
        assert (udp_len == f_exp_udp_len);
        assert (frame_len == f_exp_len);
        if (is_udp) assert (ip_header_ok);
      end
      if (fields_valid && f_due_last_q) assert (!is_udp);  // Ended inside header

      // Induction helpers
      assert (in_frame == f_in_frame);
      assert (header_done == f_due);
      assert (f_open_cnt == 2'(f_in_frame && (32'(f_word_cnt) < FFieldWords)) + f_due + f_due_q);
      if (f_due_q) assert (f_seen);
      if (f_due) assert (f_idle_cnt == '0);
      if (f_due_q) assert (f_idle_cnt <= 2'd1);
      if (f_in_frame && f_word_cnt != '0) begin
        assert (32'(f_word_cnt) * BytesPerWord < 32'(f_len));
      end
      if (f_due && f_due_last) assert (32'(f_len) <= FFieldBytes);
      if (f_due_q && f_due_last_q) assert (32'(f_exp_len) <= FFieldBytes);
      if (f_in_frame || f_due) begin
        assert (frame_len_next == f_len);
        assert (f_total == 32'(ip_sum));
        if (f_in_frame) begin
          assert (int'(words_left_cnt) ==
              ((32'(f_word_cnt) < FFieldWords) ? FFieldWords - 32'(f_word_cnt) : 0));
        end
        for (int i = 0; i < FFieldBytes; i++) begin
          if (i >= FEthTypeByte) begin
            assert (header_words[HeaderWords-1-i/BytesPerWord]
                [ByteBits*(BytesPerWord-1-i%BytesPerWord)+:ByteBits] == f_byte[i]);
          end
          if (f_in_frame && 32'(f_word_cnt) <= i / BytesPerWord) assert (f_byte[i] == '0);
        end
      end
    end
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && !$past(host_rst_n)) assert (!fields_valid);
    if (f_past_valid && f_seen && !fields_valid) begin
      assert ($stable({is_udp, ip_header_ok, src_ip, dst_ip, src_port, dst_port, udp_len}));
      assert ($stable(frame_len));
    end
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && host_rst_n && fields_valid) begin
      cover (is_udp && udp_len > 16'd8 && frame_len > 11'd60);
      cover (is_udp && udp_len == 16'd8 && 32'(frame_len) == FHeaderBytes);
      cover (is_udp && f_was_short);
      cover (!is_udp && f_was_udp);
      cover (f_open_cnt == 2'd2);
      cover (is_udp && f_was_reset);
      cover (is_udp && f_was_paused);
      cover (ip_header_ok && !is_udp && $past(f_lens_ok && f_fragment));
      cover (ip_header_ok && !is_udp && $past(f_lens_ok && !f_fragment));
      cover (ip_header_ok && !is_udp && $past(!f_lens_ok && !f_fragment));
      cover (!ip_header_ok && $past(f_plain_ip));
      cover (!ip_header_ok && $past(f_sum_ok && f_whole_ip));
      cover (f_due_last_q && frame_len < 11'd4);
    end
  end
`endif

endmodule

`default_nettype wire
