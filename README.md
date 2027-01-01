# eth-mac-10-100

[![CI](https://github.com/drewbabel/eth-mac-10-100/actions/workflows/ci.yml/badge.svg)](https://github.com/drewbabel/eth-mac-10-100/actions/workflows/ci.yml)

A full-duplex 10/100 Mb/s Ethernet MAC for an RMII PHY, with:

- A transmitter that generates the preamble, start frame delimiter, padding, and frame check sequence.
- A receiver that discards undersized frames, oversized frames, and frames with a frame check sequence error.
- A receive address filter that accepts broadcast frames and frames for the MAC's own address, with all-multicast and promiscuous modes.
- An asynchronous store-and-forward FIFO of 2048 bytes in each direction between the host and RMII clock domains.
- A 32-bit memory-mapped host interface with control, status, and FIFO data registers.
- A DMA request output asserted once for each 32-bit word of a received frame.
- Interrupt outputs for received frames, transmitted frames, and errors.
- 32-bit counters of received frames discarded as invalid or because the FIFO was full.
- Register-selected 10 or 100 Mb/s operation and internal loopback.
- A software reset of both clock domains that keeps the control settings, station address, flags, and counters.

![Ethernet MAC block diagram](docs/eth_mac_block.svg)

## Registers

Software controls the MAC through 12 registers. [docs/registers.md](docs/registers.md) lists the registers and the order of accesses for startup, transmit, receive, and DMA.

## Verification

Every module is verified by a self-checking testbench, its own or that of its parent. Every module is also formally verified with SymbiYosys, with `fifomem` proved inside `frame_fifo`. A further proof shows that a pin or software reset recovers the whole MAC from any register state. `make peer` exchanges frames with 2 Ethernet models from other projects, cocotbext-eth and LiteEth.

## Implementation

Utilization comes from AMD Vivado 2026.1 out-of-context synthesis for the Xilinx Artix-7 XC7A35T.

| Module | LUTs | Flip-flops | Block RAMs (18 Kb each) |
|--------|------|------------|-------------------------|
| `synchronizer` | 1 | 2 | 0 |
| `fifomem` | 2 | 0 | 1 |
| `fifo_reset` | 3 | 8 | 0 |
| `pulse_sync` | 4 | 4 | 0 |
| `tick_gen` | 5 | 5 | 0 |
| `crc` | 21 | 32 | 0 |
| `rx_trigger` | 27 | 11 | 0 |
| `addr_filter` | 29 | 7 | 0 |
| `bytes_to_word` | 32 | 91 | 0 |
| `mm_to_stream` | 41 | 43 | 0 |
| `word_to_bytes` | 57 | 46 | 0 |
| `rmii_rx` | 82 | 83 | 0 |
| `frame_fifo` (transmit) | 91 | 110 | 1 |
| `rmii_tx` | 108 | 61 | 0 |
| `frame_fifo` (receive) | 133 | 131 | 1 |
| `eth_mac_regs` | 165 | 125 | 0 |
| `rmii_phy_if` | 193 | 149 | 0 |
| `eth_mac` | 723 | 855 | 2 |

Each submodule is synthesized with the parameter values of its `eth_mac` instance. For an ASIC, defining `ETH_MAC_SRAM` replaces the 2 FIFO memories with a compiled 512 x 33 macro named `sram_512x33_2p`, which has 1 write port and 1 read port on separate clocks.

### Timing constraints

A bus that crosses between REF_CLK and HCLK needs a maximum delay of one source clock period, 20 ns from REF_CLK, on the path into the first flip-flop of its synchronizer. The skew between the bits of a Gray pointer must stay within the same limit.

The four event toggles cross as single bits, 26 or more REF_CLK periods apart. No event is lost while one HCLK period plus the path delay stays below that time, which at the slowest HCLK of 2.3 MHz leaves 4 REF_CLK periods for the path. The testbench runs with that delay when `+late_events=1` is given.

The path into `u_tx_idle_sync` has its own bound. Its delay may exceed the delay of the transmit read pointer into `frame_fifo` by at most one HCLK period plus one REF_CLK period, 30 ns with a 100 MHz HCLK. A maximum delay of the shorter clock period, 10 ns at that frequency, meets the bound for any pointer delay. Beyond the bound, TX_IDLE can read 1 while a frame is still being sent. The `late` task of `eth_mac_clocks` delays the path past the bound and must fail.

### Unused transmitter state

The state register of `rmii_tx` has 3 bits and 7 states. Only an upset, such as a particle strike, can put it in the eighth encoding, and it then stays there until a software or pin reset. Returning to the gap state instead could send the rest of an interrupted frame as a new frame with a valid checksum, which the far end would accept. While the transmitter holds, TX_IDLE reads 0 past the time limit in [docs/registers.md](docs/registers.md), and software then sets the reset bit.

## Building and running

```
make MOD=eth_mac                   # run a module's testbench
make MOD=eth_mac SEED=2            # run with another random seed
make MOD=eth_mac SRAM=1            # run with a model of the compiled memory macro
make wave MOD=eth_mac              # run the testbench and open the waveform in Surfer
make formal MOD=rx_trigger         # run the module's SymbiYosys proofs
make formal wave MOD=rx_trigger    # run the proofs and open the waveform if one fails
make trace MOD=rx_trigger          # print a formal counterexample as text
make mutate MOD=rx_trigger         # run the testbench and proofs on 100 mutations
make peer                          # run the MAC against cocotbext-eth and LiteEth
```

### Tool versions

Icarus Verilog 14.0, Yosys 0.67, SymbiYosys 0.67, MCY, ABC, rIC3, Yices 2, Z3, Bitwuzla, BtorMC, Python 3, and Surfer 0.7.0.
