import random
import re
import sys

sys.dont_write_bytecode = True

import packet_parser_ref as parser  # noqa: E402
from rmii_phy_if_ref import HEADER_PAIRS, PAD_TO_BYTES, expected, random_data  # noqa: E402

SEED = 1
CRC_BYTES = 4
NUM_RANDOM = 8
TB = "tb/eth_mac_tb.sv"


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def make_frames(rng):
    frames = []
    for div in (1, 10):
        plan = [(n, 0, 0) for n in (1, 59, 60, 61, 1514, 1515)]
        data_pairs = 4 * 100
        for k in (0, data_pairs // 2, data_pairs - 1, data_pairs + 5):
            plan.append((100, 0, HEADER_PAIRS + k))
        for _ in range(NUM_RANDOM):
            n = rng.randint(1, 1514)
            pairs = 4 * (max(n, PAD_TO_BYTES) + 4)
            flip = HEADER_PAIRS + rng.randrange(pairs) if rng.random() < 0.5 else 0
            plan.append((n, rng.randint(0, 50), flip))
        for n, idle, flip in plan:
            frames.append((div, idle, random_data(rng, n), flip))
    return frames


def make_packets(rng):
    packets = [parser.one_of(rng, kind) for kind in parser.KINDS if kind != "cut"]
    return packets + [parser.build(rng, payload) for payload in (18, 19, 20, 21, 1472)]


def packet_words(rng, data):
    fields = [data[26:30], data[30:34], data[34:38], data[38:40]]
    return [parser.is_udp(data) << 1 | parser.is_header_ok(data),
            *(int.from_bytes(field, "big") for field in fields), *send_words(rng, data)]


def send_words(rng, data):
    padded = data + bytes(rng.randrange(256) for _ in range(-len(data) % 4))
    return [len(data)] + [int.from_bytes(padded[i : i + 4], "little")
                          for i in range(0, len(padded), 4)]


def main():
    tb = open(TB).read()
    rng = random.Random(SEED)
    frames = make_frames(rng)

    num_words, line_clks = 0, 0
    with (
        open("tb/eth_mac_words.hex", "w") as word_file,
        open("tb/eth_mac_frames.hex", "w") as frame_file,
    ):
        for div, idle, data, flip in frames:
            words = send_words(rng, data)
            word_file.writelines(f"{w:08x}\n" for w in words)
            fields = (div, idle, len(data), flip, len(words))
            frame_file.write("{:02x}{:04x}{:04x}{:04x}{:04x}\n".format(*fields))
            num_words += len(words)
            line_clks += div * (HEADER_PAIRS + 4 * (max(len(data), PAD_TO_BYTES) + CRC_BYTES))

    sizes = (
        ("NumFrames", len(frames)),
        ("NumWords", num_words),
        ("NumLineClks", line_clks),
    )
    for prefix, suffix, flips in (("", "", False), ("Wire", "_wire", True)):
        outs = []
        for f in frames:
            frame = expected(f[2], 0, f[3] if flips else 0)
            if not frame[-1][2]:
                body = bytes(b for b, _, _ in frame)
                for i in range(0, len(body), 4):
                    chunk = body[i : i + 4]
                    last = i + 4 >= len(body)
                    outs.append((last << 3 | len(chunk), int.from_bytes(chunk, "little")))
        with open(f"tb/eth_mac_expect{suffix}.hex", "w") as expect_file:
            for flags, word in outs:
                expect_file.write(f"{flags:x}{word:08x}\n")
        sizes += ((f"{prefix}NumOut", len(outs)),)

    packets = [packet_words(rng, data) for data in make_packets(rng)]
    with open("tb/eth_mac_packets.hex", "w") as packet_file:
        packet_file.writelines(f"{word:08x}\n" for words in packets for word in words)
    sizes += (("NumPackets", len(packets)), ("NumPacketWords", sum(map(len, packets))))

    for name, value in sizes:
        if tb_param(tb, name) != value:
            raise SystemExit(f"set {name} = {value} in {TB}")

    print(", ".join(f"{name} {value}" for name, value in sizes))


if __name__ == "__main__":
    main()
