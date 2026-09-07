// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

module tb_relu_vectors;
    parameter integer DATA_WIDTH = 20;
    reg signed [DATA_WIDTH-1:0] value_in = 0;
    wire signed [DATA_WIDTH-1:0] value_out;
    reg [4095:0] vector_path;
    integer vectors, fields, checks, input_value, expected;

    relu #(.DATA_WIDTH(DATA_WIDTH)) dut (.value_in(value_in), .value_out(value_out));

    initial begin
        if (!$value$plusargs("VECTORS=%s", vector_path)) $fatal(1, "missing vectors");
        vectors = $fopen(vector_path, "r");
        if (!vectors) $fatal(1, "cannot open vectors");
        checks = 0;
        while (!$feof(vectors)) begin
            fields = $fscanf(vectors, "%d %d\n", input_value, expected);
            if (fields != 2) $fatal(1, "malformed vector at check %0d", checks);
            value_in = input_value[DATA_WIDTH-1:0];
            #1;
            if (value_out !== expected[DATA_WIDTH-1:0])
                $fatal(1, "check %0d input=%0d got=%0d expected=%0d",
                    checks, value_in, value_out, expected);
            checks = checks + 1;
        end
        $fclose(vectors);
        if (!checks) $fatal(1, "empty test");
        $display("PASS: ReLU DATA_WIDTH=%0d, %0d checks", DATA_WIDTH, checks);
        $finish;
    end
    initial begin
        #100000;
        $fatal(1, "ReLU test timed out");
    end
endmodule
