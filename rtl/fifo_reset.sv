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

endmodule

`default_nettype wire
