`default_nettype none

module synchronizer_props #(
    parameter int WIDTH = 50
) (
    input wire clk,
    input wire rst_n,
    input wire [WIDTH-1:0] d
);

  logic [WIDTH-1:0] q;

  synchronizer #(
      .WIDTH(WIDTH)
  ) dut (
      .clk(clk),
      .rst_n(rst_n),
      .d(d),
      .q(q)
  );

  logic f_past_valid = 1'b0;
  logic [1:0] f_up_cnt = '0;  // Edges out of reset

  initial assume (!rst_n);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) f_up_cnt <= '0;
    else if (f_up_cnt != 2'd2) f_up_cnt <= f_up_cnt + 1'b1;
  end

  always_ff @(posedge clk) begin
    if (f_past_valid) begin
      if (f_up_cnt == 2'd2) assert (q == $past(d, 2));
      else assert (q == '0);
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid) begin
      cover (q == '1 && $past(q) == '0 && $past(d) == '0);
      cover (!$past(rst_n) && $past(q) != '0);
    end
  end

endmodule

`default_nettype wire
