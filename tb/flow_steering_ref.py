import collections
import os
import random
import re
import struct

from packet_parser_ref import FIELD_BYTES, WORD_BYTES, build, is_udp, random_frame

SEED = int(os.environ.get("SEED", 1))
NUM_RANDOM = 12000
NUM_FRAMES = 1500
SOFTWARE_QUEUE = 0
IP_BITS = 32
PORT_BITS = 16
ENABLES = ("ip", "port", "both")
RESETS = ("table reset", "parser reset", "both resets")
WRITES = ("add", "remove", "change")
VARIANTS = (("std", 8, 4, False), ("alt", 5, 8, False), ("small", 2, 2, False),
            ("parser", 8, 4, True))
TB = "tb/flow_steering_tb.sv"

Entry = collections.namedtuple("Entry", "match_ip match_port ip port queue")
Result = collections.namedtuple("Result", "is_udp ip port")


def enable_name(entry):
    if entry.match_ip and entry.match_port:
        return "both"
    return "ip" if entry.match_ip else "port"


class Steering:
    def __init__(self, entries, queues):
        self.table = [None] * entries
        self.queues = queues
        self.valid = False
        self.queue = None
        self.bins = collections.Counter()

    def hits(self, result):
        found = []
        for num, entry in enumerate(self.table):
            if entry is None or not (entry.match_ip or entry.match_port):
                continue
            if entry.match_ip and entry.ip != result.ip:
                continue
            if entry.match_port and entry.port != result.port:
                continue
            found.append(num)
        return found

    def answer(self, result):
        found = self.hits(result)
        if not result.is_udp or not found:
            return SOFTWARE_QUEUE
        return self.table[found[0]].queue

    def clock(self, hrst_n, host_rst_n, write, result):
        before = self.hits(result) if result else []
        old = self.answer(result) if result else None
        held = self.valid and self.queue
        if result:
            self.count_result(result, before, hrst_n, host_rst_n, write)
        elif self.valid and host_rst_n:
            self.bins["idle after a result"] += 1
        if write and not host_rst_n and hrst_n:
            self.bins["parser reset with a write"] += 1

        self.valid = bool(result and host_rst_n)
        if self.valid:
            if held is not False and held != old:
                self.bins["different queues in a row"] += 1
            self.queue = old

        if not hrst_n:
            if write and any(self.table):
                self.bins["table reset with a write"] += 1
            self.table = [None] * len(self.table)
        elif write:
            num, entry = write
            if num < len(self.table):
                self.table[num] = entry
            else:
                self.bins["missing entry"] += 1

        if self.valid and hrst_n and write and result.is_udp:
            after = self.hits(result)
            if after != before and not (before and after):
                self.bins["write add" if after else "write remove"] += 1
            elif after and self.answer(result) != old:
                self.bins["write change"] += 1

    def count_result(self, result, found, hrst_n, host_rst_n, write):
        if not hrst_n or not host_rst_n:
            name = RESETS[2] if not (hrst_n or host_rst_n) else RESETS[int(hrst_n)]
            self.bins[f"{name} with a result"] += 1
            return
        if not result.is_udp:
            self.bins["not udp, entry matches" if found else "not udp"] += 1
            return
        for entry in self.table:
            if entry and not (entry.match_ip or entry.match_port):
                if (entry.ip, entry.port) == (result.ip, result.port):
                    self.bins["unused entry with equal fields"] += 1
        if not found:
            self.bins["no match" if any(self.table) else "empty table"] += 1
            return
        winner = self.table[found[0]]
        self.bins[f"entry {found[0]} on {enable_name(winner)}"] += 1
        self.bins[f"queue {winner.queue}"] += 1
        for num in found[1:]:
            self.bins[f"entry {found[0]} over {num}"] += 1
            if winner.queue == SOFTWARE_QUEUE != self.table[num].queue:
                self.bins["queue 0 over another"] += 1


class Vectors:
    def __init__(self, rng, entries, queues):
        self.rng = rng
        self.entries = entries
        self.queues = queues
        self.model = Steering(entries, queues)
        self.lines = []
        self.flows = [(rng.getrandbits(IP_BITS), rng.getrandbits(PORT_BITS)) for _ in range(4)]

    def entry(self, enables="both", ip=None, port=None, queue=None):
        rng = self.rng
        return Entry(enables in ("ip", "both"), enables in ("port", "both"),
                     rng.getrandbits(IP_BITS) if ip is None else ip,
                     rng.getrandbits(PORT_BITS) if port is None else port,
                     rng.randrange(self.queues) if queue is None else queue)

    def emit(self, write=None, result=None, hrst_n=True, host_rst_n=True, word=None):
        rng = self.rng
        self.model.clock(hrst_n, host_rst_n, write, result)
        num, entry = write or (rng.randrange(256), self.entry(rng.choice(ENABLES)))
        if word is None:
            word = (False, rng.random() < 0.5, rng.random() < 0.5, rng.getrandbits(32))
        rd_valid, take, last, data = word
        fields = result or Result(rng.random() < 0.5, rng.getrandbits(IP_BITS),
                                  rng.getrandbits(PORT_BITS))
        flags = 0
        for bit in (rd_valid, take, last, self.model.queue is not None, self.model.valid,
                    fields.is_udp, result is not None, entry.match_port, entry.match_ip,
                    write is not None, host_rst_n, hrst_n):
            flags = flags << 1 | bit
        self.lines.append(struct.pack(">HBBIHHIIHH", flags, num, entry.queue, entry.ip,
                                      entry.port, self.model.queue or 0, data, fields.ip,
                                      fields.port, 0).hex())

    def reset(self, clks=3):
        for _ in range(clks):
            self.emit(hrst_n=False, host_rst_n=False)

    def look(self, flow, udp=True, **pins):
        self.emit(result=Result(udp, *flow), **pins)

    def flow(self):
        return self.rng.getrandbits(IP_BITS), self.rng.getrandbits(PORT_BITS)

    def queue_not(self, queue):
        return (queue + self.rng.randrange(1, self.queues)) % self.queues


def test_every_bit(vecs):
    for num in range(vecs.entries):
        for enables in ENABLES:
            flow = vecs.flow()
            vecs.reset(1)
            vecs.look(flow)
            queue = vecs.rng.randrange(1, vecs.queues)
            vecs.emit(write=(num, vecs.entry(enables, *flow, queue)))
            vecs.look(flow)
            vecs.look(flow, udp=False)
            vecs.look((flow[0], vecs.flow()[1]))
            vecs.look((vecs.flow()[0], flow[1]))
            for bit in range(IP_BITS):
                vecs.look((flow[0] ^ 1 << bit, flow[1]))
            for bit in range(PORT_BITS):
                vecs.look((flow[0], flow[1] ^ 1 << bit))
            vecs.emit(write=(num, vecs.entry("off", *flow, queue)))
            vecs.look(flow)


def test_every_pair(vecs):
    for low in range(vecs.entries):
        for high in range(low + 1, vecs.entries):
            for first in ENABLES:
                for second in ENABLES:
                    flow = vecs.flow()
                    queue = vecs.rng.randrange(vecs.queues)
                    writes = [(low, vecs.entry(first, *flow, queue)),
                              (high, vecs.entry(second, *flow, vecs.queue_not(queue)))]
                    vecs.rng.shuffle(writes)
                    vecs.reset(1)
                    for write in writes:
                        vecs.emit(write=write)
                    vecs.look(flow)


# One entry leaves per clock
def test_full_table(vecs):
    flow = vecs.flow()
    vecs.reset(1)
    queue = 0
    for num in range(vecs.entries):
        vecs.emit(write=(num, vecs.entry("both", *flow, queue)))
        queue = vecs.queue_not(queue)
    for num in range(vecs.entries):
        vecs.look(flow, write=(num, vecs.entry("off", *flow)))
    vecs.look(flow)


def test_one_entry_written(vecs):
    vecs.reset(1)
    flows = [vecs.flow() for _ in range(vecs.entries)]
    for num, flow in enumerate(flows):
        vecs.emit(write=(num, vecs.entry("both", *flow)))
    for num in range(vecs.entries):
        flows[num] = vecs.flow()
        vecs.emit(write=(num, vecs.entry("both", *flows[num])))
        for flow in flows:
            vecs.look(flow)
    for num in range(vecs.entries, 1 << (vecs.entries - 1).bit_length()):
        flow = vecs.flow()
        vecs.look(flow, write=(num, vecs.entry("both", *flow)))
        for flow in [flow] + flows:
            vecs.look(flow)


def test_write_with_result(vecs):
    for num in range(vecs.entries):
        flow = vecs.flow()
        queue = vecs.rng.randrange(1, vecs.queues)
        vecs.reset(1)
        writes = (vecs.entry("both", *flow, queue),
                  vecs.entry("both", *flow, vecs.queue_not(queue)),
                  vecs.entry("both", flow[0] ^ 1, flow[1]))
        for entry in writes:
            vecs.look(flow, write=(num, entry))
            vecs.look(flow)


def test_reset(vecs):
    for hrst_n, host_rst_n in ((False, True), (True, False), (False, False)):
        for clks in (1, 3):
            flow, other = vecs.flow(), vecs.flow()
            pins = {"hrst_n": hrst_n, "host_rst_n": host_rst_n}
            vecs.reset(1)
            vecs.emit(write=(0, vecs.entry("both", *flow, vecs.queues - 1)))
            vecs.look(flow)
            for _ in range(clks):
                vecs.look(flow, write=(1, vecs.entry("both", *other)), **pins)
            vecs.look(flow)
            vecs.look(other)
            vecs.emit()


def pick_flow(vecs):
    rng = vecs.rng
    ip, port = rng.choice(vecs.flows)
    if rng.random() < 0.3:
        port = rng.choice(vecs.flows)[1]
    if rng.random() < 0.1:
        ip ^= 1 << rng.randrange(IP_BITS)
    if rng.random() < 0.1:
        port ^= 1 << rng.randrange(PORT_BITS)
    return ip, port


def random_pins(vecs, write_rate):
    rng = vecs.rng
    pins = {"hrst_n": rng.random() > 0.004, "host_rst_n": rng.random() > 0.004}
    if rng.random() < write_rate:
        enables = rng.choice(ENABLES + ("both", "off"))
        num = rng.randrange(1 << (vecs.entries - 1).bit_length())
        pins["write"] = (num, vecs.entry(enables, *pick_flow(vecs)))
    return pins


def test_random(vecs):
    for i in range(NUM_RANDOM):
        pins = random_pins(vecs, 0.3 if i % 200 < 100 else 0.05)
        if vecs.rng.random() < 0.7:
            vecs.look(pick_flow(vecs), udp=vecs.rng.random() < 0.85, **pins)
        else:
            vecs.emit(**pins)


# Changes the answer
def aimed_write(vecs, result):
    flow = (result.ip, result.port)
    found = vecs.model.hits(result)
    if not found:
        return vecs.rng.randrange(vecs.entries), vecs.entry("both", *flow)
    if vecs.rng.random() < 0.5:
        return found[0], vecs.entry("off", *flow)
    return found[0], vecs.entry("both", *flow, vecs.queue_not(vecs.model.answer(result)))


# Decodes frame bytes itself
class Parser:
    def __init__(self, vecs):
        self.vecs = vecs
        self.due = None
        self.fields = None

    def clock(self, frame=None, word=None, last_read=False, **pins):
        due = frame if last_read else None
        model = self.vecs.model
        result = None
        if self.fields is not None:
            data = (self.fields + bytes(FIELD_BYTES))[:FIELD_BYTES]
            result = Result(is_udp(self.fields), int.from_bytes(data[30:34], "big"),
                            int.from_bytes(data[36:38], "big"))
            if len(self.fields) < FIELD_BYTES:
                model.bins["cut in header"] += 1
            if self.vecs.rng.random() < 0.3:
                pins["write"] = aimed_write(self.vecs, result)
        self.vecs.emit(result=result, word=word, **pins)
        up = pins.get("host_rst_n", True)
        self.fields, self.due = (self.due, due) if up else (None, None)
        return up


def pick_frame(vecs):
    rng = vecs.rng
    if rng.random() < 0.1:
        return random_frame(rng)
    ip, port = pick_flow(vecs)
    wrong = rng.choice(({}, {}, {}, {}, {}, {"protocol": 6}, {"flags": 0x2000}, {"checksum": 0},
                        {"tag": b"\x81\x00\x00\x05"}, {"version": 6},
                        {"size": rng.randint(1, 60)}))
    return build(rng, rng.randrange(40), dst=struct.pack(">I", ip), dport=port, **wrong)


def send_frame(vecs, parser, frame):
    rng = vecs.rng
    stored = frame + rng.randbytes(-len(frame) % WORD_BYTES)
    words = [len(frame)] + [word for word, in struct.iter_unpack("<I", stored)]
    last = len(words) - 1
    due = min(last, FIELD_BYTES // WORD_BYTES)
    pause = rng.choice((0, 0, 0.3))
    for i, data in enumerate(words):
        while True:
            pins = random_pins(vecs, 0.1)
            valid, take = rng.random() >= pause, rng.random() >= pause
            read = valid and take
            word = (valid, take, i == last, data) if valid else None
            if not parser.clock(frame, word, read and i == due, **pins):
                vecs.model.bins["reset in a frame"] += i > 0
                return
            if read:
                break


def test_parser(vecs):
    parser = Parser(vecs)
    for _ in range(NUM_FRAMES):
        send_frame(vecs, parser, pick_frame(vecs))
        gap = vecs.rng.choice((0, 0, 1, 4))
        vecs.model.bins["frames with no gap"] += gap == 0
        for _ in range(gap):
            parser.clock(**random_pins(vecs, 0.1))
    for _ in range(5):
        parser.clock()


def wanted_bins(entries, queues, with_parser):
    bins = ["not udp, entry matches", "no match", "idle after a result",
            "parser reset with a write", "table reset with a write"]
    bins += [f"queue {queue}" for queue in range(queues)]
    bins += [f"write {name}" for name in WRITES]
    if with_parser:
        return bins + ["cut in header", "reset in a frame", "frames with no gap"]
    bins += ["different queues in a row", "not udp", "empty table",
             "unused entry with equal fields", "queue 0 over another"]
    bins += [f"{name} with a result" for name in RESETS]
    bins += [f"entry {num} on {name}" for num in range(entries) for name in ENABLES]
    bins += [f"entry {low} over {high}" for high in range(entries) for low in range(high)]
    if entries & (entries - 1):
        bins.append("missing entry")
    return bins


def main():
    max_vecs = int(re.search(r"localparam int MaxVecs = (\d+);", open(TB).read()).group(1))
    counts = [SEED]
    for name, entries, queues, with_parser in VARIANTS:
        vecs = Vectors(random.Random(f"{SEED} {name}"), entries, queues)
        vecs.reset()
        if with_parser:
            test_parser(vecs)
        else:
            for test in (test_every_bit, test_every_pair, test_full_table, test_one_entry_written,
                         test_write_with_result, test_reset, test_random):
                test(vecs)
        missed = [b for b in wanted_bins(entries, queues, with_parser) if not vecs.model.bins[b]]
        if missed:
            raise SystemExit(f"seed {SEED}, {name}: never reached {', '.join(missed)}")
        if len(vecs.lines) > max_vecs:
            raise SystemExit(f"set MaxVecs to at least {len(vecs.lines)} in {TB}")
        with open(f"tb/flow_steering_{name}.hex", "w") as vec_file:
            vec_file.writelines(line + "\n" for line in vecs.lines)
        counts.append(len(vecs.lines))
    with open("tb/flow_steering_counts.hex", "w") as count_file:
        count_file.writelines(f"{count & 0xFFFFFFFF:08x}\n" for count in counts)
    print(f"seed {SEED}, clocks {counts[1:]}")


if __name__ == "__main__":
    main()
