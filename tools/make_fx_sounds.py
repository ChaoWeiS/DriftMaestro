"""Synthesise DriftMaestro's tyre squeal (a seamless loop) and crash one-shots.

Writes assets/audio/tyre_squeal.wav, crash_1..3.wav and fx.json.
The game sets the squeal's volume and pitch from how hard the car is sliding,
and plays a crash, louder for harder hits, when a car hits a wall or another car.
"""
import json, os, struct
import numpy as np

R = 32000
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'audio')


def write_wav(path, y, peak=0.9):
    y = y - y.mean()
    y = y / (np.abs(y).max() or 1) * peak
    data = (y * 32767).astype('<i2').tobytes()
    fmt = struct.pack('<HHIIHH', 1, 1, R, R * 2, 2, 16)
    with open(path, 'wb') as f:
        body = b'WAVE' + b'fmt ' + struct.pack('<I', len(fmt)) + fmt + b'data' + struct.pack('<I', len(data)) + data
        f.write(b'RIFF' + struct.pack('<I', len(body)) + body)


def band_noise(n, centre, width, rng):
    """Noise in a band; built in the frequency domain, so it loops seamlessly over n samples."""
    S = np.fft.rfft(rng.normal(0, 1, n))
    f = np.fft.rfftfreq(n, 1 / R)
    return np.fft.irfft(S * np.exp(-((f - centre) / width) ** 2), n)


def squeal(sec=2.0):
    """Tyres sliding: a few narrow, wavering squeal bands over rough hiss, with a fast judder."""
    n = int(sec * R)
    t = np.arange(n) / R
    rng = np.random.default_rng(11)
    y = np.zeros(n)
    for centre, width, amp in ((950, 35, 1.0), (1420, 45, 0.7), (2150, 70, 0.45), (3100, 120, 0.25)):
        b = band_noise(n, centre, width, rng)
        y += amp * b / np.abs(b).max()
    hiss = band_noise(n, 3500, 2200, rng)
    y += 0.35 * hiss / np.abs(hiss).max()
    # judder and slow swells: whole-number cycles over the loop so it stays seamless
    jud = 1 + 0.25 * np.sin(2 * np.pi * 34 * t) + 0.15 * np.sin(2 * np.pi * 51 * t + 1)
    swell = 1 + 0.2 * np.sin(2 * np.pi * 1.5 * t) + 0.1 * np.sin(2 * np.pi * 2.5 * t + 2)
    return y * jud * swell


def crash(seed):
    """A hit: a low thump, a crunch of noise with grit, and a short metal ring."""
    rng = np.random.default_rng(seed)
    n = int(0.9 * R)
    t = np.arange(n) / R
    f_thump = rng.uniform(55, 85)
    thump = np.sin(2 * np.pi * f_thump * t * (1 - 0.3 * t)) * np.exp(-t / 0.12)
    crunch = band_noise(n, rng.uniform(1300, 2200), 1500, rng)
    crunch = crunch / np.abs(crunch).max() * np.exp(-t / rng.uniform(0.12, 0.2))
    grit = np.zeros(n)                                   # little crackles in the first fifth of a second
    for _ in range(int(rng.integers(25, 45))):
        i = int(rng.uniform(0, 0.25) * R)
        k = int(rng.uniform(0.002, 0.006) * R)
        grit[i:i + k] += rng.normal(0, 1, len(grit[i:i + k])) * np.exp(-np.arange(len(grit[i:i + k])) / (k / 3)) * rng.uniform(0.3, 1)
    ring = np.zeros(n)
    for f in rng.uniform(380, 2600, 5):
        ring += np.sin(2 * np.pi * f * t + rng.uniform(0, 6)) * np.exp(-t / rng.uniform(0.08, 0.3)) * rng.uniform(0.15, 0.4)
    attack = 1 - np.exp(-t / 0.002)
    return attack * (1.0 * thump + 0.8 * crunch + 0.5 * grit + 0.35 * ring)


if __name__ == '__main__':
    write_wav(os.path.join(OUT, 'tyre_squeal.wav'), squeal(), 0.8)
    crashes = []
    for i, seed in enumerate((21, 34, 55), 1):
        fn = f'crash_{i}.wav'
        write_wav(os.path.join(OUT, fn), crash(seed), 0.95)
        crashes.append(fn)
    with open(os.path.join(OUT, 'fx.json'), 'w') as f:
        json.dump({'squeal': 'tyre_squeal.wav', 'crash': crashes}, f, indent=1)
    print('ok')
