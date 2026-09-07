# SKY 26c input protocol and design rationale

## Scope and sources

This is the digital input/control interface for a host-assisted neural-network
accelerator on Tiny Tapeout SKY 26c, using SKY130A and `sky130_fd_sc_hd` cells.
It consumes already-quantized operands, runs four dot products, and returns raw
signed sums with optional per-lane bias. It does not load a whole model or image
into on-chip SRAM, apply ReLU/requantization, or establish MNIST classification accuracy.

The design was checked against these primary sources:

- [Tiny Tapeout SKY Verilog template](https://github.com/TinyTapeout/ttsky-verilog-template),
  [SKY 26c GDS action](https://github.com/TinyTapeout/tt-gds-action/blob/ttsky26c/action.yml),
  and support-tools revision `01d5d2814fa9dd61e9d211e0b235a4a592a9316a` define the
  digital flow, standard ports, and project configuration.
- [Tiny Tapeout clock specification](https://tinytapeout.com/specs/clock/) describes
  the external project clock and SKY130 pad limits. A 50 MHz source does not prove
  that the placed and routed accelerator meets a 20 ns period.
- [Tiny Tapeout demo-board guide](https://tinytapeout.com/guides/get-started-demoboard/)
  describes RP2040 control and manual/external I/O. The host must configure its
  pin directions to agree with the assignment below.
- [Intel's clock-crosser description](https://www.intel.com/content/www/us/en/docs/programmable/720985/23-3-22-0-3/clock-crosser.html)
  explains the principle of stabilizing a bus before indicating validity;
  [its CDC timing guidance](https://www.intel.com/content/www/us/en/docs/programmable/683353/23-4/clock-domain-crossing-constraint-guidelines)
  explains why multi-bit crossings also need physical timing constraints. These
  are general design principles; no vendor FPGA primitive is instantiated here.
- [Integer-only quantized inference](https://arxiv.org/abs/1712.05877) motivates an
  explicit agreement between preprocessing, training, and hardware arithmetic.

## Architectural choice

| Candidate | Benefit | Cost in this project |
| --- | --- | --- |
| Synchronous ready/valid byte bus | Higher potential transfer rate | Requires the host to meet project-clock timing; ordinary software pin writes are insufficient at 50 MHz. |
| SPI | Familiar host peripheral, few pins | Needs command framing, clock-domain handling, and a defined stall/buffering scheme. |
| Four-phase byte handshake (implemented) | Host can pause arbitrarily; clock rates need not match | Lower throughput and explicit data-stability requirements. |
| Full image buffer or FIFO | More reuse/overlap | Additional storage, control, and area before an area budget has been established. |

The chosen interface transfers an 8-bit byte with a request/acknowledge exchange.
The operand assembler stores 21 payload bits (activation, four weights, last) and
holds a completed tuple until the engine accepts it. The engine owns its four
accumulators. Bias loading reuses the assembler's activation/weight storage for
one 20-bit value and a two-bit lane counter; no separate four-bias bank is needed.
Throughput is limited by the interface; four MACs do not imply four
new products on every 50 MHz clock.

## Pin assignment

| Pin | Direction at chip | Purpose |
| --- | --- | --- |
| `ui_in[7:0]` | Input | RX_DATA byte |
| `uo_out[7:0]` | Output | TX_DATA byte; zero outside TX_VALID |
| `uio[0]` | Input | RX_REQ, held high until RX_ACK |
| `uio[1]` | Output | RX_ACK, high after exactly one byte is accepted |
| `uio[2]` | Input | RX_COMMAND: 1 for command, 0 for operand or bias byte |
| `uio[3]` | Input | TX_ACK, host acknowledgement of the offered result byte |
| `uio[4]` | Output | TX_VALID, result byte available |
| `uio[5]` | Output | TX_LAST, final byte of the four-neuron job |
| `uio[6]` | Output | JOB_READY, a new job can be requested |
| `uio[7]` | Output | PROTOCOL_ERROR, sticky until cleared or reset |

The selected project drives `uio_oe = 0xf2`. Deselection (`ena=0`) resets the
interface/engine, drives `uio_oe=0`, and zeros digital outputs. The host must never
drive the five status pins. Standard `clk` and active-low `rst_n` are separate.
The 1.8 V core supply and board/pad I/O levels are different concerns; use the
Tiny Tapeout board's supported connectors and voltage levels.

## Input handshake and CDC contract

1. Begin with RX_REQ=0, TX_ACK=0, RX_COMMAND=0. Reset the selected project while
   its clock runs. Release reset and wait for JOB_READY.
2. Wait until RX_ACK=0. Set RX_DATA and RX_COMMAND and hold them stable for at
   least two complete project clock periods **before** raising RX_REQ.
3. Raise RX_REQ and hold the data, command flag, and request unchanged until
   RX_ACK=1. The receiver acknowledges malformed bytes too; check PROTOCOL_ERROR.
4. Lower RX_REQ. Wait for RX_ACK=0 before starting another transfer. Keeping data
   stable through the complete exchange is permitted and simplest for a host.

RX_REQ passes through two synchronizer flops. The multi-bit data and command flag
are a bundled bus captured only when the synchronized request is accepted;
independent synchronizers on every data bit would not guarantee a coherent byte.
The request must remain high until acknowledged, so host pauses cannot become
missed pulses. Reset discards any partially assembled tuple and all results.
Withdraw RX_REQ and TX_ACK before releasing reset; never resume a partial packet.

These are engineering timing requirements, not proof of metastability immunity.
At physical signoff, preserve/inspect synchronizer structure, verify the input
bus delay/skew fits inside its stability window, verify output settling, and
check reset recovery/removal. The two-period setup/settling allowance is the
current conservative interface contract and must be confirmed against routed
paths, pad delays, and board timing. No blanket false paths have been added to
hide timing failures. RTL simulations deliberately vary handshake phase relative
to the project clock, but do not model analog metastability or establish MTBF.

## Commands and operand packets

With RX_COMMAND=1, byte `01` requests zero-bias START, byte `02` clears
PROTOCOL_ERROR, and byte `03` requests START_BIASED. Either start is valid only
when the engine is idle and no input frame is open. A busy start or unknown
command sets PROTOCOL_ERROR and leaves the current job intact.
CLEAR_ERROR does not reset or discard a partially assembled packet. To abort a
job or recover from an uncertain packet boundary, use `rst_n` and restart it.

After START_BIASED, first send twelve data bytes (RX_COMMAND=0): four signed
20-bit biases, lane 0 through lane 3, each sign-extended to 24 bits and transmitted
little-endian. For example, -1 is `ff ff ff`, 524287 is `ff ff 07`, and -524288
is `00 00 f8`. The high nibble of each third byte must equal the sign extension
of bit 3. An invalid extension sets PROTOCOL_ERROR and leaves the receiver
waiting for that third byte; clear the error and resend a valid third byte.
Biases preload the accumulators, use the product scale, and wrap on arithmetic
overflow. All four must arrive before operand tuples can be processed. Reset
discards partially loaded biases; every new job starts with cleared accumulators.
Ordinary START skips bias bytes and retains the original zero-bias behavior.

After START, or after the twelve START_BIASED bias bytes, send three data bytes
for each activation:

| Byte | Bits | Meaning |
| --- | --- | --- |
| 0 | 3:0 | Signed activation (-8..7) |
| 0 | 4 | LAST: this is the final activation in the vector |
| 0 | 7:5 | Reserved, must be zero |
| 1 | 3:0 / 7:4 | Signed lane-0 / lane-1 weights |
| 2 | 3:0 / 7:4 | Signed lane-2 / lane-3 weights |

A tuple reaches the engine only after all three bytes arrive. LAST takes effect
only when that completed tuple is accepted, so sending a last header does not
prematurely finish the dot product. Input bubbles cannot duplicate products.
A reserved-bit header error discards that header without advancing the byte
position: clear the error and resend a valid header. Data outside an open frame
is acknowledged, discarded, and reported as an error. No length counter, CRC, or
missing-byte detector is present; the host owns vector length and framing.

A 784-element job uses one command plus 2,352 operand bytes; optional bias loading
adds twelve data bytes, for 2,365 input bytes total. For ten outputs,
run three jobs, replay the activation vector with different weight rows, pad the
last two unused lanes with zero weights, and discard their results. Thus input
storage remains on the host and output count is not limited to ten.

## Output handshake

Wait for TX_VALID=1, allow at least two project clock periods for TX_DATA/TX_LAST
to settle, then sample them. Raise TX_ACK, wait for TX_VALID=0, and lower TX_ACK.
Only then can the next result byte be offered. A long-held TX_ACK must consume
exactly one byte. The host should synchronize/poll the status flags in its own
clock domain; programmable I/O or software with input synchronization can do so.
Keep the project clock running throughout input and output handshakes.

Read twelve bytes per job: lane 0, 1, 2, 3 in order, three little-endian bytes each.
Each 20-bit signed accumulator is sign-extended to 24 bits. TX_LAST accompanies
only byte 11, and remains stable with TX_DATA until acknowledged. JOB_READY rises
after final result consumption and completion of the output acknowledgement.

## Host preprocessing

`host/input_protocol.py` provides `quantize_image_u8`, `encode_job`, and
`decode_results`. Images are flattened row-major; weight rows must use the same
order. Rectangular sizes other than 28x28 are supported. The default helper maps
an unsigned byte pixel p to `q = floor((15*p + 127)/255) - 8`. All sixteen signed
codes are used: black becomes -8, white becomes 7. This is a deliberate centered
preprocessing choice, and training/export must use exactly the same mapping.
The hardware does not convert raw image bytes and does not infer signedness.
Already-quantized activations can be sent directly with `encode_job`.

```python
from host.input_protocol import quantize_image_u8, encode_job, decode_results

activations = quantize_image_u8(image_rows)
transfers = encode_job(activations, up_to_four_weight_rows, biases=bias_values)
# One signed 20-bit bias per weight row; omit biases for zero-bias START.
# The helper pads unused lanes with zero weights and zero biases.
# For each (is_command, byte), perform the input handshake above.
# Read twelve result bytes with the output handshake.
scores = decode_results(result_bytes)
```

The helper is not a board driver. The cocotb Host in `test/test.py` is an executable
pin-level example with bounded waits; RP2040 transport code remains to be written
against the actual demo-board SDK and measured clock/pin timing.

## Verification

`make check` now includes the pin-interface tests and therefore needs the existing
pinned cocotb dependencies. Tests cover a synthetic 28x28 image, signed extrema,
more than ten output neurons, final partial neuron groups, long request/ACK holds,
output backpressure, malformed input, busy commands, reset at partial packet
boundaries and stalled output, and deselection. Bias tests cover signed extrema,
overflow, malformed sign extension, reset at every bias byte boundary, and a
zero-bias job following a biased job. The standalone assembler test
also stalls the engine with a completed tuple pending and checks payload stability.
The reference arithmetic and host byte-format tests use hand-calculated examples.
No real MNIST dataset has been trained or classified by these tests.
