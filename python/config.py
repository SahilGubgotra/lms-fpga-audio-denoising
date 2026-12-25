"""
config.py - the design variants compared in this project.

All variants use the same parallel architecture (rtl/lms_parallel.v) and the
same bit-accurate model (lms_models.py). They differ only in precision and in
the weight-update rule. These parameters are used for the Python golden
vectors, the Verilog testbench (sim/run_sim.sh) and the Vivado flow
(vivado/build_all.tcl).
"""
N_TAPS = 16

VARIANTS = {
    "conv":  dict(W=16, WW=24, FW=22, MU_SH=6, sign_error=0,
                  desc="Conventional: 16-bit data / 24-bit weights, standard LMS"),
    "rp":    dict(W=10, WW=18, FW=16, MU_SH=6, sign_error=0,
                  desc="Reduced precision: 10-bit data / 18-bit weights, standard LMS"),
    "se":    dict(W=16, WW=24, FW=22, MU_SH=9, sign_error=1,
                  desc="Sign-error LMS: 16/24-bit, no update multipliers"),
    "rp_se": dict(W=10, WW=18, FW=16, MU_SH=9, sign_error=1,
                  desc="Optimized: reduced precision + sign-error LMS"),
}
