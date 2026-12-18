"""Regenerate the spectrum overlay with Python, scipy, numpy and soundfile.

Supply WWS_Lawnmower.ogg from https://commons.wikimedia.org/wiki/File:WWS_Lawnmower.ogg
by Leena Ahonen / Work With Sounds, Werstas, CC BY 4.0. See THIRD_PARTY.md.
"""
import sys
from pathlib import Path

import numpy as np
import soundfile as sf
from scipy import signal

RATE = 48_000
FFT = 65_536
BINS = 4096
PIVOT_HZ = 512
START, END = 48, 51
LOW, HIGH = 15, 20_000
FLOOR = -60
OUTPUT = Path(__file__).resolve().parents[1] / "cpp/viewer/MowerSpectrum.hpp"
HEADER = """#pragma once
// Derived from WWS Lawnmower.ogg, 48–51 s. Leena Ahonen / Work With Sounds,
// Werstas, CC BY 4.0. See THIRD_PARTY.md and reference/mower_spectrum.py.
// Relative dB/Hz on a log1p grid. Retain fine spacing near the harmonics.
#include <array>

namespace viewer::audio::mower {
"""


def trace(f, db):
    # Keep low frequencies close to the native bin spacing. At high
    # frequencies preserve the largest measured peak per reference bin.
    index = (BINS - 1) * np.log1p(f / PIVOT_HZ) / np.log1p(HIGH / PIVOT_HZ)
    peaks = np.full(BINS, -np.inf)
    np.maximum.at(peaks, np.floor(index + 0.5).astype(int), db)
    values = np.where(np.isfinite(peaks), peaks, np.interp(np.arange(BINS), index, db))
    rows = [", ".join(str(round(v)) for v in row) for row in np.maximum(FLOOR, values).reshape(-1, 16)]
    return (f"inline constexpr double pivotHz={PIVOT_HZ}, maxHz={HIGH};\n"
            f"inline constexpr std::array<signed char,{BINS}> db={{\n    " + ",\n    ".join(rows) + "\n};\n")


def main(source):
    with sf.SoundFile(source) as audio:
        audio.seek(START * audio.samplerate)
        raw = audio.read((END - START) * audio.samplerate, always_2d=True)
        pcm = signal.resample_poly(raw.mean(axis=1), RATE, audio.samplerate)
    f, p = signal.welch(pcm, RATE, nperseg=RATE, noverlap=3*RATE//4, nfft=FFT)
    keep = (f >= LOW) & (f <= HIGH)
    f, p = f[keep], p[keep]
    db = 10 * np.log10(p / (p.sum() * RATE / FFT))
    header = HEADER + f"inline constexpr int peakHz={round(f[np.argmax(p)])};\n"
    header += trace(f, db)
    OUTPUT.write_text(header + "}\n", encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1])
