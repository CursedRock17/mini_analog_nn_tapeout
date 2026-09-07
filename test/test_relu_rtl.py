"""Combinational ReLU checks against the mathematical activation model."""
from pathlib import Path
import random
import subprocess
import unittest

from reference_model import relu

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "test" / "sim_build" / "relu"


def values_for_width(width):
    lo, hi = -(1 << (width - 1)), (1 << (width - 1)) - 1
    if width <= 8:
        values = list(range(lo, hi + 1))
        # Vary sign between adjacent inputs to expose unintended state/latches.
        random.Random(0x52454C55 + width).shuffle(values)
        return values
    values = [lo, hi, -1, 0, 1, hi, lo, 0]
    for bit in range(width - 1):
        for value in (-(1 << bit), 1 << bit):
            values.extend(v for v in (value - 1, value, value + 1) if lo <= v <= hi)
    rng = random.Random(0x52454C55 + width)
    values.extend(rng.randint(lo, hi) for _ in range(512))
    return values


class ReluRTLTests(unittest.TestCase):
    def test_relu_against_functional_model(self):
        BUILD.mkdir(parents=True, exist_ok=True)
        for width in (1, 4, 8, 17, 20):
            with self.subTest(data_width=width):
                binary = BUILD / f"relu_{width}"
                vectors = binary.with_suffix(".txt")
                vectors.write_text("".join(f"{value} {relu(value)}\n" for value in values_for_width(width)))
                commands = [
                    ["iverilog", "-g2012", "-Wall", "-s", "tb_relu_vectors",
                     f"-Ptb_relu_vectors.DATA_WIDTH={width}", "-o", str(binary),
                     str(ROOT / "test/tb_relu_vectors.v"), str(ROOT / "src/relu.v")],
                    ["vvp", str(binary), f"+VECTORS={vectors}"],
                ]
                for command in commands:
                    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    if command[0] == "vvp":
                        self.assertIn("PASS:", result.stdout)
                        print(result.stdout.strip())
