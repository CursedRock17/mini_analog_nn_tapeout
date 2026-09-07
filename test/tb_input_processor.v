// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps
module tb_input_processor;
    reg clk = 0, rst_n = 1, byte_valid = 0, byte_command = 0;
    reg [7:0] byte_data = 0;
    reg engine_start_ready = 1, operand_ready = 0;
    wire byte_ready, engine_start, operand_valid, operand_last, frame_open, protocol_error;
    wire signed [3:0] activation;
    wire [15:0] weights;
    wire bias_valid, engine_start_bias, engine_start_relu;
    wire signed [19:0] bias_value;
    reg bias_ready = 0;
    input_processor dut (
        .clk(clk), .rst_n(rst_n), .byte_valid(byte_valid), .byte_ready(byte_ready),
        .byte_command(byte_command), .byte_data(byte_data), .engine_start(engine_start),
        .engine_start_ready(engine_start_ready), .engine_start_bias(engine_start_bias),
        .engine_start_relu(engine_start_relu),
        .bias_valid(bias_valid), .bias_ready(bias_ready), .bias_value(bias_value), .operand_valid(operand_valid),
        .operand_ready(operand_ready), .activation(activation), .weights(weights),
        .operand_last(operand_last), .frame_open(frame_open), .protocol_error(protocol_error)
    );
    always #5 clk = ~clk;
    task send;
        input command;
        input [7:0] data;
        begin
            @(negedge clk);
            byte_valid = 1; byte_command = command; byte_data = data;
            #1;
            if (!byte_ready) $fatal(1, "unexpected input stall");
            if (command && ((data & 8'hf9) == 8'h01)) begin
                if (engine_start !== (engine_start_ready && !frame_open))
                    $fatal(1, "incorrect start acceptance");
                if (engine_start_bias !== (engine_start && data[1]) ||
                    engine_start_relu !== (engine_start && data[2]))
                    $fatal(1, "incorrect start mode");
            end
            @(posedge clk); #1; byte_valid = 0;
        end
    endtask
    initial begin
        #1 rst_n = 0; #1;
        @(negedge clk); rst_n = 1;
        send(1, 5);
        send(0, 8'h18); send(0, 8'h78); send(0, 8'hf0);
        if (!operand_valid || !operand_last || activation != -8 || weights != 16'hf078)
            $fatal(1, "incorrect tuple assembly");
        @(negedge clk); byte_valid = 1; byte_data = 8'hff;
        repeat (8) begin
            @(posedge clk); #1;
            if (byte_ready || !operand_valid || !operand_last || activation != -8 || weights != 16'hf078 || protocol_error)
                $fatal(1, "pending operand changed under backpressure");
        end
        @(negedge clk); byte_valid = 0; operand_ready = 1;
        @(posedge clk); #1;
        if (operand_valid || frame_open || !byte_ready) $fatal(1, "last tuple did not finish frame");
        // Busy engine rejects START and latches an error without opening a frame.
        engine_start_ready = 0;
        send(1, 1);
        if (frame_open || !protocol_error || engine_start) $fatal(1, "busy start was accepted");
        send(1, 2);
        if (protocol_error) $fatal(1, "clear error failed");
        engine_start_ready = 1;
        send(1, 7);
        send(0, 8'hff); send(0, 8'hff); send(0, 8'hff);
        if (!bias_valid || bias_value != -1 || operand_valid) $fatal(1, "bias assembly failed");
        repeat (5) begin
            @(posedge clk); #1;
            if (byte_ready || !bias_valid || bias_value != -1) $fatal(1, "bias changed while stalled");
        end
        @(negedge clk); bias_ready = 1;
        @(posedge clk); #1;
        if (bias_valid || !byte_ready || !frame_open) $fatal(1, "bias acceptance failed");
        $display("PASS: input assembler backpressure and busy-start checks");
        $finish;
    end
    initial begin #10000; $fatal(1, "timeout"); end
endmodule
