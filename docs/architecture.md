# Architecture — Nexys A7-100T Multi-Timbre Synthesizer & Looper

Single clock domain: everything runs on `CLK100MHZ` (100 MHz). Slower rates are
produced as **one-cycle clock-enable ticks**, never as derived clocks.

| Rate              | Value                        | Generator                          |
|-------------------|------------------------------|------------------------------------|
| System clock      | 100 MHz                      | `CLK100MHZ` (pin E3)               |
| Audio sample tick | 100 MHz / 3200 = **31.25 kHz** | `sample_div` counter in `top_nexys_a7` |
| Step tick (16th)  | BPM × 4 / 60 Hz              | `step_sequencer` (exact modular accumulator) |
| Delta-sigma bit   | 100 MHz (OSR = 3200)         | `pwm_audio_out`                    |
| 7-seg digit scan  | 1 kHz/digit (125 Hz frame)   | `seven_seg_mux`                    |
| Button debounce   | 10 ms stable window          | `btn_debounce`                     |

31.25 kHz was chosen over 48 kHz because it divides 100 MHz exactly, its
Nyquist (15.6 kHz) matches the board's analog low-pass output filter, and it
gives the looper ~55 % more recording time for the same BRAM.

Reset: the board's `CPU_RESETN` is not used. `top_nexys_a7` contains a
16-cycle power-on reset (`por_cnt` with a configuration-time initial value) that
drives a synchronous active-high `rst` into every module.

---

## 1. Datapath

```
             SW[15:8]  BTNC BTNL BTNR                        SW[3:0]       SW[7:4]
                 │       │    │    │                           │             │
                 │   ┌───┴────┴────┴──┐                        │             │
 BTN* ──► btn_debounce ─► rise pulses │                        │             │
                 │   └───┬────────────┘                        │             │
                 ▼       ▼                                     ▼             ▼
          ┌──────────────────┐ note[6:0] ┌─────────────┐ osc  ┌──────────────────┐
          │  step_sequencer  ├──────────►│  dds_voice  ├─────►│     adsr_env     │
          │  BPM accumulator │           │ 32-bit phase│ s16  │ envelope + VCA   │
          │  16×8 pattern RAM├──gate────────────────────────► │ (s16 × u16 >>16) │
          └──┬──────┬────────┘           └─────────────┘      └────────┬─────────┘
             │      │ bpm, step                                        │ voice s16
     LED[15:0]      ▼                                            >>> 1 (-6 dB headroom)
                 display glue ──► seven_seg_mux ──► CA..CG,DP,AN       ▼
                                                              ┌──────────────────┐
                    BTNU (rec/play/overdub), BTND (clear) ───► │   bram_looper    │
                                                              │ 256K×16 circular │
                                          LED16/17 RGB ◄──────┤ mix = sat(in+loop)│
                                                              └────────┬─────────┘
                                                                       │ mix s16
                                                              ┌────────▼─────────┐
                                                              │  pwm_audio_out   │
                                                              │ 1st-order ΔΣ     │──► AUD_PWM (open-drain)
                                                              └──────────────────┘    AUD_SD = 1
```

Sample flow (all stages advance on the same `sample_tick`; each stage consumes
its upstream neighbour's *registered* output, so the end-to-end latency is a
few samples — inaudible):

1. **step_sequencer** — on every 16th-note boundary loads `pattern[step]`.
   `gate` is high for the first 50 % of the step if the step's enable bit is
   set; `note` is the step's MIDI note. While stopped, `gate = 0` and `note`
   previews `SW[14:8]`.
2. **dds_voice** — `phase += inc[note]` (32-bit accumulator, 128-entry ROM of
   increments for 31.25 kHz). A 3-stage pipeline produces one of 16 waveforms
   selected by `SW[3:0]` as a signed 16-bit sample.
3. **adsr_env** — rising `gate` → attack (from current level, click-free);
   falling `gate` → release. Linear attack, exponential decay/release. The
   16-bit envelope multiplies the oscillator sample (VCA). Preset by `SW[7:4]`.
4. **top glue** — voice is halved (−6 dB) to leave headroom for loop layers.
5. **bram_looper** — records / plays / overdubs the voice stream and outputs
   `mix = saturate(voice + loop_playback)`.
6. **pwm_audio_out** — first-order delta-sigma modulator at 100 MHz converts the
   16-bit mix into a 1-bit density stream; the board's analog filter
   reconstructs audio. `AUD_PWM` is driven open-drain (`0` or `Z`) as Digilent
   recommends; `AUD_SD = 1` enables the amplifier.

### User interface

| Control      | Function |
|--------------|----------|
| `SW[3:0]`    | Timbre (table below) |
| `SW[7:4]`    | ADSR preset (table below) |
| `SW[15]`     | Step-entry: gate enable bit of the step being written |
| `SW[14:8]`   | Step-entry: MIDI note (0–127) of the step being written |
| `BTNC`       | Sequencer Run / Stop |
| `BTNL`       | Running: BPM − 4.  Stopped: edit cursor ← |
| `BTNR`       | Running: BPM + 4.  Stopped: write `SW[15:8]` into cursor step, cursor → |
| `BTNU`       | Looper: Idle→Record→Play→Overdub→Play→Overdub… |
| `BTND`       | Looper: Clear (→ Idle) |
| `LED[15:0]`  | One-hot: play position (running) or edit cursor (stopped) |
| `LED16`      | Looper state: Idle = green, Record = red, Play/Overdub = blue |
| `LED17`      | Same as LED16, but Overdub = magenta (red+blue) to tell it apart from Play |
| 7-seg        | `AN7..AN5` BPM (decimal), `AN3` timbre (hex), `AN1` note letter (DP = sharp), `AN0` octave; DP of `AN5` flashes with the gate |

RGB LEDs are dimmed to 1/8 duty in `top_nexys_a7` (they are very bright at 100 %).

On reset the sequencer holds a built-in 16-step demo pattern at 120 BPM so the
board makes sound immediately after pressing `BTNC`.

### Timbres (`SW[3:0]`)

| # | Name        | Construction (p = phase) |
|---|-------------|--------------------------|
| 0 | Sine        | 1024-pt sine (256-entry quarter-wave ROM) |
| 1 | Triangle    | folded saw |
| 2 | Saw         | p[31:16] |
| 3 | Square      | 50 % pulse |
| 4 | Pulse 25 %  | DC-free levels +24576 / −8192 |
| 5 | Pulse 12.5 %| DC-free levels +28672 / −4096 |
| 6 | Organ       | ½·sin(p) + ¼·sin(2p) + ¼·sin(4p) |
| 7 | Rectified   | 1.5·\|sin(p)\| − 3/π (DC removed) |
| 8 | Supersaw    | average of two saws, 2nd detuned by +inc/128 |
| 9 | Saw + Sub   | ½·saw + ½·square one octave down |
|10 | FM Bell     | sin(p + 2·sin(2p)) (2-stage pipelined phase modulation) |
|11 | Bitcrush    | sine quantised to 3 bits (mid-rise, no DC bias) |
|12 | Ring        | sin(p) × square(3p) |
|13 | PWM         | pulse whose width is swept by a ~0.5 Hz LFO |
|14 | Noise       | 16-bit Galois LFSR, one step per sample |
|15 | Detuned Sq  | average of two squares, 2nd detuned by +inc/128 |

Every timbre is verified to have |mean| < 2500 LSB (−22 dBFS): a DC component
would be multiplied by the envelope and heard as a thump on each note.
Notes near Nyquist alias (no band-limiting); accepted for a lo-fi synth.

### ADSR presets (`SW[7:4]`)

Envelope accumulator is 24 bits. Attack adds `A_INC` per sample (time =
2^24 / A_INC samples). Decay/release: `env -= ((env − target) >> SHIFT) + 1`,
time constant ≈ 2^SHIFT samples (2^10 ≈ 33 ms, 2^12 ≈ 131 ms, 2^14 ≈ 524 ms).

| # | Name     | Attack  | D shift | Sustain | R shift |
|---|----------|---------|---------|---------|---------|
| 0 | Pluck    | ~1 ms   | 11 | 0 %   | 10 |
| 1 | Piano    | ~2 ms   | 13 | 25 %  | 12 |
| 2 | Organ    | ~1 ms   | 8  | 100 % | 9  |
| 3 | Pad      | ~500 ms | 14 | 75 %  | 15 |
| 4 | Strings  | ~200 ms | 13 | 85 %  | 13 |
| 5 | Brass    | ~50 ms  | 11 | 70 %  | 11 |
| 6 | Perc     | instant | 9  | 0 %   | 9  |
| 7 | Swell    | ~1 s    | 15 | 100 % | 14 |
| 8 | Staccato | ~1 ms   | 10 | 50 %  | 8  |
| 9 | Soft key | ~20 ms  | 12 | 40 %  | 12 |
|10 | Long pluck| ~1 ms  | 14 | 0 %   | 13 |
|11 | Gate     | instant | 8  | 100 % | 8  |
|12 | Bow      | ~100 ms | 12 | 60 %  | 12 |
|13 | Blip     | instant | 8  | 0 %   | 8  |
|14 | Choir    | ~300 ms | 13 | 90 %  | 14 |
|15 | Drone    | ~2 s    | 15 | 100 % | 15 |

---

## 2. Module port lists

All modules: `clk` = `CLK100MHZ`, `rst` = synchronous active-high.
Signed audio is two's complement `[15:0]`. "Pulse" = one-clock-wide strobe.

### `btn_debounce`
| Param | Default | Meaning |
|---|---|---|
| `N` | 5 | number of buttons |
| `STABLE_CYCLES` | 1 000 000 | input must be stable this long (10 ms) to be accepted |

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `btn_in` | in | N | raw asynchronous button pins (active high) |
| `btn_level` | out | N | debounced level |
| `btn_rise` | out | N | one-cycle pulse on debounced press |

Two-flop synchroniser per input, then a per-button saturating counter.
Top ordering: `{BTNR, BTNL, BTND, BTNU, BTNC}` = bits `[4:0]`.

### `seven_seg_mux`
| Param | Default | Meaning |
|---|---|---|
| `REFRESH_DIV` | 100 000 | clocks per digit (1 ms) |

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `glyphs` | in | 40 | 8 × 5-bit glyph code; digit *i* = `glyphs[5i+4:5i]`, digit 0 = rightmost (`AN[0]`) |
| `dp_en` | in | 8 | active-high decimal point per digit |
| `seg_n` | out | 7 | active-low `{CG,CF,CE,CD,CC,CB,CA}` |
| `dp_n` | out | 1 | active-low DP |
| `an_n` | out | 8 | active-low digit enable (exactly one low after reset) |

Glyph codes: `0–15` hex digits (`A b C d E F`), `16` blank, `17` `G`, `18` `-`.

### `dds_voice`
| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `sample_tick` | in | 1 | 31.25 kHz clock-enable |
| `note` | in | 7 | MIDI note number (69 = A4 = 440 Hz) |
| `timbre` | in | 4 | waveform select |
| `sample_out` | out | 16 signed | oscillator output, updated 3 clocks after each tick |

Internals: `phase[31:0]`, `phase2[31:0]` (detuned), `sub` toggle (sub-octave),
`lfo[31:0]` (PWM sweep), `lfsr[15:0]`, `inc` ROM (128 × 32 bit), sine
quarter-wave ROM (256 × 15 bit, combinational case ROM — no `$readmemh`, so
Icarus and Vivado see identical contents).

### `adsr_env`
| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `sample_tick` | in | 1 | envelope advances once per tick |
| `gate` | in | 1 | note on (level-sensitive; edges are detected internally) |
| `preset` | in | 4 | ADSR preset |
| `sample_in` | in | 16 signed | oscillator |
| `env` | out | 16 | current envelope level (0 … 0xFFFF) |
| `state` | out | 3 | 0 Idle, 1 Attack, 2 Decay, 3 Sustain, 4 Release |
| `sample_out` | out | 16 signed | `(sample_in × env) >>> 16`, registered on each tick |

### `step_sequencer`
| Param | Default | Meaning |
|---|---|---|
| `CLK_HZ` | 100 000 000 | system clock (tempo scale) |
| `BPM_MIN` / `BPM_MAX` | 40 / 240 | |
| `BPM_DEFAULT` | 120 | |
| `BPM_STEP` | 4 | BPM change per button press |

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `run_toggle` | in | 1 | pulse — start/stop |
| `btn_left` | in | 1 | pulse — BPM− (running) / cursor← (stopped) |
| `btn_right` | in | 1 | pulse — BPM+ (running) / write & cursor→ (stopped) |
| `step_data_in` | in | 8 | `[7]` gate enable, `[6:0]` MIDI note |
| `running` | out | 1 | |
| `step_idx` | out | 4 | current play step |
| `edit_idx` | out | 4 | edit cursor |
| `step_leds` | out | 16 | one-hot of `step_idx` (running) or `edit_idx` (stopped) |
| `bpm` | out | 8 | current tempo |
| `note` | out | 7 | note to play |
| `gate` | out | 1 | high for first half of an enabled step |
| `step_tick` | out | 1 | pulse at the start of every step |

Tempo: each clock `acc += bpm`; when `acc ≥ CLK_HZ·15` → `acc −= CLK_HZ·15`, next
step. Steps/s = bpm/15 = 16th notes, exact for every integer BPM (no divider).

### `bram_looper`
| Param | Default | Meaning |
|---|---|---|
| `ADDR_W` | 18 | depth = 2^ADDR_W samples |

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `sample_tick` | in | 1 | one memory transaction per tick |
| `audio_in` | in | 16 signed | live voice |
| `btn_rec` | in | 1 | pulse (BTNU) |
| `btn_clear` | in | 1 | pulse (BTND) |
| `state` | out | 2 | 0 Idle, 1 Record, 2 Play, 3 Overdub |
| `loop_out` | out | 16 signed | loop playback (0 in Idle/Record) |
| `mix_out` | out | 16 signed | `sat(audio_in + loop_out)` |
| `loop_len` | out | ADDR_W+1 | recorded length in samples |
| `play_ptr` | out | ADDR_W | current position |

### `pwm_audio_out`
| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | |
| `sample_in` | in | 16 signed | |
| `pwm_out` | out | 1 | ΔΣ bitstream; over any 2^16 clocks with constant input the number of ones equals `sample_in + 32768` exactly |

### `top_nexys_a7`
Ports exactly match `constraints/Nexys-A7-100T-Master.xdc`:
`CLK100MHZ, SW[15:0], BTNC, BTNU, BTND, BTNL, BTNR, LED[15:0], LED16_R/G/B,
LED17_R/G/B, CA..CG, DP, AN[7:0], AUD_PWM, AUD_SD`.

Simulation-speed parameters (defaults are the hardware values; `tb_top_nexys_a7`
overrides them): `DEBOUNCE_CYCLES`, `REFRESH_DIV`, `SAMPLE_DIV` (3200),
`SEQ_CLK_HZ`, `LOOP_ADDR_W` (18).

---

## 3. Looper memory map & BRAM sizing

```
Fs              = 100 MHz / 3200            = 31 250 samples/s
Word            = 16-bit signed PCM, mono
Depth           = 2^18                      = 262 144 words
Capacity        = 262 144 × 16 bit          = 4 194 304 bit  (512 KiB)
XC7A100T BRAM   = 135 × RAMB36 (4 860 Kbit)
Used            = 4 194 304 / 32 768        = 128 RAMB36  (94.8 %)
Max loop length = 262 144 / 31 250          = 8.39 s
Bandwidth       = 1 read + 1 write / 3200 clocks (single port is ample)
```

| Address range        | Contents |
|----------------------|----------|
| `0x00000`            | first sample recorded after `BTNU` |
| `0x00001 … len−1`    | loop body, `len` = samples recorded before the 2nd `BTNU` |
| `len … 0x3FFFF`      | unused (stale data, never read) |

`play_ptr` wraps from `len−1` to `0`. If recording reaches `0x3FFFF` the looper
auto-switches to Play with `len = 2^18`.

Inference template (single-port, read-first, registered output — maps to
RAMB36E1 in Vivado and plain arrays in Icarus):

```verilog
reg [15:0] mem [0:(1<<ADDR_W)-1];
always @(posedge clk) begin
    if (mem_we) mem[mem_addr] <= mem_wdata;
    mem_rdata <= mem[mem_addr];
end
```

Per-tick transaction (`sub` counter, 5 clocks out of 3200):

| sub | Action |
|-----|--------|
| 0 | on `sample_tick`: apply pending button events, latch `audio_in`, `mem_addr ← ptr` |
| 1 | BRAM read in flight |
| 2 | `rd_q ← mem_rdata` (extra pipeline register for the 8:1 BRAM output mux) |
| 3 | `loop_out ← rd_q` (Play/Overdub); `mem_we`/`mem_wdata` set for Record (`in`) or Overdub (`sat(rd_q + in)`) |
| 4 | write lands; `ptr` advances / wraps |

If BRAM is ever needed elsewhere, set `LOOP_ADDR_W = 17` (64 RAMB36, 4.19 s).

---

## 4. Verification

`make test` runs every testbench; `make sim TB=tb_<name>` runs one.

| Testbench | What it proves |
|---|---|
| `tb_btn_debounce` | bounce rejection, exact stable-time threshold, one rise pulse per press, channel independence |
| `tb_seven_seg_mux` | one-hot-low scan, every glyph code on every digit vs. golden table, DP mapping, dwell time |
| `tb_dds_voice` | all 128 phase increments vs. ET formula (±1 LSB), measured pitch of A4/C4/A5, sine within 100 LSB of `$sin`, pulse duty cycles, saw/tri shape, all 16 timbres X-free and DC-free |
| `tb_adsr_env` | attack time, exponential decay/release time constants, sustain level of all 16 presets, click-free retrigger, 1-clock gate pulses not lost, bit-exact VCA on every sample |
| `tb_step_sequencer` | exact tempo (4000 clocks / 32 steps), BPM clamp 40–240, note/gate per step, 50 % gate, no gate glitches, step entry and cursor wrap, reset restores demo pattern |
| `tb_bram_looper` | per-sample comparison against a behavioural golden model through record, play, overdub, saturation, clear, auto-full and simultaneous button events |
| `tb_pwm_audio_out` | exact ones-density over 2^16 clocks for 10 inputs incl. full scale, noise-shaping run lengths, step response |
| `tb_top_nexys_a7` | whole design through the board pins: POR, debounced buttons, step LEDs, BPM/timbre/note display for all 128 notes, physical segment scan, audio on `AUD_PWM`, looper RGB colour in every state, silence after stop, step entry |
