import os
import random
import re
import zlib

SEED = int(os.environ.get("SEED", 1))
NUM_RANDOM = 8
TB = "tb/rmii_phy_if_tb.sv"
PREAMBLE_BYTES = 7
PAD_TO_BYTES = 60
MIN_FRAME_BYTES = 64
MAX_FRAME_BYTES = 1518
MAX_TAGGED_FRAME_BYTES = 1522
HEADER_PAIRS = 4 * (PREAMBLE_BYTES + 1)
CRC_BYTES = 4
START_BYTE = 0xD5
PREAMBLE_BYTE = 0x55
TAG = bytes([0x81, 0x00])
FAST, SLOW = 1, 10
WIRE, LOOP = 0, 1
FIXED = ("Segments", "TxFrames")


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def random_data(rng, n, tagged=False):
    while True:
        data = bytes(rng.randrange(256) for _ in range(n))
        if tagged:
            return data[:12] + TAG + data[14:]
        if data[12:14] != TAG:
            return data


def checksum(body, invert=False):
    fcs = zlib.crc32(body) ^ (0xFFFFFFFF if invert else 0)
    return fcs.to_bytes(CRC_BYTES, "little")


def pairs(data):
    return [b >> s & 3 for b in data for s in (0, 2, 4, 6)]


def flipped(wire, pair):
    wire = bytearray(wire)
    wire[pair // 4] ^= 1 << (2 * (pair % 4))
    return bytes(wire)


def sent(data, stall, pad_to=PAD_TO_BYTES):
    body = data[:stall] if stall else data
    body += bytes(max(0, pad_to - len(body)))
    return body + checksum(body, bool(stall))


def received(wire, min_frame=MIN_FRAME_BYTES, max_frame=MAX_FRAME_BYTES,
             max_tagged=MAX_TAGGED_FRAME_BYTES):
    body = wire[:-CRC_BYTES]
    limit = max_tagged if body[12:14] == TAG else max_frame
    bad = not min_frame <= len(wire) <= limit or checksum(body) != wire[-CRC_BYTES:]
    last = len(body) - 1
    return [(b, i == last, bad and i == last) for i, b in enumerate(body)]


def expected(data, stall, flip):
    wire = sent(data, stall)
    return received(flipped(wire, flip - HEADER_PAIRS) if flip else wire)


class Config:
    def __init__(self, tb, prefix):
        self.settle_clks = tb_param(tb, "SettleClks")
        self.stall_ticks = tb_param(tb, "StallTicks")
        self.gap_pairs = 4 * tb_param(tb, prefix + "GapBytes")
        self.preamble = tb_param(tb, prefix + "PreambleBytes")
        self.pad_to = tb_param(tb, prefix + "PadToBytes")
        self.min_frame = tb_param(tb, prefix + "MinFrameBytes")
        self.max_frame = tb_param(tb, prefix + "MaxFrameBytes")
        self.max_tagged = tb_param(tb, prefix + "MaxTaggedFrameBytes")

    def line(self, wire):
        return pairs(bytes([PREAMBLE_BYTE] * self.preamble + [START_BYTE]) + wire)

    def sent(self, data, stall):
        return sent(data, stall, self.pad_to)

    def received(self, wire):
        return received(wire, self.min_frame, self.max_frame, self.max_tagged)

    def least_tx_clks(self, div, tx):
        lines = sum(len(self.line(self.sent(data, stall))) for _, data, stall in tx)
        return div * (lines + self.gap_pairs * (len(tx) - 1))

    def most_tx_clks(self, div, tx):
        waits = sum(idle + div * self.gap_pairs + div * self.stall_ticks * bool(stall)
                    for idle, _, stall in tx)
        return self.least_tx_clks(div, tx) + waits

    def rx_clks(self, div, rx):
        return sum(idle + div * (len(self.line(wire)) + self.gap_pairs) for idle, wire in rx)

    def segment_clks(self, div, tx, rx):
        return max(self.least_tx_clks(div, tx), self.rx_clks(div, rx)) + 2 * self.settle_clks


def tx_plan(rng, sizes, stall, num_random, max_random):
    plan = [(n, 0) for n in sizes] + [stall]
    plan += [(rng.randint(1, max_random), 0) for _ in range(num_random)]
    return [(rng.randint(0, 50), random_data(rng, n), s) for n, s in plan]


def rx_plan(rng, cfg, sizes, flips, tagged, num_random, max_random):
    frames = []
    for n in sizes:
        body = random_data(rng, n)
        frames.append(body + checksum(body))
    for n in tagged:
        body = random_data(rng, n, tagged=True)
        frames.append(body + checksum(body))
    for n, pair in flips:
        body = random_data(rng, n)
        frames.append(flipped(body + checksum(body), pair))
    for _ in range(num_random):
        body = random_data(rng, rng.randint(cfg.min_frame - CRC_BYTES, max_random))
        frames.append(body + checksum(body))
    rng.shuffle(frames)
    return [(rng.randint(0, 50), wire) for wire in frames]


def ignored_frames(rng, cfg, clks, div):
    frames = []
    while cfg.rx_clks(div, frames) < clks:
        body = random_data(rng, rng.randint(cfg.min_frame, cfg.max_frame) - CRC_BYTES)
        frames.append((rng.randint(0, 50), body + checksum(body)))
    return frames


def std_segments(rng, cfg):
    sizes = (1, 59, 60, 61, 1514, 1515)
    data_pairs = 4 * 100
    flips = [(100, k) for k in (0, data_pairs // 2, data_pairs - 1, data_pairs, data_pairs + 5,
                                data_pairs + 10, data_pairs + 15)]

    def tx(num_random):
        return tx_plan(rng, sizes, (100, 40), num_random, 1514)

    def rx(extra=()):
        return rx_plan(rng, cfg, sizes[1:] + extra, flips, (1518, 1519), NUM_RANDOM // 2, 1514)

    def short(loop):
        plan = tx_plan(rng, (60, 64), (100, 40), 1, 100)
        return plan, rx_plan(rng, cfg, (60, 64), flips[:1], (), 1, 100)

    # One length per count bit
    segments = [(FAST, WIRE, tx(NUM_RANDOM), rx((140, 300, 540, 1050))),
                (SLOW, WIRE, tx(NUM_RANDOM // 2), rx())]
    for div, loop in ((FAST, LOOP), (SLOW, LOOP), (FAST, WIRE), (SLOW, LOOP), (SLOW, WIRE),
                      (SLOW, LOOP), (FAST, LOOP), (FAST, WIRE)):
        segments.append((div, loop, *short(loop)))
    for div in (FAST, SLOW):
        segments.append((div, LOOP, tx(2), short(LOOP)[1]))
    return segments


def small_segments(rng, cfg):
    segments = []
    for div, loop in ((FAST, WIRE), (SLOW, WIRE), (FAST, LOOP), (SLOW, LOOP), (FAST, WIRE),
                      (SLOW, LOOP), (SLOW, WIRE), (SLOW, LOOP), (FAST, LOOP), (FAST, WIRE)):
        tx = tx_plan(rng, (1, 2, 3, 4, 5), (3, 1), 8, 5)
        flips = [(3, rng.randrange(28)) for _ in range(3)]
        segments.append((div, loop, tx, rx_plan(rng, cfg, (2, 3, 4, 5), flips, (), 8, 4)))
    return segments


def write(name, lines):
    with open(name, "w") as f:
        f.writelines(x + "\n" for x in lines)


def generate(tb, prefix, stem, make_segments):
    cfg = Config(tb, prefix)
    segments, tx_frames, tx_data, tx_pins = [], [], [], []
    rx_frames, rx_pins, outs = [], [], []
    rng, clks = random.Random(SEED), 0
    for div, loop, tx, rx in make_segments(rng, cfg):
        # Line busy through loopback
        if loop:
            rx += ignored_frames(rng, cfg, cfg.most_tx_clks(div, tx) - cfg.rx_clks(div, rx), div)
        clks += cfg.segment_clks(div, tx, rx)
        for idle, data, stall in tx:
            wire = cfg.sent(data, stall)
            line = cfg.line(wire)
            tx_frames.append(f"{idle:04x}{len(data):04x}{stall:04x}{len(line):04x}")
            tx_data += data
            tx_pins += line
            if loop:
                outs += cfg.received(wire)
        for idle, wire in rx:
            line = cfg.line(wire)
            rx_frames.append(f"{idle:04x}{len(line):04x}")
            rx_pins += line
            if not loop:
                outs += cfg.received(wire)
        segments.append(f"{loop:02x}{div:02x}{len(tx):04x}{len(rx):04x}{len(outs):08x}")

    write(f"tb/{stem}_segments.hex", segments)
    write(f"tb/{stem}_tx_frames.hex", tx_frames)
    write(f"tb/{stem}_tx_data.hex", [f"{b:02x}" for b in tx_data])
    write(f"tb/{stem}_tx_pins.hex", [f"{p:x}" for p in tx_pins])
    write(f"tb/{stem}_rx_frames.hex", rx_frames)
    write(f"tb/{stem}_rx_pins.hex", [f"{p:x}" for p in rx_pins])
    write(f"tb/{stem}_expect.hex", [f"{bad << 1 | last:x}{b:02x}" for b, last, bad in outs])
    sizes = (("Segments", segments), ("TxFrames", tx_frames), ("TxBytes", tx_data),
             ("TxPins", tx_pins), ("RxFrames", rx_frames), ("RxPins", rx_pins), ("Out", outs))
    return [(prefix, name, len(items)) for name, items in sizes] + [(prefix, "Clks", clks)]


def main():
    tb = open(TB).read()
    sizes = generate(tb, "", "rmii_phy_if_std", std_segments)
    sizes += generate(tb, "Small", "rmii_phy_if_small", small_segments)

    with open("tb/rmii_phy_if_counts.hex", "w") as count_file:
        count_file.writelines(f"{n:08x}\n" for n in (SEED, *(value for *_, value in sizes)))
    for prefix, name, value in sizes:
        if name in FIXED and tb_param(tb, f"{prefix}Num{name}") != value:
            raise SystemExit(f"set {prefix}Num{name} = {value} in {TB}")
        if name not in (*FIXED, "Clks") and tb_param(tb, f"{prefix}Max{name}") < value:
            raise SystemExit(f"set {prefix}Max{name} to at least {value} in {TB}")

    print(f"seed {SEED}, " + ", ".join(f"{prefix}{name} {value}" for prefix, name, value in sizes))


if __name__ == "__main__":
    main()
