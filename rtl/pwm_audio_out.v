`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// pwm_audio_out
//   First-order delta-sigma modulator running at the full 100 MHz clock.
//   The signed 16-bit sample is converted to offset binary u = sample + 32768;
//   every clock acc += u and the carry out is the output bit. Over any 2^16
//   consecutive clocks with a constant input, the number of ones is exactly u.
//   Quantisation noise is pushed far above the audio band (OSR = 3200 at
//   31.25 kHz) and is removed by the board's analog low-pass filter.
//
//   pwm_out is a push-pull logic level; the top level drives AUD_PWM open-drain.
// -----------------------------------------------------------------------------
module pwm_audio_out (
    input  wire               clk,
    input  wire               rst,
    input  wire signed [15:0] sample_in,
    output reg                pwm_out
);
    reg  [15:0] acc;
    wire [15:0] u   = {~sample_in[15], sample_in[14:0]};   // offset binary
    wire [16:0] sum = {1'b0, acc} + {1'b0, u};

    always @(posedge clk) begin
        if (rst) begin
            acc     <= 16'd0;
            pwm_out <= 1'b0;
        end else begin
            acc     <= sum[15:0];
            pwm_out <= sum[16];
        end
    end
endmodule
