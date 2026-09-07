// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

module tb_mac;
    parameter integer ACC_WIDTH = 20;
    reg clk = 0;
    reg rst_n = 1;
    reg clear = 0;
    reg enable = 0;
    reg load = 0;
    reg signed [ACC_WIDTH-1:0] load_value = 0;
    reg signed [3:0] activation = 0;
    reg signed [3:0] weight = 0;
    wire signed [ACC_WIDTH-1:0] accumulator;
    reg signed [ACC_WIDTH-1:0] expected = 0;
    integer a, w, i;
    integer checks = 0;

    mac #(.ACC_WIDTH(ACC_WIDTH)) dut (
        .clk(clk), .rst_n(rst_n), .clear(clear), .enable(enable),
        .load(load), .load_value(load_value),
        .activation(activation), .weight(weight), .accumulator(accumulator)
    );
    always #5 clk = ~clk;

    task check_result;
        begin
            if (accumulator !== expected)
                $fatal(1, "check %0d: got %0d, expected %0d", checks, accumulator, expected);
            checks = checks + 1;
        end
    endtask

    task step;
        input integer next_a, next_w;
        input next_enable, next_clear;
        begin
            @(negedge clk);
            activation = next_a;
            weight = next_w;
            enable = next_enable;
            clear = next_clear;
            // Integer reference, truncated only at the accumulator.
            if (next_clear)
                expected = 0;
            else if (next_enable)
                expected = $signed(expected) + next_a * next_w;
            @(posedge clk);
            #1;
            check_result;
        end
    endtask

    task seed;
        input integer value;
        input clear_also;
        begin
            @(negedge clk);
            load = 1; load_value = value; enable = 1; clear = clear_also;
            activation = 7; weight = 7;
            expected = clear_also ? 0 : value;
            @(posedge clk); #1; check_result;
            @(negedge clk); load = 0; enable = 0; clear = 0;
        end
    endtask

    initial begin
        // Assert reset away from a clock edge to verify asynchronous behavior.
        #2 rst_n = 0;
        #1 check_result;
        @(negedge clk);
        rst_n = 1;

        seed(-7, 0); // Load wins over multiply-accumulate.
        step(1, 1, 1, 0);
        seed(63, 1); // Clear wins over load.
        // Every signed operand pair, including -8 * -8 and negative products.
        for (a = -8; a <= 7; a = a + 1)
            for (w = -8; w <= 7; w = w + 1) begin
                step(0, 0, 0, 1);
                step(a, w, 1, 0);
                step(-8, 7, 0, 0); // Stall must preserve the result.
            end

        // Consecutive products and full MNIST input length at both extrema.
        step(0, 0, 0, 1);
        for (i = 0; i < 784; i = i + 1)
            step(-8, -8, 1, 0);
        step(0, 0, 0, 1);
        for (i = 0; i < 784; i = i + 1)
            step(-8, 7, 1, 0);
        for (i = 0; i < 784; i = i + 1)
            step((i % 16) - 8, ((i * 7) % 16) - 8, (i % 5) != 0, 0);

        // Clear wins over enable; clear also works while disabled.
        step(7, 7, 1, 1);
        step(7, 7, 1, 0);
        step(7, 7, 0, 1);
        step(-8, 7, 1, 0);
        #1 rst_n = 0;
        expected = 0;
        #1 check_result;
        @(posedge clk);
        #1 check_result;
        @(negedge clk);
        enable = 0;
        rst_n = 1;
        step(7, -8, 1, 0);

        $display("PASS: MAC ACC_WIDTH=%0d, %0d checks", ACC_WIDTH, checks);
        $finish;
    end
endmodule
