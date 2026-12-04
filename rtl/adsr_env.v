`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// adsr_env
//   ADSR envelope generator + VCA. Advances once per sample_tick.
//   - 24-bit envelope accumulator, env = acc[23:8]
//   - Attack : linear, acc += A_INC          (time = 2^24 / A_INC samples)
//   - Decay  : exponential toward sustain, acc -= ((acc - sus) >> D_SHIFT) + 1
//   - Release: exponential toward 0,       acc -= (acc >> R_SHIFT) + 1
//              ends (IDLE) once acc < 2^14 (-60 dB)
//   - Rising gate re-enters ATTACK from the current level (click-free retrigger)
//   - Falling gate enters RELEASE from any active state.
//   - VCA: sample_out = (sample_in * env) >>> 16, registered on each tick.
// -----------------------------------------------------------------------------
module adsr_env (
    input  wire               clk,
    input  wire               rst,
    input  wire               sample_tick,
    input  wire               gate,
    input  wire [3:0]         preset,
    input  wire signed [15:0] sample_in,
    output wire [15:0]        env,
    output reg  [2:0]         state,
    output reg  signed [15:0] sample_out
);
    localparam [2:0] S_IDLE = 3'd0, S_ATTACK = 3'd1, S_DECAY = 3'd2,
                     S_SUSTAIN = 3'd3, S_RELEASE = 3'd4;
    localparam [23:0] ACC_MAX   = 24'hFFFFFF;
    localparam [23:0] REL_FLOOR = 24'h004000;

    // Preset table: {A_INC[23:0], D_SHIFT[3:0], SUSTAIN[7:0], R_SHIFT[3:0]}
    function [39:0] preset_rom;
        input [3:0] p;
        begin
            case (p)                 //  A_INC          D       SUS       R
                4'd0:  preset_rom = {24'd541201,  4'd11, 8'd0,   4'd10}; // Pluck
                4'd1:  preset_rom = {24'd268435,  4'd13, 8'd64,  4'd12}; // Piano
                4'd2:  preset_rom = {24'd541201,  4'd8,  8'd255, 4'd9 }; // Organ
                4'd3:  preset_rom = {24'd1074,    4'd14, 8'd191, 4'd15}; // Pad
                4'd4:  preset_rom = {24'd2684,    4'd13, 8'd217, 4'd13}; // Strings
                4'd5:  preset_rom = {24'd10737,   4'd11, 8'd179, 4'd11}; // Brass
                4'd6:  preset_rom = {24'd16777215,4'd9,  8'd0,   4'd9 }; // Perc
                4'd7:  preset_rom = {24'd537,     4'd15, 8'd255, 4'd14}; // Swell
                4'd8:  preset_rom = {24'd541201,  4'd10, 8'd128, 4'd8 }; // Staccato
                4'd9:  preset_rom = {24'd26844,   4'd12, 8'd102, 4'd12}; // Soft key
                4'd10: preset_rom = {24'd541201,  4'd14, 8'd0,   4'd13}; // Long pluck
                4'd11: preset_rom = {24'd16777215,4'd8,  8'd255, 4'd8 }; // Gate
                4'd12: preset_rom = {24'd5369,    4'd12, 8'd153, 4'd12}; // Bow
                4'd13: preset_rom = {24'd16777215,4'd8,  8'd0,   4'd8 }; // Blip
                4'd14: preset_rom = {24'd1790,    4'd13, 8'd230, 4'd14}; // Choir
                default: preset_rom = {24'd268,   4'd15, 8'd255, 4'd15}; // Drone
            endcase
        end
    endfunction

    wire [39:0] pr      = preset_rom(preset);
    wire [23:0] a_inc   = pr[39:16];
    wire [3:0]  d_shift = pr[15:12];
    wire [23:0] sus     = {pr[11:4], pr[11:4], pr[11:4]};
    wire [3:0]  r_shift = pr[3:0];

    reg  [23:0] acc;
    reg         gate_d;
    reg         trig_pend;

    wire [24:0] att_sum  = {1'b0, acc} + {1'b0, a_inc};
    wire [23:0] dec_diff = acc - sus;
    wire [23:0] dec_step = (dec_diff >> d_shift) + 24'd1;
    wire [23:0] rel_step = (acc >> r_shift) + 24'd1;

    assign env = acc[23:8];

    // VCA
    wire signed [32:0] prod = sample_in * $signed({1'b0, env});

    always @(posedge clk) begin
        if (rst) begin
            acc        <= 24'd0;
            state      <= S_IDLE;
            gate_d     <= 1'b0;
            trig_pend  <= 1'b0;
            sample_out <= 16'sd0;
        end else begin
            gate_d <= gate;
            if (gate && !gate_d)
                trig_pend <= 1'b1;

            if (sample_tick) begin
                sample_out <= prod[31:16];

                if (trig_pend || (gate && !gate_d)) begin
                    trig_pend <= 1'b0;
                    state     <= S_ATTACK;
                end else begin
                    case (state)
                        S_IDLE: acc <= 24'd0;

                        S_ATTACK:
                            if (!gate) state <= S_RELEASE;
                            else if (att_sum[24]) begin
                                acc   <= ACC_MAX;
                                state <= S_DECAY;
                            end else
                                acc <= att_sum[23:0];

                        S_DECAY:
                            if (!gate) state <= S_RELEASE;
                            else if (acc <= sus || dec_diff <= dec_step) begin
                                acc   <= sus;
                                state <= S_SUSTAIN;
                            end else
                                acc <= acc - dec_step;

                        S_SUSTAIN:
                            if (!gate) state <= S_RELEASE;
                            else       acc   <= sus;    // follows live preset changes

                        S_RELEASE:
                            if (acc < REL_FLOOR || acc <= rel_step) begin
                                acc   <= 24'd0;
                                state <= S_IDLE;
                            end else
                                acc <= acc - rel_step;

                        default: state <= S_IDLE;
                    endcase
                end
            end
        end
    end
endmodule
