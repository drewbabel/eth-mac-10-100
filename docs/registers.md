# Registers

Every register is 32 bits wide. TX_LEN, TX_DATA, STATION_LOW, and STATION_HIGH accept only writes with all 4 byte strobes set. CTRL, CLEAR, and RX_SKIP need byte strobe 0.

| Offset | Register | Access | Contents |
|--------|----------|--------|----------|
| 0x00 | CTRL | Read and write | Bit 0 SPEED_100, bit 1 LOOPBACK, bit 2 RX_EN, bit 3 RX_TRIGGER_EN, bit 4 ALL_MULTICAST, bit 5 PROMISCUOUS, bit 6 RESET |
| 0x04 | STATUS | Read | Bit 0 TX_FITS, bit 1 RX_VALID, bit 2 TX_IDLE, bit 3 RX_SKIPPING |
| 0x08 | FLAGS | Read | Bit 0 TX_ERR, bit 1 TX_OVF, bit 2 RX_DONE, bit 3 TX_DONE, bit 4 RX_FULL, bit 5 RX_BAD |
| 0x10 | CLEAR | Write | A 1 clears the flag in the same bit position. |
| 0x14 | TX_LEN | Write | Length in bytes of the next frame to transmit, without the frame check sequence |
| 0x18 | TX_DATA | Write | Frame data with the first byte in bits 7:0 |
| 0x1C | RX_DATA | Read | Received length in bytes without the frame check sequence, then the frame data |
| 0x20 | RX_SKIP | Write | A write discards the rest of the frame that software is reading. |
| 0x24 | RX_FULL_COUNT | Read | Frames discarded because the FIFO was full |
| 0x28 | RX_BAD_COUNT | Read | Frames discarded as invalid |
| 0x2C | STATION_LOW | Read and write | Bytes 0 to 3 of the MAC address |
| 0x30 | STATION_HIGH | Read and write | Bytes 4 and 5 of the MAC address |

## Startup

1. Hold `rst_n` and `hrst_n` low at power-up until both clocks run. HCLK must run at 2.3 MHz or faster for every flag to reach software.
2. Route the RMII pins to the MAC only after REF_CLK runs, because TX_EN is undefined until the first REF_CLK edge.
3. Write the CTRL settings with RESET set, then the station address.
4. Write CTRL again with RESET at 0.
5. Wait until TX_FITS reads 1 before the first TX_LEN write. An earlier write is lost with no flag.

While RESET is 1, STATUS and RX_DATA read 0. Writes to TX_LEN, TX_DATA, and RX_SKIP have no effect. The control settings, station address, flags, and counters keep their values. A received frame already in progress when RESET returns to 0 is discarded.

SPEED_100, LOOPBACK, ALL_MULTICAST, PROMISCUOUS, and the station address may change only while RESET is 1. The write that sets or clears RESET may carry new values of the 4 control bits. RX_EN and RX_TRIGGER_EN may change at any time. RX_EN takes effect at the next frame boundary.

## Transmit

TX_FITS reads 1 when the FIFO has room for the longest frame. Software writes TX_LEN once, then writes TX_DATA once for every 4 bytes, rounded up. The MAC pads short frames to 64 bytes and appends the frame check sequence. TX_LEN accepts 1 to 1518 bytes. The Ethernet limit is 1514 bytes for an untagged frame and 1518 bytes for a frame with a VLAN tag, and the MAC does not check the tag.

- TX_ERR reports a TX_LEN of 0 or above 1518, a TX_DATA write with no frame open, or a TX_LEN write before the last frame is complete. The incomplete frame is discarded.
- TX_OVF reports a write to a full FIFO. The frame is discarded.
- TX_IDLE reads 1 after every written frame has left the pins. TX_DONE can follow TX_IDLE by up to 2 HCLK cycles.

A full FIFO of the shortest frames takes 18 ms to transmit at 10 Mb/s and 1.8 ms at 100 Mb/s. If TX_IDLE still reads 0 after 20 ms at 10 Mb/s or 2 ms at 100 Mb/s with no new writes, the transmitter has stopped and needs a software reset. The same reset recovers from a REF_CLK that stopped during a frame.

## Receive

RX_VALID reads 1 while a frame is waiting. Software reads the length from RX_DATA, then reads RX_DATA once for every 4 bytes, rounded up.

- RX_SKIP works only after the length has been read. RX_SKIPPING reads 1 and RX_VALID reads 0 while the FIFO discards the frame. The FIFO is empty only when both bits read 0, so software waits for RX_SKIPPING to read 0 before trusting RX_VALID.
- RX_DONE reports that a frame arrived. The flag can be set when no frame is waiting, so software reads RX_VALID before RX_DATA.
- RX_BAD and RX_BAD_COUNT report frames under 64 bytes, frames over 1518 bytes, and frames with a frame check sequence error. The limit is 1522 bytes for a frame with an 0x8100 tag. Fragments of 4 bytes or fewer are not counted.
- The length field inside the frame is not compared to the number of bytes received.

## Flags

A flag stays 1 until software clears the flag through CLEAR. An event in the same cycle as the clear leaves the flag at 1. The counters return to 0 only on `hrst_n` and wrap after 32 bits.

## DMA

`rx_trigger` pulses once for the length word and once for every data word. Requests are never repeated.

1. Arm the DMA channel, then set RX_TRIGGER_EN.
2. To stop, disarm the channel and set RESET. Wait at least 3 HCLK cycles before arming the channel again.

The processor must not read RX_DATA or write RX_SKIP while an armed channel reads the same frame. One pulse can still arrive in the cycle after RX_TRIGGER_EN is cleared.
