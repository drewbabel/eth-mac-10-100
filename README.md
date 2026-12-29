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

![Ethernet MAC block diagram](docs/eth_mac_block.svg)

## Verification

Every module is verified by a self-checking testbench. SymbiYosys proofs also cover all modules except `crc`, `fifomem`, `synchronizer`, `tick_gen`, and the top-level `eth_mac`. In mutation testing with mcy, the testbenches and proofs detect every generated mutation that changes specified behavior.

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
| `rmii_rx` | 83 | 82 | 0 |
| `frame_fifo` (transmit) | 91 | 110 | 1 |
| `rmii_tx` | 108 | 61 | 0 |
| `frame_fifo` (receive) | 133 | 131 | 1 |
| `eth_mac_regs` | 145 | 124 | 0 |
| `rmii_phy_if` | 191 | 148 | 0 |
| `eth_mac` | 731 | 853 | 2 |

Each submodule is synthesized with the parameter values of its `eth_mac` instance.

## Building and running

```
make MOD=eth_mac                   # run a module's testbench
make wave MOD=eth_mac              # run the testbench and open the waveform in Surfer
make formal MOD=rx_trigger         # run the module's SymbiYosys proofs
make formal wave MOD=rx_trigger    # run the proofs and open the waveform if one fails
make trace MOD=rx_trigger          # print a formal counterexample as text
make mutate MOD=rx_trigger         # run the testbench and proofs on 100 mutations
```

### Tool versions

Icarus Verilog 14.0, Yosys 0.67, SymbiYosys 0.67, MCY, ABC, rIC3, Yices 2, Z3, Bitwuzla, Python 3, and Surfer 0.7.0.
