"""
lms_models.py - floating-point and BIT-ACCURATE fixed-point LMS models.

The fixed-point model is the golden reference for the Verilog. Every rounding,
shift and saturation here is done exactly the same way in rtl/lms_parallel.v,
so the RTL output must match this model bit for bit.

Number formats (parameters)
    W   : data width (x, d, y, e), signed Q1.(W-1)   -> value = int / 2^(W-1)
    WW  : weight width, signed, FW fractional bits   -> value = int / 2^FW
          default FW = WW - 2  (weights in [-2, 2))
    N   : number of taps
    MU_SH : step size mu = 2^-MU_SH (a shift, no multiplier)

Per-sample algorithm (identical in RTL)
    1. x[k] <- x[k-1], x[0] <- u(n)                         (delay line)
    2. acc  = sum_k w[k] * x[k]                              (exact, wide)
       y    = sat_W( acc >>> FW )                            (floor shift)
    3. e    = sat_W( d(n) - y )
    4. standard LMS : dw[k] = ((e * x[k]) << FW) >>> (2(W-1) + MU_SH)
       sign-error   : dw[k] = ((sgn(e) * x[k]) << FW) >>> ((W-1) + MU_SH)
       w[k] = sat_WW( w[k] + dw[k] )
    Outputs y(n) and e(n). e(n) is the denoised audio.
"""
import numpy as np


def lms_float(u, d, n_taps=16, mu=2 ** -6, sign_error=False):
    w = np.zeros(n_taps)
    x = np.zeros(n_taps)
    y = np.zeros(len(u))
    e = np.zeros(len(u))
    for n in range(len(u)):
        x = np.roll(x, 1)
        x[0] = u[n]
        y[n] = w @ x
        e[n] = d[n] - y[n]
        w += mu * (np.sign(e[n]) if sign_error else e[n]) * x
    return y, e, w


def sat(v, bits):
    lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    return np.clip(v, lo, hi)


def quantize(x, bits):
    """float in [-1,1) -> signed int Q1.(bits-1), round to nearest, saturate."""
    return sat(np.round(np.asarray(x) * (1 << (bits - 1))).astype(np.int64), bits)


def to_float(q, bits):
    return np.asarray(q, dtype=np.float64) / (1 << (bits - 1))


def lms_fixed(u_q, d_q, n_taps=16, W=16, WW=24, FW=None, MU_SH=6, sign_error=False):
    """Bit-accurate model. u_q, d_q: int arrays (Q1.(W-1)). Returns y_q, e_q, w_q."""
    if FW is None:
        FW = WW - 2
    # int64 headroom check: biggest intermediate is (e*x) << FW
    assert 2 * W + FW + 1 < 63 and W + WW + int(np.ceil(np.log2(n_taps))) < 63
    w = np.zeros(n_taps, dtype=np.int64)
    x = np.zeros(n_taps, dtype=np.int64)
    ns = len(u_q)
    y_out = np.zeros(ns, dtype=np.int64)
    e_out = np.zeros(ns, dtype=np.int64)
    sh_std = 2 * (W - 1) + MU_SH
    sh_se = (W - 1) + MU_SH
    for n in range(ns):
        x[1:] = x[:-1]
        x[0] = u_q[n]
        acc = int(np.sum(w * x))
        y = int(sat(acc >> FW, W))
        e = int(sat(int(d_q[n]) - y, W))
        if sign_error:
            s = (e > 0) - (e < 0)
            dw = ((s * x) << FW) >> sh_se
        else:
            dw = ((e * x) << FW) >> sh_std
        w = sat(w + dw, WW)
        y_out[n] = y
        e_out[n] = e
    return y_out, e_out, w


def write_hex(path, q, bits):
    """Write ints as two's-complement hex, one per line ($readmemh format)."""
    digits = (bits + 3) // 4
    mask = (1 << bits) - 1
    with open(path, "w") as f:
        for v in q:
            f.write(f"{int(v) & mask:0{digits}x}\n")


def read_hex(path, bits):
    vals = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("//"):
                continue
            if "x" in line.lower() or "z" in line.lower():
                vals.append(0)          # undefined -> 0 (will show as mismatch)
                continue
            v = int(line, 16)
            if v >= 1 << (bits - 1):
                v -= 1 << bits
            vals.append(v)
    return np.array(vals, dtype=np.int64)
