// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

// Signed ReLU: max(0, value_in), DATA_WIDTH >= 1.
// Combinational, with no added clock cycle or change of numeric scale/width.
// Apply to the completed neuron sum after bias; do not rectify partial sums.
module relu #(
    // Match the completed accumulator width; at least one sign bit is required.
    parameter integer DATA_WIDTH = 20
) (
    // Preserve the signed two's-complement width and numeric scale at both ports.
    input  wire signed [DATA_WIDTH-1:0] value_in,
    output wire signed [DATA_WIDTH-1:0] value_out
);
    // Clamp negative inputs to zero and pass nonnegative inputs combinationally.
    assign value_out = value_in[DATA_WIDTH-1] ? {DATA_WIDTH{1'b0}} : value_in;
endmodule
