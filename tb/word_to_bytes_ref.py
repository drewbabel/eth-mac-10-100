import os
import random
import re

SEED = int(os.environ.get("SEED", 1))
MAX_LEN = 2047
NUM_RANDOM = 300
TB = "tb/word_to_bytes_tb.sv"


def tb_param(tb, name):
    return int(re.search(rf"localparam int {name} = (\d+);", tb).group(1))


def pause(rng, on):
    return rng.randint(1, 15) if on and rng.random() < 0.25 else 0


def frame_words(rng, data):
    padded = data + bytes(rng.randrange(256) for _ in range(-len(data) % 4))
    head = rng.randrange(1 << 21) << 11 | len(data)
    return [head] + [int.from_bytes(padded[i : i + 4], "little") for i in range(0, len(padded), 4)]


def make_frames(rng):
    plan = [(n, True, True) for n in range(1, MAX_LEN + 1)]
    plan += [(n, False, False) for n in range(MAX_LEN, 0, -1)]
    plan += [(rng.randint(1, MAX_LEN), True, False) for _ in range(NUM_RANDOM)]
    plan += [(rng.randint(1, MAX_LEN), False, True) for _ in range(NUM_RANDOM)]
    plan += [(n, False, False) for n in (1, 2, 3, 4, 5, 1, 1, 4, 8, 7)]
    return [(bytes(rng.randrange(256) for _ in range(n)), gaps, stalls)
            for n, gaps, stalls in plan]


def main():
    tb = open(TB).read()
    rng = random.Random(SEED)
    frames = make_frames(rng)

    num_words = 0
    num_bytes = 0
    with (
        open("tb/word_to_bytes_words.hex", "w") as word_file,
        open("tb/word_to_bytes_expect.hex", "w") as expect_file,
    ):
        for data, gaps, stalls in frames:
            for w in frame_words(rng, data):
                word_file.write(f"{pause(rng, gaps):x}{w:08x}\n")
                num_words += 1
            for j, b in enumerate(data):
                last = j == len(data) - 1
                expect_file.write(f"{pause(rng, stalls) << 9 | last << 8 | b:04x}\n")
                num_bytes += 1

    sizes = (("MaxWords", num_words), ("MaxBytes", num_bytes))
    with open("tb/word_to_bytes_counts.hex", "w") as count_file:
        count_file.writelines(f"{n:08x}\n" for n in (SEED, *(value for _, value in sizes)))
    for name, value in sizes:
        if tb_param(tb, name) < value:
            raise SystemExit(f"set {name} to at least {value} in {TB}")

    print(f"seed {SEED}, " + ", ".join(f"{name} {value}" for name, value in sizes))


if __name__ == "__main__":
    main()
