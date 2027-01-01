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
    output logic rx_en,
    output logic rx_trigger_en,  // DMA pulses on
    output logic all_multicast,  // Keep every group frame
    output logic promiscuous,  // Keep every frame
    output logic reset,  // Holds everything but registers
    output logic [47:0] station_addr,  // First byte lowest

    input wire tx_fits,   // Room for largest frame
    input wire tx_idle,   // Every written frame sent
    input wire rx_valid,
    input wire rx_skipping,  // Skipped frame still draining

    input wire set_tx_err,  // Software write error
    input wire set_tx_ovf,  // Write while FIFO full
    input wire set_rx_done,
    input wire set_tx_done,
    input wire set_rx_full,  // Lost to full FIFO
    input wire set_rx_bad,

    // High until software clears
    output logic irq_rx_done,
    output logic irq_tx_done,
    output logic irq_drop,

    output logic write_tx_len,
    output logic write_tx_data,

    input wire [31:0] rx_data,
    input wire rx_in_frame,  // Frame partly read
    output logic read_rx_data,
    output logic skip_rx_frame
);

  localparam logic [ADDR_WIDTH-1:0] CtrlAddr = '0;
  localparam logic [ADDR_WIDTH-1:0] StatusAddr = ADDR_WIDTH'('h04);
  localparam logic [ADDR_WIDTH-1:0] FlagsAddr = ADDR_WIDTH'('h08);  // Held events
  localparam logic [ADDR_WIDTH-1:0] ClearAddr = ADDR_WIDTH'('h10);  // 1 clears that flag
  localparam logic [ADDR_WIDTH-1:0] TxLenAddr = ADDR_WIDTH'('h14);  // In bytes
  localparam logic [ADDR_WIDTH-1:0] TxDataAddr = ADDR_WIDTH'('h18);
  localparam logic [ADDR_WIDTH-1:0] RxDataAddr = ADDR_WIDTH'('h1C);
  localparam logic [ADDR_WIDTH-1:0] RxSkipAddr = ADDR_WIDTH'('h20);  // Drop rest of frame
  localparam logic [ADDR_WIDTH-1:0] RxFullCntAddr = ADDR_WIDTH'('h24);
  localparam logic [ADDR_WIDTH-1:0] RxBadCntAddr = ADDR_WIDTH'('h28);
  localparam logic [ADDR_WIDTH-1:0] StationLowAddr = ADDR_WIDTH'('h2C);
  localparam logic [ADDR_WIDTH-1:0] StationHighAddr = ADDR_WIDTH'('h30);

  localparam int CtrlBits = 7;
  localparam int FlagBits = 6;

  logic [CtrlBits-1:0] ctrl_q;
  logic [FlagBits-1:0] flags_q;
  logic [FlagBits-1:0] flags_set;
  logic [FlagBits-1:0] flags_clear;
  logic tx_err;
  logic tx_ovf;
  logic rx_full;
  logic rx_bad;
  logic [$bits(rdata)-1:0] rx_full_cnt;
  logic [$bits(rdata)-1:0] rx_bad_cnt;

  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      ctrl_q <= '0;
    end else if (wen && (addr == CtrlAddr) && strobe[0]) begin
      ctrl_q <= wdata[CtrlBits-1:0];
    end
  end

  assign {
    reset, promiscuous, all_multicast, rx_trigger_en, rx_en, loopback, speed_100
  } = ctrl_q;

  // Whole words only
  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      station_addr <= '0;
    end else if (wen && (&strobe)) begin
      if (addr == StationLowAddr) station_addr[31:0] <= wdata;
      if (addr == StationHighAddr) station_addr[47:32] <= wdata[15:0];
    end
  end

  // No events in reset
  assign flags_set = reset ? '0 :
      {set_rx_bad, set_rx_full, set_tx_done, set_rx_done, set_tx_ovf, set_tx_err};
  assign flags_clear = (wen && (addr == ClearAddr) && strobe[0]) ? wdata[FlagBits-1:0] : '0;

  // Set beats clear
  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      flags_q <= '0;
    end else begin
      flags_q <= (flags_q & ~flags_clear) | flags_set;
    end
  end

  assign {rx_bad, rx_full, irq_tx_done, irq_rx_done, tx_ovf, tx_err} = flags_q;
  assign irq_drop = tx_err || tx_ovf || rx_full || rx_bad;

  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      rx_full_cnt <= '0;
      rx_bad_cnt  <= '0;
    end else begin
      if (set_rx_full && !reset) rx_full_cnt <= rx_full_cnt + 1'b1;
      if (set_rx_bad && !reset) rx_bad_cnt <= rx_bad_cnt + 1'b1;
    end
  end

  // Whole words only
  assign write_tx_len  = wen && (addr == TxLenAddr) && (&strobe);
  assign write_tx_data = wen && (addr == TxDataAddr) && (&strobe);

  // Reading removes the word
  assign read_rx_data  = ren && (addr == RxDataAddr) && rx_valid;
  assign skip_rx_frame = wen && (addr == RxSkipAddr) && strobe[0] && rx_in_frame;

  always_comb begin
    rdata = '0;
    if (ren) begin
      case (addr)
        CtrlAddr: rdata = 32'(ctrl_q);
        StatusAddr: rdata = reset ? '0 : 32'({rx_skipping, tx_idle, rx_valid, tx_fits});
        FlagsAddr: begin
          rdata = 32'(flags_q);
          rdata[1] = tx_ovf || flags_set[1];  // Overflow comes late
        end
        RxDataAddr: rdata = (rx_valid && !reset) ? rx_data : '0;
        RxFullCntAddr: rdata = rx_full_cnt;
        RxBadCntAddr: rdata = rx_bad_cnt;
        StationLowAddr: rdata = station_addr[31:0];
        StationHighAddr: rdata = 32'(station_addr[47:32]);
        default: rdata = '0;
      endcase
    end
  end

  assign error = 1'b0;
  assign request_stall = 1'b0;

`ifdef FORMAL
  logic f_past_valid = 1'b0;
  logic [CtrlBits-1:0] f_ctrl;
  logic [47:0] f_station;
  logic f_mapped;

  always_ff @(posedge hclk) f_past_valid <= 1'b1;

`ifndef ETH_MAC_REGS_ANY_COUNT
  // Reset pin
  initial assume (!hrst_n);
`endif

  // Bus contract model
  always_ff @(posedge hclk) begin
    if (!hrst_n) begin
      f_ctrl <= '0;
    end else if (wen && (addr == '0) && strobe[0]) begin
      f_ctrl <= wdata[CtrlBits-1:0];
    end
  end

  always_ff @(posedge hclk) begin
    if (!hrst_n) f_station <= '0;
    else if (wen && strobe == 4'hF && addr == ADDR_WIDTH'('h2C)) f_station[31:0] <= wdata;
    else if (wen && strobe == 4'hF && addr == ADDR_WIDTH'('h30)) f_station[47:32] <= wdata[15:0];
  end

  always_comb begin
    case (addr)
      CtrlAddr, StatusAddr, FlagsAddr, ClearAddr, TxLenAddr, TxDataAddr, RxDataAddr,
          RxSkipAddr, RxFullCntAddr, RxBadCntAddr, StationLowAddr, StationHighAddr:
      f_mapped = 1'b1;
      default: f_mapped = 1'b0;
    endcase
  end

  always_comb begin
    if (f_past_valid) begin
      assert ({
        reset, promiscuous, all_multicast, rx_trigger_en, rx_en, loopback, speed_100
      } == f_ctrl);
      assert (station_addr == f_station);
      if (ren && (addr == ADDR_WIDTH'('h2C))) assert (rdata == f_station[31:0]);
      if (ren && (addr == ADDR_WIDTH'('h30))) assert (rdata == {16'd0, f_station[47:32]});
      if (ren && (addr == '0)) assert (rdata == 32'(f_ctrl));
      if (!ren || !f_mapped) assert (rdata == '0);
    end
    assert (!error);
    assert (!request_stall);
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n) begin
      cover (speed_100 && loopback);
      cover (rx_en && !loopback && !speed_100);
      cover ($past(rx_en && hrst_n) && !rx_en);
      cover (rx_trigger_en && !rx_en && !loopback && !speed_100);
      cover ($past(rx_trigger_en && hrst_n) && !rx_trigger_en);
      cover ($past(wen) && $past(addr) == '0 && !$past(strobe[0]) && $past(hrst_n) && speed_100);
      cover (ren && (addr == '0) && rdata == 32'd127);
      cover ($past(reset && hrst_n) && !reset);
      cover (reset && irq_drop);
      cover (promiscuous && !all_multicast);
      cover (all_multicast && !promiscuous);
      cover (station_addr == 48'h5634_1200_0002);
    end
  end

  logic f_err;
  logic f_ovf;
  logic f_clear;

  assign f_clear = wen && strobe[0] && (addr == ADDR_WIDTH'('h10));

  // Set beats clear
  always_ff @(posedge hclk) begin
    if (!hrst_n) f_err <= 1'b0;
    else if (set_tx_err && !f_ctrl[6]) f_err <= 1'b1;
    else if (f_clear && wdata[0]) f_err <= 1'b0;
    if (!hrst_n) f_ovf <= 1'b0;
    else if (set_tx_ovf && !f_ctrl[6]) f_ovf <= 1'b1;
    else if (f_clear && wdata[1]) f_ovf <= 1'b0;
  end

  localparam int FirstEvent = 2;

  logic [3:0] f_set;
  logic [3:0] f_events;
  logic [31:0] f_full_cnt;
  logic [31:0] f_bad_cnt;

  assign f_set = f_ctrl[6] ? '0 : {set_rx_bad, set_rx_full, set_tx_done, set_rx_done};

  always_ff @(posedge hclk) begin
    for (int i = 0; i < $bits(f_set); i++) begin
      if (!hrst_n) f_events[i] <= 1'b0;
      else if (f_set[i]) f_events[i] <= 1'b1;
      else if (f_clear && wdata[i+FirstEvent]) f_events[i] <= 1'b0;
    end
    f_full_cnt <= hrst_n ? f_full_cnt + 32'(f_set[2]) : '0;
    f_bad_cnt  <= hrst_n ? f_bad_cnt + 32'(f_set[3]) : '0;
  end

  always_comb begin
    if (f_past_valid) begin
      assert (irq_rx_done == f_events[0]);
      assert (irq_tx_done == f_events[1]);
      assert (irq_drop == (f_err || f_ovf || f_events[2] || f_events[3]));
      assert (rx_full_cnt == f_full_cnt);
      assert (rx_bad_cnt == f_bad_cnt);
      if (ren && (addr == ADDR_WIDTH'('h24))) assert (rdata == f_full_cnt);
      if (ren && (addr == ADDR_WIDTH'('h28))) assert (rdata == f_bad_cnt);
    end
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n && $past(hrst_n)) begin
      for (int i = 0; i < $bits(f_set); i++) begin
        cover ($past(f_clear && wdata[i+FirstEvent] && f_set[i]) && f_events[i]);
        cover ($past(f_clear && f_events[i]) && !f_events[i]);
      end
      cover (irq_drop && f_err && !f_ovf && f_events == '0);
      cover (irq_drop && !f_err && f_ovf && f_events == '0);
      cover (irq_drop && !f_err && !f_ovf && f_events == 4'b0100);
      cover (irq_drop && !f_err && !f_ovf && f_events == 4'b1000);
      cover (!irq_drop && irq_rx_done && irq_tx_done);
      cover (ren && (addr == ADDR_WIDTH'('h24)) && rdata == 32'd2 && f_bad_cnt == '0);
      cover ($past(ren && (addr == ADDR_WIDTH'('h24)) && f_set[2]) && rx_full_cnt == 32'd2);
      cover ($past(ren && (addr == ADDR_WIDTH'('h28)) && f_set[3]) && rx_bad_cnt == 32'd2);
      cover (ren && (addr == ADDR_WIDTH'('h28)) && rdata == 32'd2 && f_full_cnt == '0);
    end
  end

`ifdef ETH_MAC_REGS_ANY_COUNT
  // Any count at start
  initial assume (rx_full_cnt == f_full_cnt && rx_bad_cnt == f_bad_cnt);
  initial assume (station_addr == f_station);
  initial assume (ctrl_q == f_ctrl && flags_q == {f_events, f_ovf, f_err});

  always_ff @(posedge hclk) begin
    if (f_past_valid) begin
      cover ($past(set_rx_full && rx_full_cnt == '1 && hrst_n) && rx_full_cnt == '0);
      cover ($past(set_rx_bad && rx_bad_cnt == '1 && hrst_n) && rx_bad_cnt == '0);
    end
  end
`endif

  // Receive starts off
  always_ff @(posedge hclk) begin
    if (f_past_valid && !$past(hrst_n)) assert (!rx_en && !rx_trigger_en && !reset);
  end

  // Only software clears flags
  always_ff @(posedge hclk) begin
    if (f_past_valid && $past(hrst_n) && $past(reset)) begin
      assert ((flags_q & ~$past(flags_q)) == '0);
      assert (rx_full_cnt == $past(rx_full_cnt));
      assert (rx_bad_cnt == $past(rx_bad_cnt));
      if (!$past(f_clear)) assert (flags_q == $past(flags_q));
      cover ($past(f_err && f_clear) && !f_err);
      cover ($past(set_rx_bad && set_tx_err) && flags_q == '0);
    end
  end

  // Register reads
  always_comb begin
    if (f_past_valid && hrst_n && ren) begin
      if (addr == ADDR_WIDTH'('h04)) begin
        assert (rdata == (f_ctrl[6] ? '0 : {28'b0, rx_skipping, tx_idle, rx_valid, tx_fits}));
      end
      if (addr == ADDR_WIDTH'('h08)) begin
        assert (rdata == {26'b0, f_events, f_ovf || (set_tx_ovf && !f_ctrl[6]), f_err});
      end
      if (addr == ADDR_WIDTH'('h10)) assert (rdata == '0);
      if (addr == ADDR_WIDTH'('h14)) assert (rdata == '0);
      if (addr == ADDR_WIDTH'('h18)) assert (rdata == '0);
      if (addr == ADDR_WIDTH'('h1C)) begin
        assert (rdata == ((rx_valid && !f_ctrl[6]) ? rx_data : '0));
      end
      if (addr == ADDR_WIDTH'('h20)) assert (rdata == '0);
    end
  end

  // Buffer strobes
  always_comb begin
    assert (!(write_tx_len && write_tx_data));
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
      if (ren && (addr == ADDR_WIDTH'('h1C)) && rx_valid) begin
        assert (read_rx_data);
      end else begin
        assert (!read_rx_data);
      end
      if (wen && (addr == ADDR_WIDTH'('h20)) && strobe[0] && rx_in_frame) begin
        assert (skip_rx_frame);
      end else begin
        assert (!skip_rx_frame);
      end
    end
  end

  // Induction help
  always_comb begin
    if (f_past_valid) assert (flags_q == {f_events, f_ovf, f_err});
  end

  always_ff @(posedge hclk) begin
    if (f_past_valid && hrst_n && $past(hrst_n)) begin
      cover ($past(f_clear && wdata[0] && set_tx_err) && f_err);
      cover ($past(f_clear && wdata[1] && set_tx_ovf) && f_ovf);
      cover ($past(f_err && f_ovf && f_clear) && !f_err && f_ovf);
      cover ($past(f_err && f_ovf && f_clear) && f_err && !f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h04)) && rx_valid && tx_fits);
      cover (ren && (addr == ADDR_WIDTH'('h04)) && rx_skipping && !rx_valid);
      cover (ren && (addr == ADDR_WIDTH'('h04)) && tx_idle && !rx_valid && !tx_fits);
      cover (ren && (addr == ADDR_WIDTH'('h08)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h10)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h14)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h18)) && f_err && f_ovf);
      cover (ren && (addr == ADDR_WIDTH'('h1C)) && rx_valid && (&rx_data));
      cover (ren && (addr == ADDR_WIDTH'('h1C)) && !rx_valid && (&rx_data));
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
