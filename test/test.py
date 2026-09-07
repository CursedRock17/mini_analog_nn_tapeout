# SPDX-License-Identifier: Apache-2.0
"""SKY pin-level integration; only external DUT pins are observed (also GL-safe)."""
from pathlib import Path
import random
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from host.input_protocol import CLEAR_ERROR, START, START_BIASED, START_RELU, START_BIASED_RELU, decode_results, encode_job, quantize_image_u8
from reference_model import dense_layer, relu


class Host:
    def __init__(self, dut):
        self.dut = dut
        self.controls = 0
        self.rng = random.Random(260)

    def bit(self, index, value):
        self.controls = (self.controls & ~(1 << index)) | (int(value) << index)
        self.dut.uio_in.value = self.controls

    def status(self, index):
        return (int(self.dut.uio_out.value) >> index) & 1

    async def wait(self, index, value):
        for _ in range(1000):
            await Timer(13, unit="ns")
            if self.status(index) == value:
                return
        raise AssertionError(f"timeout waiting for status {index}={value}")

    async def reset(self):
        self.dut.rst_n.value = 0
        self.dut.ena.value = 1
        self.controls = 0
        self.dut.uio_in.value = 0
        self.dut.ui_in.value = 0
        await ClockCycles(self.dut.clk, 5)
        self.dut.rst_n.value = 1
        await ClockCycles(self.dut.clk, 8)
        await Timer(3, unit="ns")
        assert int(self.dut.uio_oe.value) == 0xf2
        assert int(self.dut.uio_out.value) == 0x40

    async def send(self, command, value):
        await self.wait(1, 0)
        self.dut.ui_in.value = value
        self.bit(2, command)
        # Bundled data/command stable for >2 project clocks before request.
        await Timer(43, unit="ns")
        self.bit(0, 1)
        await self.wait(1, 1)
        # A held-high request must not accept the same byte multiple times.
        await Timer(self.rng.randrange(23, 90), unit="ns")
        assert self.status(1) == 1
        self.bit(0, 0)
        await self.wait(1, 0)

    async def receive(self):
        await self.wait(4, 1)
        # Allow asynchronous output data to settle before sampling it.
        await Timer(43, unit="ns")
        data = int(self.dut.uo_out.value)
        last = self.status(5)
        await Timer(self.rng.randrange(23, 120), unit="ns")
        assert self.status(4) == 1
        assert int(self.dut.uo_out.value) == data
        assert self.status(5) == last
        self.bit(3, 1)
        await self.wait(4, 0)
        await Timer(93, unit="ns")
        assert self.status(4) == 0, "held ACK consumed multiple output bytes"
        self.bit(3, 0)
        return data, last

    async def results(self):
        data = []
        for i in range(12):
            byte, last = await self.receive()
            assert last == int(i == 11)
            data.append(byte)
        await self.wait(6, 1)
        return decode_results(data)

    async def job(self, activations, rows, biases=None, *, apply_relu=False):
        await self.wait(6, 1)
        for command, value in encode_job(activations, rows, biases, apply_relu=apply_relu):
            await self.send(command, value)
        result = await self.results()
        expected = dense_layer(activations, rows, biases=biases)
        if apply_relu:
            expected = [relu(value) for value in expected]
        assert result == expected + [0] * (4 - len(rows))
        assert self.status(7) == 0


@cocotb.test()
async def test_streamed_images(dut):
    dut.clk.value = 0
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    host = Host(dut)
    await host.reset()
    await host.job([-8], [[-8], [-1], [0], [7]])
    # Twelve neurons in separate groups; no reset, no lost/stale partial sums.
    for _ in range(3):
        await host.job([2, -3, 4], [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-1, 2, -3]])
    # A full synthetic 28x28 image exercises actual host packing/quantization.
    image = [[(y * 28 + x) % 256 for x in range(28)] for y in range(28)]
    pixels = quantize_image_u8(image)
    rng = random.Random(784)
    rows = [[rng.randint(-8, 7) for _ in pixels] for _ in range(4)]
    await host.job(pixels, rows)
    # Final partial neuron group, as required for ten-output classifiers.
    await host.job([7, -8], [[-8, 7], [1, 1]])


@cocotb.test()
async def test_protocol_recovery(dut):
    dut.clk.value = 0
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    host = Host(dut)
    await host.reset()
    # Stray data and unknown commands are acknowledged and reported.
    for command, value in [(0, 0x55), (1, 0xff)]:
        await host.send(command, value)
        assert host.status(7) == 1
        await host.send(1, CLEAR_ERROR)
        assert host.status(7) == 0
    await host.send(1, START)
    await host.send(0, 0xe0)  # Reserved header bits must not advance assembly.
    assert host.status(7) == 1
    await host.send(1, CLEAR_ERROR)
    await host.send(0, 0x18)
    await host.send(1, START)  # Busy START must not destroy a partial tuple.
    assert host.status(7) == 1
    await host.send(1, CLEAR_ERROR)
    await host.send(0, 0x78)
    await host.send(0, 0xf0)
    assert await host.results() == [64, -56, 0, 8]
    # Reset between tuple bytes discards incomplete work.
    for partial in [[], [(0, 7)], [(0, 7), (0, 0x11)]]:
        await host.send(1, START)
        for command, value in partial:
            await host.send(command, value)
        await host.reset()
        await host.job([1], [[1], [2], [3], [4]])
    # Reset while output is stalled, then reuse the interface.
    for command, value in encode_job([7], [[7]]):
        await host.send(command, value)
    await host.wait(4, 1)
    await host.reset()
    await host.job([-1], [[1]])
    # Deselection resets state and disables every bidirectional output driver.
    dut.ena.value = 0
    await Timer(83, unit="ns")
    assert int(dut.uio_oe.value) == 0
    assert int(dut.uio_out.value) == 0
    assert int(dut.uo_out.value) == 0
    await host.reset()
    await host.job([3], [[2]])


@cocotb.test()
async def test_bias_vectors(dut):
    dut.clk.value = 0
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    host = Host(dut)
    await host.reset()
    await host.job([0], [[7], [-8], [0], [1]], [-524288, 524287, -1, 12345])
    await host.job([1], [[1], [-1], [7], [-8]], [524287, -524288, -7, 8])
    await host.job([-8] * 784, [[-8] * 784, [7] * 784, [0] * 784, [-1] * 784], [123, -456, 789, -8000])
    # A following legacy START must clear biases rather than retain them.
    await host.job([1], [[1], [2], [3], [4]])
    await host.job([2, -3], [[1, 1]], [-123])  # unused biases/lanes are zero
    # Invalid sign extension: reject only the high bias byte and retry it.
    await host.send(1, START_BIASED)
    await host.send(0, 0xff); await host.send(0, 0xff)
    await host.send(0, 0x0f)
    assert host.status(7) == 1
    await host.send(1, CLEAR_ERROR)
    await host.send(0, 0xff)
    for _ in range(9):
        await host.send(0, 0)
    for command, value in encode_job([0], [[0]])[1:]:
        await host.send(command, value)
    assert await host.results() == [-1, 0, 0, 0]
    # Reset at every byte boundary during the bias vector, then start clean.
    for count in range(12):
        await host.send(1, START_BIASED)
        for _ in range(count):
            await host.send(0, 0)
        await host.reset()
        await host.job([1], [[1]], [count - 6])


@cocotb.test()
async def test_selectable_relu(dut):
    dut.clk.value = 0
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    host = Host(dut)
    await host.reset()
    # Alternate activated and raw jobs with signed extremes, cancellation, and overflow.
    for mode in (True, False, True, False):
        await host.job([-8, 5, 5], [[1, 1, 1], [-1, -1, -1], [0, 0, 0]], apply_relu=mode)
        await host.job([0], [[0]] * 4, [-524288, 524287, -1, 0], apply_relu=mode)
        await host.job([1], [[1], [-1], [7], [-8]], [524287, -524288, -7, 8], apply_relu=mode)
        await host.job([2], [[3], [-3], [3], [-3]], [-7, 7, -6, 6], apply_relu=mode)
    await host.job([-8] * 784, [[-8] * 784, [7] * 784], [123, -456], apply_relu=True)
    # Busy start commands must not change the active job's activation or bias mode.
    for mode in (False, True):
        packets = encode_job([-8], [[1], [-1], [0], [7]], apply_relu=mode)
        await host.send(*packets[0])
        await host.send(*packets[1])
        for command in (START, START_BIASED, START_RELU, START_BIASED_RELU):
            await host.send(1, command)
            assert host.status(7) == 1
            await host.send(1, CLEAR_ERROR)
        for packet in packets[2:]:
            await host.send(*packet)
        await host.wait(4, 1)
        # Repeat a conflicting mode request during stalled output.
        await host.send(1, START if mode else START_RELU)
        assert host.status(7) == 1
        await host.send(1, CLEAR_ERROR)
        assert await host.results() == ([0, 8, 0, 0] if mode else [-8, 8, 0, -56])
    # Abort ReLU jobs during bias loading, operand assembly, and stalled output.
    for count in (1, 2, 12, 13, 14, 15, 16):
        packets = encode_job([-1], [[1]], [-1], apply_relu=True)
        for packet in packets[:count]:
            await host.send(*packet)
        await host.reset()
        await host.job([-1], [[1]])
