"""
check_rtl.py - read the RTL simulation outputs (vectors/<variant>/e_rtl.hex),
compare with the Python golden model, compute SNR from the RTL output itself
and write it as a WAV so you can LISTEN to what the hardware produced.

Works with outputs from Icarus (sim/run_sim.sh) or from Vivado xsim, as long as
e_rtl.hex is in the variant's vector folder.
"""
import os
import sys

import numpy as np
from scipy.io import wavfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from signals import make_anc_signals, snr_db, FS
from lms_models import read_hex, to_float
from config import VARIANTS

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def main():
    wav = sys.argv[1] if len(sys.argv) > 1 else None
    sig = make_anc_signals(wav)
    s, d = sig["s"], sig["d"]
    half = len(s) // 2
    print(f"{'variant':10s} {'bit-exact':>10s} {'SNR all':>9s} {'SNR ss':>8s}")
    for name, v in VARIANTS.items():
        vd = os.path.join(ROOT, "vectors", name)
        f_rtl = os.path.join(vd, "e_rtl.hex")
        if not os.path.exists(f_rtl):
            print(f"{name:10s} (no RTL output yet - run the simulation)")
            continue
        W = v["W"]
        e_rtl = read_hex(f_rtl, W)
        e_exp = read_hex(os.path.join(vd, "e_exp.hex"), W)
        n = min(len(e_rtl), len(e_exp))
        exact = "YES" if n == len(e_exp) and np.array_equal(e_rtl[:n], e_exp[:n]) else \
            f"NO ({np.sum(e_rtl[:n] != e_exp[:n])} diff)"
        ef = to_float(e_rtl, W)
        print(f"{name:10s} {exact:>10s} {snr_db(s[:n], ef):9.2f} {snr_db(s[half:n], ef[half:]):8.2f}")
        os.makedirs(os.path.join(ROOT, "results", "audio"), exist_ok=True)
        wavfile.write(os.path.join(ROOT, "results", "audio", f"rtl_{name}.wav"), FS,
                      (np.clip(ef, -1, 1) * 32767).astype(np.int16))
    print(f"input SNR: {snr_db(s, d):.2f} dB")


if __name__ == "__main__":
    main()
