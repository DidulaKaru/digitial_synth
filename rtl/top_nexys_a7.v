`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// top_nexys_a7
//   Multi-timbre synthesizer + 16-step sequencer + BRAM looper for the
//   Digilent Nexys A7-100T. Port names match constraints/Nexys-A7-100T-Master.xdc.
//   See docs/architecture.md for the datapath and control map.
//
//   Parameters default to the hardware values; the testbench shrinks them.
// -----------------------------------------------------------------------------
module top_nexys_a7 #(
    parameter DEBOUNCE_CYCLES = 1000000,     // 10 ms
    parameter REFRESH_DIV     = 100000,      // 1 ms per 7-seg digit
    parameter SAMPLE_DIV      = 3200,        // 100 MHz / 3200 = 31.25 kHz
    parameter SEQ_CLK_HZ      = 100000000,   // tempo reference
    parameter LOOP_ADDR_W     = 18           // 256K samples = 8.39 s
) (
    input  wire        CLK100MHZ,
    input  wire [15:0] SW,
    input  wire        BTNC,
    input  wire        BTNU,
    input  wire        BTND,
    input  wire        BTNL,
    input  wire        BTNR,
    output wire [15:0] LED,
    output wire        LED16_R,
    output wire        LED16_G,
    output wire        LED16_B,
    output wire        LED17_R,
    output wire        LED17_G,
    output wire        LED17_B,
    output wire        CA, CB, CC, CD, CE, CF, CG, DP,
    output wire [7:0]  AN,
    output wire        AUD_PWM,
    output wire        AUD_SD
);
    wire clk = CLK100MHZ;

    // ---------------- power-on reset (no reset button used) ----------------
    reg  [3:0] por_cnt = 4'd0;
    wire       rst     = ~&por_cnt;
    always @(posedge clk)
        if (rst) por_cnt <= por_cnt + 4'd1;

    // ---------------- audio sample-rate clock enable ----------------
    localparam SDW = (SAMPLE_DIV < 2) ? 1 : $clog2(SAMPLE_DIV);
    reg [SDW-1:0] sdiv;
    reg           sample_tick;
    always @(posedge clk) begin
        if (rst) begin
            sdiv        <= {SDW{1'b0}};
            sample_tick <= 1'b0;
        end else begin
            sample_tick <= (sdiv == SAMPLE_DIV - 1);
            sdiv        <= (sdiv == SAMPLE_DIV - 1) ? {SDW{1'b0}} : sdiv + 1'b1;
        end
    end

    // ---------------- buttons ----------------
    // bit: 0 BTNC, 1 BTNU, 2 BTND, 3 BTNL, 4 BTNR
    wire [4:0] btn_level, btn_rise;
    btn_debounce #(.N(5), .STABLE_CYCLES(DEBOUNCE_CYCLES)) u_btn (
        .clk(clk), .rst(rst),
        .btn_in({BTNR, BTNL, BTND, BTNU, BTNC}),
        .btn_level(btn_level), .btn_rise(btn_rise)
    );

    // ---------------- sequencer ----------------
    wire        seq_running, seq_gate, seq_step_tick;
    wire [3:0]  seq_step, seq_edit;
    wire [15:0] seq_leds;
    wire [7:0]  seq_bpm;
    wire [6:0]  seq_note;
    step_sequencer #(.CLK_HZ(SEQ_CLK_HZ)) u_seq (
        .clk(clk), .rst(rst),
        .run_toggle(btn_rise[0]), .btn_left(btn_rise[3]), .btn_right(btn_rise[4]),
        .step_data_in(SW[15:8]),
        .running(seq_running), .step_idx(seq_step), .edit_idx(seq_edit),
        .step_leds(seq_leds), .bpm(seq_bpm), .note(seq_note), .gate(seq_gate),
        .step_tick(seq_step_tick)
    );

    // ---------------- voice: DDS -> ADSR/VCA ----------------
    wire signed [15:0] osc;
    dds_voice u_dds (
        .clk(clk), .rst(rst), .sample_tick(sample_tick),
        .note(seq_note), .timbre(SW[3:0]), .sample_out(osc)
    );

    wire signed [15:0] voice;
    wire [15:0]        env;
    wire [2:0]         env_state;
    adsr_env u_env (
        .clk(clk), .rst(rst), .sample_tick(sample_tick),
        .gate(seq_gate), .preset(SW[7:4]), .sample_in(osc),
        .env(env), .state(env_state), .sample_out(voice)
    );

    // -6 dB headroom for loop layers
    wire signed [15:0] voice_att = voice >>> 1;

    // ---------------- looper ----------------
    wire [1:0]               loop_state;
    wire signed [15:0]       loop_out, mix;
    wire [LOOP_ADDR_W:0]     loop_len;
    wire [LOOP_ADDR_W-1:0]   loop_ptr;
    bram_looper #(.ADDR_W(LOOP_ADDR_W)) u_loop (
        .clk(clk), .rst(rst), .sample_tick(sample_tick),
        .audio_in(voice_att), .btn_rec(btn_rise[1]), .btn_clear(btn_rise[2]),
        .state(loop_state), .loop_out(loop_out), .mix_out(mix),
        .loop_len(loop_len), .play_ptr(loop_ptr)
    );

    // ---------------- audio out ----------------
    wire pwm;
    pwm_audio_out u_pwm (.clk(clk), .rst(rst), .sample_in(mix), .pwm_out(pwm));

    assign AUD_PWM = pwm ? 1'bz : 1'b0;   // open-drain; board pull-up gives '1'
    assign AUD_SD  = 1'b1;                // enable the onboard amplifier

    // ---------------- LEDs ----------------
    assign LED = seq_leds;

    // RGB LEDs at 1/8 duty (full brightness is uncomfortable)
    reg [2:0] dim_cnt;
    always @(posedge clk) begin
        if (rst) dim_cnt <= 3'd0;
        else     dim_cnt <= dim_cnt + 3'd1;
    end
    wire dim_on = (dim_cnt == 3'd0);

    localparam [1:0] L_IDLE = 2'd0, L_REC = 2'd1, L_PLAY = 2'd2, L_OVD = 2'd3;
    wire c_red   = (loop_state == L_REC);
    wire c_green = (loop_state == L_IDLE);
    wire c_blue  = (loop_state == L_PLAY) || (loop_state == L_OVD);

    assign LED16_R = dim_on & c_red;
    assign LED16_G = dim_on & c_green;
    assign LED16_B = dim_on & c_blue;
    assign LED17_R = dim_on & (c_red | (loop_state == L_OVD));   // overdub = magenta
    assign LED17_G = dim_on & c_green;
    assign LED17_B = dim_on & c_blue;

    // ---------------- 7-segment display ----------------
    localparam [4:0] G_BLANK = 5'd16, G_G = 5'd17, G_DASH = 5'd18;

    // 8-bit binary -> 3 BCD digits (double dabble)
    function [11:0] bin2bcd;
        input [7:0] b;
        integer j;
        reg [19:0] s;
        begin
            s = {12'd0, b};
            for (j = 0; j < 8; j = j + 1) begin
                if (s[11:8]  >= 4'd5) s[11:8]  = s[11:8]  + 4'd3;
                if (s[15:12] >= 4'd5) s[15:12] = s[15:12] + 4'd3;
                if (s[19:16] >= 4'd5) s[19:16] = s[19:16] + 4'd3;
                s = s << 1;
            end
            bin2bcd = s[19:8];
        end
    endfunction

    // note-name glyph (letter) for pitch class 0..11, {sharp, glyph}
    function [5:0] note_glyph;
        input [3:0] pc;
        begin
            case (pc)
                4'd0:  note_glyph = {1'b0, 5'd12}; // C
                4'd1:  note_glyph = {1'b1, 5'd12}; // C#
                4'd2:  note_glyph = {1'b0, 5'd13}; // d
                4'd3:  note_glyph = {1'b1, 5'd13}; // d#
                4'd4:  note_glyph = {1'b0, 5'd14}; // E
                4'd5:  note_glyph = {1'b0, 5'd15}; // F
                4'd6:  note_glyph = {1'b1, 5'd15}; // F#
                4'd7:  note_glyph = {1'b0, G_G};   // G
                4'd8:  note_glyph = {1'b1, G_G};   // G#
                4'd9:  note_glyph = {1'b0, 5'd10}; // A
                4'd10: note_glyph = {1'b1, 5'd10}; // A#
                default: note_glyph = {1'b0, 5'd11}; // b
            endcase
        end
    endfunction

    wire [11:0] bpm_bcd   = bin2bcd(seq_bpm);
    wire [14:0] note_x171 = seq_note * 8'd171;           // exact /12 for 0..127
    wire [3:0]  oct_raw   = note_x171[14:11];            // floor(note / 12), 0..10
    wire [6:0]  oct_x12   = {oct_raw, 3'b000} + {1'b0, oct_raw, 2'b00};
    wire [6:0]  pc7       = seq_note - oct_x12;
    wire [3:0]  pclass    = pc7[3:0];                    // pitch class 0..11
    wire [5:0]  ng        = note_glyph(pclass);

    wire [4:0] d7 = (bpm_bcd[11:8] == 4'd0) ? G_BLANK : {1'b0, bpm_bcd[11:8]};
    wire [4:0] d6 = {1'b0, bpm_bcd[7:4]};
    wire [4:0] d5 = {1'b0, bpm_bcd[3:0]};
    wire [4:0] d3 = {1'b0, SW[3:0]};
    wire [4:0] d1 = ng[4:0];
    wire [4:0] d0 = (oct_raw == 4'd0) ? G_DASH : {1'b0, oct_raw - 4'd1};   // MIDI octave

    wire [39:0] glyphs = {d7, d6, d5, G_BLANK, d3, G_BLANK, d1, d0};
    wire [7:0]  dp_en  = {2'b00, seq_gate, 3'b000, ng[5], 1'b0};

    wire [6:0] seg_n;
    wire       dp_n;
    wire [7:0] an_n;
    seven_seg_mux #(.REFRESH_DIV(REFRESH_DIV)) u_seg (
        .clk(clk), .rst(rst), .glyphs(glyphs), .dp_en(dp_en),
        .seg_n(seg_n), .dp_n(dp_n), .an_n(an_n)
    );
    assign {CG, CF, CE, CD, CC, CB, CA} = seg_n;
    assign DP = dp_n;
    assign AN = an_n;
endmodule
