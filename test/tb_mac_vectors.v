// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

// File-driven scoreboard: expected values come from the Python vector model.
module tb_mac_vectors;
    parameter integer DATA_WIDTH = 4;
    parameter integer ACC_WIDTH = 20;
    reg clk = 0;
    reg rst_n = 1;
    reg clear = 0;
    reg enable = 0;
    reg signed [DATA_WIDTH-1:0] activation = 0;
    reg signed [DATA_WIDTH-1:0] weight = 0;
    wire signed [ACC_WIDTH-1:0] accumulator;
    reg signed [ACC_WIDTH-1:0] previous = 0;
    reg [4095:0] vector_path;
    integer vectors, fields, cycles;
    integer reset_value, clear_value, enable_value, a_value, w_value, expected;

    mac #(.DATA_WIDTH(DATA_WIDTH), .ACC_WIDTH(ACC_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n), .clear(clear), .enable(enable),
        .load(1'b0), .load_value({ACC_WIDTH{1'b0}}),
        .activation(activation), .weight(weight), .accumulator(accumulator)
    );
    always #5 clk = ~clk;

    initial begin
        if (!$value$plusargs("VECTORS=%s", vector_path))
            $fatal(1, "missing VECTORS file");
        vectors = $fopen(vector_path, "r");
        if (!vectors) $fatal(1, "cannot open vectors");
        cycles = 0;
        while (!$feof(vectors)) begin
            fields = $fscanf(vectors, "%d %d %d %d %d %d\n",
                reset_value, clear_value, enable_value, a_value, w_value, expected);
            if (fields != 6) $fatal(1, "malformed vector at cycle %0d", cycles);
            @(negedge clk);
            rst_n = reset_value[0];
            clear = clear_value[0];
            enable = enable_value[0];
            activation = a_value[DATA_WIDTH-1:0];
            weight = w_value[DATA_WIDTH-1:0];
            #1;
            if (!rst_n) begin
                if (accumulator !== {ACC_WIDTH{1'b0}})
                    $fatal(1, "asynchronous reset failed at cycle %0d", cycles);
            end else if (accumulator !== previous)
                $fatal(1, "output changed before rising edge at cycle %0d", cycles);
            @(posedge clk);
            #1;
            if (accumulator !== expected[ACC_WIDTH-1:0])
                $fatal(1, "cycle %0d: got %0d expected %0d (rst_n=%0d clear=%0d enable=%0d a=%0d w=%0d)",
                    cycles, accumulator, expected, rst_n, clear, enable, activation, weight);
            previous = accumulator;
            cycles = cycles + 1;
        end
        $fclose(vectors);
        if (!cycles) $fatal(1, "empty vector file");
        $display("PASS: %0d model-scored cycles, DATA_WIDTH=%0d ACC_WIDTH=%0d", cycles, DATA_WIDTH, ACC_WIDTH);
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "vector test timed out");
    end
endmodule
