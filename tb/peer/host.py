import cocotb
from cocotb.triggers import FallingEdge, Lock, RisingEdge, Timer

CTRL, STATUS, FLAGS = 0x00, 0x04, 0x08
TX_LEN, TX_DATA, RX_DATA = 0x14, 0x18, 0x1C
RX_FULL_COUNT, RX_BAD_COUNT = 0x24, 0x28
STATION_LOW, STATION_HIGH = 0x2C, 0x30
SPEED_100, RX_EN, PROMISCUOUS, RESET = 0x01, 0x04, 0x20, 0x40
TX_FITS, RX_VALID, TX_IDLE = 0x01, 0x02, 0x04
TX_ERR, TX_OVF = 0x01, 0x02


class Host:
    def __init__(self, top, speed):
        self.top = top
        self.speed = speed
        self.poll_ns = 2000 if speed == 100 else 20000
        self.bus = Lock()
        self.frames = []

    async def write(self, addr, data):
        self.top.addr.value = addr
        self.top.wdata.value = data
        self.top.strobe.value = 0xF
        self.top.wen.value = 1
        await RisingEdge(self.top.hclk)
        self.top.wen.value = 0

    async def read(self, addr):
        self.top.addr.value = addr
        self.top.ren.value = 1
        await FallingEdge(self.top.hclk)
        data = int(self.top.rdata.value)
        await RisingEdge(self.top.hclk)
        self.top.ren.value = 0
        return data

    async def read_reg(self, addr):
        async with self.bus:
            return await self.read(addr)

    async def pause(self):
        await Timer(self.poll_ns, "ns")
        await RisingEdge(self.top.hclk)

    async def wait_status(self, bit):
        while not await self.read_reg(STATUS) & bit:
            await self.pause()

    async def start(self, station, promiscuous=False):
        await Timer(200, "ns")
        await RisingEdge(self.top.hclk)
        self.top.rst_n.value = 1
        self.top.hrst_n.value = 1
        ctrl = RX_EN | (SPEED_100 if self.speed == 100 else 0)
        ctrl |= PROMISCUOUS if promiscuous else 0
        await RisingEdge(self.top.hclk)
        await self.write(CTRL, ctrl | RESET)
        await self.write(STATION_LOW, int.from_bytes(station[:4], "little"))
        await self.write(STATION_HIGH, int.from_bytes(station[4:], "little"))
        await self.write(CTRL, ctrl)
        await self.wait_status(TX_FITS)
        cocotb.start_soon(self.receive())

    async def send(self, frame):
        await self.wait_status(TX_FITS)
        async with self.bus:
            await self.write(TX_LEN, len(frame))
            for i in range(0, len(frame), 4):
                await self.write(TX_DATA, int.from_bytes(frame[i : i + 4], "little"))

    async def receive(self):
        while True:
            await self.wait_status(RX_VALID)
            async with self.bus:
                size = await self.read(RX_DATA)
                words = [await self.read(RX_DATA) for _ in range((size + 3) // 4)]
            data = b"".join(word.to_bytes(4, "little") for word in words)
            self.frames.append(data[:size])

    async def check_counts(self, bad=0):
        assert await self.read_reg(RX_FULL_COUNT) == 0
        assert await self.read_reg(RX_BAD_COUNT) == bad
        assert await self.read_reg(FLAGS) & (TX_ERR | TX_OVF) == 0
