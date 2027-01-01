import json
import sys

NETLIST = "eth_mac_flat.json"
FLAT = "eth_mac_flat.v"
CHECKED = "eth_mac_reset.sv"
TOP = "eth_mac"

# Data registers without reset
NO_RESET = {
    "line_rx_data", "line_tx_data", "rx_frame_len", "rx_rd_data", "rx_rd_last", "rx_word_bad",
    "rx_word_data", "rx_word_last", "tx_drained_q", "tx_open", "tx_rd_data",
    "u_addr_filter.multicast", "u_line.u_rx.crc_good", "u_line.u_rx.held_bytes",
    "u_line.u_rx.new_byte", "u_line.u_tx.data_byte", "u_packer.word_acc", "u_splitter.word_q",
    "u_tx_fifo.rd_last",
}

# Kept through software reset
PINS_ONLY = {
    "all_multicast", "irq_rx_done", "irq_tx_done", "loopback", "promiscuous", "reg_all_multicast",
    "reg_loopback", "reg_promiscuous", "reg_reset", "reg_rx_en", "reg_speed_100",
    "reg_station_addr", "rx_en", "rx_trigger_en", "speed_100", "station_addr", "u_ctrl_sync.ff",
    "u_filter_sync.ff", "u_regs.flags_q", "u_regs.rx_bad", "u_regs.rx_bad_cnt",
    "u_regs.rx_full_cnt", "u_regs.tx_err", "u_regs.tx_ovf",
}


def name_bits(module):
    names = {}
    for name, net in module["netnames"].items():
        if name.startswith("$"):
            continue
        for i, bit in enumerate(net["bits"]):
            index = i + net.get("offset", 0) if len(net["bits"]) > 1 else None
            names.setdefault(bit, []).append((name.count("."), len(name), name, index))
    return {bit: min(found)[2:] for bit, found in names.items()}


def in_verilog(name, index):
    return f"\\{name} " + ("" if index is None else f"[{index}]")


def without_inverters(module, bit):
    source = {c["connections"]["Y"][0]: c["connections"]["A"][0]
              for c in module["cells"].values()
              if c["type"] in ("$not", "$logic_not") and len(c["connections"]["A"]) == 1}
    while bit in source:
        bit = source[bit]
    return bit


def scan(module):
    names = name_bits(module)
    net = {n: module["netnames"][n]["bits"][0] for n in ("clk", "hclk", "rst_n", "hrst_n")}
    held = {"line_rst_n": [], "host_rst_n": [], "rst_n": [], "hrst_n": []}
    found = {"no_reset": set(), "pins_only": set()}

    for cell_name, cell in module["cells"].items():
        kind, pins = cell["type"], cell["connections"]
        if "latch" in kind or kind == "$sr":
            sys.exit(f"latch {cell_name}")
        # Proven in fifo_reset
        if "dff" not in kind or "ARST" in pins:
            continue
        if not all(bit in names for bit in pins["Q"]):
            sys.exit(f"register without a name {cell_name}")
        bits = [names[bit] for bit in pins["Q"]]
        if "SRST" not in pins:
            found["no_reset"].update(name for name, _ in bits)
            continue
        reset = without_inverters(module, pins["SRST"][0])
        if reset in (net["rst_n"], net["hrst_n"]):
            found["pins_only"].update(name for name, _ in bits)
            group = "rst_n" if reset == net["rst_n"] else "hrst_n"
        else:
            group = "line_rst_n" if pins["CLK"][0] == net["clk"] else "host_rst_n"
        values = reversed(cell["parameters"]["SRST_VALUE"])
        held[group] += [(in_verilog(*bit), value) for bit, value in zip(bits, values)]
    return held, found


def changes(title, found, expected):
    return ([f"{title}: {name} is new" for name in sorted(found - expected)] +
            [f"{title}: {name} is gone" for name in sorted(expected - found)])


def group_checks(reset, clock, bits):
    flag = f"f_{reset}_held"
    lines = [f"  reg {flag} = 1'b0;",
             f"  reg f_{reset}_q;",
             f"  always @(posedge {clock}) {flag} <= !\\{reset} ;",
             f"  always @($global_clock) f_{reset}_q <= \\{reset} ;",
             "  always @* if (!f_start) begin",
             f"    if (!f_{reset}_q && \\{reset} ) begin",
             f"      cover ({flag});"]
    # Release needs an edge
    if reset in ("line_rst_n", "host_rst_n"):
        lines.append(f"      assert ({flag});")
    lines += ["    end", f"    if ({flag}) begin"]
    lines += [f"      assert ({bit} == 1'b{value});" for bit, value in bits]
    lines += ["    end", "  end"]
    return lines


def main():
    module = json.load(open(NETLIST))["modules"][TOP]
    held, found = scan(module)
    problems = changes("no reset", found["no_reset"], NO_RESET)
    problems += changes("kept through software reset", found["pins_only"], PINS_ONLY)
    if problems:
        sys.exit("\n".join(problems))

    lines = ["  reg f_start = 1'b1;",
             "  always @($global_clock) f_start <= 1'b0;",
             "  always @* if (f_start) assume (!rst_n || !hrst_n || \\reg_reset );"]
    for reset, bits in held.items():
        clock = "clk" if reset in ("line_rst_n", "rst_n") else "hclk"
        lines += group_checks(reset, clock, bits)
        print(f"{reset} resets {len(bits)} bits")
    text = open(FLAT).read()
    end = text.rindex("endmodule")
    with open(CHECKED, "w") as f:
        f.write(text[:end] + "\n".join(lines) + "\n" + text[end:])


if __name__ == "__main__":
    main()
