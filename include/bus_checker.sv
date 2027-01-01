`default_nettype none

// Rules of bus_protocol_if
module bus_checker #(
    parameter int MAX_STALL_CLKS = 16,  // IHI 0033C 5.1.2
    parameter int NUM_BYTES = 1024,
    parameter bit SILENT = 1'b0
) (
    input wire clk,
    input wire rst_n,
    input wire wen,
    input wire ren,
    input wire [31:0] addr,
    input wire [31:0] wdata,
    input wire [3:0] strobe,
    input wire [31:0] rdata,
    input wire error,
    input wire request_stall,
    input wire any_lanes,  // Unused lanes unknown
    input wire addr_off  // Bad address on purpose
);

  string broken = "";  // First since cleared
  int mac_errors = 0;
  int bench_errors = 0;
  int writes = 0;
  int reads = 0;
  int allowed = 0;

  logic waiting = 1'b0;
  logic [69:0] held;
  int stall_clks = 0;

  task automatic mac_rule(input string name, input logic ok);
    if (ok !== 1'b1) begin
      mac_errors++;
      if (broken == "") broken = name;
      if (!SILENT) $error("t=%0t %m MAC broke %s", $time, name);
    end
  endtask  // Automatic

  task automatic bench_rule(input string name, input logic ok);
    if (ok !== 1'b1) begin
      bench_errors++;
      if (broken == "") broken = name;
      if (!SILENT) $error("t=%0t %m bench broke %s", $time, name);
    end
  endtask  // Automatic

  always @(posedge clk) begin
    if (rst_n !== 1'b1) begin
      waiting = 1'b0;
      stall_clks = 0;
    end else begin
      mac_rule("known answer", (^{error, request_stall}) !== 1'bx);
      mac_rule("error without stall", !(error && request_stall));
      bench_rule("known request", (^{wen, ren}) !== 1'bx);
      bench_rule("one request", !(wen && ren));
      if (waiting) begin
        bench_rule("request held", {wen, ren, addr, wdata, strobe} === held);
      end
      if (wen || ren) begin
        bench_rule("known address", (^addr) !== 1'bx);
        if (addr[1:0] != 2'b00 || addr >= 32'(NUM_BYTES)) begin
          if (addr_off) allowed++;
          else bench_rule("word in block", 1'b0);
        end
        if (wen) bench_rule("known write", (^{wdata, strobe}) !== 1'bx);
        if (ren && !request_stall && !error) begin
          mac_rule("known read", (^rdata) !== 1'bx || any_lanes);
        end
      end
      waiting = (wen || ren) && request_stall;
      held = {wen, ren, addr, wdata, strobe};
      stall_clks = waiting ? stall_clks + 1 : 0;
      mac_rule("stall ends", stall_clks <= MAX_STALL_CLKS);
      if (wen && !request_stall) writes++;
      if (ren && !request_stall) reads++;
    end
  end

  final begin
    $display("RULES %m: %0d writes, %0d reads, %0d MAC and %0d bench errors, allowed %0d", writes,
             reads, mac_errors, bench_errors, allowed);
  end

endmodule

`default_nettype wire
