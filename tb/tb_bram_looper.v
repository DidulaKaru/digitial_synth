`timescale 1ns / 1ps
// Self-checking testbench for bram_looper.
// A behavioural golden model (array + pointer + state, updated once per
// sample_tick) is compared against the DUT after every sample.
module tb_bram_looper;
    localparam ADDR_W   = 6;           // 64-sample memory
    localparam DEPTH    = 1 << ADDR_W;
    localparam TICK_DIV = 8;

    reg                clk = 1'b0;
    reg                rst = 1'b1;
    reg                tick = 1'b0;
    reg  signed [15:0] ain = 16'sd0;
    reg                brec = 1'b0, bclr = 1'b0;
    wire [1:0]         state;
    wire signed [15:0] loop_out, mix_out;
    wire [ADDR_W:0]    loop_len;
    wire [ADDR_W-1:0]  play_ptr;

    integer errors = 0;
    integer checks = 0;
    integer k;

    bram_looper #(.ADDR_W(ADDR_W)) dut (
        .clk(clk), .rst(rst), .sample_tick(tick), .audio_in(ain),
        .btn_rec(brec), .btn_clear(bclr), .state(state),
        .loop_out(loop_out), .mix_out(mix_out), .loop_len(loop_len), .play_ptr(play_ptr)
    );

    always #5 clk = ~clk;
    initial begin #50000000; $display("FAIL: watchdog timeout"); $finish; end

    // tick is produced like RTL (NBA on posedge): DUT and model both see it at
    // the next posedge, and it is stable when stimulus is applied on negedge.
    integer div = 0;
    always @(posedge clk) begin
        div  <= (div == TICK_DIV - 1) ? 0 : div + 1;
        tick <= (div == TICK_DIV - 1) && !rst;
    end

    // ---------------- golden model ----------------
    reg signed [15:0] m_mem [0:DEPTH-1];
    integer m_state, m_ptr, m_len;
    reg m_rec_pend, m_clr_pend, ev_rec, ev_clr;
    reg signed [15:0] exp_loop, exp_mix;
    reg check_due;
    integer since_tick;

    function signed [15:0] sat;
        input integer v;
        begin
            if (v > 32767) sat = 32767;
            else if (v < -32768) sat = -32768;
            else sat = v;
        end
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            m_state = 0; m_ptr = 0; m_len = 0; m_rec_pend = 0; m_clr_pend = 0;
            check_due = 0; since_tick = 0;
        end else if (tick) begin
            ev_rec = m_rec_pend | brec;
            ev_clr = m_clr_pend | bclr;
            m_rec_pend = 0; m_clr_pend = 0;
            if (ev_clr) begin
                m_state = 0; m_len = 0; m_ptr = 0;
            end else if (ev_rec) begin
                case (m_state)
                    0: begin m_state = 1; m_ptr = 0; end
                    1: begin m_state = (m_ptr == 0) ? 0 : 2; m_len = m_ptr; m_ptr = 0; end
                    2: m_state = 3;
                    3: m_state = 2;
                endcase
            end
            case (m_state)
                0: exp_loop = 0;
                1: begin
                    exp_loop = 0; m_mem[m_ptr] = ain;
                    if (m_ptr == DEPTH - 1) begin m_state = 2; m_len = DEPTH; m_ptr = 0; end
                    else m_ptr = m_ptr + 1;
                end
                2: begin
                    exp_loop = m_mem[m_ptr];
                    m_ptr = (m_ptr + 1 == m_len) ? 0 : m_ptr + 1;
                end
                3: begin
                    exp_loop = m_mem[m_ptr];
                    m_mem[m_ptr] = sat(m_mem[m_ptr] + ain);
                    m_ptr = (m_ptr + 1 == m_len) ? 0 : m_ptr + 1;
                end
            endcase
            exp_mix = sat(ain + exp_loop);
            check_due = 1; since_tick = 0;
        end else begin
            if (brec) m_rec_pend = 1;
            if (bclr) m_clr_pend = 1;
            since_tick = since_tick + 1;
            if (check_due && since_tick == TICK_DIV - 2) begin
                check_due = 0;
                checks = checks + 1;
                if (state !== m_state[1:0] || loop_out !== exp_loop || mix_out !== exp_mix ||
                    play_ptr !== m_ptr[ADDR_W-1:0] || (m_state >= 2 && loop_len !== m_len)) begin
                    $display("FAIL @%0t: state %0d/%0d loop %0d/%0d mix %0d/%0d ptr %0d/%0d len %0d/%0d (dut/model)",
                             $time, state, m_state, loop_out, exp_loop, mix_out, exp_mix,
                             play_ptr, m_ptr, loop_len, m_len);
                    errors = errors + 1;
                end
            end
        end
    end

    // ---------------- stimulus helpers ----------------
    // New input value after every tick (pseudo-random, moderate level)
    always @(negedge clk) if (tick) ain = $random % 12000;

    task wait_samples(input integer n);
        integer j;
        begin for (j = 0; j < n; j = j + 1) begin @(negedge clk); while (!tick) @(negedge clk); end end
    endtask

    // Press a button at a given clock offset after a tick (0 = on the tick cycle)
    task press_rec(input integer offset);
        begin
            @(negedge clk); while (!tick) @(negedge clk);
            if (offset == 0) begin brec = 1; @(negedge clk); brec = 0; end
            else begin repeat (offset) @(negedge clk); brec = 1; @(negedge clk); brec = 0; end
        end
    endtask

    task press_clr(input integer offset);
        begin
            @(negedge clk); while (!tick) @(negedge clk);
            repeat (offset) @(negedge clk);
            bclr = 1; @(negedge clk); bclr = 0;
        end
    endtask

    task expect_state(input [1:0] s, input [8*40-1:0] msg);
        begin
            if (state !== s) begin
                $display("FAIL: %0s (state=%0d expected %0d)", msg, state, s);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst = 1'b0;
        wait_samples(5);
        expect_state(0, "not idle after reset");

        // 1) Record 20 samples, then play 3 loops
        press_rec(2);
        wait_samples(19);
        press_rec(3);
        wait_samples(2);
        expect_state(2, "not playing after 2nd rec press");
        if (loop_len != 20) begin $display("FAIL: loop_len=%0d expected 20", loop_len); errors = errors + 1; end
        wait_samples(60);

        // 2) Overdub one full loop, then back to play (button on tick cycle)
        press_rec(0);
        wait_samples(2); expect_state(3, "not overdubbing");
        wait_samples(20);
        press_rec(5);
        wait_samples(45);
        expect_state(2, "not back to play after overdub");

        // 3) Saturation: overdub large DC repeatedly
        @(negedge clk);
        press_rec(1);
        force ain = 16'sd30000;
        wait_samples(70);
        release ain;
        press_rec(1);
        wait_samples(25);
        for (k = 0; k < 20; k = k + 1)
            if (dut.mem[k] !== 16'h7FFF) begin
                $display("FAIL: mem[%0d]=%h not saturated at 7FFF", k, dut.mem[k]); errors = errors + 1;
            end

        // 4) Clear mid-loop -> idle, silent loop_out
        press_clr(4);
        wait_samples(3);
        expect_state(0, "clear did not return to idle");
        if (loop_out !== 0) begin $display("FAIL: loop_out not 0 in idle"); errors = errors + 1; end

        // 5) Record past the end of memory -> auto PLAY with full length
        press_rec(1);
        wait_samples(DEPTH + 5);
        expect_state(2, "no auto-play when memory full");
        if (loop_len != DEPTH) begin $display("FAIL: full loop_len=%0d", loop_len); errors = errors + 1; end
        wait_samples(DEPTH * 2);

        // 6) Two rec presses within one sample period: REC with 0 samples -> IDLE
        press_clr(1);
        press_rec(1);                 // -> REC at next tick
        @(negedge clk); while (!tick) @(negedge clk);   // REC begins on this tick
        // ptr is still 0 until this transaction finishes; second press lands before next tick
        brec = 1; @(negedge clk); brec = 0;
        wait_samples(3);
        // model decides; with one sample written the loop has length 1
        wait_samples(5);

        // 7) Clear and rec pressed in the same sample: clear wins
        press_rec(2);
        wait_samples(10);
        @(negedge clk); while (!tick) @(negedge clk);
        repeat (2) @(negedge clk); brec = 1; bclr = 1; @(negedge clk); brec = 0; bclr = 0;
        wait_samples(2);
        expect_state(0, "clear should win over rec");

        if (checks < 300) begin $display("FAIL: too few model checks (%0d)", checks); errors = errors + 1; end
        if (errors == 0) $display("PASS (%0d per-sample model checks)", checks);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
