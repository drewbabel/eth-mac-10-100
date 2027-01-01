`default_nettype none

module crc_props (
    input wire clk,
    input wire rst_n,

    input wire init,
    input wire en,
    input wire [1:0] din,
    input wire send_fcs
);

  localparam logic [31:0] Poly = 32'h04C1_1DB7;
  localparam logic [31:0] PolyReflected = 32'hEDB8_8320;
  localparam logic [31:0] Residue = 32'hC704_DD7B;
  localparam int FcsPairs = 16;

  logic [1:0] f_din;
  logic [31:0] crc_out;

  crc dut (
      .clk(clk),
      .rst_n(rst_n),
      .init(init),
      .en(en),
      .din(f_din),
      .crc_out(crc_out)
  );

  logic f_past_valid = 1'b0;
  logic [31:0] f_crc;  // Lowest bit first

  // Ethernet bit serial CRC
  function automatic logic [31:0] add_bit(input logic [31:0] crc, input logic data);
    add_bit = (crc[0] ^ data) ? (crc >> 1) ^ PolyReflected : crc >> 1;
  endfunction

  initial assume (!rst_n);

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
    if (!rst_n) f_crc <= '0;
    else if (init) f_crc <= '1;
    else if (en) f_crc <= add_bit(add_bit(f_crc, f_din[0]), f_din[1]);
  end

  always_comb begin
    if (f_past_valid) begin
      for (int i = 0; i < 32; i++) assert (crc_out[i] == f_crc[31-i]);
    end
  end

  // Message then its FCS
  logic f_in_fcs;
  logic f_done;
  logic [$clog2(FcsPairs)-1:0] f_fcs_cnt;
  logic [31:0] f_rest;  // FCS bits unsent

  assign f_din = f_in_fcs ? ~{f_rest[30], f_rest[31]} : din;

  always_ff @(posedge clk) begin
    f_done <= 1'b0;
    if (!rst_n || init) begin
      f_in_fcs <= 1'b0;
    end else if (!f_in_fcs) begin
      if (send_fcs && !en) begin
        f_in_fcs <= 1'b1;
        f_fcs_cnt <= '0;
        f_rest <= crc_out;
      end
    end else if (en) begin
      f_rest <= f_rest << 2;
      f_fcs_cnt <= f_fcs_cnt + 1'b1;
      if (f_fcs_cnt == '1) begin
        f_in_fcs <= 1'b0;
        f_done   <= 1'b1;
      end
    end
  end

  always_comb if (f_past_valid && f_done) assert (crc_out == Residue);

  // Induction helpers
  function automatic logic [31:0] fcs_part(input logic [$clog2(FcsPairs)-1:0] pairs);
    fcs_part = '0;
    for (int i = 0; i < 2 * FcsPairs; i++) begin
      if (i < 2 * int'(pairs)) fcs_part = (fcs_part << 1) ^ (fcs_part[31] ? '0 : Poly);
    end
  endfunction

  always_comb begin
    if (f_past_valid && f_in_fcs) begin
      assert (crc_out == (f_rest ^ fcs_part(f_fcs_cnt)));
      assert ((f_rest & ~(32'hFFFF_FFFF << {f_fcs_cnt, 1'b0})) == '0);
    end
  end

  logic f_data = 1'b0;

  always_ff @(posedge clk) begin
    if (!rst_n || init) f_data <= 1'b0;
    else if (en && !f_in_fcs && din != '0) f_data <= 1'b1;
    cover (f_past_valid && f_done && f_data);
    cover (f_past_valid && f_in_fcs && f_fcs_cnt == 4'd7 && !en);
  end

endmodule

`default_nettype wire
