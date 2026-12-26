`default_nettype none

module fifo_reset (
    input wire clk,
    input wire rst_n,

    input wire hclk,
    input wire hrst_n,

    output logic line_rst_n,
    output logic host_rst_n
);

  logic both_rst_n;
  logic line_up_ff;
  logic line_up;
  logic host_up_ff;
  logic host_up;
  logic line_rst_ff;
  logic host_rst_ff;

  assign both_rst_n = rst_n && hrst_n;

  // Side had clock edges
  always_ff @(posedge clk, negedge both_rst_n) begin
    if (!both_rst_n) {line_up, line_up_ff} <= '0;
    else {line_up, line_up_ff} <= {line_up_ff, 1'b1};
  end

  always_ff @(posedge hclk, negedge both_rst_n) begin
    if (!both_rst_n) {host_up, host_up_ff} <= '0;
    else {host_up, host_up_ff} <= {host_up_ff, 1'b1};
  end

  // Release after other side
  always_ff @(posedge clk, negedge host_up) begin
    if (!host_up) {line_rst_n, line_rst_ff} <= '0;
    else {line_rst_n, line_rst_ff} <= {line_rst_ff, 1'b1};
  end

  always_ff @(posedge hclk, negedge line_up) begin
    if (!line_up) {host_rst_n, host_rst_ff} <= '0;
    else {host_rst_n, host_rst_ff} <= {host_rst_ff, 1'b1};
  end

`ifdef FORMAL
  logic f_both;
  logic f_line_held;
  logic f_host_held;
  logic [1:0] f_line_edges;
  logic [1:0] f_host_edges;
  logic f_line_ok;
  logic f_host_ok;
  logic [1:0] f_line_wait;
  logic [1:0] f_host_wait;
  logic [1:0] f_was_out = '0;
  logic f_no_edge = 1'b0;
  logic f_clk_seen;
  logic f_hclk_seen;

  assign f_both = rst_n && hrst_n;
  assign f_line_ok = (f_line_edges >= 2'd2);
  assign f_host_ok = (f_host_edges >= 2'd2);

  // Reset pins
  initial assume (!f_both);

  // Edges in reset
  always_ff @(posedge clk, negedge f_both) begin
    if (!f_both) f_line_held <= 1'b0;
    else if (!line_rst_n) f_line_held <= 1'b1;
  end

  always_ff @(posedge hclk, negedge f_both) begin
    if (!f_both) f_host_held <= 1'b0;
    else if (!host_rst_n) f_host_held <= 1'b1;
  end

  // Edges since last reset
  always_ff @(posedge clk, negedge f_both) begin
    if (!f_both) f_line_edges <= '0;
    else if (!f_line_ok) f_line_edges <= f_line_edges + 1'b1;
  end

  always_ff @(posedge hclk, negedge f_both) begin
    if (!f_both) f_host_edges <= '0;
    else if (!f_host_ok) f_host_edges <= f_host_edges + 1'b1;
  end

  // Edges since other side
  always_ff @(posedge clk, negedge f_host_ok) begin
    if (!f_host_ok) f_line_wait <= '0;
    else if (f_line_wait < 2'd2) f_line_wait <= f_line_wait + 1'b1;
  end

  always_ff @(posedge hclk, negedge f_line_ok) begin
    if (!f_line_ok) f_host_wait <= '0;
    else if (f_host_wait < 2'd2) f_host_wait <= f_host_wait + 1'b1;
  end

  always_comb begin
    // Either reset holds both
    if (!rst_n || !hrst_n) assert (!line_rst_n && !host_rst_n);

    // Both held before release
    if (line_rst_n || host_rst_n) assert (f_line_held && f_host_held);

    // Two edges each
    assert (line_rst_n == (f_line_wait >= 2'd2));
    assert (host_rst_n == (f_host_wait >= 2'd2));
  end

  // Induction help
  always_comb begin
    assert (line_up == f_line_ok);
    assert (host_up == f_host_ok);
    assert (line_up_ff == (f_line_edges != '0));
    assert (host_up_ff == (f_host_edges != '0));
    assert (line_rst_ff == (f_line_wait != '0));
    assert (host_rst_ff == (f_host_wait != '0));
    assert (f_line_held == (f_line_edges != '0));
    assert (f_host_held == (f_host_edges != '0));
  end

  // Last reset pulse
  always_ff @(negedge f_both) f_was_out <= {line_rst_n, host_rst_n};
  always_ff @(posedge f_both) f_no_edge <= !f_clk_seen && !f_hclk_seen;

  always_ff @(posedge clk, posedge f_both) begin
    if (f_both) f_clk_seen <= 1'b0;
    else f_clk_seen <= 1'b1;
  end

  always_ff @(posedge hclk, posedge f_both) begin
    if (f_both) f_hclk_seen <= 1'b0;
    else f_hclk_seen <= 1'b1;
  end

  always_comb begin
    cover (line_rst_n && !host_rst_n);
    cover (!line_rst_n && host_rst_n);
    if (line_rst_n && host_rst_n) begin
      cover (f_was_out == 2'b01);
      cover (f_was_out == 2'b10);
      cover (f_was_out == 2'b11 && f_no_edge);
      cover (f_was_out == 2'b11 && !f_no_edge);
    end
  end
`endif

endmodule

`default_nettype wire
