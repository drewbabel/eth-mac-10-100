`default_nettype none

module pulse_sync (
    input wire src_clk,
    input wire src_rst_n,
    input wire src_pulse,

    input wire dst_clk,
    input wire dst_rst_n,

    output logic dst_pulse
);

  logic src_level;
  logic dst_level;
  logic dst_level_prev;

  always_ff @(posedge src_clk) begin
    if (!src_rst_n) begin
      src_level <= 1'b0;
    end else if (src_pulse) begin
      src_level <= ~src_level;
    end
  end

  synchronizer u_level_sync (
      .clk(dst_clk),
      .rst_n(dst_rst_n),
      .d(src_level),
      .q(dst_level)
  );

  always_ff @(posedge dst_clk) begin
    if (!dst_rst_n) begin
      dst_level_prev <= 1'b0;
    end else begin
      dst_level_prev <= dst_level;
    end
  end

  assign dst_pulse = dst_level ^ dst_level_prev;

endmodule

`default_nettype wire
