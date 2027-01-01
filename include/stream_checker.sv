`default_nettype none

// Handshake of AMBA AXI-Stream
module stream_checker #(
    parameter int WIDTH = 8,
    parameter bit ANY_LAST_DATA = 1'b0,  // Unused lanes unknown
    parameter bit ANY_TIME_BAD = 1'b0,  // Counts with last
    parameter bit NO_PAUSE = 1'b0,  // Whole frame without stops
    parameter bit SILENT = 1'b0
) (
    input wire clk,
    input wire rst_n,
    input wire valid,
    input wire ready,
    input wire [WIDTH-1:0] data,
    input wire last,
    input wire bad,
    input wire flags_zero,  // Low flags while idle
    input wire pause_off  // Paused on purpose
);

  string broken = "";  // First since cleared
  int errors = 0;
  int frames = 0;
  int items = 0;
  int stalls = 0;
  int pauses = 0;

  logic waiting = 1'b0;
  logic in_frame = 1'b0;
  logic [WIDTH+1:0] held;

  task automatic rule(input string name, input logic ok);
    if (ok !== 1'b1) begin
      errors++;
      if (broken == "") broken = name;
      if (!SILENT) $error("t=%0t %m broke %s", $time, name);
    end
  endtask  // Automatic

  always @(posedge clk) begin
    if (rst_n !== 1'b1) begin
      waiting  = 1'b0;
      in_frame = 1'b0;
    end else begin
      rule("known handshake", (^{valid, ready}) !== 1'bx);
      if (waiting) rule("item held", {valid, last, bad, data} === {1'b1, held});
      if (valid) begin
        rule("known flags", (^{last, bad}) !== 1'bx);
        rule("bad only with last", last || !bad || ANY_TIME_BAD);
        rule("known data", (^data) !== 1'bx || (ANY_LAST_DATA && last));
      end else if (flags_zero) rule("flags only with valid", {last, bad} === 2'b00);
      if (in_frame && ready && !valid && NO_PAUSE) begin
        if (pause_off) pauses++;
        else rule("no pause in frame", 1'b0);
      end
      waiting = valid && !ready;
      held = {last, bad, data};
      if (waiting) stalls++;
      if (valid && ready) begin
        items++;
        in_frame = !last;
        if (last) frames++;
      end
    end
  end

  final begin
    $display("RULES %m: %0d items, %0d frames, %0d stalled clocks, %0d errors, allowed %0d",
             items, frames, stalls, errors, pauses);
  end

endmodule

`default_nettype wire
