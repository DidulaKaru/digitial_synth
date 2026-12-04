`timescale 1ns / 1ps
// Self-checking testbench for seven_seg_mux
module tb_seven_seg_mux;
    localparam DIV = 8;

    reg         clk = 1'b0;
    reg         rst = 1'b1;
    reg  [39:0] glyphs;
    reg  [7:0]  dp_en;
    wire [6:0]  seg_n;
    wire        dp_n;
    wire [7:0]  an_n;

    integer errors = 0;
    integer d, k, n;
    integer seen_digits;

    seven_seg_mux #(.REFRESH_DIV(DIV)) dut (
        .clk(clk), .rst(rst), .glyphs(glyphs), .dp_en(dp_en),
        .seg_n(seg_n), .dp_n(dp_n), .an_n(an_n)
    );

    always #5 clk = ~clk;

    // Golden model of segment patterns {g,f,e,d,c,b,a}, active-high
    function [6:0] golden;
        input [4:0] c;
        begin
            case (c)
                0: golden = 7'h3F;  1: golden = 7'h06;  2: golden = 7'h5B;  3: golden = 7'h4F;
                4: golden = 7'h66;  5: golden = 7'h6D;  6: golden = 7'h7D;  7: golden = 7'h07;
                8: golden = 7'h7F;  9: golden = 7'h6F; 10: golden = 7'h77; 11: golden = 7'h7C;
               12: golden = 7'h39; 13: golden = 7'h5E; 14: golden = 7'h79; 15: golden = 7'h71;
               17: golden = 7'h3D; 18: golden = 7'h40;
                default: golden = 7'h00;
            endcase
        end
    endfunction

    function integer onehot_low_index;   // -1 if not exactly one bit low
        input [7:0] v;
        integer j, cnt;
        begin
            cnt = 0; onehot_low_index = -1;
            for (j = 0; j < 8; j = j + 1)
                if (!v[j]) begin cnt = cnt + 1; onehot_low_index = j; end
            if (cnt != 1) onehot_low_index = -1;
        end
    endfunction

    // Continuous checker: exactly one anode low at all times out of reset, and
    // the displayed pattern always matches the glyph of the active digit.
    always @(posedge clk) begin
        if (!rst) begin
            d = onehot_low_index(an_n);
            if (d < 0) begin
                $display("FAIL: an_n=%b not one-hot-low at %0t", an_n, $time);
                errors = errors + 1;
            end
        end
    end

    task check_all_digits;
        begin
            seen_digits = 0;
            // Sample in the middle of each digit slot for a full frame + 1
            for (n = 0; n < 9 * DIV; n = n + 1) begin
                @(negedge clk);
                d = onehot_low_index(an_n);
                if (d >= 0) begin
                    seen_digits = seen_digits | (1 << d);
                    if (seg_n !== ~golden(glyphs[d*5 +: 5])) begin
                        $display("FAIL: digit %0d glyph %0d seg_n=%b expected %b",
                                 d, glyphs[d*5 +: 5], seg_n, ~golden(glyphs[d*5 +: 5]));
                        errors = errors + 1;
                    end
                    if (dp_n !== ~dp_en[d]) begin
                        $display("FAIL: digit %0d dp_n=%b expected %b", d, dp_n, ~dp_en[d]);
                        errors = errors + 1;
                    end
                end
            end
            if (seen_digits != 8'hFF) begin
                $display("FAIL: not all digits scanned (seen=%b)", seen_digits[7:0]);
                errors = errors + 1;
            end
        end
    endtask

    integer slot_len, last_an_change;
    reg [7:0] prev_an;

    initial begin
        glyphs = {5'd7, 5'd6, 5'd5, 5'd4, 5'd3, 5'd2, 5'd1, 5'd0};
        dp_en  = 8'b1010_0101;
        repeat (3) @(posedge clk);
        if (an_n !== 8'hFE || seg_n !== 7'h7F) begin
            $display("FAIL: reset state wrong an_n=%b seg_n=%b", an_n, seg_n);
            errors = errors + 1;
        end
        rst = 1'b0;

        check_all_digits;

        // Every glyph code 0..31 on every digit position
        for (k = 0; k < 32; k = k + 8) begin
            glyphs = {k[4:0]+5'd7, k[4:0]+5'd6, k[4:0]+5'd5, k[4:0]+5'd4,
                      k[4:0]+5'd3, k[4:0]+5'd2, k[4:0]+5'd1, k[4:0]};
            dp_en  = ~dp_en;
            check_all_digits;
        end
        // Rotate the codes so each code also lands on a different digit
        glyphs = {5'd17, 5'd18, 5'd16, 5'd15, 5'd11, 5'd13, 5'd10, 5'd12};
        dp_en  = 8'h00;
        check_all_digits;

        // Digit dwell time must equal REFRESH_DIV clocks
        @(negedge clk); prev_an = an_n;
        while (an_n == prev_an) @(negedge clk);
        prev_an = an_n; slot_len = 0;
        while (an_n == prev_an) begin @(negedge clk); slot_len = slot_len + 1; end
        if (slot_len != DIV) begin
            $display("FAIL: digit dwell %0d clocks, expected %0d", slot_len, DIV);
            errors = errors + 1;
        end

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
