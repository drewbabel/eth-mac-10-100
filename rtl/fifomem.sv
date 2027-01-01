`default_nettype none

module fifomem #(
`ifdef FORMAL
    parameter int F_PORTS = 1,
`endif
    parameter int WIDTH = 8,
    parameter int DEPTH = 16
) (
`ifdef FORMAL
    input wire [F_PORTS-1:0][$clog2(DEPTH)-1:0] f_addr,
    output logic [F_PORTS-1:0][WIDTH-1:0] f_word,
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

`ifdef ETH_MAC_SRAM
  if (WIDTH != 33 || DEPTH != 512) begin : g_size_check
    $error("The SRAM macro holds 512 words of 33 bits");
  end

  sram_512x33_2p u_sram (
      .WCLK(wr_clk),
      .WE  (wr_en && !full),
      .WADR(wr_addr),
      .D   (wr_data),
      .RCLK(rd_clk),
      .RE  (rd_en && !empty),
      .RADR(rd_addr),
      .Q   (rd_data)
`ifdef FORMAL,
      .f_addr(f_addr),
      .f_word(f_word)
`endif
  );
`else
  logic [WIDTH-1:0] mem[DEPTH];

`ifdef FORMAL
  for (genvar i = 0; i < F_PORTS; i++) begin : g_word
    assign f_word[i] = mem[f_addr[i]];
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
`endif

endmodule

`default_nettype wire
