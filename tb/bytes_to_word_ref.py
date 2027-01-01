import os
import random
import re

SEED = int(os.environ.get("SEED", 1))
MAX_LEN = 2047
NUM_RANDOM = 300
TB = "tb/bytes_to_word_tb.sv"


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def pause(rng, on):
    return rng.randint(1, 15) if on and rng.random() < 0.25 else 0


def make_frames(rng):
    plan = [(n, True, True) for n in range(1, MAX_LEN + 1)]
    plan += [(n, False, False) for n in range(MAX_LEN, 0, -1)]
    plan += [(rng.randint(1, MAX_LEN), True, False) for _ in range(NUM_RANDOM)]
    plan += [(rng.randint(1, MAX_LEN), False, True) for _ in range(NUM_RANDOM)]
    plan += [(n, False, False) for n in (1, 2, 3, 4, 5, 1, 1, 4, 8, 7)]
    return [(bytes(rng.randrange(256) for _ in range(n)), rng.random() < 0.25, gaps, stalls)
            for n, gaps, stalls in plan]


def main():
    tb = open(TB).read()
    rng = random.Random(SEED)
    frames = make_frames(rng)

    num_bytes = 0
    num_words = 0
    with (
        open("tb/bytes_to_word_bytes.hex", "w") as byte_file,
        open("tb/bytes_to_word_expect.hex", "w") as expect_file,
    ):
        for data, bad, gaps, stalls in frames:
            for j, b in enumerate(data):
                last = j == len(data) - 1
                flags = pause(rng, gaps) << 10 | (bad and last) << 9 | last << 8
                byte_file.write(f"{flags | b:04x}\n")
                num_bytes += 1
            for i in range(0, len(data), 4):
                chunk = data[i : i + 4]
                last = i + 4 >= len(data)
                fields = (pause(rng, stalls), last, bad and last, len(chunk), len(data))
                head = fields[0] << 16 | fields[1] << 15 | fields[2] << 14 | fields[3] << 11
                expect_file.write(f"{head | fields[4]:05x}{int.from_bytes(chunk, 'little'):08x}\n")
                num_words += 1

    sizes = (("MaxBytes", num_bytes), ("MaxWords", num_words))
    with open("tb/bytes_to_word_counts.hex", "w") as count_file:
        count_file.writelines(f"{n:08x}\n" for n in (SEED, *(value for _, value in sizes)))
    for name, value in sizes:
        if tb_param(tb, name) < value:
            raise SystemExit(f"set {name} to at least {value} in {TB}")

    print(f"seed {SEED}, " + ", ".join(f"{name} {value}" for name, value in sizes))


if __name__ == "__main__":
    main()
