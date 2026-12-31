`default_nettype none

module flow_steering #(
    parameter int ENTRIES = 8,
    parameter int QUEUES  = 4
) (
    input wire hclk,
    input wire hrst_n,  // Clears the table
    input wire host_rst_n,  // Resets with the parser

    // Writes a whole entry
    input wire                       entry_wen,
    input wire [$clog2(ENTRIES)-1:0] entry_num,         // Lowest wins
    input wire                       entry_match_ip,
    input wire                       entry_match_port,
    input wire [               31:0] entry_ip,
    input wire [               15:0] entry_port,
    input wire [ $clog2(QUEUES)-1:0] entry_queue,

    // Parser result
    input wire        fields_valid,
    input wire        is_udp,
    input wire [31:0] dst_ip,
    input wire [15:0] dst_port,

    output logic                      queue_valid,  // One clock per frame
    output logic [$clog2(QUEUES)-1:0] queue_num
);

  localparam logic [$bits(queue_num)-1:0] SoftwareQueue = '0;

  if (ENTRIES < 2) begin : g_entries_check
    $error("ENTRIES has to be at least 2");
  end

  if (QUEUES < 2 || (QUEUES & (QUEUES - 1)) != 0) begin : g_queues_check
    $error("QUEUES has to be a power of two, at least 2");
  end

  logic [ENTRIES-1:0] match_ip;
  logic [ENTRIES-1:0] match_port;
  logic [ENTRIES-1:0][$bits(entry_ip)-1:0] ip;
  logic [ENTRIES-1:0][$bits(entry_port)-1:0] port;
  logic [ENTRIES-1:0][$bits(entry_queue)-1:0] queue;
  logic [ENTRIES-1:0] hit;
  logic [$bits(queue_num)-1:0] queue_num_next;

  for (genvar i = 0; i < ENTRIES; i++) begin : g_entry
    logic write_entry;

    assign write_entry = entry_wen && (int'(entry_num) == i);

    always_ff @(posedge hclk) begin
      if (!hrst_n) begin
        match_ip[i]   <= 1'b0;
        match_port[i] <= 1'b0;
      end else if (write_entry) begin
        match_ip[i]   <= entry_match_ip;
        match_port[i] <= entry_match_port;
      end
    end

    always_ff @(posedge hclk) begin
      if (write_entry) begin
        ip[i] <= entry_ip;
        port[i] <= entry_port;
        queue[i] <= entry_queue;
      end
    end

    // Unused with both off
    assign hit[i] = (match_ip[i] || match_port[i]) && (!match_ip[i] || dst_ip == ip[i]) &&
        (!match_port[i] || dst_port == port[i]);
  end

  always_comb begin
    queue_num_next = SoftwareQueue;
    for (int i = ENTRIES - 1; i >= 0; i--) begin
      if (is_udp && hit[i]) queue_num_next = queue[i];
    end
  end

  always_ff @(posedge hclk) begin
    if (!host_rst_n) begin
      queue_valid <= 1'b0;
    end else begin
      queue_valid <= fields_valid;
      if (fields_valid) queue_num <= queue_num_next;
    end
  end

`ifdef FORMAL
  logic f_past_valid = 1'b0;
  logic f_seen = 1'b0;
  logic f_valid;
  logic f_udp;
  logic f_wrote;
  logic f_parser_reset;
  logic [$bits({dst_ip, dst_port})-1:0] f_fields;
  logic [ENTRIES-1:0] f_match_ip;
  logic [ENTRIES-1:0] f_match_port;
  logic [ENTRIES-1:0][$bits(entry_ip)-1:0] f_ip;
  logic [ENTRIES-1:0][$bits(entry_port)-1:0] f_port;
  logic [ENTRIES-1:0][$bits(entry_queue)-1:0] f_queue;
  logic [ENTRIES-1:0] f_hit;
  logic [ENTRIES-1:0] f_last_hit;
  logic [ENTRIES-1:0][$bits(entry_queue)-1:0] f_last_queue;

  // Reset pins
  initial assume (!hrst_n && !host_rst_n);

  // Table contract model
  always_ff @(posedge hclk) begin
    f_past_valid <= 1'b1;
    if (entry_wen) begin
      for (int i = 0; i < ENTRIES; i++) begin
        if (32'(entry_num) == i) begin
          f_match_ip[i] <= entry_match_ip;
          f_match_port[i] <= entry_match_port;
          f_ip[i] <= entry_ip;
          f_port[i] <= entry_port;
          f_queue[i] <= entry_queue;
        end
      end
    end
    if (!hrst_n) begin
      f_match_ip   <= '0;
      f_match_port <= '0;
    end
  end

  always_comb begin
    for (int i = 0; i < ENTRIES; i++) begin
      case ({f_match_ip[i], f_match_port[i]})
        2'b11: f_hit[i] = ({dst_ip, dst_port} == {f_ip[i], f_port[i]});
        2'b10: f_hit[i] = (dst_ip == f_ip[i]);
        2'b01: f_hit[i] = (dst_port == f_port[i]);
        default: f_hit[i] = 1'b0;
      endcase
    end
  end

  always_ff @(posedge hclk) begin
    f_valid <= host_rst_n && fields_valid;
    if (host_rst_n && fields_valid) begin
      f_seen <= 1'b1;
      f_udp <= is_udp;
      f_wrote <= entry_wen && hrst_n;
      f_fields <= {dst_ip, dst_port};
      f_last_hit <= f_hit;
      f_last_queue <= f_queue;
    end
    if (!hrst_n || (host_rst_n && entry_wen)) f_parser_reset <= 1'b0;
    else if (!host_rst_n) f_parser_reset <= 1'b1;
  end

  always_comb begin
    if (f_past_valid) begin
      assert (queue_valid == f_valid);

      if (f_seen) begin
        if (!f_udp || f_last_hit == '0) assert (queue_num == '0);
        for (int i = 0; i < ENTRIES; i++) begin
          if (f_udp && f_last_hit[i] && (f_last_hit << (ENTRIES - i)) == '0) begin
            assert (queue_num == f_last_queue[i]);
          end
        end
      end

      // Induction helpers
      assert (match_ip == f_match_ip);
      assert (match_port == f_match_port);
      for (int i = 0; i < ENTRIES; i++) begin
        if (f_match_ip[i] || f_match_port[i]) begin
          assert ({ip[i], port[i], queue[i]} == {f_ip[i], f_port[i], f_queue[i]});
        end
      end
    end
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && !$past(host_rst_n)) assert (!queue_valid);
    if (f_past_valid && f_seen && !queue_valid) assert ($stable(queue_num));
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && queue_valid) begin
      cover (f_last_hit == '1 && queue_num != '0 && f_last_queue[1] != queue_num);
      cover (f_last_hit == ENTRIES'(1) << (ENTRIES - 1) && queue_num == '1);
      cover (f_last_hit != '0 && !f_udp);
      cover (f_last_hit == '0 && f_udp && f_match_ip != '0 && f_match_port != '0);
      cover (f_udp && queue_num != '0 && f_parser_reset);
      if ($past(queue_valid) && f_udp && $past(f_udp)) begin
        cover (queue_num != '0 && $past(queue_num) != '0 && queue_num != $past(queue_num));
        // Same frame fields twice
        if (f_fields == $past(f_fields)) begin
          cover ($past(f_wrote) && f_last_hit != '0 && $past(f_last_hit) == '0);
          cover ($past(f_wrote) && f_last_hit == '0 && $past(f_last_hit) != '0);
          cover ($past(f_wrote) && f_last_hit == $past(f_last_hit) &&
              queue_num != $past(queue_num));
          cover (!$past(f_wrote) && f_last_hit == '0 && $past(f_last_hit) != '0);
        end
      end
    end
  end
`endif

endmodule

`default_nettype wire
