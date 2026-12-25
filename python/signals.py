"""
signals.py - test signals for the LMS adaptive noise canceller.

Adaptive noise cancellation (ANC) setup
---------------------------------------
    s(n)  : clean speech                      (what we want back)
    v0(n) : noise source                      (fan / hum / broadband)
    u(n)  = v0(n)                             -> reference input  (noise microphone)
    d(n)  = s(n) + h * v0(n) + tiny sensor noise -> primary input (speech microphone)

h is the unknown acoustic path from the noise source to the speech microphone.
The LMS filter learns h from u(n), produces y(n) ~= h * v0(n), and the error
e(n) = d(n) - y(n) is the cleaned speech.

If you have a real speech recording, pass it with --wav (mono, any sample rate;
it is resampled to FS). Otherwise a synthetic speech-like signal is generated
(voiced vowels with pitch, formants, syllable envelope and pauses).
"""
import numpy as np
from scipy import signal
from scipy.io import wavfile

FS = 8000                 # sample rate used everywhere (also the FPGA demo rate)
N_SAMPLES = 32768         # 4.096 s; fits two 16-bit sample ROMs in Artix-7 35T BRAM

# Unknown acoustic path from noise source to the primary microphone (8 taps)
H_PATH = np.array([0.55, 0.32, -0.18, 0.12, -0.07, 0.05, -0.03, 0.02])


def synthetic_speech(n=N_SAMPLES, fs=FS, seed=1):
    """Speech-like signal: glottal pulse train -> formant filters -> syllable envelope."""
    rng = np.random.default_rng(seed)
    t = np.arange(n) / fs
    # pitch contour 110-170 Hz, slowly varying
    f0 = 140 + 30 * np.sin(2 * np.pi * 0.7 * t) + 10 * np.sin(2 * np.pi * 2.3 * t)
    phase = np.cumsum(f0 / fs)
    pulses = np.zeros(n)
    pulses[np.nonzero(np.diff(np.floor(phase)) > 0)[0]] = 1.0
    excitation = signal.lfilter([1.0], [1.0, -0.95], pulses)       # glottal tilt

    # vowel sequence: (F1, F2, F3) formants, change every ~250 ms
    vowels = [(730, 1090, 2440), (270, 2290, 3010), (530, 1840, 2480),
              (300, 870, 2240), (660, 1720, 2410), (490, 1350, 1690)]
    seg = int(0.25 * fs)
    out = np.zeros(n)
    for i0 in range(0, n, seg):
        f1, f2, f3 = vowels[rng.integers(len(vowels))]
        x = excitation[i0:i0 + seg]
        y = np.zeros_like(x)
        for f, bw, g in ((f1, 80, 1.0), (f2, 100, 0.6), (f3, 140, 0.3)):
            r = np.exp(-np.pi * bw / fs)
            a = [1, -2 * r * np.cos(2 * np.pi * f / fs), r * r]
            y += g * signal.lfilter([1 - r], a, x)
        out[i0:i0 + seg] = y

    # syllable envelope (~4 Hz) with pauses
    env = np.clip(np.sin(2 * np.pi * 3.7 * t + 0.4) * 1.2, 0, 1) ** 0.7
    env *= (np.sin(2 * np.pi * 0.45 * t) > -0.6)                    # word pauses
    env = signal.lfilter([0.02], [1, -0.98], env)                    # smooth edges
    s = out * env
    return s / np.max(np.abs(s))


def load_wav(path, n=N_SAMPLES, fs=FS):
    rate, x = wavfile.read(path)
    x = x.astype(np.float64)
    if x.ndim > 1:
        x = x.mean(axis=1)
    if rate != fs:
        x = signal.resample_poly(x, fs, rate)
    x = x[:n]
    if len(x) < n:
        x = np.pad(x, (0, n - len(x)))
    return x / (np.max(np.abs(x)) + 1e-12)


def noise_source(n=N_SAMPLES, fs=FS, seed=2):
    """Fan/hum-like noise: low-passed broadband + mains hum harmonics + fan tone."""
    rng = np.random.default_rng(seed)
    t = np.arange(n) / fs
    bb = signal.lfilter(*signal.butter(2, 1500 / (fs / 2)), rng.standard_normal(n))
    hum = sum(a * np.sin(2 * np.pi * f * t + p)
              for f, a, p in ((50, 1.0, 0.0), (150, 0.5, 1.0), (250, 0.25, 2.0)))
    fan = 0.6 * np.sin(2 * np.pi * 420 * t) * (1 + 0.3 * np.sin(2 * np.pi * 3 * t))
    v = bb / np.std(bb) + 0.8 * hum / np.std(hum) + 0.5 * fan / np.std(fan)
    return v / np.std(v)


def make_anc_signals(wav=None, speech_amp=0.35, noise_std=0.22, sensor_db=-50, seed=3):
    """Return dict with s, u, d, noise_in_d (all float, |x| < 1)."""
    s = load_wav(wav) if wav else synthetic_speech()
    s = speech_amp * s
    v0 = noise_std * noise_source()
    noise_d = signal.lfilter(H_PATH, [1.0], v0)
    rng = np.random.default_rng(seed)
    sensor = 10 ** (sensor_db / 20) * rng.standard_normal(len(s))
    d = s + noise_d + sensor
    u = v0
    peak = max(np.max(np.abs(d)), np.max(np.abs(u)))
    if peak > 0.95:                       # keep headroom for Q1.x fixed point
        k = 0.95 / peak
        s, d, u, noise_d = s * k, d * k, u * k, noise_d * k
    return dict(s=s, u=u, d=d, noise_d=noise_d, fs=FS)


def snr_db(clean, test):
    err = test - clean
    return 10 * np.log10(np.sum(clean ** 2) / (np.sum(err ** 2) + 1e-30))
