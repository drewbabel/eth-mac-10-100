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

endmodule

`default_nettype wire
