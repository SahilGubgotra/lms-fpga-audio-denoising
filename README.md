# FPGA-Based Hardware-Efficient LMS Adaptive Filter for Audio Denoising

A 16-tap **LMS (Least Mean Squares) adaptive noise canceller** in Verilog, implemented on an
**Artix-7 FPGA (Digilent Nexys4 DDR)**. A conventional design is compared with two simple hardware
optimizations, **reduced-precision arithmetic** and **sign-error LMS**, and with a design that combines both.

**Result:** the optimized design uses **50% fewer DSP slices, 67% fewer LUTs and 47% less dynamic power,
and runs 11% faster**, with the same audio quality. On the real board it removes **26 dB** of noise,
and its output matches the bit-accurate model on every sample.

<p align="center"><img src="docs/images/hw_setup.jpg" width="520" alt="Nexys4 DDR running the LMS filter with headphones"></p>

## How it works

<p align="center"><img src="docs/images/anc_system.png" width="680" alt="Adaptive noise cancellation"></p>

The primary input `d(n)` is speech plus noise that reached it through an unknown acoustic path `h`.
The reference input `u(n)` is the noise alone. The LMS filter learns `h`, predicts the noise `y(n)` and subtracts it,
so the error `e(n) = d(n) − y(n)` is the cleaned speech.

```
y(n)     = Σ w_k(n) · u(n−k)            k = 0 … 15
e(n)     = d(n) − y(n)
w_k(n+1) = w_k(n) + μ · e(n)      · u(n−k)    standard LMS   (16 update multipliers)
w_k(n+1) = w_k(n) + μ · sgn(e(n)) · u(n−k)    sign-error LMS (no update multipliers)
```

μ is a power of two, so it is implemented as a shift.

## Design variants (one parameterized RTL core)

| Variant | Data / weight bits | Update rule | μ | Update multipliers |
|---|---|---|---|---|
| `conv` (baseline) | 16 / 24 | standard LMS | 2⁻⁶ | 16 |
| `rp` | 10 / 18 | standard LMS | 2⁻⁶ | 16 (smaller) |
| `se` | 16 / 24 | sign-error LMS | 2⁻⁹ | 0 |
| **`rp_se` (optimized)** | **10 / 18** | **sign-error LMS** | **2⁻⁹** | **0** |

All four come from [`rtl/lms_parallel.v`](rtl/lms_parallel.v) with different parameters
(`W`, `WW`, `FW`, `MU_SH`, `SIGN_ERROR`). The core is a **7-stage pipeline**
(IDLE → MUL → ADD1 → ADD2 → ERR → UPD1 → UPD2) with a latency of 7 clock cycles (70 ns at 100 MHz).
Each sample is fully processed before the next one is accepted, so the pipeline does not change the LMS algorithm.

<p align="center"><img src="docs/images/lms_architecture.png" width="680" alt="LMS architecture"></p>

The word lengths were chosen with a bit-accurate word-length sweep. Weight width is the critical parameter:
below 16–18 bits the small updates round to zero.

<p align="center"><img src="docs/images/wordlength_sweep.png" width="620" alt="Word-length sweep"></p>

## Results

### Audio quality (simulation, steady state)

| Design | Output SNR | Improvement | Convergence |
|---|---|---|---|
| Noisy input | −10.21 dB | – | – |
| conv | 14.93 dB | 25.14 dB | 0.64 s |
| rp | 14.10 dB | 24.31 dB | 0.61 s |
| se | 15.89 dB | 26.10 dB | 0.39 s |
| **rp_se** | **15.85 dB** | **26.06 dB** | **0.39 s** |

The RTL is **bit-exact** with the Python and MATLAB fixed-point models: 0 mismatches over 32,768 samples for every variant.

### FPGA implementation (Vivado, XC7A100T-1CSG324, 100 MHz constraint)

| Variant | Build | LUT | FF | DSP | WNS (ns) | Fmax (MHz) | Dynamic power (mW) |
|---|---|---|---|---|---|---|---|
| conv | DSP | 716 | 714 | 32 | +1.723 | 120.8 | 70 |
| conv | LUT-only | 11,680 | 1,894 | 0 | −0.165 | 98.4 | 96 |
| rp | DSP | 2,144 | 728 | 16 | +1.269 | 114.5 | 47 |
| rp | LUT-only | 5,384 | 1,296 | 0 | +1.008 | 111.2 | 41 |
| se | DSP | 1,189 | 987 | 16 | +2.440 | 132.3 | 40 |
| se | LUT-only | 7,868 | 1,795 | 0 | −0.074 | 99.3 | 64 |
| **rp_se** | **DSP** | **685** | **662** | **16** | **+2.534** | **133.9** | **37** |
| **rp_se** | **LUT-only** | **3,845** | **1,230** | **0** | **+1.453** | **117.0** | **32** |

The LUT-only builds use `-max_dsp 0`, which shows the real arithmetic cost that DSP slices otherwise hide.
Power is Vivado's post-route estimate; static power is 84 mW for every build. Raw data: [`results/vivado_results.csv`](results/vivado_results.csv).

<p align="center"><img src="docs/images/resources.png" width="760" alt="Resources"><br>
<img src="docs/images/power_fmax.png" width="640" alt="Power and Fmax"></p>

### Measured on the hardware (Nexys4 DDR, rp_se)

32,768 input/output samples were recorded from the running FPGA over USB-UART ([`results/hw_capture.csv`](results/hw_capture.csv)):

- SNR **−10.21 dB → +15.78 dB** (25.99 dB improvement)
- converges in about 0.3 s after a filter reset
- hardware output **identical to the fixed-point model** (0 mismatches)

<p align="center"><img src="docs/images/hw_capture.png" width="640" alt="Hardware capture"></p>

## Repository layout

```
rtl/         lms_parallel.v        parameterized, pipelined LMS core
tb/          tb_lms.v              self-checking testbench (golden vectors)
python/      signals.py            test signals (speech-like audio, noise, reference)
             lms_models.py         floating-point and bit-accurate fixed-point LMS
             config.py             the four variants
             run_experiments.py    model runs, word-length sweep, vectors, plots, WAVs
             check_rtl.py          bit-exact check of the RTL output
             make_table.py         merges Vivado results and SNR into one table
matlab/      lms_check.m           independent MATLAB fixed-point model and checker
             hw_analyze.m          analysis of the recording from the FPGA
sim/         run_sim.sh            Icarus Verilog simulation of all variants
vivado/      build_all.tcl         synthesis and implementation of all variants (DSP and LUT-only)
fpga_demo/   top_demo.v            Nexys4 DDR top level (BRAM audio, PWM output, switches, LEDs)
             capture_uart.v        records 32,768 samples and sends them over UART
             capture_uart.tcl      receives the recording in the Vivado Tcl console
             nexys_a7.xdc          pin constraints; build_demo.tcl builds the bitstream
asic/        Synopsys VCS / Design Compiler / PrimeTime scripts (SAED32nm)
vectors/     golden test vectors per variant
results/     figures, WAV files, Vivado results, hardware capture
docs/        project report, presentation, images, detailed step-by-step guide
```

## Quick start

```bash
# 1. Python models, word-length sweep, golden vectors, WAV files
pip install numpy scipy matplotlib
cd python && python run_experiments.py

# 2. RTL simulation (Icarus Verilog): all four variants should print RESULT: PASS
cd ../sim && ./run_sim.sh
cd ../python && python check_rtl.py

# 3. Vivado: implement all variants (from the vivado/ folder)
vivado -mode batch -source build_all.tcl

# 4. Board bitstream for the Nexys4 DDR (from the fpga_demo/ folder)
vivado -mode batch -source build_demo.tcl
```

See [`docs/GUIDE.md`](docs/GUIDE.md) for every step in detail, including the Vivado GUI flow, the board controls,
recording the hardware output, and the MATLAB analysis.

**Board controls:** SW0 selects noisy or filtered audio on the MONO AUDIO OUT jack, SW1 resets the filter,
LD0–LD6 show the output level, LD7 is on while recording, and BTNC sends the recording to the PC again.

## Documents

- [Project report (PDF)](docs/LMS_FPGA_Project_Report.pdf)
- [Presentation (PPTX)](docs/LMS_FPGA_Presentation.pptx)

## Tools

Xilinx Vivado · Verilog HDL · Python (NumPy, SciPy, Matplotlib) · MATLAB · Icarus Verilog

## References

1. B. Widrow et al., "Adaptive noise cancelling: Principles and applications," *Proc. IEEE*, vol. 63, no. 12, 1975.
2. S. Haykin, *Adaptive Filter Theory*, 5th ed., Pearson, 2014.
3. A. Elhossini, S. Areibi, R. Dony, "An FPGA implementation of the LMS adaptive filter for audio processing," IEEE ReConFig, 2006.
4. P. K. Meher, S. Y. Park, "Area-delay-power efficient fixed-point LMS adaptive filter with low adaptation-delay," IEEE TVLSI, 2014.

---
Sahil Gubgotra · M.Tech VLSI System Design, NIT Warangal
