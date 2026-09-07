# Verification workflow

Run `make check` from the repository root after each functional or RTL change.
It requires Python 3, Verilator, Icarus Verilog, make, and the pinned cocotb
dependencies in `test/requirements.txt`. CI runs the same command. The individual
model and standalone block checks still use only Python standard-library code.

## Checks and contracts

| Command (repository root) | What it checks |
| --- | --- |
| `make lint` | Synthesizable input processor, MAC/engine/ReLU parameter configurations and the current chip wrapper; warnings fail the check. Only the wrapper's intentional module/file name mismatch is waived. |
| `make test-model` | Hand-calculated arithmetic, signed bounds, overflow, invalid inputs, and four-neuron dot-product composition in Python. |
| `make test-blocks` | Assembler backpressure, ReLU arithmetic, directed/model-scored MACs, and four-lane engine protocols. |
| `make check` | Lint, model, block, and pin-interface checks. |
| `make synth-check YOSYS=yowasp-yosys` | Optional generic structural synthesis; requires Yosys or YoWASP-Yosys and does not map SKY130 cells. |
| `make test-top` | Pin-level image streaming, protocol recovery, and reset/deselection tests; requires the pinned Python dependencies below. |

`reference_model.py` defines signed integer dot products and one dot product per
output neuron. It works without RTL or a simulator, so model behavior can be
validated before implementing a new block. Inputs must already be quantized to
the signed operand range. Optional bias uses the accumulator width and product
scale. ReLU is tested as a separate activation function. Requantization remains
a future contract, and no MNIST classification accuracy
is claimed by these tests.

`test_relu_rtl.py` drives `tb_relu_vectors.v` without a clock and scores each
output with the mathematical ReLU model. All 1-, 4-, and 8-bit inputs are tested;
17- and 20-bit inputs cover signed extrema, zero, powers-of-two boundaries, and
seeded random values. See [the activation contract](../docs/activation.md).

`tb_mac.v` covers all 256 signed 4-bit operand pairs, reset, clear/load/enable priority,
stalls, and 784-term vectors. It runs at accumulator widths of 20 and 17 bits,
and at 8 bits to check intentional wraparound rather than saturation.

`test_mac_rtl.py` feeds `tb_mac_vectors.v` deterministic vectors and control
traffic. Its scoreboard retains accepted operand lists and recomputes their
whole dot product, independently of the RTL accumulator implementation. Every
cycle is checked, including asynchronous reset and output stability before the
rising edge. Seeded random traffic exercises stalls, clears, resets, and long
vectors at `(DATA_WIDTH, ACC_WIDTH)` values `(4,20)`, `(4,17)`, `(4,8)`, `(2,8)`,
and `(8,24)`. Generated vectors and simulator binaries remain in
`test/sim_build/model_mac/` for replay; failures report the exact cycle and inputs.
Subprocess timeouts and Verilog fatal assertions cause a nonzero test exit.

`test_engine_rtl.py` drives `tb_engine_vectors.v` and compares the engine's byte
stream with `dense_layer` results serialized by `encode_results`. It covers lane
and byte order, input and output stalls, uninterrupted transfers, last flags,
consecutive jobs, twelve output neurons, bias stalls, signed bias limits, biased
overflow, and reset while initializing, loading bias, computing, or reading results. See [the engine contract](../docs/engine.md) for port semantics.

The input processor and engine are now connected in the chip wrapper; ReLU
remains separate. `test/test.py` tests only external pins, so the same regression
can run on a SKY130 gate-level netlist. `test_input_protocol.py` checks host pixel
mapping and packet format; `tb_input_processor.v` tests operand and bias
backpressure. Pin tests also cover biased 784-element jobs, malformed bias sign
extension, reset at every bias byte boundary, and zero-bias jobs after biased jobs.
See [the input contract](../docs/input_protocol.md). Passing these tests does not
establish clock frequency, physical area, CDC MTBF, or silicon behavior.

## Adding the next block

1. Define the mathematical behavior and handshake/reset contract; add known
   examples to the functional model tests before writing its RTL.
2. Add a standalone RTL testbench comparing outputs against that model. Include
   boundary values, stalls, reset during work, and back-to-back transactions.
3. Add its lint and test invocation to the root Makefile so `make check` covers it.
4. When connecting blocks, add integration tests for data ordering, shared enable,
   result validity, and backpressure. The existing four-lane engine tests compare
   each output with the corresponding `dense_layer` result. Pin-wrapper tests
   verify operand packing and command handling; extend them for new commands.
5. After synthesis, separately check gate-level behavior, timing, area, DRC, and
   LVS. The gate-level test now selects SKY130 HD libraries and power ports. See
   [the SKY 26c setup](../docs/sky130_setup.md) for the remaining physical-flow work.

## Chip-wrapper simulation

Install the existing pinned dependencies in a virtual environment and activate it:

```sh
python3 -m venv .venv
. .venv/bin/activate
python3 -m pip install -r test/requirements.txt
make test-top
```

The wrapper tests now send complete jobs through the byte interface, including
a synthetic 28x28 image and malformed/partial packets. The cocotb simulator can
also be run directly from `test/` with `make -B`. This is not an MNIST accuracy test.

Once the correct shuttle libraries and a hardened netlist are available, copy the
netlist to `test/gate_level_netlist.v` and run `make -C test -B GATES=yes`.

The wrapper test emits `test/tb.fst`, viewable with GTKWave or Surfer. To use VCD,
change the dump file in `test/tb.v` to `tb.vcd` and run `make -C test -B FST=`.
