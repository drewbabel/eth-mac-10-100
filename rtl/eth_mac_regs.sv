`default_nettype none

module eth_mac_regs #(
    parameter int ADDR_WIDTH = 32
) (
    input wire hclk,
    input wire hrst_n,

    input wire wen,
    input wire ren,
    input wire [ADDR_WIDTH-1:0] addr,
    input wire [31:0] wdata,
    input wire [3:0] strobe,
    output logic [31:0] rdata,
    output logic error,
    output logic request_stall,

    output logic speed_100,
    output logic loopback,
    output logic rx_enable,
    output logic rx_trigger_enable,  // DMA pulses on

    input wire tx_fits,   // Room for largest frame
    input wire tx_idle,   // Every written frame sent
    input wire rx_avail,

    input wire set_tx_err,  // Software write error
    input wire set_tx_ovf,  // Write while FIFO full

    output logic write_tx_len,
    output logic write_tx_data,

    input wire [31:0] rx_data,
    input wire rx_mid_frame,  // Frame partly read
    output logic read_rx_data,
    output logic skip_rx_frame
);

  localparam logic [ADDR_WIDTH-1:0] CtrlAddr = '0;
  localparam logic [ADDR_WIDTH-1:0] StatusAddr = ADDR_WIDTH'('h04);
  localparam logic [ADDR_WIDTH-1:0] FlagsAddr = ADDR_WIDTH'('h08);  // Held send errors
  localparam logic [ADDR_WIDTH-1:0] ClearAddr = ADDR_WIDTH'('h10);  // 1 clears that flag
  localparam logic [ADDR_WIDTH-1:0] TxLenAddr = ADDR_WIDTH'('h14);  // In bytes
  localparam logic [ADDR_WIDTH-1:0] TxDataAddr = ADDR_WIDTH'('h18);
  localparam logic [ADDR_WIDTH-1:0] RxDataAddr = ADDR_WIDTH'('h1C);
  localparam logic [ADDR_WIDTH-1:0] RxSkipAddr = ADDR_WIDTH'('h20);  // Drop rest of frame

  localparam int CtrlBits = 4;
  localparam int FlagBits = 2;

  logic [CtrlBits-1:0] ctrl_q;
  logic [FlagBits-1:0] flags_q;
  logic [FlagBits-1:0] flags_set;
  logic [FlagBits-1:0] flags_clear;

  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      ctrl_q <= '0;
    end else if (wen && (addr == CtrlAddr) && strobe[0]) begin
      ctrl_q <= wdata[CtrlBits-1:0];
    end
  end

  assign {rx_trigger_enable, rx_enable, loopback, speed_100} = ctrl_q;

  assign flags_set = {set_tx_ovf, set_tx_err};
  assign flags_clear = (wen && (addr == ClearAddr) && strobe[0]) ? wdata[FlagBits-1:0] : '0;

  // Set beats clear
  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      flags_q <= '0;
    end else begin
      flags_q <= (flags_q & ~flags_clear) | flags_set;
    end
  end

  // Whole words only
  assign write_tx_len  = wen && (addr == TxLenAddr) && (&strobe);
  assign write_tx_data = wen && (addr == TxDataAddr) && (&strobe);

  // Reading removes the word
  assign read_rx_data  = ren && (addr == RxDataAddr) && rx_avail;
  assign skip_rx_frame = wen && (addr == RxSkipAddr) && strobe[0] && rx_mid_frame;

  always_comb begin
    rdata = '0;
    if (ren) begin
      case (addr)
        CtrlAddr: rdata = 32'(ctrl_q);
        StatusAddr: rdata = 32'({tx_idle, rx_avail, tx_fits});
        FlagsAddr: rdata = 32'(flags_q);
        RxDataAddr: rdata = rx_avail ? rx_data : '0;
        default: rdata = '0;
      endcase
    end
  end

  assign error = 1'b0;
  assign request_stall = 1'b0;

`ifdef FORMAL
  logic f_past_valid = 1'b0;
  logic [CtrlBits-1:0] f_ctrl;
  logic f_mapped;

  always_ff @(posedge hclk) f_past_valid <= 1'b1;

  // Reset pin
  initial assume (!hrst_n);

  // Bus contract model
  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      f_ctrl <= '0;
    end else if (wen && (addr == '0) && strobe[0]) begin
      f_ctrl <= wdata[CtrlBits-1:0];
    end
  end

  always_comb begin
    case (addr)
      CtrlAddr, StatusAddr, FlagsAddr, ClearAddr, TxLenAddr, TxDataAddr, RxDataAddr,
          RxSkipAddr:
      f_mapped = 1'b1;
      default: f_mapped = 1'b0;
    endcase
  end

  always_comb begin
    if (f_past_valid) begin
      assert ({rx_trigger_enable, rx_enable, loopback, speed_100} == f_ctrl);
      if (ren && (addr == '0)) assert (rdata == 32'(f_ctrl));
      if (!ren || !f_mapped) assert (rdata == '0);
    end
    assert (!error);
    assert (!request_stall);
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n) begin
      cover (speed_100 && loopback);
      cover (rx_enable && !loopback && !speed_100);
      cover ($past(rx_enable && hrst_n) && !rx_enable);
      cover (rx_trigger_enable && !rx_enable && !loopback && !speed_100);
      cover ($past(rx_trigger_enable && hrst_n) && !rx_trigger_enable);
      cover ($past(wen) && $past(addr) == '0 && !$past(strobe[0]) && $past(hrst_n) && speed_100);
      cover (ren && (addr == '0) && rdata == 32'd15);
    end
  end

  logic f_err;
  logic f_ovf;
  logic f_clear;

  assign f_clear = wen && strobe[0] && (addr == ADDR_WIDTH'('h10));

  // Set beats clear
  always_ff @(posedge hclk) begin
    if (!hrst_n) f_err <= 1'b0;
    else if (set_tx_err) f_err <= 1'b1;
    else if (f_clear && wdata[0]) f_err <= 1'b0;
    if (!hrst_n) f_ovf <= 1'b0;
    else if (set_tx_ovf) f_ovf <= 1'b1;
    else if (f_clear && wdata[1]) f_ovf <= 1'b0;
  end

  // Receive starts off
  always_ff @(posedge hclk) begin
    if (f_past_valid && !$past(hrst_n)) assert (!rx_enable && !rx_trigger_enable);
  end

  // Register reads
  always_comb begin
    if (f_past_valid && hrst_n && ren) begin
      if (addr == ADDR_WIDTH'('h04)) assert (rdata == {29'b0, tx_idle, rx_avail, tx_fits});
      if (addr == ADDR_WIDTH'('h08)) assert (rdata == {30'b0, f_ovf, f_err});
      if (addr == ADDR_WIDTH'('h10)) assert (rdata == '0);
      if (addr == ADDR_WIDTH'('h14)) assert (rdata == '0);
      if (addr == ADDR_WIDTH'('h18)) assert (rdata == '0);
      if ((addr == ADDR_WIDTH'('h1C)) && rx_avail) assert (rdata == rx_data);
      if ((addr == ADDR_WIDTH'('h1C)) && !rx_avail) assert (rdata == '0);
      if (addr == ADDR_WIDTH'('h20)) assert (rdata == '0);
    end
  end

  // Buffer strobes
  always_comb begin
    if (hrst_n) begin
      if (wen && (addr == ADDR_WIDTH'('h14)) && (strobe == 4'hF)) begin
        assert (write_tx_len);
      end else begin
        assert (!write_tx_len);
      end
      if (wen && (addr == ADDR_WIDTH'('h18)) && (strobe == 4'hF)) begin
        assert (write_tx_data);
      end else begin
        assert (!write_tx_data);
      end
      if (ren && (addr == ADDR_WIDTH'('h1C)) && rx_avail) begin
        assert (read_rx_data);
      end else begin
        assert (!read_rx_data);
      end
      if (wen && (addr == ADDR_WIDTH'('h20)) && strobe[0] && rx_mid_frame) begin
        assert (skip_rx_frame);
      end else begin
        assert (!skip_rx_frame);
      end
    end
  end

  // Induction help
  always_comb begin
    if (f_past_valid) assert (flags_q == {f_ovf, f_err});
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n && $past(hrst_n)) begin
      cover ($past(f_clear && wdata[0] && set_tx_err) && f_err);
      cover ($past(f_clear && wdata[1] && set_tx_ovf) && f_ovf);
      cover ($past(f_err && f_ovf && f_clear) && !f_err && f_ovf);
      cover ($past(f_err && f_ovf && f_clear) && f_err && !f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h04)) && rx_avail && tx_fits);
      cover (ren && (addr == ADDR_WIDTH'('h04)) && tx_idle && !rx_avail && !tx_fits);
      cover (ren && (addr == ADDR_WIDTH'('h08)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h10)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h14)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h18)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h1C)) && rx_avail && (&rx_data));
      cover (ren && (addr == ADDR_WIDTH'('h1C)) && !rx_avail && (&rx_data));
      cover (write_tx_len);
      cover (write_tx_data);
      cover (read_rx_data);
      cover (skip_rx_frame);
      cover (wen && (addr == ADDR_WIDTH'('h20)) && (&strobe) && !skip_rx_frame);
      cover (wen && (&strobe) && (addr == ~ADDR_WIDTH'('h0B)) && !write_tx_len);
    end
  end
`endif

endmodule

`default_nettype wire
