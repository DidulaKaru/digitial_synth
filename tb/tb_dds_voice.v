`timescale 1ns / 1ps
// Self-checking testbench for dds_voice
module tb_dds_voice;
    localparam TICK_DIV = 8;            // sample_tick every 8 clocks in sim
    localparam real FS  = 31250.0;      // ROM design sample rate
    localparam real PI  = 3.14159265358979;

    reg        clk = 1'b0;
    reg        rst = 1'b1;
    reg        tick = 1'b0;
    reg  [6:0] note = 7'd69;
    reg  [3:0] timbre = 4'd0;
    wire signed [15:0] y;

    integer errors = 0;
    integer n, k, cnt, ones, distinct_changes, maxv, minv, prev;
    integer t;
    real    expected, ref_s, err, max_err, sum;

    dds_voice dut (.clk(clk), .rst(rst), .sample_tick(tick),
                   .note(note), .timbre(timbre), .sample_out(y));

    always #5 clk = ~clk;

    integer div = 0;
    always @(posedge clk) begin
        div  <= (div == TICK_DIV - 1) ? 0 : div + 1;
        tick <= (div == TICK_DIV - 1) && !rst;
    end

    // Wait for the next tick and then let the 3-stage pipeline settle:
    // y is then the sample belonging to the current dut.phase.
    task next_sample;
        begin
            @(posedge clk); while (!tick) @(posedge clk);
            repeat (TICK_DIV - 2) @(posedge clk);
            #1;
        end
    endtask

    task fail(input [8*80-1:0] msg);
        begin
            $display("FAIL: %0s (t=%0t note=%0d timbre=%0d y=%0d)", msg, $time, note, timbre, y);
            errors = errors + 1;
        end
    endtask

    // Count positive-going zero crossings of the sine over 1 s of samples
    task measure_freq(input [6:0] nn, input real f_exp);
        begin
            note = nn; timbre = 4'd0;
            next_sample; next_sample;
            prev = y; cnt = 0;
            for (k = 0; k < 31250; k = k + 1) begin
                next_sample;
                if (prev < 0 && y >= 0) cnt = cnt + 1;
                prev = y;
            end
            if ((cnt < f_exp - 1.5) || (cnt > f_exp + 1.5)) begin
                $display("FAIL: note %0d measured %0d Hz, expected %f", nn, cnt, f_exp);
                errors = errors + 1;
            end else
                $display("  note %0d: %0d zero-crossings/s (expected %0.2f)", nn, cnt, f_exp);
        end
    endtask

    // Duty cycle of a two-level waveform over 4000 samples, in percent
    task check_duty(input [3:0] tb_timbre, input integer pct_lo, input integer pct_hi,
                    input integer hi_lvl, input integer lo_lvl);
        begin
            timbre = tb_timbre; note = 7'd57;   // 220 Hz
            next_sample; next_sample;
            ones = 0;
            for (k = 0; k < 4000; k = k + 1) begin
                next_sample;
                if (y != hi_lvl && y != lo_lvl) fail("two-level waveform has other value");
                if (y > 0) ones = ones + 1;
            end
            if (ones * 100 < pct_lo * 4000 || ones * 100 > pct_hi * 4000) begin
                $display("FAIL: timbre %0d duty %0d/4000 outside %0d..%0d %%", tb_timbre, ones, pct_lo, pct_hi);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        if (y !== 0) fail("output not 0 in reset");
        rst = 1'b0;

        // 1) Phase-increment ROM vs. exact equal-temperament formula
        for (n = 0; n < 128; n = n + 1) begin
            note = n; #1;
            expected = 440.0 * (2.0 ** ((n - 69) / 12.0)) * 4294967296.0 / FS;
            err = dut.inc - expected;
            if (err > 1.0 || err < -1.0) begin
                $display("FAIL: inc[%0d]=%0d expected %f", n, dut.inc, expected);
                errors = errors + 1;
            end
        end

        // 2) Measured pitch
        measure_freq(7'd69, 440.0);
        measure_freq(7'd60, 261.6256);
        measure_freq(7'd81, 880.0);

        // 3) Sine shape vs $sin(phase) on a slow note (8.18 Hz)
        note = 7'd0; timbre = 4'd0; max_err = 0.0; maxv = -40000; minv = 40000;
        next_sample; next_sample;
        for (k = 0; k < 4000; k = k + 1) begin
            next_sample;
            ref_s = 32767.0 * $sin(2.0 * PI * dut.phase / 4294967296.0);
            err = y - ref_s; if (err < 0) err = -err;
            if (err > max_err) max_err = err;
            if (y > maxv) maxv = y;
            if (y < minv) minv = y;
        end
        $display("  sine max |error| = %0.1f LSB, range %0d..%0d", max_err, minv, maxv);
        if (max_err > 260.0) fail("sine deviates from $sin by more than 10-bit phase quantisation");
        if (maxv < 32700 || minv > -32700) fail("sine does not reach full scale");

        // 4) Two-level waveforms: duty cycle
        check_duty(4'd3, 48, 52, 32767, -32767);   // square
        check_duty(4'd4, 23, 27, 24576,  -8192);   // pulse 25 %   (DC-free levels)
        check_duty(4'd5, 10, 15, 28672,  -4096);   // pulse 12.5 % (DC-free levels)

        // 5) Saw: monotonic rising between wraps; triangle: small steps
        timbre = 4'd2; note = 7'd45; next_sample; next_sample; prev = y; cnt = 0;
        for (k = 0; k < 3000; k = k + 1) begin
            next_sample;
            if (y < prev) begin
                cnt = cnt + 1;
                if (prev - y < 60000) fail("saw decreased without wrapping");
            end
            prev = y;
        end
        // 110 Hz for 3000/31250 s -> ~10.6 wraps
        if (cnt < 10 || cnt > 11) fail("saw wrap count wrong");

        timbre = 4'd1; next_sample; next_sample; prev = y; maxv = -40000; minv = 40000;
        for (k = 0; k < 3000; k = k + 1) begin
            next_sample;
            if ((y - prev) > 600 || (prev - y) > 600) fail("triangle discontinuity");
            if (y > maxv) maxv = y;
            if (y < minv) minv = y;
            prev = y;
        end
        if (maxv < 32000 || minv > -32000) fail("triangle not full scale");

        // 6) Every timbre: no X/Z, output actually moves, mean near 0 (except noise checked separately)
        for (t = 0; t < 16; t = t + 1) begin
            timbre = t; note = 7'd57;
            next_sample; next_sample; next_sample;
            prev = y; distinct_changes = 0; sum = 0.0;
            for (k = 0; k < 2000; k = k + 1) begin
                next_sample;
                if (^y === 1'bx) begin
                    $display("FAIL: timbre %0d output has X/Z", t);
                    errors = errors + 1;
                end
                if (y != prev) distinct_changes = distinct_changes + 1;
                sum = sum + y;
                prev = y;
            end
            if (distinct_changes < 20) begin
                $display("FAIL: timbre %0d output nearly static (%0d changes)", t, distinct_changes);
                errors = errors + 1;
            end
            if (sum / 2000.0 > 2500.0 || sum / 2000.0 < -2500.0) begin
                $display("FAIL: timbre %0d large DC offset %f", t, sum / 2000.0);
                errors = errors + 1;
            end
        end

        // 7) FM differs from plain sine; noise ignores pitch but changes every sample
        timbre = 4'd10; note = 7'd57; next_sample; next_sample;
        cnt = 0;
        for (k = 0; k < 500; k = k + 1) begin
            next_sample;
            if (y != dut.s1) cnt = cnt + 1;
        end
        if (cnt < 250) fail("FM timbre looks like plain sine");

        timbre = 4'd14; next_sample; prev = y; cnt = 0;
        for (k = 0; k < 500; k = k + 1) begin
            next_sample;
            if (y == prev) cnt = cnt + 1;
            prev = y;
        end
        if (cnt > 5) fail("noise repeats consecutive values");

        // 8) Reset returns output to 0
        rst = 1'b1; repeat (2) @(posedge clk); #1;
        if (y !== 0 || dut.phase !== 0) fail("reset did not clear state");
        rst = 1'b0;

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
