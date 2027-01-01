`default_nettype none

module tick_gen_props #(
    parameter int DIVISOR = 10
) (
    input wire clk,
    input wire rst_n,
    input wire clr
);

  localparam int CntBits = $clog2(DIVISOR + 1);

  logic tick;

  tick_gen #(
      .DIVISOR(DIVISOR)
  ) dut (
      .clk (clk),
      .rst_n(rst_n),
      .clr (clr),
      .tick(tick)
  );

  logic f_past_valid = 1'b0;
  logic [DIVISOR-1:0] f_window;  // Newest clock lowest
  logic [DIVISOR-2:0] f_ticks;
  logic [CntBits-1:0] f_run_cnt;  // Clocks since restart

  assign f_window = {f_ticks, tick};

  initial assume (!rst_n);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    f_ticks <= f_window[DIVISOR-2:0];
    if (!rst_n || clr) f_run_cnt <= '0;
    else if (f_run_cnt != CntBits'(DIVISOR)) f_run_cnt <= f_run_cnt + 1'b1;
  end

  always_comb begin
    if (f_past_valid) begin
      if (f_run_cnt < CntBits'(DIVISOR)) begin
        // Restart gives full wait
        assert (tick == (f_run_cnt == CntBits'(DIVISOR - 1)));
      end else begin
        // One tick per window
        assert ($countones(f_window) == 1);
      end
    end
  end

  always_ff @(posedge clk) begin
    if (f_past_valid && rst_n) begin
      cover (tick && f_run_cnt == CntBits'(DIVISOR));
      cover (tick && clr);
      cover (f_run_cnt == CntBits'(DIVISOR - 2) && clr);
    end
  end

endmodule

`default_nettype wire
