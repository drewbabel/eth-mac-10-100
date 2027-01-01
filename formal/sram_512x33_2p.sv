`default_nettype none

module sram_512x33_2p #(
    parameter int F_PORTS = 2
) (
    input wire        WCLK,
    input wire        WE,
    input wire [ 8:0] WADR,
    input wire [32:0] D,

    input  wire         RCLK,
    input  wire         RE,
    input  wire  [ 8:0] RADR,
    output logic [32:0] Q,

    input  wire  [F_PORTS-1:0][ 8:0] f_addr,
    output logic [F_PORTS-1:0][32:0] f_word
);

  logic [32:0] mem[512];

  for (genvar i = 0; i < F_PORTS; i++) begin : g_word
    assign f_word[i] = mem[f_addr[i]];
  end

  always_ff @(posedge WCLK) if (WE) mem[WADR] <= D;
  always_ff @(posedge RCLK) if (RE) Q <= mem[RADR];

endmodule

`default_nettype wire
