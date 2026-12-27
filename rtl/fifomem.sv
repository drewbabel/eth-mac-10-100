`default_nettype none

module fifomem #(
    parameter int WIDTH = 8,
    parameter int DEPTH = 16
) (
`ifdef FORMAL
    output logic [DEPTH-1:0][WIDTH-1:0] mem_q,
`endif

    input wire wr_clk,
    input wire wr_en,

    input wire                     full,
    input wire [$clog2(DEPTH)-1:0] wr_addr,
    input wire [        WIDTH-1:0] wr_data,

    input wire rd_clk,
    input wire rd_en,

    input  wire                      empty,
    input  wire  [$clog2(DEPTH)-1:0] rd_addr,
    output logic [        WIDTH-1:0] rd_data
);

  logic [WIDTH-1:0] mem[DEPTH];

`ifdef FORMAL
  for (genvar i = 0; i < DEPTH; i++) begin : g_mem_q
    assign mem_q[i] = mem[i];
  end
`endif

  always_ff @(posedge wr_clk) begin
    if (wr_en && !full) begin
      mem[wr_addr] <= wr_data;
    end
  end

  always_ff @(posedge rd_clk) begin
    if (rd_en && !empty) begin
      rd_data <= mem[rd_addr];
    end
  end

endmodule

`default_nettype wire
