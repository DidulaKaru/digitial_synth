`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// step_sequencer
//   16-step programmable sequencer with an exact BPM tick generator.
//
//   Tempo: steps are 16th notes (4 per beat). Every clock acc += bpm; when
//   acc >= STEP_DIV (= CLK_HZ * 15) the sequencer advances one step and
//   subtracts STEP_DIV. Step rate = bpm / 15 Hz exactly, no divider needed.
//
//   Pattern: 16 x 8 bits, [7] = gate enable, [6:0] = MIDI note.
//   gate is high for the first half of every enabled step.
//
//   Controls (one-clock pulses):
//     run_toggle : start (from step 0) / stop
//     btn_left   : running -> BPM - BPM_STEP ; stopped -> edit cursor - 1
//     btn_right  : running -> BPM + BPM_STEP ; stopped -> pattern[cursor] <=
//                  step_data_in, cursor + 1
// -----------------------------------------------------------------------------
module step_sequencer #(
    parameter CLK_HZ      = 100000000,
    parameter BPM_MIN     = 40,
    parameter BPM_MAX     = 240,
    parameter BPM_DEFAULT = 120,
    parameter BPM_STEP    = 4
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        run_toggle,
    input  wire        btn_left,
    input  wire        btn_right,
    input  wire [7:0]  step_data_in,
    output reg         running,
    output reg  [3:0]  step_idx,
    output reg  [3:0]  edit_idx,
    output wire [15:0] step_leds,
    output reg  [7:0]  bpm,
    output reg  [6:0]  note,
    output reg         gate,
    output reg         step_tick
);
    localparam [31:0] STEP_DIV  = CLK_HZ * 15;
    localparam [31:0] GATE_LEN  = STEP_DIV / 2;

    // Built-in demo pattern (A minor arpeggio with two rests)
    function [7:0] default_step;
        input [3:0] i;
        begin
            case (i)
                4'd0:  default_step = {1'b1, 7'd57};  // A3
                4'd1:  default_step = {1'b1, 7'd60};  // C4
                4'd2:  default_step = {1'b1, 7'd64};  // E4
                4'd3:  default_step = {1'b1, 7'd69};  // A4
                4'd4:  default_step = {1'b1, 7'd72};  // C5
                4'd5:  default_step = {1'b1, 7'd69};  // A4
                4'd6:  default_step = {1'b1, 7'd64};  // E4
                4'd7:  default_step = {1'b0, 7'd60};  // rest
                4'd8:  default_step = {1'b1, 7'd53};  // F3
                4'd9:  default_step = {1'b1, 7'd57};  // A3
                4'd10: default_step = {1'b1, 7'd60};  // C4
                4'd11: default_step = {1'b1, 7'd65};  // F4
                4'd12: default_step = {1'b1, 7'd55};  // G3
                4'd13: default_step = {1'b1, 7'd59};  // B3
                4'd14: default_step = {1'b1, 7'd62};  // D4
                default: default_step = {1'b0, 7'd67}; // rest
            endcase
        end
    endfunction

    reg [7:0]  pattern [0:15];
    reg [31:0] acc;
    integer    i;

    wire [31:0] acc_next = acc + {24'd0, bpm};
    wire [7:0]  cur_step = pattern[step_idx];

    assign step_leds = running ? (16'd1 << step_idx) : (16'd1 << edit_idx);

    always @(posedge clk) begin
        if (rst) begin
            running   <= 1'b0;
            step_idx  <= 4'd0;
            edit_idx  <= 4'd0;
            bpm       <= BPM_DEFAULT;
            acc       <= 32'd0;
            step_tick <= 1'b0;
            gate      <= 1'b0;
            note      <= 7'd0;
            for (i = 0; i < 16; i = i + 1)
                pattern[i] <= default_step(i);
        end else begin
            step_tick <= 1'b0;

            // ---- transport + tempo accumulator ----
            if (run_toggle) begin
                if (running) begin
                    running <= 1'b0;
                end else begin
                    running   <= 1'b1;
                    step_idx  <= 4'd0;
                    acc       <= 32'd0;
                    step_tick <= 1'b1;
                end
            end else if (running) begin
                if (acc_next >= STEP_DIV) begin
                    acc       <= acc_next - STEP_DIV;
                    step_idx  <= step_idx + 4'd1;
                    step_tick <= 1'b1;
                end else begin
                    acc <= acc_next;
                end
            end

            // ---- buttons ----
            if (running) begin
                if (btn_right)
                    bpm <= (bpm + BPM_STEP > BPM_MAX) ? BPM_MAX[7:0] : bpm + BPM_STEP[7:0];
                else if (btn_left)
                    bpm <= (bpm < BPM_MIN + BPM_STEP) ? BPM_MIN[7:0] : bpm - BPM_STEP[7:0];
            end else begin
                if (btn_right) begin
                    pattern[edit_idx] <= step_data_in;
                    edit_idx          <= edit_idx + 4'd1;
                end else if (btn_left) begin
                    edit_idx <= edit_idx - 4'd1;
                end
            end

            // ---- outputs (registered) ----
            // step_idx and acc are read in the same cycle, so the gate can
            // never carry the previous step's enable bit into a new step.
            gate <= running && !run_toggle && cur_step[7] && (acc < GATE_LEN);
            note <= running ? cur_step[6:0] : step_data_in[6:0];
        end
    end
endmodule
