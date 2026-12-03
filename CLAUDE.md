# Nexys A7-100T Multi-Timbre Digital Synthesizer & Looper

## Toolchain & Simulation Rules
- **Simulator:** Icarus Verilog (`iverilog -Wall -g2005`).
- **Language Standard:** Strict **Verilog-2001** (`-g2005`). Do NOT use SystemVerilog-only keywords (`logic`, `always_ff`, `always_comb`, `typedef`) or Xilinx primitive IP cores inside `rtl/` submodules so all teammates can simulate locally without Vivado.
- **Test-Driven Verification:** Every module `rtl/<name>.v` MUST have a self-checking testbench `tb/tb_<name>.v` that checks expected outputs with `if (...) $display("FAIL: ...");` and ends with `$display("PASS"); $finish;`.
- **Run Tests:** Execute `make sim TB=tb_<name>` after every edit and fix all warnings/failures before finishing.

## Hardware Target (Digilent Nexys A7-100T, XC7A100T-1CSG324C)
- `CLK100MHZ`: 100 MHz system clock (pin E3). Use synchronous clock-enable ticks rather than gated clocks.
- `SW[15:0]`: Timbre select (`SW[3:0]`), ADSR preset (`SW[7:4]`), step note/pattern (`SW[15:8]`).
- `BTNC`, `BTNU`, `BTND`, `BTNL`, `BTNR`: Active-high pushbuttons (debounce all buttons in `btn_debounce.v`).
- `LED[15:0]`: 16-step sequencer position indicator.
- `LED16_R/G/B`, `LED17_R/G/B`: Looper state RGB LEDs (Idle=Green, Recording=Red, Overdub/Play=Blue).
- `CA..CG`, `DP`, `AN[7:0]`: Active-low 8-digit 7-segment display (BPM, active timbre, note).
- `AUD_PWM`, `AUD_SD`: Mono PWM audio output (set `AUD_SD = 1'b1` to enable the onboard amp).

## Module Boundaries (Do Not Cross-Edit)
- `rtl/dds_voice.v` + `rtl/adsr_env.v`: Phase-accumulator multi-waveform DDS + envelope generator.
- `rtl/step_sequencer.v`: 16-step programmable hardware sequencer + BPM tick generator.
- `rtl/bram_looper.v`: Circular BRAM audio recorder/overdub looper (infer BRAM via synchronous `reg [15:0] mem [0:N-1]`).
- `rtl/pwm_audio_out.v` + `rtl/seven_seg_mux.v` + `rtl/btn_debounce.v`: Board I/O drivers.
- `rtl/top_nexys_a7.v`: Top-level wiring connecting all modules to XDC pins.
