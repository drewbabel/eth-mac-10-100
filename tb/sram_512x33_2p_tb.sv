`default_nettype none
module sram_512x33_2p_tb ();
  timeunit 1ns; timeprecision 1ps;
  logic wclk = 0, rclk = 0, we = 0, re = 0;
  logic [8:0] wa = 0, ra = 0;
  logic [32:0] d = 0;
  wire  [32:0] q;
  int errors = 0, checks = 0;
  sram_512x33_2p #(
      .STOP(1'b0)
  ) u (
      .WCLK(wclk),
      .WE(we),
      .WADR(wa),
      .D(d),
      .RCLK(rclk),
      .RE(re),
      .RADR(ra),
      .Q(q)
  );
  task automatic ck(input string n, input logic [32:0] got, input logic [32:0] exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("MISMATCH %s got %h exp %h", n, got, exp);
    end
  endtask
  task automatic cnt(input string n, input int got, input int exp);
    checks++;
    if (got !== exp) begin
      errors++;
      $display("MISMATCH %s got %0d exp %0d", n, got, exp);
    end
  endtask
  task automatic wr(input logic [8:0] a, input logic [32:0] v);
    we = 1;
    wa = a;
    d  = v;
    #2 wclk = 1;
    #0.2 we = 0;
    wa = ~a;
    d  = ~v;
    #1.8 wclk = 0;
    #2;
  endtask
  task automatic rd(input logic [8:0] a);
    re = 1;
    ra = a;
    #2 rclk = 1;
    #0.2 re = 0;
    ra = ~a;
    #1.8 rclk = 0;
    #2;
  endtask
  // Edges set tenths apart
  task automatic both(input int w_late, input int r_late, input logic [8:0] a,
                      input logic [32:0] v);
    fork
      begin
        we = 1;
        wa = a;
        d  = v;
        #2;
        repeat (w_late) #0.1;
        wclk = 1;
        #1 we = 0;
        #1 wclk = 0;
      end
      begin
        re = 1;
        ra = a;
        #2;
        repeat (r_late) #0.1;
        rclk = 1;
        #1 re = 0;
        #1 rclk = 0;
      end
    join
    #2;
  endtask
  int seed = 1;

  initial begin
    $display("seed %0d", seed);
    #5;
    ck("power-up Q", q, 'x);
    rd(3);
    ck("power-up word", q, 'x);
    wr(3, 33'h1_2345_6789);
    wr(4, 33'h0_dead_beef);
    rd(3);
    ck("read", q, 33'h1_2345_6789);
    // Long hold
    repeat (5) begin
      #2 rclk = 1;
      #2 rclk = 0;
    end
    wr(3, 33'h5);
    #1000 ck("hold", q, 33'h1_2345_6789);
    // Access time
    re = 1;
    ra = 4;
    #2 rclk = 1;
    #0.04 ck("still old", q, 33'h1_2345_6789);
    #0.1 ck("X in access", q, 'x);
    #0.3 ck("X at 0.44", q, 'x);
    #0.02 ck("valid", q, 33'h0_dead_beef);
    re = 0;
    #1 rclk = 0;
    #2;
    // Collisions
    wr(7, 33'h77);
    both(0, 9, 7, 33'h78);
    ck("write then read", q, 'x);
    cnt("collide", u.n_collide, 1);
    wr(7, 33'h79);
    rd(7);
    ck("again", q, 33'h79);
    both(9, 0, 7, 33'h7a);
    ck("read then write", q, 'x);
    cnt("collide", u.n_collide, 2);
    wr(7, 33'h7b);
    both(0, 0, 7, 33'h7c);
    ck("together", q, 'x);
    cnt("collide", int'(u.n_collide >= 3), 1);
    wr(7, 33'h7d);
    both(0, 11, 7, 33'h7e);
    ck("outside window", q, 33'h7e);
    // Setup
    ra = 7;
    re = 0;
    #2 re = 1;
    #0.3 rclk = 1;
    #1 re = 0;
    #1 rclk = 0;
    #2;
    ck("late RE", q, 'x);
    cnt("setup", u.n_setup, 1);
    we = 1;
    wa = 8;
    #2 d = 33'h88;
    #0.3 wclk = 1;
    #1 we = 0;
    #1 wclk = 0;
    #2;
    cnt("setup", u.n_setup, 2);
    rd(8);
    ck("late D", q, 'x);
    rd(4);
    ck("other word kept", q, 33'h0_dead_beef);
    // Hold
    we = 1;
    wa = 9;
    d  = 1;
    #2 wclk = 1;
    d = 2;
    #1 we = 0;
    #1 wclk = 0;
    #2;
    cnt("no hold miss", u.n_hold, 0);
    we = 1;
    wa = 9;
    d  = 1;
    #2;
    d = 2;
    #0.08 wclk = 1;
    #1 we = 0;
    #1 wclk = 0;
    #2;
    cnt("hold", u.n_hold, 1);
    rd(9);
    ck("hold D", q, 'x);
    // Idle port
    #2 wa = 11;
    #0.2 wclk = 1;
    #1 wclk = 0;
    #2 rd(4);
    ck("idle port", q, 33'h0_dead_beef);
    // Unknown address
    we = 1;
    wa = 'x;
    #2 wclk = 1;
    #1 we = 0;
    #0.5 wa = 0;
    #1 wclk = 0;
    #2;
    rd(4);
    ck("X address", q, 'x);
    // Runt clock
    wr(4, 33'h44);
    rd(4);
    ck("rewritten", q, 33'h44);
    #2 wclk = 1;
    #0.2 wclk = 0;
    #2 rd(4);
    ck("runt", q, 'x);
    cnt("runt", u.n_runt, 1);
    if (checks < 25) $fatal(1, "TB UNDER-RAN: %0d checks, expected at least 25", checks);
    if (errors != 0) $fatal(1, "FAIL: %0d mismatches, %0d checks", errors, checks);
    $display("PASS: %0d checks, %0d mismatches", checks, errors);
    $finish;
  end
endmodule
`default_nettype wire
