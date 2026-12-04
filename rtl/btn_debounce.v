`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// btn_debounce
//   N independent pushbutton debouncers.
//   - 2-flop synchroniser per input (inputs are asynchronous board pins)
//   - per-button counter: the synchronised input must differ from the current
//     debounced level for STABLE_CYCLES consecutive clocks before the level
//     flips. Any bounce back to the old level restarts the count.
//   - btn_rise: one-clock pulse when the debounced level goes 0 -> 1.
// -----------------------------------------------------------------------------
module btn_debounce #(
    parameter N             = 5,
    parameter STABLE_CYCLES = 1000000   // 10 ms @ 100 MHz
) (
    input  wire         clk,
    input  wire         rst,
    input  wire [N-1:0] btn_in,
    output reg  [N-1:0] btn_level,
    output wire [N-1:0] btn_rise
);
    localparam CW = (STABLE_CYCLES < 2) ? 1 : $clog2(STABLE_CYCLES);

    reg [N-1:0] sync0, sync1;
    reg [N-1:0] level_d;
    reg [CW-1:0] cnt [0:N-1];

    always @(posedge clk) begin
        if (rst) begin
            sync0 <= {N{1'b0}};
            sync1 <= {N{1'b0}};
        end else begin
            sync0 <= btn_in;
            sync1 <= sync0;
        end
    end

    genvar i;
    generate
        for (i = 0; i < N; i = i + 1) begin : g_btn
            always @(posedge clk) begin
                if (rst) begin
                    cnt[i]       <= {CW{1'b0}};
                    btn_level[i] <= 1'b0;
                end else if (sync1[i] == btn_level[i]) begin
                    cnt[i] <= {CW{1'b0}};
                end else if (cnt[i] == STABLE_CYCLES - 1) begin
                    cnt[i]       <= {CW{1'b0}};
                    btn_level[i] <= sync1[i];
                end else begin
                    cnt[i] <= cnt[i] + 1'b1;
                end
            end
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) level_d <= {N{1'b0}};
        else     level_d <= btn_level;
    end

    assign btn_rise = btn_level & ~level_d;
endmodule
