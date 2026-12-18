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
COLUMNS = 480
START, END = 48, 51
LOW, HIGH, ZOOM = 15, 20_000, 600
FLOOR = -60
OUTPUT = Path(__file__).resolve().parents[1] / "cpp/viewer/MowerSpectrum.hpp"
HEADER = """#pragma once
// Derived from WWS Lawnmower.ogg, 48–51 s. Leena Ahonen / Work With Sounds,
// Werstas, CC BY 4.0. See THIRD_PARTY.md and reference/mower_spectrum.py.
// Relative dB/Hz rounded to whole dB. Positive entries mark unused columns.
#include <array>

namespace viewer::audio::mower {
"""


def trace(name, coordinate, db):
    peaks = np.full(COLUMNS, -np.inf)
    index = np.floor(coordinate * (COLUMNS - 1) + 0.5).astype(int)
    np.maximum.at(peaks, index, db)
    values = np.where(np.isfinite(peaks), np.maximum(FLOOR, peaks), 1)
    rows = [", ".join(str(round(v)) for v in row) for row in values.reshape(-1, 16)]
    return f"inline constexpr std::array<int,{COLUMNS}> {name}={{\n    " + ",\n    ".join(rows) + "\n};\n"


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
    zoom = f <= ZOOM
    header += trace("detail", f[zoom] / ZOOM, db[zoom])
    header += trace("wide", np.log(f / LOW) / np.log(HIGH / LOW), db)
    OUTPUT.write_text(header + "}\n", encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1])
