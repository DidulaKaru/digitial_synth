`timescale 1ns / 1ps
// -----------------------------------------------------------------------------
// bram_looper
//   Circular BRAM audio looper with record / play / overdub.
//
//   States: IDLE -> (rec) -> RECORD -> (rec) -> PLAY <-> (rec) <-> OVERDUB
//           any  -> (clear) -> IDLE
//   - RECORD writes audio_in at ptr; the 2nd rec press sets loop_len = ptr.
//     Reaching the end of memory auto-switches to PLAY with loop_len = DEPTH.
//   - PLAY reads mem[ptr]; ptr wraps at loop_len.
//   - OVERDUB reads mem[ptr] and writes back sat(mem[ptr] + audio_in).
//   - mix_out = sat(audio_in + loop_out).
//
//   One memory transaction per sample_tick (5 clocks), single-port, read-first.
//   Button pulses arriving mid-transaction are held pending until the next tick.
//   Memory: 2^ADDR_W x 16 bit, inferred as block RAM (no reset on the array).
// -----------------------------------------------------------------------------
module bram_looper #(
    parameter ADDR_W = 18
) (
    input  wire                clk,
    input  wire                rst,
    input  wire                sample_tick,
    input  wire signed [15:0]  audio_in,
    input  wire                btn_rec,
    input  wire                btn_clear,
    output reg  [1:0]          state,
    output reg  signed [15:0]  loop_out,
    output reg  signed [15:0]  mix_out,
    output reg  [ADDR_W:0]     loop_len,
    output reg  [ADDR_W-1:0]   play_ptr
);
    localparam [1:0] S_IDLE = 2'd0, S_REC = 2'd1, S_PLAY = 2'd2, S_OVD = 2'd3;
    localparam [ADDR_W:0]   DEPTH    = {1'b1, {ADDR_W{1'b0}}};
    localparam [ADDR_W-1:0] LAST_ADR = {ADDR_W{1'b1}};

    // ---------------- block RAM (inference template) ----------------
    reg [15:0]        mem [0:(1 << ADDR_W) - 1];
    reg [ADDR_W-1:0]  mem_addr;
    reg               mem_we;
    reg [15:0]        mem_wdata;
    reg [15:0]        mem_rdata;

    always @(posedge clk) begin
        if (mem_we)
            mem[mem_addr] <= mem_wdata;
        mem_rdata <= mem[mem_addr];
    end

    // ---------------- helpers ----------------
    function signed [15:0] sat_add;
        input signed [15:0] a;
        input signed [15:0] b;
        reg   signed [16:0] s;
        begin
            s = {a[15], a} + {b[15], b};
            if (s > 17'sd32767)       sat_add = 16'sd32767;
            else if (s < -17'sd32768) sat_add = -16'sd32768;
            else                      sat_add = s[15:0];
        end
    endfunction

    // ---------------- control ----------------
    reg [2:0]         sub;
    reg               rec_pend, clr_pend;
    reg signed [15:0] in_s;
    reg signed [15:0] rd_q;

    wire ev_rec = rec_pend | btn_rec;
    wire ev_clr = clr_pend | btn_clear;
    wire [ADDR_W:0] ptr_inc = {1'b0, play_ptr} + 1'b1;

    always @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            loop_out  <= 16'sd0;
            mix_out   <= 16'sd0;
            loop_len  <= {(ADDR_W+1){1'b0}};
            play_ptr  <= {ADDR_W{1'b0}};
            mem_addr  <= {ADDR_W{1'b0}};
            mem_we    <= 1'b0;
            mem_wdata <= 16'd0;
            sub       <= 3'd0;
            rec_pend  <= 1'b0;
            clr_pend  <= 1'b0;
            in_s      <= 16'sd0;
            rd_q      <= 16'sd0;
        end else begin
            mem_we <= 1'b0;
            if (btn_rec)   rec_pend <= 1'b1;
            if (btn_clear) clr_pend <= 1'b1;

            case (sub)
                // ---- tick: apply events, latch input, issue address ----
                3'd0: if (sample_tick) begin
                    rec_pend <= 1'b0;
                    clr_pend <= 1'b0;
                    in_s     <= audio_in;
                    sub      <= 3'd1;
                    mem_addr <= play_ptr;
                    if (ev_clr) begin
                        state    <= S_IDLE;
                        loop_len <= {(ADDR_W+1){1'b0}};
                        play_ptr <= {ADDR_W{1'b0}};
                    end else if (ev_rec) begin
                        case (state)
                            S_IDLE: begin
                                state    <= S_REC;
                                play_ptr <= {ADDR_W{1'b0}};
                                mem_addr <= {ADDR_W{1'b0}};
                            end
                            S_REC: begin
                                // nothing recorded yet -> abandon
                                state    <= (play_ptr == 0) ? S_IDLE : S_PLAY;
                                loop_len <= {1'b0, play_ptr};
                                play_ptr <= {ADDR_W{1'b0}};
                                mem_addr <= {ADDR_W{1'b0}};
                            end
                            S_PLAY:  state <= S_OVD;
                            default: state <= S_PLAY;
                        endcase
                    end
                end

                // ---- BRAM read in flight ----
                3'd1: sub <= 3'd2;

                // ---- output pipeline register (BRAM cascade mux) ----
                3'd2: begin
                    rd_q <= mem_rdata;
                    sub  <= 3'd3;
                end

                // ---- produce outputs, schedule write ----
                3'd3: begin
                    sub <= 3'd4;
                    case (state)
                        S_REC: begin
                            loop_out  <= 16'sd0;
                            mix_out   <= in_s;
                            mem_we    <= 1'b1;
                            mem_wdata <= in_s;
                        end
                        S_PLAY: begin
                            loop_out <= rd_q;
                            mix_out  <= sat_add(in_s, rd_q);
                        end
                        S_OVD: begin
                            loop_out  <= rd_q;
                            mix_out   <= sat_add(in_s, rd_q);
                            mem_we    <= 1'b1;
                            mem_wdata <= sat_add(rd_q, in_s);
                        end
                        default: begin
                            loop_out <= 16'sd0;
                            mix_out  <= in_s;
                        end
                    endcase
                end

                // ---- write lands; advance pointer ----
                default: begin
                    sub <= 3'd0;
                    case (state)
                        S_REC:
                            if (play_ptr == LAST_ADR) begin
                                state    <= S_PLAY;
                                loop_len <= DEPTH;
                                play_ptr <= {ADDR_W{1'b0}};
                            end else
                                play_ptr <= ptr_inc[ADDR_W-1:0];
                        S_PLAY, S_OVD:
                            play_ptr <= (ptr_inc == loop_len) ? {ADDR_W{1'b0}}
                                                              : ptr_inc[ADDR_W-1:0];
                        default: ;
                    endcase
                end
            endcase
        end
    end
endmodule
