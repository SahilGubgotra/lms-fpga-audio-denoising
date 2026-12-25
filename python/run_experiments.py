"""
run_experiments.py - Steps 1-3 of the project in one script.

  1. builds the ANC test signals (clean, reference noise, noisy)
  2. runs floating-point LMS
  3. runs the bit-accurate fixed-point model for every variant in config.py
  4. word-length sweep (data width W, weight width WW)
  5. writes golden test vectors for the Verilog testbench  -> vectors/<variant>/
  6. writes the board-demo sample ROMs                        -> fpga_demo/
  7. plots + WAV files + summary.json                         -> results/

Usage (from the python/ folder):
    python run_experiments.py                 # synthetic speech
    python run_experiments.py --wav my.wav    # your own speech recording
"""
import argparse
import json
import os
import sys

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from scipy import signal
from scipy.io import wavfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from signals import make_anc_signals, snr_db, H_PATH, FS
from lms_models import lms_float, lms_fixed, quantize, to_float, write_hex
from config import VARIANTS, N_TAPS

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RES = os.path.join(ROOT, "results")
VEC = os.path.join(ROOT, "vectors")
DEMO = os.path.join(ROOT, "fpga_demo")

# reference palette (categorical slots in fixed order) + neutral ink
C = ["#2a78d6", "#eb6834", "#1baf7a", "#eda100", "#e87ba4", "#008300"]
INK, MUTED, GRID = "#1f2328", "#6e7781", "#e6e8eb"
plt.rcParams.update({
    "font.size": 10, "axes.edgecolor": MUTED, "axes.labelcolor": INK,
    "xtick.color": MUTED, "ytick.color": MUTED, "axes.grid": True,
    "grid.color": GRID, "grid.linewidth": 0.8, "axes.spines.top": False,
    "axes.spines.right": False, "lines.linewidth": 1.6, "figure.dpi": 130,
    "legend.frameon": False,
})


def save_wav(name, x):
    os.makedirs(os.path.join(RES, "audio"), exist_ok=True)
    x = np.clip(x, -1, 1)
    wavfile.write(os.path.join(RES, "audio", name), FS, (x * 32767).astype(np.int16))


def mse_curve_db(err, win=400):
    k = np.ones(win) / win
    return 10 * np.log10(np.convolve(err ** 2, k, mode="same") + 1e-12)


def converge_time(s, e):
    """time (s) at which the smoothed residual noise first comes within 3 dB of
    its steady-state level (steady state = mean over the second half)."""
    r = mse_curve_db(e - s)
    target = 10 * np.log10(np.mean((e - s)[len(s) // 2:] ** 2)) + 3.0
    below = np.nonzero(r < target)[0]
    return below[0] / FS if len(below) else float("nan")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--wav", help="clean speech WAV (optional)")
    args = ap.parse_args()
    os.makedirs(RES, exist_ok=True)

    sig = make_anc_signals(args.wav)
    s, u, d = sig["s"], sig["u"], sig["d"]
    ns, half = len(s), len(s) // 2
    t = np.arange(ns) / FS
    summary = {"fs": FS, "n_samples": ns, "n_taps": N_TAPS,
               "snr_in_db": round(snr_db(s, d), 2), "variants": {}}
    print(f"Input SNR (noisy vs clean): {summary['snr_in_db']} dB")

    save_wav("clean.wav", s)
    save_wav("noisy.wav", d)
    save_wav("reference_noise.wav", u)

    # ---------------- floating point ----------------
    _, e_flt, w_flt = lms_float(u, d, N_TAPS, 2 ** -6)
    save_wav("denoised_float.wav", e_flt)
    summary["float"] = dict(snr_all=round(snr_db(s, e_flt), 2),
                            snr_ss=round(snr_db(s[half:], e_flt[half:]), 2))
    print(f"float LMS            : SNR {summary['float']['snr_all']:6.2f} dB "
          f"(steady state {summary['float']['snr_ss']:6.2f} dB)")

    # ---------------- fixed-point variants + golden vectors ----------------
    outs = {}
    for name, v in VARIANTS.items():
        W = v["W"]
        uq, dq = quantize(u, W), quantize(d, W)
        yq, eq, wq = lms_fixed(uq, dq, N_TAPS, W, v["WW"], v["FW"], v["MU_SH"],
                               bool(v["sign_error"]))
        ef = to_float(eq, W)
        outs[name] = (ef, wq / 2 ** v["FW"])
        vd = os.path.join(VEC, name)
        os.makedirs(vd, exist_ok=True)
        write_hex(os.path.join(vd, "u.hex"), uq, W)
        write_hex(os.path.join(vd, "d.hex"), dq, W)
        write_hex(os.path.join(vd, "y_exp.hex"), yq, W)
        write_hex(os.path.join(vd, "e_exp.hex"), eq, W)
        save_wav(f"denoised_{name}.wav", ef)
        r = dict(snr_all=round(snr_db(s, ef), 2),
                 snr_ss=round(snr_db(s[half:], ef[half:]), 2),
                 snr_improvement_ss=round(snr_db(s[half:], ef[half:])
                                          - snr_db(s[half:], d[half:]), 2),
                 converge_s=round(converge_time(s, ef), 3),
                 latency_cycles=7,
                 **{k: v[k] for k in ("W", "WW", "FW", "MU_SH", "sign_error", "desc")})
        summary["variants"][name] = r
        print(f"{name:20s} : SNR {r['snr_all']:6.2f} dB (steady state {r['snr_ss']:6.2f} dB,"
              f" improvement {r['snr_improvement_ss']:5.2f} dB, converged {r['converge_s']} s)")

    # ---------------- word-length sweep ----------------
    print("word-length sweep ...")
    sweep = {"W_axis": [8, 10, 12, 14, 16], "WW_axis": [12, 14, 16, 18, 20, 22, 24]}
    for tag, se, mu in (("std", False, 6), ("se", True, 9)):
        a = []  # SNR vs W with WW = W + 8
        for W in sweep["W_axis"]:
            _, eq, _ = lms_fixed(quantize(u, W), quantize(d, W), N_TAPS, W, W + 8,
                                 MU_SH=mu, sign_error=se)
            a.append(round(snr_db(s[half:], to_float(eq, W)[half:]), 2))
        b = []  # SNR vs WW with W = 16
        for WW in sweep["WW_axis"]:
            _, eq, _ = lms_fixed(quantize(u, 16), quantize(d, 16), N_TAPS, 16, WW,
                                 MU_SH=mu, sign_error=se)
            b.append(round(snr_db(s[half:], to_float(eq, 16)[half:]), 2))
        sweep[f"{tag}_vs_W"], sweep[f"{tag}_vs_WW"] = a, b
    summary["sweep"] = sweep

    with open(os.path.join(RES, "summary.json"), "w") as f:
        json.dump(summary, f, indent=2)

    # ---------------- board demo ROMs (16-bit, top truncates to W) ----------
    os.makedirs(DEMO, exist_ok=True)
    write_hex(os.path.join(DEMO, "demo_u.hex"), quantize(u, 16), 16)
    write_hex(os.path.join(DEMO, "demo_d.hex"), quantize(d, 16), 16)

    # ---------------- plots ----------------
    e_conv = outs["conv"][0]

    fig, ax = plt.subplots(3, 1, figsize=(9, 6), sharex=True, sharey=True)
    for a_, x, title, c in ((ax[0], s, "Clean speech s(n)", C[0]),
                            (ax[1], d, f"Noisy input d(n)   (SNR {summary['snr_in_db']} dB)", C[1]),
                            (ax[2], e_conv, "LMS output e(n), conventional fixed point "
                             f"(steady-state SNR {summary['variants']['conv']['snr_ss']} dB)", C[2])):
        a_.plot(t, x, color=c, linewidth=0.6)
        a_.set_title(title, loc="left", fontsize=10, color=INK)
    ax[2].set_xlabel("time (s)")
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "fig1_waveforms.png"))
    plt.close(fig)

    fig, ax = plt.subplots(figsize=(9, 4))
    ax.plot(t, mse_curve_db(d - s), color=MUTED, label="no filter (noise in d)")
    ax.plot(t, mse_curve_db(e_flt - s), color=INK, linestyle="--", label="float LMS")
    for i, name in enumerate(VARIANTS):
        ax.plot(t, mse_curve_db(outs[name][0] - s), color=C[i], label=name)
    ax.set_xlabel("time (s)")
    ax.set_ylabel("residual noise power (dB)")
    ax.set_title("Learning curves", loc="left", fontsize=10)
    ax.legend(ncol=6, fontsize=8, loc="upper center", bbox_to_anchor=(0.5, -0.18))
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "fig2_learning_curves.png"))
    plt.close(fig)

    fig, ax = plt.subplots(1, 2, figsize=(10, 4), sharey=True)
    ax[0].plot(sweep["W_axis"], sweep["std_vs_W"], "o-", color=C[0], label="standard LMS")
    ax[0].plot(sweep["W_axis"], sweep["se_vs_W"], "s-", color=C[1], label="sign-error LMS")
    ax[0].set_xlabel("data width W (bits), weight width = W + 8")
    ax[0].set_ylabel("steady-state output SNR (dB)")
    ax[0].set_title("Data width", loc="left", fontsize=10)
    ax[1].plot(sweep["WW_axis"], sweep["std_vs_WW"], "o-", color=C[0], label="standard LMS")
    ax[1].plot(sweep["WW_axis"], sweep["se_vs_WW"], "s-", color=C[1], label="sign-error LMS")
    ax[1].set_xlabel("weight width WW (bits), data width = 16")
    ax[1].set_title("Weight width", loc="left", fontsize=10)
    for a_ in ax:
        a_.legend(fontsize=9)
        a_.set_ylim(bottom=-30)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "fig3_wordlength_sweep.png"))
    plt.close(fig)

    fig, ax = plt.subplots(figsize=(9, 4))
    for x, lab, c in ((d[half:], "noisy input", C[1]), (e_conv[half:], "LMS output (conv)", C[2]),
                      (s[half:], "clean speech", C[0])):
        f_, p = signal.welch(x, FS, nperseg=1024)
        ax.plot(f_, 10 * np.log10(p + 1e-15), color=c, label=lab)
    ax.set_xlabel("frequency (Hz)")
    ax.set_ylabel("PSD (dB/Hz)")
    ax.set_title("Spectrum, steady state", loc="left", fontsize=10)
    ax.legend(fontsize=9)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "fig4_spectrum.png"))
    plt.close(fig)

    fig, ax = plt.subplots(figsize=(8, 3.6))
    k = np.arange(N_TAPS)
    href = np.zeros(N_TAPS)
    href[:len(H_PATH)] = H_PATH
    bw = 0.27
    ax.bar(k - bw, href, bw - 0.03, color=MUTED, label="true path h")
    ax.bar(k, outs["conv"][1], bw - 0.03, color=C[0], label="learned w (conv)")
    ax.bar(k + bw, outs["rp_se"][1], bw - 0.03, color=C[3], label="learned w (rp_se)")
    ax.axhline(0, color=MUTED, linewidth=0.8)
    ax.set_xlabel("tap k")
    ax.set_ylabel("weight value")
    ax.set_title("Final weights vs true acoustic path", loc="left", fontsize=10)
    ax.legend(fontsize=9)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "fig5_weights.png"))
    plt.close(fig)

    print(f"done -> {RES}, {VEC}, {DEMO}")


if __name__ == "__main__":
    main()
