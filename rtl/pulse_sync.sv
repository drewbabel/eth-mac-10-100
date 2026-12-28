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

`ifdef FORMAL
  (* gclk *) logic f_gclk;
  logic f_init = 1'b1;
  logic f_any_up;
  logic f_src_held = 1'b0;
  logic f_dst_held = 1'b0;
  logic f_dst_clear = 1'b0;
  logic [2:0] f_event_cnt;
  logic [2:0] f_sampled_cnt;
  logic [2:0] f_due_cnt;
  logic [2:0] f_pulse_cnt;
  logic [2:0] f_done_cnt;
  logic f_pulse_last;
  logic f_early = 1'b0;
  logic f_cancelled = 1'b0;

  assign f_any_up = src_rst_n || dst_rst_n;
  assign f_done_cnt = f_pulse_cnt + 3'(dst_pulse);

  // Resets fall together
  initial assume (!f_any_up);

  always_ff @(posedge f_gclk) begin
    f_init <= 1'b0;
    if (!f_init && $fell(src_rst_n)) assume (!dst_rst_n);
    if (!f_init && $fell(dst_rst_n)) assume (!src_rst_n);
  end

  // Both held before release
  always_ff @(posedge f_any_up) assume (f_src_held && f_dst_held);

  always_ff @(posedge src_clk, posedge f_any_up) begin
    if (f_any_up) f_src_held <= 1'b0;
    else f_src_held <= 1'b1;
  end

  always_ff @(posedge dst_clk, posedge f_any_up) begin
    if (f_any_up) f_dst_held <= 1'b0;
    else f_dst_held <= 1'b1;
  end

  // Dst edge between events
  always_ff @(posedge src_clk) begin
    if (src_rst_n && src_pulse) assume (f_sampled_cnt == f_event_cnt);
  end

  // Events since reset
  always_ff @(posedge src_clk, negedge src_rst_n) begin
    if (!src_rst_n) f_event_cnt <= '0;
    else if (src_pulse) f_event_cnt <= f_event_cnt + 1'b1;
  end

  // Pulses since reset
  always_ff @(posedge dst_clk, negedge dst_rst_n) begin
    if (!dst_rst_n) begin
      f_sampled_cnt <= '0;
      f_due_cnt <= '0;
      f_pulse_cnt <= '0;
      f_pulse_last <= 1'b0;
    end else begin
      f_sampled_cnt <= f_event_cnt;
      f_due_cnt <= f_sampled_cnt;
      f_pulse_cnt <= f_done_cnt;
      f_pulse_last <= dst_pulse;
    end
  end

  always_comb begin
    // One pulse per event
    if (dst_rst_n) assert (f_event_cnt - f_done_cnt <= f_event_cnt - f_due_cnt);

    // Reset cancels pulse
    if (f_dst_clear) assert (!dst_pulse);
  end

  always_ff @(posedge dst_clk) f_dst_clear <= !dst_rst_n;

  // Change on own clock
  always_ff @(posedge f_gclk) begin
    if (!f_init && !$rose(src_clk)) assert ($stable(src_level));
    if (!f_init && !$rose(dst_clk)) assert ($stable(dst_pulse));
  end

  // Event before dst_rst_n rises
  always_ff @(posedge src_clk, negedge f_any_up) begin
    if (!f_any_up) f_early <= 1'b0;
    else if (src_rst_n && src_pulse && !dst_rst_n) f_early <= 1'b1;
  end

  // Pulse lost to reset
  always_ff @(negedge f_any_up) f_cancelled <= (f_event_cnt != f_pulse_cnt);

  always_ff @(posedge dst_clk) begin
    if (dst_rst_n && dst_pulse) begin
      cover (dst_level);
      cover (!dst_level);
      cover (f_pulse_last);
      cover (f_early && f_pulse_cnt == 3'd1);
      cover (f_cancelled);
    end
  end
`endif

endmodule

`default_nettype wire
