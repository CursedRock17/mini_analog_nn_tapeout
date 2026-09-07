"""Compare every RTL cycle to whole-vector arithmetic, with reproducible stalls.

The scoreboard retains accepted operands, not an emulated accumulator register.
It recomputes their dot product from the functional model for each observation.
"""
from pathlib import Path
import random
import subprocess
import unittest

from reference_model import dot_product

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "test" / "sim_build" / "model_mac"


def transactions(data_width):
    rng = random.Random(0x4D4143 + data_width)
    lo, hi = -(1 << (data_width - 1)), (1 << (data_width - 1)) - 1
    # Reset with conflicting controls; then exercise all enable/clear combinations.
    yield 0, 1, 1, lo, hi
    yield 1, 0, 0, hi, hi
    yield 1, 0, 1, lo, hi
    yield 1, 1, 1, lo, lo
    yield 1, 0, 1, hi, hi
    yield 1, 1, 0, lo, lo
    # Full-length vectors, with stalls inserted between accepted products.
    for kind in ("positive", "negative", "mixed"):
        yield 1, 1, 0, 0, 0
        for _ in range(784):
            if rng.randrange(4) == 0:
                yield 1, 0, 0, rng.randint(lo, hi), rng.randint(lo, hi)
            a, w = ((lo, lo) if kind == "positive" else (lo, hi))
            if kind == "mixed":
                a, w = rng.randint(lo, hi), rng.randint(lo, hi)
            yield 1, 0, 1, a, w
    # Reset during a live accumulation, held across clocks, then resume.
    yield 0, 0, 1, lo, hi
    yield 0, 1, 1, hi, hi
    yield 1, 0, 1, hi, hi
    # Random control traffic includes resets, clears, bubbles, and uninterrupted runs.
    for _ in range(1500):
        yield (int(rng.randrange(37) != 0), int(rng.randrange(23) == 0),
               int(rng.randrange(5) != 0), rng.randint(lo, hi), rng.randint(lo, hi))


class MacRTLTests(unittest.TestCase):
    def test_against_functional_vectors(self):
        BUILD.mkdir(parents=True, exist_ok=True)
        for data_width, acc_width in [(4, 20), (4, 17), (4, 8), (2, 8), (8, 24)]:
            with self.subTest(data_width=data_width, acc_width=acc_width):
                stem = BUILD / f"mac_{data_width}_{acc_width}"
                vectors = stem.with_suffix(".txt")
                activations, weights, lines = [], [], []
                for rst_n, clear, enable, a, w in transactions(data_width):
                    if not rst_n or clear:
                        activations, weights = [], []
                    elif enable:
                        activations.append(a)
                        weights.append(w)
                    expected = dot_product(activations, weights, data_width, acc_width)
                    lines.append(f"{rst_n} {clear} {enable} {a} {w} {expected}\n")
                vectors.write_text("".join(lines))
                commands = [
                    ["iverilog", "-g2012", "-Wall", "-s", "tb_mac_vectors",
                     f"-Ptb_mac_vectors.DATA_WIDTH={data_width}",
                     f"-Ptb_mac_vectors.ACC_WIDTH={acc_width}", "-o", str(stem),
                     str(ROOT / "test/tb_mac_vectors.v"), str(ROOT / "src/mac.v")],
                    ["vvp", str(stem), f"+VECTORS={vectors}"],
                ]
                for command in commands:
                    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    if command[0] == "vvp":
                        self.assertIn("PASS:", result.stdout)
                        print(result.stdout.strip())
