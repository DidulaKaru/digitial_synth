`timescale 1ns / 1ps
// Self-checking testbench for btn_debounce
module tb_btn_debounce;
    localparam N      = 3;
    localparam STABLE = 20;

    reg          clk = 1'b0;
    reg          rst = 1'b1;
    reg  [N-1:0] btn = {N{1'b0}};
    wire [N-1:0] level;
    wire [N-1:0] rise;

    integer errors = 0;
    integer rise_cnt0 = 0;
    integer rise_cnt1 = 0;
    integer rise_cnt2 = 0;
    integer i;

    btn_debounce #(.N(N), .STABLE_CYCLES(STABLE)) dut (
        .clk(clk), .rst(rst), .btn_in(btn),
        .btn_level(level), .btn_rise(rise)
    );

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if (rise[0]) rise_cnt0 = rise_cnt0 + 1;
        if (rise[1]) rise_cnt1 = rise_cnt1 + 1;
        if (rise[2]) rise_cnt2 = rise_cnt2 + 1;
    end

    // rise must never be wider than one cycle
    reg [N-1:0] rise_d = 0;
    always @(posedge clk) begin
        if ((rise & rise_d) != 0) begin
            $display("FAIL: btn_rise wider than one cycle at %0t", $time);
            errors = errors + 1;
        end
        rise_d <= rise;
    end

    task check(input cond, input [8*64-1:0] msg);
        begin
            if (!cond) begin
                $display("FAIL: %0s (t=%0t level=%b rises=%0d/%0d/%0d)",
                         msg, $time, level, rise_cnt0, rise_cnt1, rise_cnt2);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (5) @(posedge clk);
        rst = 1'b0;
        repeat (5) @(posedge clk);
        check(level == 0, "level not 0 after reset");

        // 1) Bouncy press on btn0: toggles faster than STABLE -> no change
        for (i = 0; i < 10; i = i + 1) begin
            btn[0] = ~btn[0];
            repeat (STABLE / 3) @(posedge clk);
        end
        btn[0] = 1'b0;
        repeat (STABLE + 5) @(posedge clk);
        check(level[0] == 1'b0, "bounce-only glitches changed level");
        check(rise_cnt0 == 0, "bounce-only glitches produced rise");

        // 2) Bouncy press that then settles high -> exactly one rise
        for (i = 0; i < 6; i = i + 1) begin
            btn[0] = ~btn[0];
            repeat (3) @(posedge clk);
        end
        btn[0] = 1'b1;
        repeat (STABLE - 5) @(posedge clk);
        check(level[0] == 1'b0, "level changed before STABLE cycles elapsed");
        repeat (15) @(posedge clk);
        check(level[0] == 1'b1, "level did not go high after stable press");
        check(rise_cnt0 == 1, "expected exactly one rise on btn0");

        // 3) Hold for a long time -> still one rise
        repeat (STABLE * 5) @(posedge clk);
        check(rise_cnt0 == 1, "held button produced extra rises");

        // 4) Release with bounce -> level goes low, no rise
        for (i = 0; i < 6; i = i + 1) begin
            btn[0] = ~btn[0];
            repeat (2) @(posedge clk);
        end
        btn[0] = 1'b0;
        repeat (STABLE + 10) @(posedge clk);
        check(level[0] == 1'b0, "level did not return low on release");
        check(rise_cnt0 == 1, "release produced a rise");

        // 5) Independent channels: btn2 press does not affect btn1
        btn[2] = 1'b1;
        repeat (STABLE + 10) @(posedge clk);
        check(level == 3'b100, "channel independence broken");
        check(rise_cnt2 == 1 && rise_cnt1 == 0, "wrong rise counts on ch1/ch2");

        // 6) Two presses -> two rises
        btn[2] = 1'b0; repeat (STABLE + 10) @(posedge clk);
        btn[2] = 1'b1; repeat (STABLE + 10) @(posedge clk);
        check(rise_cnt2 == 2, "second press not detected on ch2");

        // 7) Reset mid-press clears level
        rst = 1'b1; @(posedge clk); @(posedge clk);
        check(level == 0, "reset did not clear level");
        rst = 1'b0;

        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
