import os
import random
import re
import zlib

SEED = int(os.environ.get("SEED", 1))
NUM_RANDOM = 12
NUM_LIMIT = 8
TB = "tb/rmii_rx_tb.sv"
POLY = 0x04C11DB7
MASK = 0xFFFFFFFF
RESIDUE = 0xC704DD7B
TAG = (0x81, 0x00)
TYPE_BYTE = 12
HOLD_BYTES = 5
IRREGULAR = 0
ONE_CLOCK = 128
SFD = (1, 1, 1, 3)
SFD_AT = 2 + 4 * 7
TAIL_BYTES = 24
SPEED_GAP = 12
RX_GAP = 23  # Pairs
QUIET_CLKS = 45  # After bench reset

# Rule numbers of rmii_checker
IDLE_ZERO, PAIR_HELD, FIRST_PAIR, PREAMBLE, FALSE_CARRIER, NIBBLE_END, TOGGLE, GAP = range(1, 9)
NOT_FRAMED = {FIRST_PAIR, PREAMBLE, FALSE_CARRIER, NIBBLE_END, TOGGLE}


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def crc_reg(bits):
    reg = MASK
    for bit in bits:
        top = reg >> 31
        reg = (reg << 1) & MASK
        if top ^ bit:
            reg ^= POLY
    return reg


def byte_bits(data):
    return [(b >> i) & 1 for b in data for i in range(8)]


def fcs_bits(bits):
    sent = crc_reg(bits) ^ MASK
    return [(sent >> (31 - k)) & 1 for k in range(32)]


def fcs_flips(remainder):
    basis = {}
    for k in range(32):
        reg = POLY
        for _ in range(31 - k):
            reg = (reg << 1 ^ (POLY if reg >> 31 else 0)) & MASK
        flips = 1 << k
        while reg and reg.bit_length() in basis:
            have = basis[reg.bit_length()]
            reg, flips = reg ^ have[0], flips ^ have[1]
        basis[reg.bit_length()] = (reg, flips)
    flips = 0
    while remainder:
        have = basis[remainder.bit_length()]
        remainder, flips = remainder ^ have[0], flips ^ have[1]
    return [k for k in range(32) if flips >> k & 1]


def has_sfd(dibits):
    return any(tuple(dibits[i : i + 4]) == SFD for i in range(len(dibits)))


def quiet_dibits(rng, n):
    dibits = []
    while len(dibits) < n:
        dibits.append(rng.randrange(4))
        if has_sfd(dibits[-4:]):
            dibits.pop()
    return dibits


# Rules broken on purpose
def broken_rules(kw):
    rules = set()
    if kw.get("junk") or "sfd" in kw:
        rules |= NOT_FRAMED
    if any(kw.get("idle", ())):
        rules.add(IDLE_ZERO)
    if kw.get("dribble") or kw.get("tail") or kw.get("nibble_inside") or kw.get("nibble_after"):
        rules.add(NIBBLE_END)
    if kw.get("rst_at"):
        rules |= {NIBBLE_END, PAIR_HELD}
    return rules


def low_pairs(pins, order):
    count = 0
    for crs, dibit in pins[::order]:
        if crs and (dibit or order < 0):
            break
        count += 1
    return count


# Idle pins end inside next frame
def add_idle_rules(frames):
    gap, dibit = RX_GAP, 0
    for f in frames:
        if gap + low_pairs(f["pins"], 1) < RX_GAP:
            f["broken"].add(GAP)
        if dibit:
            f["broken"].add(IDLE_ZERO)
        if f["rst_at"] and not f["rst_len"]:
            gap, dibit = QUIET_CLKS // max(f["div"], 1), 0
        else:
            gap, dibit = low_pairs(f["pins"], -1), f["pins"][-1][1]


def make_frame(rng, n, div, **kw):
    data = bytearray(rng.randrange(256) for _ in range(n))
    if kw.get("low_pairs"):
        data = bytearray(b | 0x11 for b in data)
    if kw.get("tag") and n > TYPE_BYTE + 1:
        at = TYPE_BYTE + kw.get("tag_shift", 0)
        data[at], data[at + 1] = TAG
        if "tag_flip" in kw:
            data[at + kw["tag_flip"] // 8] ^= 1 << kw["tag_flip"] % 8
    for at in kw.get("sfd_bytes", ()):
        data[at] = 0xD5
    if "tag_at" in kw:
        at, tries = kw["tag_at"], 0
        data[at : at + 2] = TAG[: max(0, n - at)]
        free = min(at, 3)
        while (data + zlib.crc32(data).to_bytes(4, "little"))[at : at + 2] != bytes(TAG):
            tries += 1
            data[:free] = tries.to_bytes(free, "little")
    while "last" in kw and zlib.crc32(data) >> 24 != kw["last"]:
        data[0] = rng.randrange(256)
        data[1] = rng.randrange(256)
    bits = byte_bits(data)
    if kw.get("nibble_inside"):
        bits += [rng.randrange(2) for _ in range(4)]
    if not kw.get("raw"):
        bits += fcs_bits(bits)
    for k in fcs_flips(kw.get("remainder", 0)):
        bits[k - 32] ^= 1
    if kw.get("nibble_after"):
        bits += [rng.randrange(2) for _ in range(4)]
    bits += [rng.randrange(2) for _ in range(2 * kw.get("dribble", 0))]
    for d in kw.get("tail", ()):
        bits += [d & 1, d >> 1]
    if kw.get("corrupt"):
        bits[rng.randrange(len(bits))] ^= 1

    pins = [(1, 0)] * kw.get("lead", 2)
    assert not has_sfd(kw.get("junk", ()))
    pins += [(1, d) for d in kw.get("junk", ())]
    pins += [(1, 1)] * (4 * kw.get("preamble", 7))
    if kw.get("no_body"):
        bits = []
    else:
        pins += [(1, d) for d in kw.get("sfd", SFD)]
    dibits = [bits[i] | bits[i + 1] << 1 for i in range(0, len(bits), 2)]
    toggles = kw.get("toggles", 0)
    for i, d in enumerate(dibits):
        in_toggle = toggles and i // 2 >= len(dibits) // 2 - toggles
        pins.append((0 if in_toggle and i % 2 == 0 else 1, d))
    pins += [(0, d) for d in kw.get("idle", [0] * kw.get("gap", 24))]

    return {
        "div": div,
        "phase": rng.randrange(max(div, 1)),
        "pins": pins,
        "bits": bits,
        "rst_at": kw.get("rst_at", 0),
        "rst_len": 0,
        "broken": broken_rules(kw),
    }


def reset_frame(rng, n, div, rst_at, rst_len, **kw):
    frame = make_frame(rng, n, div, **kw)
    frame["bits"] = []
    if rst_len == ONE_CLOCK:  # Reset stretches a pair
        frame["broken"] |= NOT_FRAMED | {GAP, IDLE_ZERO}
    return {**frame, "rst_at": rst_at, "rst_len": rst_len}


def expected(frame, min_bytes, max_bytes, max_tagged):
    bits = frame["bits"]
    full = len(bits) // 8
    if (frame["rst_at"] and not frame["rst_len"]) or full < HOLD_BYTES:
        return []
    got = [sum(bits[8 * j + i] << i for i in range(8)) for j in range(full)]
    tagged = full > TYPE_BYTE + 1 and tuple(got[TYPE_BYTE : TYPE_BYTE + 2]) == TAG
    limit = max_tagged if tagged else max_bytes
    bad = (
        crc_reg(bits[: 8 * full]) != RESIDUE
        or full < min_bytes
        or full > limit
    )
    out = got[: full - 4]
    return [
        (b, j == len(out) - 1, bad and j == len(out) - 1)
        for j, b in enumerate(out)
    ]


def make_frames(rng):
    frames = []
    for div in (1, 10):
        plan = [(n - 4, {}) for n in (19, 20, 21, 63, 64, 65, 200, 201, 1518, 1519)]
        plan += [(n - 4, {"tag": True}) for n in (204, 205, 1522, 1523)]
        plan += [
            (1, {}),
            *((60, {"preamble": k}) for k in range(8, 13)),
            *((60, {"lead": k}) for k in range(7)),
            (60, {"preamble": 1, "lead": 0}),
            (60, {"preamble": 0}),
            (60, {"no_body": True}),
            (60, {"preamble": 0, "lead": 6, "no_body": True}),
            (60, {"toggles": 1}),
            (60, {"toggles": 3}),
            (60, {"corrupt": True}),
            (60, {"nibble_after": True}),
            (60, {"nibble_inside": True}),
            (60, {"nibble_inside": True, "toggles": 2}),
            (60, {"gap": 2}),
            (60, {"gap": 2}),
            (60, {}),
            (100, {"rst_at": 300}),
            (60, {}),
        ]
        for _ in range(NUM_RANDOM):
            n = rng.randint(1, 1530)
            kw = {
                "preamble": rng.randint(0, 9),
                "lead": rng.randint(0, 4),
                "toggles": rng.randint(0, 3),
                "gap": rng.randint(2, 40),
                "corrupt": rng.random() < 0.3,
            }
            plan.append((n, kw))
        frames += [make_frame(rng, n, div, **kw) for n, kw in plan]

        # Speed changes while idle
        pins = frames[-1]["pins"]
        while any(crs for crs, _ in pins[-SPEED_GAP:]):
            pins.append((0, 0))
    return frames


def edge_lengths(lo, hi, tagged):
    if hi <= TYPE_BYTE:
        return list(range(41))
    counter = 1 << (tagged + 1).bit_length()
    lengths = {*range(23), counter + lo, counter + hi}
    for limit in (lo - 1, lo, hi, hi + 1, tagged, tagged + 1):
        lengths |= {limit} | {limit ^ 1 << k for k in range(counter.bit_length() - 1)}
    return sorted(lengths)


def make_edge_frames(rng, lo, hi, tagged):
    small = hi <= TYPE_BYTE
    frames = []

    def add(n, div=1, **kw):
        if frames and frames[-1]["div"] != div:
            frames[-1]["pins"] += [(0, 0)] * 24
        toggles = 0 if kw.get("dribble", 0) % 2 else rng.randint(0, 4)
        idle = [rng.randrange(4) for _ in range(rng.randint(2, 12))]
        kw = {"toggles": toggles, **({} if "gap" in kw else {"idle": idle}), **kw}
        if n < 4:
            frames.append(make_frame(rng, n, div, raw=True, **kw))
        else:
            frames.append(make_frame(rng, n - 4, div, **kw))

    # Every length limit
    for n in edge_lengths(lo, hi, tagged):
        for tag in (False, True) if n > hi else (rng.random() < 0.5,):
            add(n, tag=tag, dribble=rng.randint(0, 3))
    for n in range(HOLD_BYTES, 23 if small else 0):
        add(20, tag=True)
        add(n)
    if small:
        add(TYPE_BYTE + 4, tag_at=TYPE_BYTE)
        for at in range(tagged - 1):
            add(tagged, tag_at=at)
        add(20, 10, tag=True)
        add(tagged)
    for n in range(8):
        for dribble in range(4):
            add(n, dribble=dribble)

    # Wrong checksum remainder
    for div, dribbles in ((1, range(4)), (IRREGULAR, (0, 3))):
        for dribble in dribbles:
            for k in range(32) if div else rng.sample(range(32), 4):
                add(lo, div, remainder=1 << k, dribble=dribble)
                if k % 8 == 0:
                    add(lo, div, dribble=dribble)

    # Wrong tag bytes
    for k in range(0 if small else 16):
        add(tagged, tag=True, tag_flip=k)
    for shift in () if small else (-1, 1):
        add(tagged, tag=True, tag_shift=shift)

    # Wrong start byte
    for k in range(8):
        junk = list(SFD)
        junk[k // 2] ^= 1 << k % 2
        junk = [1] * 8 + [0] + junk
        add(lo, junk=junk)
        add(8, junk=junk + [0] + quiet_dibits(rng, 40), preamble=0, no_body=True)
    for n in (1, 7, 60):
        add(0, junk=[2] * n, preamble=0, no_body=True)
        add(0, junk=quiet_dibits(rng, 4 * n), preamble=0, no_body=True)
        add(lo, junk=quiet_dibits(rng, 4 * n))

    # Idle data ignored
    for div in (1, 3, IRREGULAR):
        for n in (lo, hi, 5, 0, lo) if div == 1 else (lo, 0):
            add(n, div, idle=quiet_dibits(rng, 20) + [0, *SFD], dribble=3)
            add(lo, div, lead=0)
        ends = [
            {"n": 0, "no_body": True, "preamble": 5},
            {"n": lo, "tail": (1, 1, 1), "toggles": 0},
            {"n": max(lo, 8), "last": 0x55, "toggles": 0},
            {"n": max(lo, 8), "last": 0x55, "toggles": 3},
        ]
        idles = [[0, 3], [*SFD, 0, 3], [3, 3], [1, 1, 1, 0, 0, 1], [0, 3, 0]]
        for k, end in enumerate(ends):
            for idle in idles if div == 1 else idles[k % 2 :: 4]:
                add(div=div, idle=idle, **end)
                add(lo, div, lead=rng.randint(1, 3), tag=rng.random() < 0.5)
                add(div=div, idle=idle, **end)
                junk = [1] * 31 + [2] + quiet_dibits(rng, 40)
                add(0, div, junk=junk, preamble=0, no_body=True)

    # Reset inside frame
    for div in (1, 3, IRREGULAR):
        add(lo, div, gap=24)
        n = max(lo, 24)
        end = 2 + 4 * 8 + 4 * n
        plan = [(5, 1), (12, 6), (35, 3), (57, 1), (78, 2), (99, 5)]
        plan += [(k, 1) for k in (*range(30, 42), *range(end, end + 8))]
        if div != 1:
            plan = plan[:12]
        if div == IRREGULAR:
            plan += [(k, ONE_CLOCK) for k in (34, 34, 34, 35, 60, 61)]
        for rst_at, rst_len in plan:
            frames.append(reset_frame(rng, n - 4, div, rst_at, rst_len, corrupt=rst_at >= end))
            add(lo, div, gap=24)

    # Irregular ticks
    for n in (lo, lo - 1, hi, hi + 1, tagged, tagged + 1)[: 6 if small else 2]:
        add(n, IRREGULAR, tag=n > hi, dribble=rng.randint(0, 3))
    for n in (hi, hi + 1) * (6 if small else 2):
        add(n, IRREGULAR)
    for k in range(12):
        add(lo, IRREGULAR, dribble=k % 3 + 1, remainder=k // 3 % 2)
    for _ in range(NUM_RANDOM):
        add(rng.randint(1, min(hi, 200)), IRREGULAR, corrupt=rng.random() < 0.3)
    add(lo, IRREGULAR, gap=24)
    return frames


def make_start_frames(rng, lo):
    frames = []
    for div in (1, 3, IRREGULAR):
        # Idle before start byte
        for idle in range(4):
            for size in range(1, 5):
                for lead in (0, 1):
                    frames.append(make_frame(rng, lo - 4, div, idle=[0, idle]))
                    kw = {"preamble": 0, "lead": lead, "sfd": SFD[-size:]}
                    frame = make_frame(rng, 6, div, **kw)
                    if size < 4:
                        while has_sfd([d for _, d in frame["pins"]]):
                            frame = make_frame(rng, 6, div, **kw)
                        frame["bits"] = []
                    frames.append(frame)

        # Reset near start byte
        for rst_at in range(SFD_AT - 6, SFD_AT + 14):
            for rst_len in (1, rng.randint(2, 6)):
                frames.append(reset_frame(rng, 8, div, rst_at, rst_len))
                frames.append(make_frame(rng, lo - 4, div))
    return frames


def make_tail_frames(rng, lo):
    n = max(lo, TAIL_BYTES)
    frames = []
    for div in (1, 3, 10, IRREGULAR):
        for toggles in (0, 2 * n):
            for sfd_at in (4, 9, n - 10):
                # Start byte after reset
                for rst_at in range(SFD_AT + 4 * sfd_at - 8, SFD_AT + 4 * sfd_at + 4):
                    kw = {"toggles": toggles, "sfd_bytes": (sfd_at, sfd_at + 1)}
                    rst_len = rng.choice((1, 2, 3, ONE_CLOCK))
                    frame = reset_frame(rng, n - 4, div, rst_at, rst_len, **kw)
                    if rst_at % 2:
                        dip = rst_at + rst_len % ONE_CLOCK
                        frame["pins"][dip] = (0, frame["pins"][dip][1])
                        frame["broken"] |= NOT_FRAMED | {GAP, IDLE_ZERO}
                    frames.append(frame)
                    frames.append(make_frame(rng, lo - 4, div))
    return frames


def make_limit_frames(rng, hi):
    return [make_frame(rng, n - 4, IRREGULAR) for n in (hi, hi + 1) * NUM_LIMIT]


def make_toggle_frames(rng, lo):
    kw = {"toggles": 2 * lo, "low_pairs": True}
    return [make_frame(rng, lo - 4, div, **kw) for div in (1, 10, IRREGULAR)]


def main():
    tb = open(TB).read()
    rng = random.Random(SEED)

    check = bytes(rng.randrange(256) for _ in range(60))
    body = check + zlib.crc32(check).to_bytes(4, "little")
    assert byte_bits(body) == byte_bits(check) + fcs_bits(byte_bits(check))
    assert crc_reg(byte_bits(body)) == RESIDUE

    shared = make_frames(rng)
    sizes = ()
    for prefix, suffix in (("", ""), ("Alt", "_alt"), ("Small", "_small"), ("Phy", "_phy")):
        limits = [
            tb_param(tb, f"{prefix}{name}")
            for name in ("MinFrameBytes", "MaxFrameBytes", "MaxTaggedFrameBytes")
        ]
        frames = make_edge_frames(rng, *limits)
        if limits[1] > TYPE_BYTE:
            frames = shared + frames
        late = random.Random(SEED)
        frames += make_start_frames(late, limits[0])
        frames += make_limit_frames(late, limits[1])
        frames += make_toggle_frames(random.Random(SEED), limits[0])
        frames += make_tail_frames(random.Random(SEED), limits[0])
        add_idle_rules(frames)
        outs = [o for f in frames for o in expected(f, *limits)]
        with (
            open(f"tb/rmii_rx_frames{suffix}.hex", "w") as frame_file,
            open(f"tb/rmii_rx_pins{suffix}.hex", "w") as pin_file,
            open(f"tb/rmii_rx_expect{suffix}.hex", "w") as expect_file,
        ):
            for f in frames:
                broken = sum(1 << rule for rule in f["broken"])
                fields = (broken, f["rst_len"], f["div"], f["phase"], len(f["pins"]), f["rst_at"])
                frame_file.write("{:04x}{:02x}{:02x}{:02x}{:04x}{:04x}\n".format(*fields))
                pin_file.writelines(f"{crs << 2 | d:x}\n" for crs, d in f["pins"])
            for b, last, bad in outs:
                expect_file.write(f"{bad << 1 | last:x}{b:02x}\n")
        sizes += (
            (f"{prefix}MaxFrames", len(frames)),
            (f"{prefix}MaxPins", sum(len(f["pins"]) for f in frames)),
            (f"{prefix}MaxOut", len(outs)),
        )

    with open("tb/rmii_rx_counts.hex", "w") as count_file:
        count_file.writelines(f"{n:08x}\n" for n in (SEED, *(value for _, value in sizes)))
    for name, value in sizes:
        if tb_param(tb, name) < value:
            raise SystemExit(f"set {name} to at least {value} in {TB}")

    print(f"seed {SEED}, " + ", ".join(f"{name} {value}" for name, value in sizes))


if __name__ == "__main__":
    main()
