import logging
import os
import random
import struct
from collections import Counter
from pathlib import Path

import cocotb
from cocotb.triggers import RisingEdge, Timer
from cocotbext.eth import GmiiFrame
from cocotbext.eth.constants import ETH_PREAMBLE
from cocotbext.eth.rmii import RmiiPhy

from host import TX_IDLE, Host

SPEED = int(os.environ["SPEED"])
SEED = int(os.environ["SEED"])
SHARD, SHARDS = (int(n) for n in os.environ["SHARD"].split("/"))
DIBIT_NS = 20 if SPEED == 100 else 200
GAP_DIBITS = 48  # 96 bit times
SHORT_GAP_DIBITS = 23  # Below 47 bit times
MIN_BYTES, MAX_BYTES, MAX_TAGGED_BYTES = 60, 1514, 1518
TIMEOUT_MS = 30 if SPEED == 100 else 300
REPORT_DIBITS = 25_000
STATION = bytes.fromhex("02a1b2c3d4e5")
BROADCAST = b"\xff" * 6
FCS_LINKTYPE = 0x24000001  # Ethernet with checksum


def make_frame(rng, size, tagged=False, dst=None):
    kind = b"\x81\x00" + rng.randbytes(2) + b"\x08\x00" if tagged else b"\x08\x00"
    head = (dst or rng.choice((STATION, BROADCAST))) + b"\x02" + rng.randbytes(5) + kind
    return head + rng.randbytes(size - len(head))


def on_wire(frame):
    return bytes(GmiiFrame.from_payload(frame).get_payload())


def shard_frames(rng):
    plain = [(size, False) for size in range(14, MAX_BYTES + 1)]
    tagged = [(size, True) for size in range(18, MAX_BYTES, 8)]
    tagged += [(size, True) for size in range(MAX_BYTES - 7, MAX_TAGGED_BYTES + 1)]
    sizes = (plain + tagged)[SHARD::SHARDS]
    rng.shuffle(sizes)
    return [make_frame(rng, *size) for size in sizes]


def write_pcap(name, frames):
    with open(name, "wb") as pcap:
        pcap.write(struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, FCS_LINKTYPE))
        for number, frame in enumerate(frames):
            pcap.write(struct.pack("<IIII", number, 0, len(frame), len(frame)) + frame)


class CocotbextLine:
    def __init__(self, top):
        logging.getLogger("cocotb.peer_top").setLevel(logging.WARNING)
        self.phy = RmiiPhy(top.phy_txd, top.phy_tx_en, top.clk, top.line_dibit, None, top.line_crs_dv,
                           speed=SPEED * 1e6)
        self.phy.rx.ifg = GAP_DIBITS
        self.last_end = None
        self.gaps = []
        self.raw = []

    async def warm_up(self, host):
        pass

    async def send(self, frame):
        await self.phy.rx.send(GmiiFrame.from_payload(frame))

    async def finish(self):
        await self.phy.rx.wait()

    async def receive(self, expected):
        frame = await self.phy.tx.recv()
        assert frame.get_preamble() == ETH_PREAMBLE, f"preamble {frame.get_preamble().hex()}"
        assert frame.check_fcs(), "wrong checksum"
        assert len(frame.get_payload()) >= MIN_BYTES, "short frame"
        assert frame == GmiiFrame.from_payload(expected), "wrong bytes"
        if self.last_end is not None:
            self.gaps.append(round((frame.sim_time_start - self.last_end) / 1000 / DIBIT_NS))
            assert self.gaps[-1] >= GAP_DIBITS, f"gap of {2 * self.gaps[-1]} bit times"
        self.last_end = frame.sim_time_end
        self.raw.append(bytes(frame.get_payload(strip_fcs=False)))

    def check(self):
        back_to_back = sum(gap <= GAP_DIBITS + 2 for gap in self.gaps)
        cocotb.log.info("gaps in dibits %s", sorted(Counter(self.gaps).items())[:5])
        assert 2 * back_to_back > len(self.gaps), "not back to back"


class LiteethLine:
    def __init__(self, top):
        self.top = top
        self.errors = 0
        top.liteeth_on.value = 1
        top.speed_100.value = SPEED == 100

    def count_errors(self):
        return int(self.top.crc_errors.value) + int(self.top.preamble_errors.value)

    # First frame sets speed
    async def warm_up(self, host):
        frame = make_frame(random.Random(SEED), MIN_BYTES, dst=STATION)
        await host.send(frame)
        await Timer(1000 * DIBIT_NS, "ns")
        self.errors = self.count_errors()
        await host.send(frame)
        await self.receive(frame)

    async def send(self, frame):
        self.top.tx_valid.value = 1
        for i, byte in enumerate(frame):
            self.top.tx_data.value = byte
            self.top.tx_last.value = i == len(frame) - 1
            await RisingEdge(self.top.clk)
            while not self.top.tx_ready.value:
                await RisingEdge(self.top.clk)
        self.top.tx_valid.value = 0

    async def finish(self):
        pass

    async def receive(self, expected):
        data = bytearray()
        last = False
        while not last:
            await RisingEdge(self.top.clk)
            if self.top.rx_valid.value:
                data.append(int(self.top.rx_data.value))
                last = bool(self.top.rx_last.value)
                assert not self.top.rx_error.value, "peer reports an error"
        assert data == on_wire(expected), "wrong bytes"

    def check(self):
        assert self.count_errors() == self.errors, "peer counted errors"


class Bench:
    def __init__(self, top, line=CocotbextLine):
        self.top = top
        self.rng = random.Random(f"{SEED} {SPEED} {SHARD}")
        self.host = Host(top, SPEED)
        self.make_line = line
        self.both = 0
        self.sent = 0
        self.judged = 0
        cocotb.log.info("speed %d seed %d shard %d/%d", SPEED, SEED, SHARD, SHARDS)

    # Pins unknown before reset
    async def start(self, **mode):
        for pin in ("rst_n", "hrst_n", "wen", "ren", "tx_valid", "liteeth_on"):
            getattr(self.top, pin).value = 0
        await Timer(400, "ns")
        self.line = self.make_line(self.top)
        cocotb.start_soon(self.report())
        await self.host.start(STATION, **mode)

    async def report(self):
        while True:
            cocotb.log.info("PROGRESS %d written %d judged %d read", self.sent, self.judged,
                            len(self.host.frames))
            await Timer(REPORT_DIBITS * DIBIT_NS, "ns")

    async def transmit(self, frames):
        for frame in frames:
            await self.host.send(frame)
            self.sent += 1

    async def expect(self, frames):
        for frame in frames:
            await self.line.receive(frame)
            self.judged += 1

    async def watch_duplex(self):
        while True:
            await Timer(1000 if SPEED == 100 else 10000, "ns")
            self.both += bool(self.top.phy_tx_en.value) and bool(self.top.phy_crs_dv.value)

    # Longest frame and crossings
    async def settle(self):
        await self.line.finish()
        await Timer(6200 * DIBIT_NS, "ns")
        for _ in range(3):
            await self.host.pause()


async def run_sizes(top, line):
    bench = Bench(top, line)
    await bench.start()
    await bench.line.warm_up(bench.host)
    sent = shard_frames(bench.rng)
    arriving = shard_frames(bench.rng)
    cocotb.start_soon(bench.watch_duplex())
    writer = cocotb.start_soon(bench.transmit(sent))
    judge = cocotb.start_soon(bench.expect(sent))
    for frame in arriving:
        await bench.line.send(frame)
    await writer
    await judge
    await bench.settle()
    await bench.host.wait_status(TX_IDLE)
    assert len(bench.host.frames) == len(arriving), f"{len(bench.host.frames)} frames read"
    for got, frame in zip(bench.host.frames, arriving):
        assert got == on_wire(frame), "wrong bytes read"
    await bench.host.check_counts()
    bench.line.check()
    assert bench.both > len(sent), "not full duplex"
    cocotb.log.info("COUNT sizes %d sent %d received %d overlaps", len(sent), len(arriving),
                    bench.both)
    return bench


@cocotb.test(timeout_time=TIMEOUT_MS, timeout_unit="ms")
async def test_cocotbext_sizes(top):
    bench = await run_sizes(top, CocotbextLine)
    write_pcap("sizes.pcap", bench.line.raw)


@cocotb.test(timeout_time=TIMEOUT_MS, timeout_unit="ms")
async def test_liteeth_sizes(top):
    await run_sizes(top, LiteethLine)


@cocotb.test(timeout_time=TIMEOUT_MS, timeout_unit="ms")
async def test_cocotbext_drops(top):
    bench = Bench(top)
    rng = bench.rng
    await bench.start()
    kinds = ["good", "payload", "fcs", "address", "group", "short", "long", "long tag"] * 25
    rng.shuffle(kinds)
    good = []
    for kind in kinds:
        size = rng.choice((rng.randint(MIN_BYTES, 200), rng.randint(MIN_BYTES, MAX_BYTES)))
        other = bytes([STATION[0], *STATION[1:5], STATION[5] ^ 1 << rng.randrange(8)])
        group = b"\x01\x00\x5e" + rng.randbytes(3)
        frame = make_frame(rng, size, dst={"address": other, "group": group}.get(kind))
        if kind == "short":
            frame = frame[: rng.choice((rng.randint(14, MIN_BYTES - 1), MIN_BYTES - 1))]
        elif kind == "long":
            frame = make_frame(rng, MAX_BYTES + rng.choice((rng.randint(1, 40), 1)))
        elif kind == "long tag":
            least = MAX_TAGGED_BYTES + 1
            size = rng.choice((rng.randint(least, MAX_BYTES + 40), least))
            frame = make_frame(rng, size, True)
        line_frame = GmiiFrame.from_payload(frame, min_len=0)
        if kind in ("payload", "fcs"):
            first = len(line_frame) - 4 if kind == "fcs" else len(ETH_PREAMBLE) + 12
            last = len(line_frame) - (1 if kind == "fcs" else 5)
            line_frame.data[rng.randint(first, last)] ^= 1 << rng.randrange(8)
        if kind == "good":
            good.append(frame)
        await bench.line.phy.rx.send(line_frame)
    await bench.settle()
    count = Counter(kinds)
    bad = sum(count[kind] for kind in ("payload", "fcs", "short", "long", "long tag"))
    assert bench.host.frames == good, f"{len(bench.host.frames)} read of {len(good)} good"
    await bench.host.check_counts(bad)
    cocotb.log.info("COUNT drops %s", dict(count))


@cocotb.test(timeout_time=TIMEOUT_MS, timeout_unit="ms")
async def test_cocotbext_short_gaps(top):
    bench = Bench(top)
    await bench.start()
    results = {}
    for gap in range(GAP_DIBITS - 1, 0, -1):
        bench.line.phy.rx.ifg = gap
        bench.host.frames.clear()
        frames = [make_frame(bench.rng, bench.rng.randint(MIN_BYTES, 200)) for _ in range(12)]
        for frame in frames:
            await bench.line.send(frame)
        await bench.settle()
        results[gap] = bench.host.frames == frames
        assert results[gap] or gap < SHORT_GAP_DIBITS, f"lost frames at gap of {2 * gap} bit times"
    lost = [2 * gap for gap in results if not results[gap]]
    cocotb.log.info("COUNT gaps %d frames each at %d gaps, lost at bit times %s", 12, len(results),
                    lost)
