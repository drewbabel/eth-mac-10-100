import sys

from litex.build.sim.common import sim_special_overrides
from litex.gen import LiteXModule
from litex.gen.fhdl.verilog import convert
from liteeth.mac.core import LiteEthMACCore
from liteeth.phy.parallel.rmii import LiteEthPHYRMII
from migen import ClockDomain, Record, Signal


class Peer(LiteXModule):
    def __init__(self):
        line = Record([("ref_clk", 1), ("crs_dv", 1), ("rx_data", 2), ("tx_en", 1), ("tx_data", 2)])
        rst = Signal(name_override="rst")
        self.cd_sys = ClockDomain()
        self.phy = LiteEthPHYRMII(line, line, refclk_cd=None, with_hw_init_reset=False)
        self.core = core = LiteEthMACCore(self.phy, dw=8)
        self.comb += [self.cd_sys.clk.eq(line.ref_clk), self.cd_sys.rst.eq(rst)]
        self.ios = {rst}
        pins = {"ref_clk": "ref_clk", "crs_dv": "crs_dv", "rx_data": "line_rxd",
                "tx_en": "tx_en", "tx_data": "line_txd"}
        for name, port in pins.items():
            getattr(line, name).name_override = port
            self.ios.add(getattr(line, name))

        def port(signal, name, out):
            pin = Signal(len(signal), name_override=name)
            self.comb += pin.eq(signal) if out else signal.eq(pin)
            self.ios.add(pin)

        for name, signal in (("valid", core.sink.valid), ("last", core.sink.last),
                             ("data", core.sink.data)):
            port(signal, f"tx_{name}", False)
        self.comb += [core.sink.be.eq(1), core.source.ready.eq(1)]
        port(core.sink.ready, "tx_ready", True)
        for name in ("valid", "last", "data", "error"):
            port(getattr(core.source, name), f"rx_{name}", True)
        port(core.rx_datapath.crc_errors.status, "crc_errors", True)
        port(core.rx_datapath.preamble_errors.status, "preamble_errors", True)


if __name__ == "__main__":
    peer = Peer()
    convert(peer, peer.ios, name="liteeth_mac", special_overrides=sim_special_overrides).write(
        sys.argv[1])
