// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

module tb_engine_vectors;
    parameter integer ACC_WIDTH = 20;
    reg clk = 0;
    reg rst_n = 0;
    reg start = 0, in_valid = 0, in_last = 0, out_ready = 0;
    reg signed [3:0] activation = 0;
    reg [15:0] weights = 0;
    wire start_ready, in_ready, out_valid, out_last, bias_ready;
    reg start_with_bias = 0, bias_valid = 0, start_with_relu = 0;
    reg signed [ACC_WIDTH-1:0] bias_value = 0;
    wire [7:0] out_data;
    reg [4095:0] vector_path;
    integer vectors, fields, cycles;
    integer reset_value, start_value, valid_value, last_value, a_value, w_value, ready_value;
    integer expected_start, expected_input, expected_valid, expected_data, expected_last, expected_bias_ready;
    integer start_bias_value, bias_valid_value, bias_data_value, relu_value;

    nn_engine #(.ACC_WIDTH(ACC_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n), .start(start), .start_ready(start_ready),
        .start_with_bias(start_with_bias), .start_with_relu(start_with_relu),
        .bias_valid(bias_valid), .bias_ready(bias_ready),
        .bias_value(bias_value),
        .in_valid(in_valid), .in_ready(in_ready), .in_last(in_last),
        .activation(activation), .weights(weights), .out_valid(out_valid),
        .out_ready(out_ready), .out_data(out_data), .out_last(out_last)
    );
    always #10 clk = ~clk;

    initial begin
        if (!$value$plusargs("VECTORS=%s", vector_path)) $fatal(1, "missing vectors");
        vectors = $fopen(vector_path, "r");
        if (!vectors) $fatal(1, "cannot open vectors");
        cycles = 0;
        while (!$feof(vectors)) begin
            fields = $fscanf(vectors, "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d\n",
                reset_value, start_value, valid_value, last_value, a_value, w_value, ready_value,
                start_bias_value, bias_valid_value, bias_data_value, relu_value,
                expected_start, expected_input, expected_valid, expected_data, expected_last, expected_bias_ready);
            if (fields != 17) $fatal(1, "malformed vector at cycle %0d", cycles);
            @(negedge clk);
            rst_n = reset_value[0];
            start = start_value[0];
            in_valid = valid_value[0];
            in_last = last_value[0];
            activation = a_value[3:0];
            weights = w_value[15:0];
            out_ready = ready_value[0];
            start_with_bias = start_bias_value[0];
            start_with_relu = relu_value[0];
            bias_valid = bias_valid_value[0];
            bias_value = bias_data_value[ACC_WIDTH-1:0];
            #1;
            if (bias_ready !== expected_bias_ready[0]) $fatal(1, "incorrect bias ready at cycle %0d", cycles);
            if ({start_ready, in_ready, out_valid, out_data, out_last} !==
                {expected_start[0], expected_input[0], expected_valid[0], expected_data[7:0], expected_last[0]})
                $fatal(1, "cycle %0d: got ready=%b/%b valid=%b data=%h last=%b; expected %0d/%0d %0d %h %0d",
                    cycles, start_ready, in_ready, out_valid, out_data, out_last,
                    expected_start, expected_input, expected_valid, expected_data[7:0], expected_last);
            @(posedge clk);
            #1;
            if (rst_n && expected_valid && !out_ready)
                if ({out_valid, out_data, out_last} !== {1'b1, expected_data[7:0], expected_last[0]})
                    $fatal(1, "output changed while stalled at cycle %0d", cycles);
            cycles = cycles + 1;
        end
        $fclose(vectors);
        if (!cycles) $fatal(1, "empty test");
        $display("PASS: engine ACC_WIDTH=%0d, %0d protocol cycles", ACC_WIDTH, cycles);
        $finish;
    end
    initial begin
        #1000000;
        $fatal(1, "engine test timed out");
    end
endmodule
