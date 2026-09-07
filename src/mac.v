// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

// One signed multiply-accumulate lane; instantiate multiple lanes for parallel
// neurons. DATA_WIDTH >= 1 and ACC_WIDTH >= 2*DATA_WIDTH are required.
// Operands are signed two's-complement values (4-bit range: -8 to 7).
// Each enabled rising edge adds one product; there is no input pipeline.
// Priority: asynchronous reset > synchronous clear > bias load > enable > hold.
// Overflow wraps modulo 2**ACC_WIDTH; scaling/saturation belong outside this
// lane. 784 signed 4-bit products need 17 bits without bias; the default
// provides extra headroom, but the model must still bound its sums and biases.
module mac #(
    parameter integer DATA_WIDTH = 4,
    parameter integer ACC_WIDTH = 20
) (
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         clear,
    input  wire                         enable,
    input  wire                         load,
    input  wire signed [ACC_WIDTH-1:0]   load_value,
    input  wire signed [DATA_WIDTH-1:0]  activation,
    input  wire signed [DATA_WIDTH-1:0]  weight,
    output reg  signed [ACC_WIDTH-1:0]   accumulator
);
    wire signed [2*DATA_WIDTH-1:0] product;
    wire signed [ACC_WIDTH-1:0] extended_product;

    assign product = activation * weight;
    assign extended_product = {{(ACC_WIDTH-2*DATA_WIDTH){product[2*DATA_WIDTH-1]}}, product};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            accumulator <= {ACC_WIDTH{1'b0}};
        else if (clear)
            accumulator <= {ACC_WIDTH{1'b0}};
        else if (load)
            accumulator <= load_value;
        else if (enable)
            accumulator <= accumulator + extended_product;
    end
endmodule
