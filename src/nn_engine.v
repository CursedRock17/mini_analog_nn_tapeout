// SPDX-License-Identifier: Apache-2.0
`default_nettype none
`timescale 1ns / 1ps

// Four signed 4-bit MACs, one shared activation per accepted input beat.
// ACC_WIDTH >= 8. See docs/engine.md for the stream and byte-order contract.
module nn_engine #(
    parameter integer ACC_WIDTH = 20
) (
    input  wire clk,
    input  wire rst_n,
    input  wire start,
    output wire start_ready,
    input  wire start_with_bias,
    input  wire start_with_relu,
    input  wire bias_valid,
    output wire bias_ready,
    input  wire signed [ACC_WIDTH-1:0] bias_value,
    input  wire in_valid,
    output wire in_ready,
    input  wire in_last,
    input  wire signed [3:0] activation,
    input  wire [15:0] weights,
    output wire out_valid,
    input  wire out_ready,
    output wire [7:0] out_data,
    output wire out_last
);
    localparam [1:0] IDLE = 2'd0, CLEAR = 2'd1, RUN = 2'd2, OUTPUT = 2'd3;
    localparam integer RESULT_BYTES = (ACC_WIDTH + 7) / 8;
    localparam integer PAD_WIDTH = RESULT_BYTES * 8;
    localparam integer BYTE_INDEX_WIDTH = (RESULT_BYTES > 1) ? $clog2(RESULT_BYTES) : 1;
    localparam integer LAST_BYTE = RESULT_BYTES - 1;

    reg [1:0] state;
    reg bias_mode;
    reg relu_mode;
    reg [1:0] lane_index;
    reg [BYTE_INDEX_WIDTH-1:0] byte_index;
    wire accept_input;
    wire clear_macs;
    wire [4*ACC_WIDTH-1:0] sums;
    reg signed [ACC_WIDTH-1:0] selected_sum;
    wire signed [ACC_WIDTH-1:0] rectified_sum;
    wire signed [ACC_WIDTH-1:0] activated_sum;
    wire signed [PAD_WIDTH-1:0] padded_sum;
    wire final_byte;

    assign start_ready = rst_n && (state == IDLE);
    assign in_ready = rst_n && (state == RUN);
    assign out_valid = rst_n && (state == OUTPUT);
    assign accept_input = in_valid && in_ready;
    // Clear once at START, then optionally seed each lane with its bias.
    assign clear_macs = start && start_ready;
    assign bias_ready = rst_n && (state == CLEAR) && bias_mode;
    assign final_byte = (byte_index == LAST_BYTE[BYTE_INDEX_WIDTH-1:0]);
    assign out_last = out_valid && (lane_index == 2'd3) && final_byte;

    genvar lane;
    generate
        for (lane = 0; lane < 4; lane = lane + 1) begin : lanes
            mac #(.DATA_WIDTH(4), .ACC_WIDTH(ACC_WIDTH)) lane_mac (
                .clk(clk), .rst_n(rst_n), .clear(clear_macs), .enable(accept_input),
                .load(bias_valid && bias_ready && (lane_index == lane)),
                .load_value(bias_value),
                .activation(activation), .weight($signed(weights[lane*4 +: 4])),
                .accumulator(sums[lane*ACC_WIDTH +: ACC_WIDTH])
            );
        end
    endgenerate

    always @* begin
        case (lane_index)
            2'd0: selected_sum = sums[0*ACC_WIDTH +: ACC_WIDTH];
            2'd1: selected_sum = sums[1*ACC_WIDTH +: ACC_WIDTH];
            2'd2: selected_sum = sums[2*ACC_WIDTH +: ACC_WIDTH];
            2'd3: selected_sum = sums[3*ACC_WIDTH +: ACC_WIDTH];
            default: selected_sum = {ACC_WIDTH{1'b0}};
        endcase
    end
    // Share one full-width ReLU across lanes after all products and bias are accumulated.
    relu #(.DATA_WIDTH(ACC_WIDTH)) activation_stage (
        .value_in(selected_sum), .value_out(rectified_sum)
    );
    // Preserve raw signed results when this job bypasses activation.
    assign activated_sum = relu_mode ? rectified_sum : selected_sum;
    // Sign-extend the activated result to whole bytes, least-significant byte first.
    assign padded_sum = {{(PAD_WIDTH-ACC_WIDTH){activated_sum[ACC_WIDTH-1]}}, activated_sum};
    assign out_data = out_valid ? padded_sum[byte_index*8 +: 8] : 8'b0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            bias_mode <= 0;
            relu_mode <= 0;
            lane_index <= 0;
            byte_index <= 0;
        end else begin
            case (state)
                IDLE: if (start) begin
                    state <= CLEAR;
                    bias_mode <= start_with_bias;
                    // Latch activation only on an accepted start and hold it through readout.
                    relu_mode <= start_with_relu;
                    lane_index <= 0;
                    byte_index <= 0;
                end
                CLEAR: begin
                    if (!bias_mode) state <= RUN;
                    else if (bias_valid && bias_ready) begin
                        if (lane_index == 2'd3) begin
                            lane_index <= 0;
                            state <= RUN;
                        end else lane_index <= lane_index + 1'b1;
                    end
                end
                RUN: if (accept_input && in_last) state <= OUTPUT;
                OUTPUT: if (out_ready) begin
                    if (final_byte) begin
                        byte_index <= 0;
                        if (lane_index == 2'd3)
                            state <= IDLE;
                        else
                            lane_index <= lane_index + 1'b1;
                    end else
                        byte_index <= byte_index + 1'b1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
