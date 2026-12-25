# Detailed guide: running every step

Adaptive noise canceller (16-tap LMS) on an Artix-7 FPGA. A conventional design
is compared with two hardware optimizations, reduced-precision arithmetic and
sign-error LMS, plus a design that combines both.

| Variant | Data / weight bits | Update rule | Update multipliers |
|---|---|---|---|
| `conv`  | 16 / 24 | standard LMS, mu = 2^-6 | 16 |
| `rp`    | 10 / 18 | standard LMS, mu = 2^-6 | 16 (smaller) |
| `se`    | 16 / 24 | sign-error LMS, mu = 2^-9 | 0 |
| `rp_se` | 10 / 18 | sign-error LMS, mu = 2^-9 | 0 |

All four use the same RTL (`rtl/lms_parallel.v`) with different parameters.
The RTL output is **bit-exact** with the Python fixed-point model for all
32,768 test samples.

## Folder layout

```
python/   signals.py        test signals (speech, noise, reference mic)
          lms_models.py     float LMS + bit-accurate fixed-point model
          config.py         the 4 variants (single source of parameters)
          run_experiments.py  model runs, word-length sweep, vectors, plots, WAVs
          check_rtl.py      reads RTL sim output -> bit-exact check, SNR, WAV
          make_table.py     merges Vivado CSV + SNR -> final comparison table
matlab/   lms_check.m       MATLAB bit-accurate model + checker
          hw_analyze.m      analyzes the recording from the real FPGA (SNR, plots, WAV)
asic/     run_vcs.sh, run_dc.sh, run_pt.sh   Synopsys VCS / DC / PrimeTime flow (SAED32nm) - see asic/README_ASIC.md
rtl/      lms_parallel.v    the LMS core
tb/       tb_lms.v          self-checking testbench
sim/      run_sim.sh        Icarus Verilog simulation of all variants
vivado/   build_all.tcl     synth + impl of all variants (DSP and LUT-only)
fpga_demo/ top_arty.v, capture_uart.v, pmod_da2.v, arty_a7.xdc   Arty A7-100T alternative (not used)
          capture_uart.tcl   receives the FPGA recording over USB in Vivado's Tcl Console
          top_demo.v, nexys_a7.xdc, basys3.xdc       Nexys A7 / Basys 3 demo
          build_demo.tcl, demo_u.hex, demo_d.hex
vectors/  <variant>/        golden test vectors (u, d, y_exp, e_exp)
results/  figures, audio/*.wav, summary.json
```

## The signal setup (adaptive noise cancellation)

```
 noise source v0 ──┬──────────────────────────► u(n)  reference mic ──► [ LMS FIR w ] ──► y(n)
                   │                                                                   │ −
                   └─► acoustic path h ──► (+) ──► d(n)  primary mic ─────────────► (Σ) ──► e(n) = cleaned speech
                                           ▲                                          +
                               speech s(n)─┘
```

The LMS filter learns the path h. Then y(n) ≈ noise in d(n), and the error e(n) is the speech.

---

## Step-by-step

### 1. Python model (already run; rerun if you change anything)

```
pip install numpy scipy matplotlib
cd python
python run_experiments.py               # synthetic speech
python run_experiments.py --wav my.wav  # or your own speech recording (recommended for the demo)
```

Produces `vectors/`, `fpga_demo/demo_*.hex`, `results/fig1..fig5*.png`,
`results/audio/*.wav`, and `results/summary.json`.
Listen to `noisy.wav` vs `denoised_conv.wav` vs `denoised_rp_se.wav`.

> If you use your own WAV, rerun steps 1–2 so that the vectors and ROM files match.

### 1b. MATLAB check (optional, MATLAB desktop or MATLAB Online)

`matlab/lms_check.m` is an independent MATLAB version of the bit-accurate model.
It reads the test vectors, recomputes the LMS output, and checks that it is
identical to the golden output and to the Verilog output (`e_rtl.hex`, if it
exists). It also prints the SNR, plots the learning curves and waveforms, and
writes `results/audio/matlab_<variant>.wav`.

1. Upload the whole `lms_fpga` folder to MATLAB Drive.
2. Open `lms_fpga/matlab`.
3. Type `lms_check` in the Command Window (or `lms_check('rp_se')` for one variant).

Every line should say `EXACT EXACT`.

### 2. RTL simulation

**Icarus (quick):**
```
cd sim && ./run_sim.sh            # all four should print RESULT: PASS
cd ../python && python check_rtl.py
```

**Vivado xsim (for your report screenshots):**
1. Create an RTL project and add `rtl/lms_parallel.v` as a design source.
2. Add `tb/tb_lms.v` as a simulation source.
3. Open Settings → Simulation → *Generics/Parameters* and set, for example for `rp_se`:
   `W=10 WW=18 FW=16 MU_SH=9 SIGN_ERROR=1 VEC="C:/path/to/lms_fpga/vectors/rp_se/"`.
   Use forward slashes, an absolute path, and keep the trailing slash.
4. Run Behavioral Simulation, then `run all` in the Tcl console. The console prints PASS/FAIL.
5. Add `dut/x_in`, `dut/e_out` and `dut/w` to the wave window and set the radix to *Signed Decimal*. Use *Waveform Style → Analog* for nice plots.

### 3. Vivado implementation of all variants

From a terminal:
```
cd vivado
vivado -mode batch -source build_all.tcl                          # Nexys A7-100T part
vivado -mode batch -source build_all.tcl -tclargs xc7a35tcpg236-1 # Basys 3 part
cd ../python && python make_table.py
```
Or, on Windows, open Vivado, go to the Tcl Console at the bottom, and type:
```
cd C:/path/to/lms_fpga/vivado
source build_all.tcl
```
Use forward slashes in the path. To use a different part, first type
`set argv xc7a35tcpg236-1; set argc 1`, then `source build_all.tcl`.

This takes about 10–20 minutes. Each variant is built twice:
- `dsp`: Vivado may use DSP48 slices.
- `nodsp`: `-max_dsp 0` forces multipliers into LUTs.

The `nodsp` column is the fair comparison of arithmetic cost, because DSP slices hide it.

Outputs:
- `results/vivado_results.csv`
- the full reports in `vivado/reports/`
- `results/comparison_table.md`
- `results/fig6_resources.png`

The timing constraint is 100 MHz. The core is pipelined (7 clock cycles per sample: multiply → two adder-tree stages → error → update), so each logic path is short. If a LUT-only (`nodsp`) build of the full-width `conv` design still shows a small negative WNS, that is a real result: a 24×16 multiplier built from LUTs is slow. Fmax is reported either way. Even at 50 MHz the core handles about 7 MHz sample rates, against the 8 kHz needed.

### 4. Board demo: Nexys 4 DDR (lab board)

The Nexys 4 DDR uses the same chip (xc7a100tcsg324-1) as the Vivado results.

**Build** (at home, in the Vivado Tcl Console):
```
cd C:/path/to/lms-fpga-audio-denoising/fpga_demo
source build_demo.tcl
```
This produces `top_demo.bit`.

**Board controls:**

| Nexys 4 DDR | Function |
|---|---|
| **MONO AUDIO OUT** jack | headphones / speaker |
| SW0 down / up | hear the **noisy** input / the **denoised** output |
| SW1 up → down | reset the filter, then hear the noise fade as it learns (about 0.5 s) |
| LD0–LD6 | output level meter |
| LD7 | on while recording / sending to the PC |
| BTNC (centre button) | send the recording to the PC again |
| CPU RESET (red) | reset everything |
| **PROG** (red) | **don't press**: it erases the loaded design |

**Recording the real FPGA output** over the same micro-USB cable:
1. Find the COM port: Device Manager → Ports (COM & LPT) → USB Serial Port (COMx).
2. In the Tcl Console, run `cd .../fpga_demo`, then `set COM COM5`, then `source capture_uart.tcl`.
3. Flip SW1 up → down. After about 15 s it prints `Received 32768 samples -> hw_capture.csv`.
4. In MATLAB, run `hw_analyze('hw_capture.csv')`. You get plots, the SNR measured on the hardware, and WAV files.

The Arty A7-100T alternative (`top_arty.v` + Pmod DA2) is built with `source build_demo.tcl` after first typing `set argv arty_a7_100t; set argc 1`.

### 5. Power, done properly (SAIF-based)

The default `report_power` assumes a 12.5 % toggle rate everywhere. For the report, also measure with real switching activity:

1. In the project from step 2, set the synthesis option `-mode out_of_context`, then run Implementation.
2. Run Simulation → *Post-Implementation Functional Simulation*.
3. In the Tcl console:
   ```
   open_saif rp_se.saif
   log_saif [get_objects -r /tb_lms/dut/*]
   run all
   close_saif
   ```
4. Open the Implemented Design and run:
   ```
   read_saif rp_se.saif -strip_path tb_lms/dut
   report_power -file rp_se_power_saif.rpt
   ```

Repeat for each variant by changing the generics.

Note for the report: at an 8 kHz audio rate the core is idle most of the time, so static power dominates. The real power benefit of the optimizations shows in **dynamic power** and in **energy per sample**:

> energy per sample = P_dynamic × (cycles per sample / f_clk)

### 6. Optional: approximate multiplier

The FIR products are computed in one line of `rtl/lms_parallel.v`:
`acc = acc + w[i] * x[i];`

To use your approximate multiplier:
1. Replace this product with your multiplier module, instantiated per tap inside a `generate` loop.
2. Make the same change in `python/lms_models.py` → `lms_fixed()` (the `np.sum(w * x)` line) so that the RTL stays bit-exact.
3. Add it as a new entry in `config.py`.

## Results so far (simulation, synthetic speech, 16 taps, 8 kHz)

| Variant | Output SNR (steady state) | SNR improvement | Convergence |
|---|---|---|---|
| noisy input | −11.8 dB | — | — |
| float LMS | 14.9 dB | — | — |
| conv  | 14.9 dB | 25.1 dB | 0.64 s |
| rp    | 14.1 dB | 24.3 dB | 0.61 s |
| se    | 15.9 dB | 26.1 dB | 0.39 s |
| rp_se | 15.9 dB | 26.1 dB | 0.39 s |

The word-length sweep (`fig3`) shows that **weight width** is the critical parameter. Below about 16–18 bits the weights stall and denoising collapses. Data width can drop to 10 bits with almost no loss. Sign-error LMS needs a smaller step size (2^-9), and in this test it converges as fast as standard LMS while reaching a slightly better steady state.
