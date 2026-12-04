`timescale 1ns / 1ps
// Self-checking testbench for pwm_audio_out (first-order delta-sigma)
module tb_pwm_audio_out;
    reg                clk = 1'b0;
    reg                rst = 1'b1;
    reg  signed [15:0] x = 16'sd0;
    wire               pwm;

    integer errors = 0;
    integer ones, k, run, max_run, i;
    reg     prev;
    integer vals [0:9];

    pwm_audio_out dut (.clk(clk), .rst(rst), .sample_in(x), .pwm_out(pwm));

    always #5 clk = ~clk;

    // Count ones over exactly 2^16 clocks; must equal sample + 32768
    task density_check(input signed [15:0] v);
        begin
            @(negedge clk) x = v;
            repeat (3) @(negedge clk);           // flush pipeline
            ones = 0; run = 0; max_run = 0; prev = pwm;
            for (k = 0; k < 65536; k = k + 1) begin
                @(negedge clk);
                if (pwm) ones = ones + 1;
                if (pwm == prev) run = run + 1; else run = 1;
                if (run > max_run) max_run = run;
                prev = pwm;
            end
            if (ones != v + 32768) begin
                $display("FAIL: input %0d -> %0d ones / 65536, expected %0d", v, ones, v + 32768);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        vals[0] = -32768; vals[1] = 32767; vals[2] = 0;     vals[3] = -1;
        vals[4] = 1;      vals[5] = 12345; vals[6] = -20000; vals[7] = -16384;
        vals[8] = 16384;  vals[9] = 255;

        repeat (3) @(negedge clk);
        if (pwm !== 1'b0) begin $display("FAIL: output not low in reset"); errors = errors + 1; end
        rst = 1'b0;

        for (i = 0; i < 10; i = i + 1) begin
            density_check(vals[i]);
            // Mid-scale must toggle every clock (noise at 50 MHz, not in audio band)
            if (vals[i] == 0 && max_run != 1) begin
                $display("FAIL: zero input max run %0d, expected 1", max_run); errors = errors + 1;
            end
            // Quarter scale: one 1 every 4 clocks, longest run of 0s is 3
            if (vals[i] == -16384 && max_run != 3) begin
                $display("FAIL: -16384 input max run %0d, expected 3", max_run); errors = errors + 1;
            end
            if (vals[i] == -32768 && ones != 0) begin
                $display("FAIL: min input not all zero"); errors = errors + 1;
            end
        end

        // Short-window tracking: a step in input changes density within 256 clocks
        @(negedge clk) x = 16'sd24576;          // 87.5 % density
        repeat (16) @(negedge clk);
        ones = 0;
        for (k = 0; k < 256; k = k + 1) begin @(negedge clk); if (pwm) ones = ones + 1; end
        if (ones < 222 || ones > 226) begin
            $display("FAIL: 87.5%% step gave %0d/256 ones", ones); errors = errors + 1;
        end

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
