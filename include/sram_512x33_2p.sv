`timescale 1ns / 1ps  // Holds for later files
`default_nettype none

module sram_512x33_2p #(
    parameter int  WORDS = 512,
    parameter int  BITS  = 33,
    parameter bit  HOLD  = 1'b1,
    parameter bit  STOP  = 1'b1,  // End at a violation
    parameter real T_IN  = 0.1,
    parameter real T_S   = 0.3,
    parameter real T_H   = 0.05,
    parameter real T_AQ  = 0.45,
    parameter real T_CC  = 1.0,
    parameter real T_PW  = 0.4
) (
    input wire                     WCLK,
    input wire                     WE,
    input wire [$clog2(WORDS)-1:0] WADR,
    input wire [         BITS-1:0] D,

    input  wire                      RCLK,
    input  wire                      RE,
    input  wire  [$clog2(WORDS)-1:0] RADR,
    output logic [         BITS-1:0] Q
);
  localparam int AW = $clog2(WORDS);

  logic [BITS-1:0] mem[WORDS];  // X at power-up

  wire we, re;
  wire [AW-1:0] wadr, radr;
  wire [BITS-1:0] d;
  assign #(T_IN) we = WE;
  assign #(T_IN) wadr = WADR;
  assign #(T_IN) d = D;
  assign #(T_IN) re = RE;
  assign #(T_IN) radr = RADR;

  real we_t = -1000, wadr_t = -1000, d_t = -1000, re_t = -1000, radr_t = -1000;
  always @(we) we_t = $realtime;
  always @(wadr) wadr_t = $realtime;
  always @(d) d_t = $realtime;
  always @(re) re_t = $realtime;
  always @(radr) radr_t = $realtime;

  int n_wr = 0, n_rd = 0, n_setup = 0, n_hold = 0, n_collide = 0, n_runt = 0, n_x = 0, n_xread = 0;
  real least_gap = 1.0e9;

  task automatic viol(input string kind);
    if (STOP) $fatal(1, "%m %s violation at %0.3f", kind, $realtime);
  endtask

  task automatic lose_all();
    for (int i = 0; i < WORDS; i++) mem[i] = 'x;
  endtask

  function automatic bit setup_bad(input real moved, input real t);
    setup_bad = (moved <= t) && (t - moved < T_S - 0.0005);
  endfunction
  function automatic bit hold_bad(input real moved, input real t);
    hold_bad = (moved > t) && (moved - t < T_H);
  endfunction

  real w_at[WORDS];
  real r_at[WORDS];
  logic q_lost = 1'b0;
  logic [AW-1:0] q_adr;
  initial begin
    for (int i = 0; i < WORDS; i++) begin
      w_at[i] = -1.0e9;
      r_at[i] = -1.0e9;
    end
  end

  function automatic bit gap_bad(input real t, input real other);
    if (t - other < least_gap) least_gap = t - other;
    gap_bad = (t - other < T_CC);
  endfunction

  // Write port
  real w_t;
  logic w_en;
  logic [AW-1:0] w_a;
  logic [BITS-1:0] w_d;
  bit w_s, w_h, wa_bad, we_bad, wd_bad;

  always @(posedge WCLK) begin
    w_t = $realtime;
    w_en = we;
    w_a = wadr;
    w_d = d;
    we_bad = setup_bad(we_t, w_t);
    wa_bad = setup_bad(wadr_t, w_t);
    wd_bad = setup_bad(d_t, w_t);
    w_s = we_bad || (w_en !== 1'b0 && (wa_bad || wd_bad));
    if (w_en === 1'b1 && !$isunknown(w_a)) w_at[w_a] = w_t;
    #(T_H);
    we_bad |= hold_bad(we_t, w_t);
    w_h = hold_bad(we_t, w_t);
    if (w_en !== 1'b0) begin
      w_h |= hold_bad(wadr_t, w_t) || hold_bad(d_t, w_t);
      wa_bad |= hold_bad(wadr_t, w_t);
      wd_bad |= hold_bad(d_t, w_t);
    end
    if (w_s) begin
      n_setup++;
      viol("write setup");
    end
    if (w_h) begin
      n_hold++;
      viol("write hold");
    end
    if (w_en !== 1'b0 || we_bad) begin
      if (w_en === 1'bx && !we_bad || $isunknown(w_a)) begin
        n_x++;
        if (n_wr > 0) viol("unknown write enable or address");
      end
      if ($isunknown(w_a) || wa_bad) lose_all();
      else if (w_en !== 1'b1 || we_bad || wd_bad) mem[w_a] = 'x;
      else begin
        n_wr++;
        mem[w_a] = w_d;
        if (gap_bad(w_t, r_at[w_a])) begin
          n_collide++;
          viol("write near read, same address");
          mem[w_a] = 'x;
          if (q_adr === w_a) begin
            q_lost = 1'b1;
            Q = 'x;
          end
        end
      end
    end
  end

  // Read port
  real r_t;
  logic r_en;
  logic [AW-1:0] r_a;
  logic [BITS-1:0] r_q;
  bit re_bad, ra_bad;

  always @(posedge RCLK) begin
    r_t = $realtime;
    r_en = re;
    r_a = radr;
    r_q = mem[r_a];
    re_bad = setup_bad(re_t, r_t);
    ra_bad = r_en !== 1'b0 && setup_bad(radr_t, r_t);
    if (re_bad || ra_bad) begin
      n_setup++;
      viol("read setup");
    end
    if (r_en === 1'b1 && !$isunknown(r_a)) r_at[r_a] = r_t;
    if (r_en === 1'b1) begin
      q_lost = 1'b0;
      q_adr  = r_a;
    end
    #(T_H);
    if (hold_bad(re_t, r_t) || (r_en !== 1'b0 && hold_bad(radr_t, r_t))) begin
      n_hold++;
      viol("read hold");
      re_bad = 1'b1;
    end
    if (r_en !== 1'b0 || re_bad) begin
      Q = 'x;
      if (r_en === 1'b1 && !re_bad && !ra_bad && !$isunknown(r_a)) begin
        n_rd++;
        if (gap_bad(r_t, w_at[r_a])) begin
          n_collide++;
          viol("read near write, same address");
          mem[r_a] = 'x;
          q_lost   = 1'b1;
        end
        if ($isunknown(r_q)) n_xread++;
        #(T_AQ - T_H);
        if (!q_lost) Q = r_q;
      end else if (!re_bad && !ra_bad) begin
        n_x++;
        if (n_rd > 0) viol("unknown read enable or address");
      end
    end else if (!HOLD) Q = 'x;
  end

  real w_up = -1000, w_dn = -1000, r_up = -1000, r_dn = -1000;
  always @(WCLK) begin
    if (WCLK === 1'b1) begin
      if ($realtime - w_dn < T_PW) begin
        n_runt++;
        viol("write clock low");
        lose_all();
      end
      w_up = $realtime;
    end else if (WCLK === 1'b0) begin
      if ($realtime - w_up < T_PW) begin
        n_runt++;
        viol("write clock high");
        lose_all();
      end
      w_dn = $realtime;
    end else lose_all();
  end
  always @(RCLK) begin
    if (RCLK === 1'b1) begin
      if ($realtime - r_dn < T_PW) begin
        n_runt++;
        viol("read clock low");
        q_lost = 1;
        Q = 'x;
      end
      r_up = $realtime;
    end else if (RCLK === 1'b0) begin
      if ($realtime - r_up < T_PW) begin
        n_runt++;
        viol("read clock high");
        q_lost = 1;
        Q = 'x;
      end
      r_dn = $realtime;
    end else Q = 'x;
  end

  final begin
    $display("memory %m %0d writes, %0d reads, setup %0d, hold %0d, collisions %0d, runts %0d,",
             n_wr, n_rd, n_setup, n_hold, n_collide, n_runt);
    $display("  unknown pins %0d, unwritten words read %0d, shortest gap %0.3f ns", n_x, n_xread,
             least_gap);
  end

endmodule

`default_nettype wire
