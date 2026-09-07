// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

// SKY 26c digital pin wrapper. Asynchronous, four-phase byte handshakes;
// bundled data must obey the setup/hold contract in docs/input_protocol.md.
module tt_um_mini_nn (
    input wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input wire ena,
    input wire clk,
    input wire rst_n
);
    wire reset_async_n = rst_n && ena;
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_sync;
    (* ASYNC_REG = "TRUE" *) reg [1:0] request_sync;
    (* ASYNC_REG = "TRUE" *) reg [1:0] read_ack_sync;
    wire reset_n = reset_sync[1];
    reg receive_ack;
    reg transmit_wait_low;
    wire byte_valid, byte_ready;
    wire engine_start, engine_start_ready, engine_start_bias, engine_start_relu;
    wire bias_valid, bias_ready;
    wire signed [19:0] bias_value;
    wire operand_valid, operand_ready, operand_last;
    wire signed [3:0] activation;
    wire [15:0] weights;
    wire frame_open, protocol_error;
    wire result_valid, result_ready, result_last;
    wire [7:0] result_data;
    wire transmit_valid;

    // Asynchronous assertion, two-edge synchronized release. No gated clock.
    always @(posedge clk or negedge reset_async_n) begin
        if (!reset_async_n) reset_sync <= 0;
        else reset_sync <= {reset_sync[0], 1'b1};
    end
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            request_sync <= 0;
            read_ack_sync <= 0;
        end else begin
            request_sync <= {request_sync[0], uio_in[0]};
            read_ack_sync <= {read_ack_sync[0], uio_in[3]};
        end
    end
    assign byte_valid = reset_n && request_sync[1] && !receive_ack;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) receive_ack <= 0;
        else if (!request_sync[1]) receive_ack <= 0;
        else if (byte_valid && byte_ready) receive_ack <= 1;
    end

    input_processor input_stage (
        .clk(clk), .rst_n(reset_n), .byte_valid(byte_valid), .byte_ready(byte_ready),
        .byte_command(uio_in[2]), .byte_data(ui_in), .engine_start(engine_start),
        .engine_start_ready(engine_start_ready), .engine_start_bias(engine_start_bias),
        .engine_start_relu(engine_start_relu),
        .bias_valid(bias_valid), .bias_ready(bias_ready), .bias_value(bias_value),
        .operand_valid(operand_valid),
        .operand_ready(operand_ready), .activation(activation), .weights(weights),
        .operand_last(operand_last), .frame_open(frame_open), .protocol_error(protocol_error)
    );
    nn_engine engine (
        .clk(clk), .rst_n(reset_n), .start(engine_start), .start_ready(engine_start_ready),
        .start_with_bias(engine_start_bias), .start_with_relu(engine_start_relu),
        .bias_valid(bias_valid),
        .bias_ready(bias_ready), .bias_value(bias_value),
        .in_valid(operand_valid), .in_ready(operand_ready), .in_last(operand_last),
        .activation(activation), .weights(weights), .out_valid(result_valid),
        .out_ready(result_ready), .out_data(result_data), .out_last(result_last)
    );

    // Each host ACK consumes exactly one byte, then must return low before
    // another byte is offered. This prevents a slow ACK from draining results.
    assign transmit_valid = reset_n && result_valid && !transmit_wait_low;
    assign result_ready = transmit_valid && read_ack_sync[1];
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) transmit_wait_low <= 0;
        else if (result_ready) transmit_wait_low <= 1;
        else if (!read_ack_sync[1]) transmit_wait_low <= 0;
    end
    assign uo_out = transmit_valid ? result_data : 8'b0;
    assign uio_out = {protocol_error && reset_n,
                     engine_start_ready && !frame_open && !transmit_wait_low && reset_n,
                     result_last && transmit_valid, transmit_valid,
                     1'b0, 1'b0, receive_ack && reset_n, 1'b0};
    assign uio_oe = ena ? 8'hf2 : 8'h00;
    wire _unused = &{uio_in[7:4], uio_in[1], 1'b0};
endmodule
