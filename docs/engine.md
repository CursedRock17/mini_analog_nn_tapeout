# Four-lane streamed dot-product engine

`src/nn_engine.v` instantiates four signed 4-bit MACs. It computes four output
neurons per job, using one shared activation and four independent weights per
accepted input beat, optionally starting each lane from a signed bias. Accumulators default to 20 bits and wrap on overflow.
`ACC_WIDTH` may be changed at elaboration, but must be at least 8.

## Handshakes

All transfers occur on the rising clock edge when the corresponding ready and
valid signals are high. All inputs are synchronous to `clk`; the pin wrapper
handles packing and clock-domain crossing. `rst_n` asynchronously aborts
a job, clears all accumulators, and suppresses all ready/valid outputs while low.
Its release must meet reset timing requirements in the integrated design.

| Port | Contract |
| --- | --- |
| `start`, `start_ready` | A start is accepted in IDLE when both are high. Starts while busy are ignored. Holding start high requests another job when IDLE returns. |
| `start_with_bias` | Sampled with an accepted start. Zero selects zero initialization; one requests four bias transfers before operands. |
| `bias_valid`, `bias_ready`, `bias_value` | Load one signed `ACC_WIDTH`-bit bias per handshake, lane 0 through lane 3. Hold valid and value stable while stalled. |
| `in_valid`, `in_ready` | Accept one complete operand tuple when both are high. Bubbles preserve all sums. |
| `activation[3:0]` | Signed two's-complement activation, shared by all lanes. |
| `weights[15:0]` | Lane 0 in bits 3:0, lane 1 in 7:4, lane 2 in 11:8, lane 3 in 15:12; each nibble is signed. |
| `in_last` | Marks the final accepted operand tuple. Ignored when input is not accepted. Vector length is any positive number of accepted beats; no fixed 784-element counter. |
| `out_valid`, `out_ready` | Transfer one result byte when both are high. Data and last remain stable while stalled. |
| `out_data[7:0]` | Lane 0 first, then 1, 2, 3; little-endian bytes within each signed result. |
| `out_last` | High with the final byte of lane 3, including while that byte is stalled. |

Each lane uses `ceil(ACC_WIDTH/8)` result bytes. Sign extension fills the unused
upper bits of the last byte. At 20 bits, four results take twelve byte transfers.
For example, -56 is transmitted as `c8 ff ff`. Data is zero when out_valid is low.

## Controller and timing

The two-bit controller has four states: IDLE accepts a job request and clears
the MACs; CLEAR initializes them, waiting for four bias transfers when requested;
RUN accepts products; OUTPUT streams accumulated results.
The final input handshake performs its MAC update and enters OUTPUT on the same
edge. Thus the final product is present when the first output byte becomes valid.
The final output handshake returns to IDLE. A new start can be accepted on the
following rising edge. Inputs during CLEAR/OUTPUT are ignored.

Results remain in the MAC registers while readout runs, so computation pauses
during output. No SRAM, operand FIFO, or duplicate result register bank is needed.
For a length-N vector at 20-bit accumulation, the best-case job takes N+14 clocks
from the start acceptance through final output acceptance, counting the start
edge: one start, one initialization cycle, N input transfers, and twelve output
transfers. A biased job takes N+17 clocks at best: one start, four bias transfers,
N input transfers, and twelve output transfers. Input/output stalls extend these counts. A 50 MHz target has not been established
by physical timing analysis.

For more than four neurons, replay the activation vector with successive groups
of four weight rows. Twelve neurons require three jobs. For a final partial group,
use zero weights in unused lanes and discard those outputs. The host stores
intermediate results and applies activation and requantization as needed.
This block performs optionally biased dot products; the host schedules the network.

## Bias arithmetic

Each lane computes `y[j] = bias[j] + sum(activation[i] * weight[j][i])`,
wrapping to `ACC_WIDTH` bits. Bias is loaded directly into the accumulator before
products arrive, which is equivalent to adding it after the dot product under
modular arithmetic. There is no additional bias adder or separate bias register
bank. The MAC priority is reset, clear, load, enable, then hold. Every new job
clears old sums; an ordinary START always uses zero bias.

At the chip interface biases are signed 20-bit integers (-524288 through 524287).
They must use the product/accumulator scale, `activation_scale * weight_scale`
(per output channel if weights use per-channel scales). They are not 4-bit
operands. This contract assumes symmetric signed arithmetic; nonzero zero-points
require host-side correction. Overflow wraps rather than saturates.

## Integration and verification

This internal module is connected by `src/project.v` through `input_processor.v`.
The pin wrapper uses acknowledged bytes to assemble the 20-bit operand tuple;
see [the input protocol](input_protocol.md) for framing and clock-domain rules.
`make check` includes engine lint and functional-model-scored RTL simulation.
Tests cover lane/byte order, 1- and 784-element vectors, twelve output neurons,
input bubbles, invalid last flags, busy starts, output backpressure, overflow,
consecutive jobs, signed bias limits, bias loading stalls, biased overflow, and
reset during initialization, bias loading, computation, and readout. Tests run
with 20-, 17-, and 8-bit accumulators.
