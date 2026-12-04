`timescale 1ns / 1ps
// Self-checking top-level testbench for top_nexys_a7.
// Verifies the wiring end to end through the board pins with shrunken timing
// parameters: buttons -> debounce -> sequencer / looper, audio activity on
// AUD_PWM, RGB looper state LEDs, step LEDs and the 7-segment glue logic.
module tb_top_nexys_a7;
    localparam DEB  = 4;
    localparam REF  = 4;
    localparam SDIV = 16;
    localparam SEQ_HZ = 16000;   // 2000 clocks per step @ 120 BPM = 125 samples

    reg         clk = 1'b0;
    reg  [15:0] SW  = 16'h0000;
    reg         BTNC = 0, BTNU = 0, BTND = 0, BTNL = 0, BTNR = 0;
    wire [15:0] LED;
    wire        LED16_R, LED16_G, LED16_B, LED17_R, LED17_G, LED17_B;
    wire        CA, CB, CC, CD, CE, CF, CG, DP;
    wire [7:0]  AN;
    wire        AUD_PWM, AUD_SD;
    pullup (AUD_PWM);           // board pull-up on the open-drain audio pin

    integer errors = 0;
    integer k, n, ones, zeros, nonzero, an_low;
    integer ci;                  // checker-only loop index
    integer seen_steps;
    reg [15:0] prev_led;

    top_nexys_a7 #(
        .DEBOUNCE_CYCLES(DEB), .REFRESH_DIV(REF), .SAMPLE_DIV(SDIV),
        .SEQ_CLK_HZ(SEQ_HZ), .LOOP_ADDR_W(8)
    ) dut (
        .CLK100MHZ(clk), .SW(SW),
        .BTNC(BTNC), .BTNU(BTNU), .BTND(BTND), .BTNL(BTNL), .BTNR(BTNR),
        .LED(LED),
        .LED16_R(LED16_R), .LED16_G(LED16_G), .LED16_B(LED16_B),
        .LED17_R(LED17_R), .LED17_G(LED17_G), .LED17_B(LED17_B),
        .CA(CA), .CB(CB), .CC(CC), .CD(CD), .CE(CE), .CF(CF), .CG(CG), .DP(DP),
        .AN(AN), .AUD_PWM(AUD_PWM), .AUD_SD(AUD_SD)
    );

    always #5 clk = ~clk;
    initial begin #200000000; $display("FAIL: watchdog timeout"); $finish; end

    // ---- continuous checks once out of reset ----
    always @(negedge clk) begin
        if (!dut.rst) begin
            an_low = 0;
            for (ci = 0; ci < 8; ci = ci + 1) if (!AN[ci]) an_low = an_low + 1;
            if (an_low != 1) begin
                $display("FAIL: AN=%b not exactly one digit enabled", AN); errors = errors + 1;
            end
            if (AUD_SD !== 1'b1) begin $display("FAIL: AUD_SD not high"); errors = errors + 1; end
            if (AUD_PWM !== 1'b0 && AUD_PWM !== 1'b1) begin
                $display("FAIL: AUD_PWM unknown (%b)", AUD_PWM); errors = errors + 1;
            end
            if (^{LED, LED16_R, LED16_G, LED16_B, LED17_R, LED17_G, LED17_B,
                  CA, CB, CC, CD, CE, CF, CG, DP} === 1'bx) begin
                $display("FAIL: X on board outputs at %0t", $time); errors = errors + 1;
            end
        end
    end

    // ---- helpers ----
    task press_c; begin BTNC = 1; repeat (DEB + 10) @(negedge clk); BTNC = 0; repeat (DEB + 10) @(negedge clk); end endtask
    task press_u; begin BTNU = 1; repeat (DEB + 10) @(negedge clk); BTNU = 0; repeat (DEB + 10) @(negedge clk); end endtask
    task press_d; begin BTND = 1; repeat (DEB + 10) @(negedge clk); BTND = 0; repeat (DEB + 10) @(negedge clk); end endtask
    task press_l; begin BTNL = 1; repeat (DEB + 10) @(negedge clk); BTNL = 0; repeat (DEB + 10) @(negedge clk); end endtask
    task press_r; begin BTNR = 1; repeat (DEB + 10) @(negedge clk); BTNR = 0; repeat (DEB + 10) @(negedge clk); end endtask

    // Observe RGB LEDs over 16 clocks (they are dimmed to 1/8 duty)
    reg [5:0] rgb_seen;   // {17R,17G,17B,16R,16G,16B}
    task sample_rgb;
        begin
            rgb_seen = 6'd0;
            repeat (16) begin
                @(negedge clk);
                rgb_seen = rgb_seen | {LED17_R, LED17_G, LED17_B, LED16_R, LED16_G, LED16_B};
            end
        end
    endtask

    task expect_rgb(input [5:0] want, input [8*24-1:0] name);
        begin
            sample_rgb;
            if (rgb_seen !== want) begin
                $display("FAIL: looper %0s: RGB {17RGB,16RGB}=%b expected %b", name, rgb_seen, want);
                errors = errors + 1;
            end
        end
    endtask

    task fail(input [8*80-1:0] msg);
        begin $display("FAIL: %0s (t=%0t)", msg, $time); errors = errors + 1; end
    endtask

    integer exp_oct, exp_pc;
    reg [4:0] exp_letter;
    reg       exp_sharp;

    initial begin
        // ---- power-on reset ----
        repeat (40) @(negedge clk);
        if (dut.rst) fail("POR never released");
        if (LED !== 16'h0001) fail("LED should show edit cursor 0 after reset");
        expect_rgb(6'b010_010, "idle (green)");

        // ---- display: BPM 120, timbre, notes ----
        SW[3:0] = 4'hA;
        repeat (5) @(negedge clk);
        if (dut.glyphs[39:35] != 1 || dut.glyphs[34:30] != 2 || dut.glyphs[29:25] != 0)
            fail("BPM digits should read 120");
        if (dut.glyphs[19:15] != 5'hA) fail("timbre digit should show A");

        // every MIDI note: letter / sharp / octave glyphs (stopped => preview SW[14:8])
        for (n = 0; n < 128; n = n + 1) begin
            SW[14:8] = n; repeat (3) @(negedge clk);
            exp_oct = n / 12; exp_pc = n % 12;
            case (exp_pc)
                0, 1:   exp_letter = 12;
                2, 3:   exp_letter = 13;
                4:      exp_letter = 14;
                5, 6:   exp_letter = 15;
                7, 8:   exp_letter = 17;
                9, 10:  exp_letter = 10;
                default: exp_letter = 11;
            endcase
            exp_sharp = (exp_pc == 1 || exp_pc == 3 || exp_pc == 6 || exp_pc == 8 || exp_pc == 10);
            if (dut.glyphs[9:5] !== exp_letter || dut.dp_en[1] !== exp_sharp ||
                dut.glyphs[4:0] !== ((exp_oct == 0) ? 5'd18 : exp_oct - 1)) begin
                $display("FAIL: note %0d shows letter %0d sharp %b oct %0d", n,
                         dut.glyphs[9:5], dut.dp_en[1], dut.glyphs[4:0]);
                errors = errors + 1;
            end
        end

        // ---- physical 7-seg scan: A4 on digit 1 = "A" pattern, no DP ----
        SW = 16'h0000; SW[14:8] = 7'd69; SW[3:0] = 4'd0;
        repeat (5) @(negedge clk);
        n = 0;
        while (AN !== 8'b1111_1101 && n < 100) begin @(negedge clk); n = n + 1; end
        @(negedge clk);
        if ({CG, CF, CE, CD, CC, CB, CA} !== ~7'b1110111 || DP !== 1'b1)
            fail("digit 1 should display 'A' with DP off");

        // ---- start sequencer with BTNC ----
        SW = 16'h0000;           // timbre 0 (sine), preset 0 (pluck)
        press_c;
        if (!dut.seq_running) fail("BTNC did not start the sequencer");
        seen_steps = 0; prev_led = LED; ones = 0; zeros = 0; nonzero = 0;
        for (k = 0; k < 2000 * 17; k = k + 1) begin
            @(negedge clk);
            if (LED != prev_led) begin
                seen_steps = seen_steps + 1;
                if ((LED & (LED - 1)) != 0 || LED == 0) fail("step LEDs not one-hot");
                prev_led = LED;
            end
            if (AUD_PWM) ones = ones + 1; else zeros = zeros + 1;
            if (dut.mix != 0) nonzero = nonzero + 1;
        end
        if (seen_steps < 16) begin $display("FAIL: only %0d LED step changes", seen_steps); errors = errors + 1; end
        if (nonzero < 1000) fail("no audio reaching the mix while playing");
        if (ones < 1000 || zeros < 1000) fail("AUD_PWM not toggling");

        // ---- BPM +4 / -4 via BTNR / BTNL while running ----
        press_r;
        if (dut.seq_bpm != 124) fail("BTNR did not raise BPM to 124");
        if (dut.glyphs[29:25] != 4) fail("display did not update to 124");
        press_l;
        if (dut.seq_bpm != 120) fail("BTNL did not lower BPM to 120");

        // ---- looper via BTNU / BTND ----
        press_u;
        expect_rgb(6'b100_100, "record (red)");
        repeat (SDIV * 100) @(negedge clk);       // 100 samples
        press_u;
        expect_rgb(6'b001_001, "play (blue)");
        if (dut.loop_len < 90 || dut.loop_len > 110) begin
            $display("FAIL: loop_len %0d, expected ~100", dut.loop_len); errors = errors + 1;
        end
        press_u;
        expect_rgb(6'b101_001, "overdub (16 blue, 17 magenta)");
        press_u;
        expect_rgb(6'b001_001, "play again (blue)");
        press_d;
        expect_rgb(6'b010_010, "cleared (green)");

        // ---- stop: gate low and audio decays to silence ----
        press_c;
        if (dut.seq_running) fail("BTNC did not stop the sequencer");
        // Pluck release: tau = 1024 samples, -60 dB floor after ~7100 samples
        n = 0;
        while (dut.env_state != 0 && n < 20000) begin repeat (SDIV) @(negedge clk); n = n + 1; end
        if (dut.env_state != 0) fail("envelope never returned to IDLE after stop");
        repeat (SDIV * 4) @(negedge clk);      // let the sample pipeline drain
        if (dut.seq_gate) fail("gate high while stopped");
        if (dut.mix != 0) begin $display("FAIL: mix %0d not silent after stop", dut.mix); errors = errors + 1; end

        // ---- step entry through the pins: write note 72 with gate at step 0 ----
        SW[15:8] = {1'b1, 7'd72};
        press_r;
        if (dut.u_seq.pattern[0] !== {1'b1, 7'd72}) fail("BTNR did not write step 0 from SW[15:8]");
        if (LED !== 16'h0002) fail("edit cursor LED did not advance");
        press_l;
        if (LED !== 16'h0001) fail("BTNL did not move cursor back");

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
