"""
make_table.py - merge Vivado results (results/vivado_results.csv, from
vivado/build_all.tcl) with audio-quality results (results/summary.json) into
the final comparison table + resource chart for the report.

    python make_table.py
Writes results/comparison_table.md, results/comparison_table.csv and
results/fig6_resources.png
"""
import csv
import json
import os

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RES = os.path.join(ROOT, "results")
C = ["#2a78d6", "#eb6834"]


def main():
    summ = json.load(open(os.path.join(RES, "summary.json")))
    rows = list(csv.DictReader(open(os.path.join(RES, "vivado_results.csv"))))
    fs_audio = summ["fs"]
    out = []
    for r in rows:
        v = summ["variants"][r["variant"]]
        fmax = float(r["Fmax_MHz"])
        out.append(dict(
            variant=r["variant"], dsp_mode=r["dsp_mode"],
            LUT=r["LUT"], FF=r["FF"], DSP=r["DSP"],
            Fmax_MHz=r["Fmax_MHz"],
            max_sample_rate_MHz=f"{fmax / v['latency_cycles']:.1f}",
            P_dynamic_mW=f"{float(r['P_dynamic_W']) * 1000:.1f}",
            P_total_mW=f"{float(r['P_total_W']) * 1000:.1f}",
            latency_cycles=v["latency_cycles"],
            SNR_out_dB=v["snr_ss"], SNR_gain_dB=v["snr_improvement_ss"],
            converge_s=v["converge_s"]))
    keys = list(out[0].keys())
    with open(os.path.join(RES, "comparison_table.csv"), "w", newline="") as f:
        w = csv.DictWriter(f, keys)
        w.writeheader()
        w.writerows(out)
    with open(os.path.join(RES, "comparison_table.md"), "w") as f:
        f.write("| " + " | ".join(keys) + " |\n|" + "---|" * len(keys) + "\n")
        for o in out:
            f.write("| " + " | ".join(str(o[k]) for k in keys) + " |\n")

    # resource chart: LUTs per variant, DSP vs no-DSP build
    names = list(summ["variants"].keys())
    fig, ax = plt.subplots(1, 2, figsize=(10, 4))
    x = np.arange(len(names))
    for i, mode in enumerate(("dsp", "nodsp")):
        lut = [int(next(o["LUT"] for o in out if o["variant"] == n and o["dsp_mode"] == mode))
               for n in names]
        ax[0].bar(x + (i - 0.5) * 0.38, lut, 0.36, color=C[i],
                  label="with DSP48" if mode == "dsp" else "LUT-only (-max_dsp 0)")
    dsp = [int(next(o["DSP"] for o in out if o["variant"] == n and o["dsp_mode"] == "dsp"))
           for n in names]
    ax[1].bar(x, dsp, 0.5, color=C[0])
    for a_, yl, tl in ((ax[0], "LUTs", "LUT usage"), (ax[1], "DSP48E1 slices", "DSP usage (DSP build)")):
        a_.set_xticks(x)
        a_.set_xticklabels(names)
        a_.set_ylabel(yl)
        a_.set_title(tl, loc="left", fontsize=10)
        a_.spines[["top", "right"]].set_visible(False)
    ax[0].legend(frameon=False, fontsize=9)
    fig.tight_layout()
    fig.savefig(os.path.join(RES, "fig6_resources.png"), dpi=130)
    print(open(os.path.join(RES, "comparison_table.md")).read())
    print(f"(audio sample rate used: {fs_audio} Hz - every design is far faster than needed)")


if __name__ == "__main__":
    main()
