import os
import random
import re
import zlib

SEED = int(os.environ.get("SEED", 1))
NUM_SHORT = 120
MAX_SHORT = 80
IRREGULAR = 0  # Tick mode
NUM_RANDOM = {1: 12, 10: 3, IRREGULAR: 0}
LENGTHS = (1, 2, 3, 4, 29, 30, 31, 59, 60, 61, 1518)
TB = "tb/rmii_tx_tb.sv"


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def wire_pairs(payload, preamble, pad_to, bad):
    body = payload + bytes(max(0, pad_to - len(payload)))
    fcs = zlib.crc32(body) ^ (0xFFFFFFFF if bad else 0)
    wire = bytes([0x55] * preamble + [0xD5]) + body + fcs.to_bytes(4, "little")
    return [(b >> (2 * k)) & 3 for b in wire for k in range(4)]


def make_frame(rng, div, length, **options):
    data = bytes(rng.randrange(256) for _ in range(length))
    frame = {"idle": 0, "stall": 0, "stall_ticks": 0, "gaps": 0, "rst": 0.0}
    return {"div": div, "data": data, **frame, **options}


def make_short(rng):
    length = rng.randint(1, MAX_SHORT)
    options = {"idle": rng.choice((0, 0, rng.randint(1, 400))), "gaps": rng.randint(0, 3)}
    if length > 1 and rng.random() < 0.4:
        options["stall"] = rng.randint(1, length - 1)
        options["stall_ticks"] = rng.choice((4, rng.randint(5, 20), 500))
    if rng.random() < 0.4:
        options["rst"] = rng.uniform(0.01, 1.0)
    return make_frame(rng, rng.choice((IRREGULAR, IRREGULAR, 1, 3)), length, **options)


def make_frames(rng):
    frames = []
    for div in (1, 10, IRREGULAR):
        frames += [make_frame(rng, div, n) for n in LENGTHS]
        for n, stall in ((40, 10), (6, 3), (100, 70), (400, 10)):
            frames.append(make_frame(rng, div, n, stall=stall, stall_ticks=4))
            frames.append(make_frame(rng, div, 60))
        frames.append(make_frame(rng, div, 100, rst=0.5))
        for _ in range(NUM_RANDOM[div]):
            frames.append(make_frame(rng, div, rng.randint(1, 1518), idle=rng.randint(0, 50)))
    return frames + [make_short(rng) for _ in range(NUM_SHORT)]


def write_config(frames, preamble, pad_to, gap, suffix):
    num_pairs, sent_pairs = 0, 0
    with (
        open(f"tb/rmii_tx_frames{suffix}.hex", "w") as frame_file,
        open(f"tb/rmii_tx_expect{suffix}.hex", "w") as expect_file,
    ):
        for frame in frames:
            data, stall = frame["data"], frame["stall"]
            sent = data[:stall] if stall else data
            pairs = wire_pairs(sent, preamble, pad_to, bad=bool(stall))
            expect_file.writelines(f"{p:x}\n" for p in pairs)
            rst = int(frame["rst"] * (len(pairs) + 8 * gap)) + 1 if frame["rst"] else 0
            fields = (frame["div"], frame["gaps"], frame["idle"], len(data), stall)
            fields += (frame["stall_ticks"], rst, len(pairs))
            frame_file.write("{:02x}{:02x}{:04x}{:04x}{:04x}{:04x}{:04x}{:08x}\n".format(*fields))
            num_pairs += len(pairs)
            sent_pairs += 0 if rst else len(pairs)
    return num_pairs, sent_pairs


def main():
    tb = open(TB).read()
    frames = make_frames(random.Random(SEED))

    with open("tb/rmii_tx_data.hex", "w") as data_file:
        for frame in frames:
            data_file.writelines(f"{b:02x}\n" for b in frame["data"])

    if tb_param(tb, "NumFrames") != len(frames):
        raise SystemExit(f"set NumFrames = {len(frames)} in {TB}")
    sizes = (("MaxBytes", sum(len(frame["data"]) for frame in frames)),)
    for prefix, suffix in (("", ""), ("Alt", "_alt"), ("Small", "_small")):
        preamble = tb_param(tb, f"{prefix}PreambleBytes")
        pad_to = tb_param(tb, f"{prefix}PadToBytes")
        gap = tb_param(tb, f"{prefix}GapBytes")
        num_pairs, sent_pairs = write_config(frames, preamble, pad_to, gap, suffix)
        sizes += ((f"{prefix}MaxPairs", num_pairs), (f"{prefix}MaxPairs", sent_pairs))

    with open("tb/rmii_tx_counts.hex", "w") as count_file:
        count_file.writelines(f"{n:08x}\n" for n in (SEED, *(value for _, value in sizes)))
    for name, value in sizes:
        if tb_param(tb, name) < value:
            raise SystemExit(f"set {name} to at least {value} in {TB}")

    print(f"seed {SEED}, " + ", ".join(f"{name} {value}" for name, value in sizes))


if __name__ == "__main__":
    main()
