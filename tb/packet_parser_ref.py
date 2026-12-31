import csv
import itertools
import os
import random
import re
import struct

SEED = int(os.environ.get("SEED", 1))
NUM_RANDOM = 2000
MAX_LEN = 2047
MIN_FRAME = 60
ETH_BYTES = 14
IP_BYTES = 20
UDP_BYTES = 8
FIELD_BYTES = 40
HEADER_BYTES = 42
WORD_BYTES = 4
IPV4 = 0x0800
UDP = 17
RESERVED_FLAG = 0x8000
DONT_FRAGMENT = 0x4000
MORE_FRAGMENTS = 0x2000
FRAGMENT_BITS = 0x3FFF
KINDS = ("udp", "empty udp", "cut", "vlan", "type", "version", "short", "options", "sum",
         "protocol", "fragment", "ip len", "udp len")
CAPTURES = "tb/captures"
TB = "tb/packet_parser_tb.sv"


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def halves(data):
    return [int.from_bytes(data[i : i + 2], "big") for i in range(0, len(data), 2)]


def ones_sum(data):
    total = 0
    for half in halves(data):
        total += half
        if total > 0xFFFF:
            total -= 0xFFFF
    return total


def build(rng, payload=18, **changes):
    f = {
        "eth_type": IPV4, "version": 4, "ihl": 5, "options": b"", "flags": 0, "protocol": UDP,
        "udp_len": UDP_BYTES + payload, "checksum": None, "size": None,
        "src": rng.randbytes(4), "dst": rng.randbytes(4), "tag": b"",
        "sport": rng.randrange(1 << 16), "dport": rng.randrange(1 << 16),
    }
    f["total_len"] = IP_BYTES + len(changes.get("options", b"")) + UDP_BYTES + payload
    f.update(changes)

    ip = struct.pack(">BBHHHBBH", f["version"] << 4 | f["ihl"], rng.randrange(256),
                     f["total_len"], rng.randrange(1 << 16), f["flags"], rng.randrange(256),
                     f["protocol"], 0) + f["src"] + f["dst"] + f["options"]
    checksum = 0xFFFF - ones_sum(ip) if f["checksum"] is None else f["checksum"]
    ip = ip[:10] + struct.pack(">H", checksum) + ip[12:]
    udp = struct.pack(">HHHH", f["sport"], f["dport"], f["udp_len"], rng.randrange(1 << 16))
    frame = rng.randbytes(12) + f["tag"] + struct.pack(">H", f["eth_type"]) + ip + udp
    frame += rng.randbytes(payload)
    size = max(len(frame), MIN_FRAME) if f["size"] is None else f["size"]
    return (frame + bytes(size))[:size]


def flip(frame, first_byte, bit):
    data = bytearray(frame)
    data[first_byte + bit // 8] ^= 0x80 >> bit % 8
    return bytes(data)


def zero_checksum(rng, checksum):
    base = build(rng, dst=bytes(4), checksum=0)
    fill = 0xFFFF - ones_sum(base[ETH_BYTES : ETH_BYTES + IP_BYTES])
    return b"".join((base[:24], struct.pack(">H", checksum), base[26:32],
                     struct.pack(">H", fill), base[34:]))


def largest_sum(rng, wrong):
    ip = b"\x45" + b"\xff" * (IP_BYTES - 3)
    ip += struct.pack(">H", 0xFFFF - ones_sum(ip) - wrong)
    return rng.randbytes(12) + struct.pack(">H", IPV4) + ip + rng.randbytes(26)


def directed(rng):
    frames = [build(rng) for _ in range(3)]
    frames += [build(rng, n) for n in (0, 1, 2, 3, 4, 17, 18, 19, 1471, 1472)]
    frames += [build(rng, MAX_LEN - 42 - n) for n in range(2)]
    frames += [build(rng, n, size=42 + n + extra) for n in range(20) for extra in (-1, 0, 1)]

    # Ends inside a header
    for payload in (40, 0):
        whole = build(rng, payload)
        frames += [whole[:n] for n in range(1, len(whole) + 1)]

    # Other link types
    types = [0x0806, 0x86DD, 0x8100, 0x88A8, 0x0000, 0x002E, 0x0008, 0xFFFF]
    types += [IPV4 ^ 1 << i for i in range(16)]
    frames += [build(rng, eth_type=t) for t in types]
    frames += [build(rng, tag=struct.pack(">HH", t, 5)) for t in (0x8100, 0x88A8)]

    # First header byte
    frames += [build(rng, version=v) for v in range(16)]
    frames += [build(rng, ihl=n) for n in range(16)]
    frames += [build(rng, ihl=5 + n, options=bytes([1] * 4 * n)) for n in range(1, 11)]

    # Header checksum
    good = build(rng)
    ip_end = ETH_BYTES + IP_BYTES
    for first, size in ((0, ETH_BYTES), (ETH_BYTES, IP_BYTES), (ip_end, UDP_BYTES)):
        frames += [flip(good, first, i) for i in range(8 * size)]
    frames += [build(rng, checksum=rng.randrange(1 << 16)) for _ in range(200)]
    ones, zeros = b"\xff" * 4, bytes(4)
    for src, dst in ((ones, ones), (zeros, zeros), (ones, zeros)):
        frames += [build(rng, src=src, dst=dst, checksum=c) for c in (None, 0, 0xFFFF)]
    frames += [zero_checksum(rng, c) for c in (0, 0xFFFF)]
    frames += [largest_sum(rng, wrong) for wrong in range(3)]
    frames += [build(rng, src=rng.randbytes(2) + bytes(2), dst=zeros)[:28]]
    frames += [build(rng, dst=rng.randbytes(2) + bytes(2))[:32]]
    frames += [largest_sum(rng, 0)[:n] for n in range(ip_end, HEADER_BYTES + 1)]

    frames += [build(rng, protocol=p) for p in range(256)]

    flags = [1 << i for i in range(16)] + [0x1FFF, FRAGMENT_BITS, 0x6000, 0xFFFF, 0]
    frames += [build(rng, flags=n) for n in flags]
    frames += [build(rng, 0, flags=n) for n in (DONT_FRAGMENT, RESERVED_FLAG, MORE_FRAGMENTS)]

    # Lengths against each other
    edges = [*range(18, 70), *(1 << i for i in range(7, 16)), *range(0xFFE8, 1 << 16)]
    for payload in (0, 18, 24):
        frames += [build(rng, payload, total_len=n) for n in edges]
        frames += [build(rng, payload, udp_len=n) for n in edges]
        frames += [build(rng, payload, total_len=n, udp_len=max(n - IP_BYTES, 0)) for n in edges]
    frames += [build(rng, total_len=46 + (1 << i)) for i in range(6, 16)]
    frames += [build(rng, udp_len=26 + (1 << i)) for i in range(6, 16)]
    frames += [build(rng, 1000, total_len=n) for n in range(1027, 1030)]
    frames += [build(rng, 1000, udp_len=n) for n in range(1007, 1010)]
    frames += [build(rng, 1472, size=n) for n in (1512, 1513, 1514)]
    for size in (1 << i for i in range(6, 11)):
        for header in (UDP_BYTES, UDP_BYTES + IP_BYTES, HEADER_BYTES):
            for n in range(size - header - 1, size - header + 2):
                frames += [build(rng, n), build(rng, n, total_len=n + 29)]
                frames += [build(rng, n, udp_len=n + 9), build(rng, n, udp_len=size)]
    return frames


def random_frame(rng):
    payload = rng.choice((0, rng.randrange(20), rng.randrange(20), rng.randrange(80)))
    values = {
        "eth_type": rng.choice((0x0806, 0x86DD, 0x8100, rng.randrange(1 << 16))),
        "version": rng.randrange(16),
        "ihl": rng.randrange(16),
        "flags": rng.choice((DONT_FRAGMENT, MORE_FRAGMENTS, rng.randrange(1 << 16))),
        "protocol": rng.choice((1, 6, rng.randrange(256))),
        "total_len": max(IP_BYTES + UDP_BYTES + payload + rng.randint(-30, 30), 0),
        "udp_len": max(UDP_BYTES + payload + rng.randint(-10, 10), 0),
        "checksum": rng.randrange(1 << 16),
        "size": rng.randint(1, 52 + payload),
    }
    if rng.random() < 0.05:
        return rng.randbytes(rng.randint(1, 100))
    wrong = rng.sample(sorted(values), rng.choice((0, 0, 1, 1, 2)))
    return build(rng, payload, **{name: values[name] for name in wrong})


def is_header_ok(frame):
    if len(frame) < ETH_BYTES + IP_BYTES:
        return False
    if frame[12:15] != b"\x08\x00\x45":
        return False
    return ones_sum(frame[ETH_BYTES : ETH_BYTES + IP_BYTES]) == 0xFFFF


def is_udp(frame):
    if not is_header_ok(frame):
        return False
    packet = frame[ETH_BYTES:]
    total_len, _, flags = halves(packet[2:8])
    if packet[9] != UDP or flags & FRAGMENT_BITS or total_len > len(packet):
        return False
    datagram = packet[IP_BYTES:total_len]
    if len(datagram) < UDP_BYTES:
        return False
    return UDP_BYTES <= int.from_bytes(datagram[4:6], "big") <= len(datagram)


def find_kind(frame):
    if len(frame) < HEADER_BYTES:
        return "cut"
    eth_type, first, _, total_len = struct.unpack(">HBBH", frame[12:18])
    if eth_type != IPV4:
        return "vlan" if eth_type in (0x8100, 0x88A8) else "type"
    if first >> 4 != 4:
        return "version"
    if first & 15 != 5:
        return "short" if first & 15 < 5 else "options"
    if ones_sum(frame[14:34]) != 0xFFFF:
        return "sum"
    if frame[23] != UDP:
        return "protocol"
    if int.from_bytes(frame[20:22], "big") & FRAGMENT_BITS:
        return "fragment"
    if not 28 <= total_len <= len(frame) - 14:
        return "ip len"
    udp_len = int.from_bytes(frame[38:40], "big")
    if not 8 <= udp_len <= total_len - 20:
        return "udp len"
    return "udp" if udp_len > 8 else "empty udp"


def one_of(rng, kind):
    changes = {
        "vlan": {"tag": struct.pack(">HH", 0x8100, 5)},
        "type": {"eth_type": 0x0806},
        "version": {"version": 6},
        "short": {"ihl": 4},
        "options": {"ihl": 6, "options": bytes([1] * 4)},
        "sum": {"checksum": 0},
        "protocol": {"protocol": 6},
        "fragment": {"flags": MORE_FRAGMENTS},
        "ip len": {"total_len": 2000},
        "udp len": {"udp_len": 2000},
    }
    payload = 0 if kind == "empty udp" else rng.randint(1, 60)
    return build(rng, payload, **changes.get(kind, {}))


def covering(rng):
    frames = []
    for arrival in itertools.product((False, True), repeat=3):
        frames += [(one_of(rng, kind), *arrival) for kind in KINDS if kind != "cut"]
        frames += [(build(rng)[:n], *arrival) for n in range(1, HEADER_BYTES)]
    return frames


def read_pcap(path):
    data = open(path, "rb").read()
    if data[:4] != b"\xd4\xc3\xb2\xa1":
        raise SystemExit(f"{path} is not a little-endian pcap file")
    frames, at = [], 24
    while at < len(data):
        size = int.from_bytes(data[at + 8 : at + 12], "little")
        frames.append(data[at + 16 : at + 16 + size])
        at += 16 + size
    return frames


# Model against tshark
def captured():
    files, frames = {}, []
    for row in csv.DictReader(open(f"{CAPTURES}/decode.csv")):
        name = row["file"]
        if name not in files:
            files[name] = read_pcap(f"{CAPTURES}/{name}")
        frame = files[name][int(row["number"]) - 1]
        header_ok, udp, got, exp = False, False, [len(frame)], [int(row["len"])]
        if row["eth_type"] == "0x0800":
            header_ok = (row["version"], row["hdr_len"], row["checksum_status"]) == ("4", "20", "1")
            got += [".".join(map(str, frame[26:30])), ".".join(map(str, frame[30:34]))]
            exp += [row["src"], row["dst"]]
        if header_ok and row["proto"] == "17" and (row["mf"], row["frag_offset"]) == ("False", "0"):
            udp = 8 <= int(row["udp_len"]) <= int(row["total_len"]) - 20 <= len(frame) - 34
            got += halves(frame[34:40])
            exp += [int(row[field]) for field in ("sport", "dport", "udp_len")]
        got += [is_header_ok(frame), is_udp(frame)]
        exp += [header_ok, udp]
        if got != exp:
            raise SystemExit(f"{name} frame {row['number']}: model {got}, tshark {exp}")
        frames.append(frame)
    return frames


# Leftover completes the checksum
def leftover(rng, frame):
    if len(frame) == ETH_BYTES + IP_BYTES - 1:
        for byte in range(256):
            if is_header_ok(frame + bytes([byte])):
                return bytes([byte]) + rng.randbytes(2)
    return rng.randbytes(-len(frame) % WORD_BYTES)


def pauses(rng, on, num, due):
    clks = [rng.randint(1, 3) if on and rng.random() < 0.25 else 0 for _ in range(num)]
    if on:
        clks[rng.randint(1, due)] = rng.randint(1, 3)
    return clks


def main():
    tb = open(TB).read()
    rng = random.Random(SEED)
    frames = covering(rng)
    for frame in directed(rng) + captured() + [random_frame(rng) for _ in range(NUM_RANDOM)]:
        frames.append((frame, *(rng.random() < 0.5 for _ in range(3))))
    frames.append((build(rng, MAX_LEN - HEADER_BYTES), False, False, False))

    num_words = 0
    num_udp = 0
    with (
        open("tb/packet_parser_words.hex", "w") as word_file,
        open("tb/packet_parser_frames.hex", "w") as frame_file,
    ):
        for data, joined, gaps, stalls in frames:
            stored = data + leftover(rng, data)
            words = [len(data)]
            words += [int.from_bytes(stored[i : i + WORD_BYTES], "little")
                      for i in range(0, len(stored), WORD_BYTES)]
            last = len(words) - 1
            due = min(last, FIELD_BYTES // WORD_BYTES)
            gap_clks = pauses(rng, gaps, len(words), due)
            stall_clks = pauses(rng, stalls, len(words), due)
            gap_clks[0] = 0 if joined else rng.randint(1, 3)
            if joined:
                stall_clks[0] = 0
            for i, word in enumerate(words):
                head = gap_clks[i] << 8 | stall_clks[i] << 4 | (i == due) << 1
                word_file.write(f"{head | (i == last):03x}{word:08x}\n")

            good, kind = is_udp(data), find_kind(data)
            if good != (kind in ("udp", "empty udp")):
                raise SystemExit(f"model disagrees with itself on a {kind} frame")
            fields = stored[:FIELD_BYTES].ljust(FIELD_BYTES, b"\0")[26:]
            flags = KINDS.index(kind) << 2 | good << 1 | is_header_ok(data)
            head = struct.pack(">IHHH", num_words, len(words), flags, len(data))
            frame_file.write(f"{(head + fields).hex()}\n")
            num_words += len(words)
            num_udp += good

    with open("tb/packet_parser_counts.hex", "w") as count_file:
        count_file.writelines(f"{n:08x}\n" for n in (len(frames), num_words, num_udp, SEED))
    for name, value in (("MaxFrames", len(frames)), ("MaxWords", num_words)):
        if tb_param(tb, name) < value:
            raise SystemExit(f"set {name} to at least {value} in {TB}")

    print(f"seed {SEED}, {len(frames)} frames, {num_words} words, {num_udp} udp")


if __name__ == "__main__":
    main()
