// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

// Synchronous byte-to-operand assembler. The pin wrapper supplies a CDC-safe
// byte handshake. See docs/input_protocol.md for commands and packet format.
module input_processor (
    input wire clk,
    input wire rst_n,
    input wire byte_valid,
    output wire byte_ready,
    input wire byte_command,
    input wire [7:0] byte_data,
    output wire engine_start,
    output wire engine_start_bias,
    output wire engine_start_relu,
    output wire bias_valid,
    input wire bias_ready,
    output wire signed [19:0] bias_value,
    input wire engine_start_ready,
    output wire operand_valid,
    input wire operand_ready,
    output reg signed [3:0] activation,
    output reg [15:0] weights,
    output reg operand_last,
    output reg frame_open,
    output reg protocol_error
);
    localparam [2:0] HEADER = 0, WEIGHTS01 = 1, WEIGHTS23 = 2, PENDING = 3,
                     BIAS0 = 4, BIAS1 = 5, BIAS2 = 6, BIAS_PENDING = 7;
    reg [2:0] phase;
    reg [1:0] bias_index;
    wire accept_byte;
    wire can_start;
    assign byte_ready = rst_n && (phase != PENDING) && (phase != BIAS_PENDING);
    assign accept_byte = byte_valid && byte_ready;
    assign can_start = engine_start_ready && !frame_open && (phase == HEADER);
    // START commands encode bias in bit 1 and ReLU in bit 2; other bits are fixed.
    assign engine_start = accept_byte && byte_command &&
                          ((byte_data & 8'hf9) == 8'h01) && can_start;
    assign engine_start_bias = engine_start && byte_data[1];
    assign engine_start_relu = engine_start && byte_data[2];
    assign bias_valid = rst_n && (phase == BIAS_PENDING);
    // Reuse the tuple staging registers while loading biases; no separate bank.
    assign bias_value = {activation, weights};
    assign operand_valid = rst_n && (phase == PENDING);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            phase <= HEADER;
            bias_index <= 0;
            activation <= 0;
            weights <= 0;
            operand_last <= 0;
            frame_open <= 0;
            protocol_error <= 0;
        end else begin
            if (bias_valid && bias_ready) begin
                if (bias_index == 2'd3) phase <= HEADER;
                else begin
                    bias_index <= bias_index + 1'b1;
                    phase <= BIAS0;
                end
            end
            if (operand_valid && operand_ready) begin
                phase <= HEADER;
                if (operand_last) frame_open <= 0;
            end
            if (accept_byte) begin
                if (byte_command) begin
                    case (byte_data)
                        8'h01, 8'h05: if (can_start) frame_open <= 1;
                               else protocol_error <= 1;
                        8'h02: protocol_error <= 0;
                        8'h03, 8'h07: if (can_start) begin
                            frame_open <= 1;
                            bias_index <= 0;
                            phase <= BIAS0;
                        end else protocol_error <= 1;
                        default: protocol_error <= 1;
                    endcase
                end else if (!frame_open) begin
                    protocol_error <= 1;
                end else begin
                    case (phase)
                        BIAS0: begin
                            weights[7:0] <= byte_data;
                            phase <= BIAS1;
                        end
                        BIAS1: begin
                            weights[15:8] <= byte_data;
                            phase <= BIAS2;
                        end
                        BIAS2: begin
                            // Biases use canonical sign extension from 20 to 24 bits.
                            if (byte_data[7:4] != {4{byte_data[3]}}) protocol_error <= 1;
                            else begin
                                activation <= byte_data[3:0];
                                phase <= BIAS_PENDING;
                            end
                        end
                        HEADER: begin
                            if (byte_data[7:5] != 0) protocol_error <= 1;
                            else begin
                                activation <= byte_data[3:0];
                                operand_last <= byte_data[4];
                                phase <= WEIGHTS01;
                            end
                        end
                        WEIGHTS01: begin
                            weights[7:0] <= byte_data;
                            phase <= WEIGHTS23;
                        end
                        WEIGHTS23: begin
                            weights[15:8] <= byte_data;
                            phase <= PENDING;
                        end
                        default: protocol_error <= 1;
                    endcase
                end
            end
        end
    end
endmodule
