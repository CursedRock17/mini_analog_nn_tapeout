"""End-to-end engine protocol tests scored by independent dense-layer arithmetic."""
from pathlib import Path
import random
import subprocess
import unittest

from reference_model import dense_layer, encode_results, relu

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "test" / "sim_build" / "engine"


class EngineVectors:
    def __init__(self, acc_width):
        self.acc_width = acc_width
        self.rng = random.Random(0x454E47)
        self.lines = []

    def cycle(self, phase, *, rst_n=1, start=0, valid=0, last=0,
              a=0, weights=(0, 0, 0, 0), ready=0, data=0, final=0,
              start_bias=0, bias_valid=0, bias_value=0, start_relu=None):
        # Toggle mode even on busy starts and stalls; only an accepted start may latch it.
        if start_relu is None:
            start_relu = self.rng.randrange(2)
        packed = sum((w & 15) << (lane * 4) for lane, w in enumerate(weights))
        expected = (int(rst_n and phase == "idle"), int(rst_n and phase == "run"),
                    int(rst_n and phase == "output"), data if rst_n else 0, final if rst_n else 0, int(rst_n and phase == "bias"))
        row = (rst_n, start, valid, last, a, packed, ready, start_bias, bias_valid, bias_value, start_relu) + expected
        self.lines.append(" ".join(map(str, row)) + "\n")

    def reset(self):
        # Reset wins over start and active traffic; assert between clock edges.
        self.cycle("reset", rst_n=0, start=1, valid=1, last=1, ready=1)
        self.cycle("reset", rst_n=0)
        self.cycle("idle")

    def begin(self, biases=None, apply_relu=False):
        # Input is ignored outside RUN, including on the start handshake edge.
        self.cycle("idle", start=1, valid=1, last=1, a=-8, weights=(-8,) * 4, start_bias=int(biases is not None), start_relu=int(apply_relu))
        if biases is None:
            self.cycle("clear", start=1, valid=1, last=1, a=7, weights=(7,) * 4)
        else:
            for bias in biases:
                for _ in range(2):
                    self.cycle("bias", start=1, valid=1, last=1, a=7, weights=(7,) * 4, bias_value=7)
                self.cycle("bias", valid=1, last=1, a=7, weights=(7,) * 4, bias_valid=1, bias_value=bias)

    def inputs(self, activations, rows):
        for index, a in enumerate(activations):
            # Invalid last must not finish a vector. Busy starts must not restart it.
            for _ in range(self.rng.randrange(3)):
                self.cycle("run", start=1, valid=0, last=1, a=-8, weights=(-8,) * 4)
            self.cycle("run", start=1, valid=1, last=int(index == len(activations) - 1),
                       a=a, weights=tuple(row[index] for row in rows))

    def results(self, values, limit=None):
        data = encode_results(values, self.acc_width)
        for index, byte in enumerate(data[:limit]):
            for _ in range(self.rng.randrange(1, 4)):
                self.cycle("output", start=1, valid=1, last=1, a=-8, weights=(-8,) * 4,
                           data=byte, final=int(index == len(data) - 1))
            self.cycle("output", ready=1, data=byte, final=int(index == len(data) - 1))

    def job(self, activations, rows, biases=None, apply_relu=False):
        self.begin(biases, apply_relu)
        self.inputs(activations, rows)
        values = dense_layer(activations, rows, acc_width=self.acc_width, biases=biases)
        self.results([relu(value) for value in values] if apply_relu else values)
        self.cycle("idle")

    def generate(self):
        self.reset()
        lo, hi = -(1 << (self.acc_width - 1)), (1 << (self.acc_width - 1)) - 1
        self.job([0], [[7], [-8], [0], [1]], [lo, hi, -1, 7])
        self.job([1], [[1], [-1], [7], [-8]], [hi, lo, -7, 8])
        # Bias sign changes, signed limits and wraparound are rectified only after completion.
        for mode in (True, False, True):
            self.job([0], [[7], [-8], [0], [1]], [lo, hi, -1, 0], apply_relu=mode)
            self.job([1], [[1], [-1], [7], [-8]], [hi, lo, -7, 8], apply_relu=mode)
            self.job([-8], [[-8], [-1], [0], [7]], apply_relu=mode)
            # Partial sums cross zero; clamping intermediate MAC values would give wrong results.
            self.job([-8, 5, 5], [[1, 1, 1], [-1, -1, -1], [0, 0, 0], [1, 1, 1]],
                     apply_relu=mode)
            self.job([2], [[3], [-3], [3], [-3]], [-7, 7, -6, 6], apply_relu=mode)
        self.job([-8] * 784, [[-8] * 784, [7] * 784, [0] * 784, [-1] * 784], apply_relu=True)
        # Reset during the bias-load state must abort the job.
        self.cycle("idle", start=1, start_bias=1, start_relu=1)
        self.cycle("bias", bias_valid=1, bias_value=-1)
        self.reset()
        # Lane ordering, signed weights and sign-extension of negative results.
        self.job([-8], [[-8], [-1], [0], [7]])
        # No bubbles on either stream; out_ready may already be high in RUN.
        self.begin()
        self.cycle("run", valid=1, a=2, weights=(1, 2, 3, 4), ready=1)
        self.cycle("run", valid=1, last=1, a=-3, weights=(4, 3, 2, 1), ready=1)
        packed = encode_results([-10, -5, 0, 5], self.acc_width)
        for index, byte in enumerate(packed):
            self.cycle("output", ready=1, data=byte, final=int(index == len(packed) - 1))
        # Start the next job at the first available IDLE edge.
        # More than ten outputs: three sequential groups, with no reset in between.
        for _ in range(3):
            self.job([2, -3, 4], [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-1, 2, -3]])
        self.job([-8] * 784, [[-8] * 784, [7] * 784, [0] * 784, [-1] * 784])
        self.job([self.rng.randint(-8, 7) for _ in range(784)],
                 [[self.rng.randint(-8, 7) for _ in range(784)] for _ in range(4)])
        # Abort during CLEAR, RUN, and partial result readout; next job starts clean.
        self.cycle("idle", start=1)
        self.reset()
        self.begin(apply_relu=True)
        self.cycle("run", valid=1, a=-8, weights=(-8,) * 4)
        self.reset()
        self.begin(apply_relu=True)
        self.inputs([7], [[7]] * 4)
        self.results([49] * 4, limit=2)
        self.reset()
        self.job([1], [[1], [2], [3], [4]])
        return "".join(self.lines)


class EngineRTLTests(unittest.TestCase):
    def test_engine_against_dense_layer(self):
        BUILD.mkdir(parents=True, exist_ok=True)
        for acc_width in (20, 17, 8):
            with self.subTest(acc_width=acc_width):
                binary = BUILD / f"engine_{acc_width}"
                vectors = binary.with_suffix(".txt")
                vectors.write_text(EngineVectors(acc_width).generate())
                commands = [
                    ["iverilog", "-g2012", "-Wall", "-s", "tb_engine_vectors",
                     f"-Ptb_engine_vectors.ACC_WIDTH={acc_width}", "-o", str(binary),
                     str(ROOT / "test/tb_engine_vectors.v"), str(ROOT / "src/nn_engine.v"),
                     str(ROOT / "src/mac.v"), str(ROOT / "src/relu.v")],
                    ["vvp", str(binary), f"+VECTORS={vectors}"],
                ]
                for command in commands:
                    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    if command[0] == "vvp":
                        self.assertIn("PASS:", result.stdout)
                        print(result.stdout.strip())
