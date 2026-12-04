`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// seven_seg_mux
//   Time-multiplexed driver for the Nexys A7 8-digit common-anode display.
//   All outputs are active-low and registered (glitch-free on the pins).
//
//   glyphs : 8 x 5-bit glyph codes, digit i = glyphs[5*i+4 : 5*i],
//            digit 0 is the rightmost digit (AN[0]).
//   Glyph codes: 0-15 hex (0-9, A, b, C, d, E, F), 16 blank, 17 'G', 18 '-'.
//   seg_n = {CG, CF, CE, CD, CC, CB, CA}
// -----------------------------------------------------------------------------
module seven_seg_mux #(
    parameter REFRESH_DIV = 100000      // clocks per digit (1 ms @ 100 MHz)
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [39:0] glyphs,
    input  wire [7:0]  dp_en,
    output reg  [6:0]  seg_n,
    output reg         dp_n,
    output reg  [7:0]  an_n
);
    localparam GLYPH_BLANK = 5'd16;
    localparam GLYPH_G     = 5'd17;
    localparam GLYPH_DASH  = 5'd18;
    localparam RW = (REFRESH_DIV < 2) ? 1 : $clog2(REFRESH_DIV);

    // Active-high segment pattern {g,f,e,d,c,b,a}
    function [6:0] decode;
        input [4:0] code;
        begin
            case (code)
                5'd0:  decode = 7'b0111111;
                5'd1:  decode = 7'b0000110;
                5'd2:  decode = 7'b1011011;
                5'd3:  decode = 7'b1001111;
                5'd4:  decode = 7'b1100110;
                5'd5:  decode = 7'b1101101;
                5'd6:  decode = 7'b1111101;
                5'd7:  decode = 7'b0000111;
                5'd8:  decode = 7'b1111111;
                5'd9:  decode = 7'b1101111;
                5'd10: decode = 7'b1110111; // A
                5'd11: decode = 7'b1111100; // b
                5'd12: decode = 7'b0111001; // C
                5'd13: decode = 7'b1011110; // d
                5'd14: decode = 7'b1111001; // E
                5'd15: decode = 7'b1110001; // F
                GLYPH_G:    decode = 7'b0111101; // G
                GLYPH_DASH: decode = 7'b1000000; // -
                default:    decode = 7'b0000000; // blank (16 and unused)
            endcase
        end
    endfunction

    reg [RW-1:0] div_cnt;
    reg [2:0]    digit;
    wire [4:0]   cur_glyph = glyphs[digit*5 +: 5];

    always @(posedge clk) begin
        if (rst) begin
            div_cnt <= {RW{1'b0}};
            digit   <= 3'd0;
        end else if (div_cnt == REFRESH_DIV - 1) begin
            div_cnt <= {RW{1'b0}};
            digit   <= digit + 3'd1;
        end else begin
            div_cnt <= div_cnt + 1'b1;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            seg_n <= 7'h7F;
            dp_n  <= 1'b1;
            an_n  <= 8'hFE;
        end else begin
            seg_n <= ~decode(cur_glyph);
            dp_n  <= ~dp_en[digit];
            an_n  <= ~(8'd1 << digit);
        end
    end
endmodule
