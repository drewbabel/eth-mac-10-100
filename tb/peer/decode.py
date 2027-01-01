import csv
import subprocess
import sys
from pathlib import Path


def tshark(pcap):
    command = ["tshark", "-r", pcap, "-o", "eth.check_fcs:TRUE", "-T", "fields", "-E",
               "separator=,", "-e", "eth.fcs.status", "-e", "frame.len"]
    out = subprocess.run(command, check=True, capture_output=True, text=True).stdout
    return list(csv.reader(out.splitlines()))


sizes = tshark(Path(sys.argv[1]) / "sizes.pcap")
wrong = sum(row[0] != "1" for row in sizes)
if wrong or not sizes:
    sys.exit(f"FAIL: {wrong} wrong of {len(sizes)} frames")
print(f"PASS: tshark agrees on {len(sizes)} random frames")
