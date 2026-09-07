# Signed ReLU activation

`src/relu.v` implements `value_out = max(0, value_in)`. Both ports are signed
and have the same parameterized `DATA_WIDTH` (default 20, minimum 1). The sign
bit selects zero for negative inputs; zero and positive values pass through.
The block is combinational: it adds propagation delay but no clock cycle,
register, clock, reset, or handshake. It preserves the numeric scale and width.

For a hidden neuron, the intended processing order is completed dot product,
bias addition, ReLU, then requantization to the next layer's input format. The
model must bound the accumulated sum and bias to avoid overflow before ReLU;
rectifying a wrapped negative value cannot recover an overflowing positive sum.
Apply ReLU after the full sum, not to individual products or partial sums.
For example, the partial sums -8 and then 2 must produce ReLU(2) = 2;
clamping the intermediate -8 to zero would instead change the final sum to 10.

The current engine outputs raw signed sums including optional bias; ReLU is a separately tested
block and is not connected to the engine or chip wrapper yet. On integration,
one ReLU can follow the engine's lane-selection mux and process the full-width
selected result before byte serialization. That permits sharing the activation
hardware across the four stored results. A layer configuration can bypass it
for output logits or models that do not use ReLU. Bias is preloaded into each
MAC before computation, which is equivalent to adding it after the complete
dot product under the existing wrapping arithmetic.

ReLU alone does not reduce 20-bit sums to 4-bit activations. Requantization must
specify scaling, rounding, and saturation in agreement with training. Our current
MAC operands are signed 4-bit values, so nonnegative outputs fed directly into
that format have range 0 through 7. Using unsigned 4-bit activations (0 through
15) would require changing the MAC input interpretation and its reference model.
The signed ReLU contract assumes integer zero represents real zero; a future
affine quantizer with a nonzero zero-point needs a corresponding threshold.

`make check` lints ReLU and runs mathematical examples, functional dense-layer
composition, exhaustive 1-, 4-, and 8-bit RTL tests, and boundary/seeded-random
17- and 20-bit tests. Bias loading has separate engine and pin-interface tests;
integrated activation and requantization still need their own end-to-end tests.
