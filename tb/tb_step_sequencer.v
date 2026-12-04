`timescale 1ns / 1ps
// Self-checking testbench for step_sequencer
module tb_step_sequencer;
    localparam CLK_HZ   = 1000;               // STEP_DIV = 15000
    localparam STEP_DIV = CLK_HZ * 15;

    reg        clk = 1'b0;
    reg        rst = 1'b1;
    reg        run = 1'b0, left = 1'b0, right = 1'b0;
    reg  [7:0] sw  = 8'h00;
    wire       running, gate, step_tick;
    wire [3:0] step_idx, edit_idx;
    wire [15:0] leds;
    wire [7:0] bpm;
    wire [6:0] note;

    integer errors = 0;
    integer k, s, clocks, gate_hi, last_tick_time, n;
    integer gate_run;
    reg [7:0] exp_pat [0:15];

    step_sequencer #(.CLK_HZ(CLK_HZ)) dut (
        .clk(clk), .rst(rst), .run_toggle(run), .btn_left(left), .btn_right(right),
        .step_data_in(sw), .running(running), .step_idx(step_idx), .edit_idx(edit_idx),
        .step_leds(leds), .bpm(bpm), .note(note), .gate(gate), .step_tick(step_tick)
    );

    always #5 clk = ~clk;

    // Glitch checker: while bpm is stable, every gate pulse must be long
    // (half a step = 62 clocks @ 120 BPM, 31 @ 240 BPM).
    always @(posedge clk) begin
        if (gate) gate_run = gate_run + 1;
        else begin
            if (gate_run > 0 && gate_run < 20) begin
                $display("FAIL: gate glitch of %0d clocks at %0t", gate_run, $time);
                errors = errors + 1;
            end
            gate_run = 0;
        end
    end

    // (inout task args are copied back only on exit, so drive globals directly)
    task pulse_run;   begin @(negedge clk) run   = 1'b1; @(negedge clk) run   = 1'b0; end endtask
    task pulse_left;  begin @(negedge clk) left  = 1'b1; @(negedge clk) left  = 1'b0; end endtask
    task pulse_right; begin @(negedge clk) right = 1'b1; @(negedge clk) right = 1'b0; end endtask

    task fail(input [8*80-1:0] msg);
        begin
            $display("FAIL: %0s (t=%0t step=%0d edit=%0d bpm=%0d run=%b)",
                     msg, $time, step_idx, edit_idx, bpm, running);
            errors = errors + 1;
        end
    endtask

    // Run for nsteps step boundaries, checking note/gate against exp_pat
    task play_and_check(input integer nsteps);
        integer j, cur;
        begin
            for (j = 0; j < nsteps; j = j + 1) begin
                @(negedge clk); while (!step_tick) @(negedge clk);
                cur = step_idx;
                gate_hi = 0; clocks = 0;
                // sample through the step (2 clocks of output latency)
                @(negedge clk); @(negedge clk);
                while (!step_tick) begin
                    if (note !== exp_pat[cur][6:0]) begin
                        $display("FAIL: step %0d note %0d expected %0d", cur, note, exp_pat[cur][6:0]);
                        errors = errors + 1;
                    end
                    if (gate) gate_hi = gate_hi + 1;
                    clocks = clocks + 1;
                    @(negedge clk);
                end
                if (exp_pat[cur][7] && (gate_hi < clocks * 4 / 10 || gate_hi > clocks * 6 / 10)) begin
                    $display("FAIL: step %0d gate high %0d/%0d clocks (expected ~50%%)", cur, gate_hi, clocks);
                    errors = errors + 1;
                end
                if (!exp_pat[cur][7] && gate_hi != 0) begin
                    $display("FAIL: rest step %0d produced gate", cur);
                    errors = errors + 1;
                end
            end
        end
    endtask

    initial begin
        gate_run = 0;
        for (k = 0; k < 16; k = k + 1) exp_pat[k] = dut.default_step(k);

        repeat (3) @(posedge clk);
        rst = 1'b0;
        repeat (3) @(posedge clk); #1;
        if (running || gate || bpm != 120 || leds != 16'h0001)
            fail("bad reset state");

        // ---- 1) Stopped: note previews switches, gate low ----
        sw = 8'hC5; repeat (3) @(posedge clk); #1;
        if (note != 7'h45 || gate) fail("stopped note should preview SW[6:0]");

        // ---- 2) Start: begins at step 0 with a step_tick; exact tempo ----
        pulse_run;
        #1; if (!running || step_idx != 0) fail("did not start at step 0");
        last_tick_time = $time; n = 0;
        // 32 steps at 120 BPM = 32 * 15000/120 = 4000 clocks exactly
        while (n < 32) begin
            @(negedge clk); if (step_tick) n = n + 1;
        end
        k = ($time - last_tick_time) / 10;
        if (k < 3999 || k > 4001) begin
            $display("FAIL: 32 steps took %0d clocks, expected 4000", k); errors = errors + 1;
        end
        #1; if (step_idx != 0) fail("step index did not wrap 15 -> 0 after 32 steps");

        // ---- 3) Note / gate per step for one full bar of the demo pattern ----
        play_and_check(16);

        // ---- 4) LEDs follow play position ----
        @(posedge clk); #1;
        if (leds != (16'd1 << step_idx)) fail("LEDs do not show play position");

        // ---- 5) BPM up/down with clamping ----
        for (k = 0; k < 40; k = k + 1) pulse_right;
        if (bpm != 240) fail("BPM did not clamp at 240");
        // at 240 BPM: 62.5 clocks/step -> 16 steps in 1000 clocks
        @(negedge clk); while (!step_tick) @(negedge clk);
        last_tick_time = $time; n = 0;
        while (n < 16) begin @(negedge clk); if (step_tick) n = n + 1; end
        k = ($time - last_tick_time) / 10;
        if (k < 999 || k > 1001) begin
            $display("FAIL: 16 steps @240 took %0d clocks, expected 1000", k); errors = errors + 1;
        end
        for (k = 0; k < 60; k = k + 1) pulse_left;
        if (bpm != 40) fail("BPM did not clamp at 40");
        pulse_right; pulse_right;
        if (bpm != 48) fail("BPM +4 step wrong");
        for (k = 0; k < 18; k = k + 1) pulse_right;
        if (bpm != 120) fail("BPM did not return to 120");

        // ---- 6) Stop: gate drops, LEDs show cursor ----
        pulse_run;
        repeat (2) @(posedge clk); #1;
        if (running || gate) fail("stop did not silence gate");
        if (leds != 16'h0001) fail("LEDs should show edit cursor 0");

        // ---- 7) Step entry: write 4 steps, cursor moves; left moves back ----
        sw = {1'b1, 7'd72}; pulse_right; exp_pat[0] = sw;
        sw = {1'b0, 7'd10}; pulse_right; exp_pat[1] = sw;
        sw = {1'b1, 7'd84}; pulse_right; exp_pat[2] = sw;
        if (edit_idx != 3 || leds != 16'h0008) fail("cursor did not advance to 3");
        pulse_left; pulse_left; pulse_left; pulse_left;
        if (edit_idx != 15) fail("cursor did not wrap 0 -> 15");
        sw = {1'b1, 7'd36}; pulse_right; exp_pat[15] = sw;
        if (edit_idx != 0) fail("cursor did not wrap 15 -> 0");
        if (bpm != 120) fail("BPM changed while editing");

        // ---- 8) Restart plays edited pattern from step 0 ----
        pulse_run;
        play_and_check(17);

        // ---- 9) Reset restores default pattern ----
        rst = 1'b1; @(posedge clk); @(posedge clk); rst = 1'b0;
        for (k = 0; k < 16; k = k + 1)
            if (dut.pattern[k] != dut.default_step(k)) fail("reset did not restore pattern");

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
