`timescale 1ns / 1ps
// Self-checking testbench for adsr_env
module tb_adsr_env;
    localparam TICK_DIV = 2;

    reg                clk = 1'b0;
    reg                rst = 1'b1;
    reg                tick = 1'b0;
    reg                gate = 1'b0;
    reg  [3:0]         preset = 4'd0;
    reg  signed [15:0] x = 16'sd0;
    wire [15:0]        env;
    wire [2:0]         state;
    wire signed [15:0] y;

    integer errors = 0;
    integer k, n, p, prev_env, ticks, start_env;
    integer expected;
    reg [15:0] env_before_tick;

    adsr_env dut (.clk(clk), .rst(rst), .sample_tick(tick), .gate(gate), .preset(preset),
                  .sample_in(x), .env(env), .state(state), .sample_out(y));

    always #5 clk = ~clk;

    integer div = 0;
    always @(posedge clk) begin
        div  <= (div == TICK_DIV - 1) ? 0 : div + 1;
        tick <= (div == TICK_DIV - 1) && !rst;
    end

    // VCA golden check on every tick: y (registered at tick) must equal
    // (x * env_before_tick) >>> 16 using the values present at that tick.
    reg signed [32:0] g;
    always @(posedge clk) begin
        if (tick && !rst) begin
            g = x * $signed({1'b0, env});
            #1;
            if (y !== g[31:16]) begin
                $display("FAIL: VCA y=%0d expected %0d (x=%0d env=%0d)", y, g[31:16], x, env);
                errors = errors + 1;
            end
        end
    end

    task wait_ticks(input integer nt);
        integer j;
        begin
            for (j = 0; j < nt; j = j + 1) begin
                @(posedge clk); while (!tick) @(posedge clk);
            end
            #2;
        end
    endtask

    task fail(input [8*80-1:0] msg);
        begin
            $display("FAIL: %0s (t=%0t preset=%0d state=%0d env=%h)", msg, $time, preset, state, env);
            errors = errors + 1;
        end
    endtask

    initial begin
        x = 16'sd32767;
        repeat (4) @(posedge clk);
        rst = 1'b0;
        wait_ticks(5);
        if (env !== 0 || state !== 0 || y !== 0) fail("not idle/silent after reset");

        // ---- 1) Organ (preset 2): ~1 ms attack to full, sustain 100 % ----
        preset = 4'd2; gate = 1'b1;
        wait_ticks(1);
        if (state !== 1) fail("gate did not start ATTACK");
        ticks = 0; prev_env = env;
        while (state == 1 && ticks < 100) begin
            wait_ticks(1); ticks = ticks + 1;
            if (env < prev_env) fail("attack not monotonic");
            prev_env = env;
        end
        // 2^24/541201 = 31 samples
        if (ticks < 30 || ticks > 33) begin
            $display("FAIL: organ attack took %0d ticks, expected ~31", ticks); errors = errors + 1;
        end
        wait_ticks(10);
        if (state !== 3 || env !== 16'hFFFF) fail("organ did not settle at 100% sustain");
        if (y !== 16'sd32766) fail("VCA full-scale output wrong");
        x = -16'sd32768; wait_ticks(2);
        if (y !== -16'sd32768) fail("VCA negative full-scale output wrong");
        x = 16'sd12345;

        // ---- 2) Release: monotonic, exponential, ends in IDLE at 0 ----
        gate = 1'b0;
        wait_ticks(1);
        if (state !== 4) fail("gate off did not enter RELEASE");
        start_env = env; ticks = 0; prev_env = env;
        while (state == 4 && ticks < 20000) begin
            wait_ticks(1); ticks = ticks + 1;
            if (env > prev_env) fail("release not monotonic");
            // after one time constant (2^9 samples) env ~ e^-1 = 0.37
            if (ticks == 512 && (env > start_env * 45 / 100 || env < start_env * 28 / 100))
                fail("release time constant wrong");
            prev_env = env;
        end
        if (state !== 0 || env !== 0) fail("release did not end in IDLE with env=0");
        // ln(2^24/2^14) * 512 ~ 3549 ticks (the +1 term shortens it slightly)
        if (ticks < 3000 || ticks > 3600) begin
            $display("FAIL: release took %0d ticks", ticks); errors = errors + 1;
        end
        wait_ticks(2);
        if (y !== 0) fail("output not silent in IDLE");

        // ---- 3) Piano (preset 1): decay settles at 25 % sustain ----
        preset = 4'd1; gate = 1'b1;
        wait_ticks(80);           // attack ~62 samples
        if (state !== 2) fail("piano not in DECAY after attack");
        prev_env = env; ticks = 0;
        while (state == 2 && ticks < 200000) begin
            wait_ticks(1); ticks = ticks + 1;
            if (env > prev_env) fail("decay not monotonic");
            prev_env = env;
        end
        if (state !== 3 || env !== 16'h4040) fail("piano sustain level should be 0x4040");

        // ---- 4) Retrigger during release resumes from current level ----
        gate = 1'b0; wait_ticks(300);
        if (state !== 4) fail("expected RELEASE before retrigger");
        prev_env = env;
        gate = 1'b1; wait_ticks(1);
        if (state !== 1) fail("retrigger did not enter ATTACK");
        if (env < prev_env) fail("retrigger dropped envelope (click)");

        // ---- 5) Short gate pulse between ticks is not lost ----
        gate = 1'b0;
        n = 0; while (state != 0 && n < 100000) begin wait_ticks(64); n = n + 64; end
        if (state !== 0) fail("expected IDLE before short-pulse test");
        @(posedge clk); while (!tick) @(posedge clk);   // just after a tick
        @(negedge clk) gate = 1'b1;                     // 1-clock pulse, no tick inside
        @(negedge clk) gate = 1'b0;
        wait_ticks(1);
        if (state !== 1) fail("1-clock gate pulse missed");
        wait_ticks(1);
        if (state !== 4) fail("1-clock gate pulse should then release");

        // ---- 6) Gate released during ATTACK goes straight to RELEASE ----
        n = 0; while (state != 0 && n < 100000) begin wait_ticks(64); n = n + 64; end
        preset = 4'd3; gate = 1'b1; wait_ticks(100);
        if (state !== 1) fail("pad should still be attacking");
        gate = 1'b0; wait_ticks(1);
        if (state !== 4) fail("release from attack failed");

        // ---- 7) Every preset completes a full cycle without X ----
        for (p = 0; p < 16; p = p + 1) begin
            gate = 1'b0; preset = p;
            n = 0; while (state != 0 && n < 400000) begin wait_ticks(64); n = n + 64; end
            if (state !== 0) begin $display("FAIL: preset %0d never reached IDLE", p); errors = errors + 1; end
            gate = 1'b1;
            n = 0; while (state != 3 && n < 400000) begin wait_ticks(64); n = n + 64; end
            if (state !== 3) begin $display("FAIL: preset %0d never reached SUSTAIN", p); errors = errors + 1; end
            expected = {dut.pr[11:4], dut.pr[11:4]};
            if (env !== expected) begin
                $display("FAIL: preset %0d sustain env=%h expected %h", p, env, expected); errors = errors + 1;
            end
            if (^env === 1'bx || ^y === 1'bx) begin
                $display("FAIL: preset %0d has X", p); errors = errors + 1;
            end
        end
        gate = 1'b0;

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
