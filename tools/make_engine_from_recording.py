"""Cut engine loops for DriftMaestro from a free-revving recording.

The recording (assets/audio/source/supercar_revs.mp3) idles, blips the throttle
four times and then lets the revs fall all the way back to idle. We:
  1. track the engine's main pitch line through it,
  2. take rising stretches as "on throttle" and falling ones as "off throttle",
  3. around each target engine speed, warp a short stretch to one steady pitch
     (following the tracked pitch cycle by cycle), and
  4. cut a whole number of cycles and crossfade the ends so it loops cleanly.
The game picks the two loops nearest the engine speed, pitches them to it and
crossfades, plus on/off throttle. Pitch -> rpm: a V8 fires 4 times a turn,
so rpm = pitch(Hz) x 15.

Needs ffmpeg and numpy. Writes assets/audio/rec_*.wav and assets/audio/engine.json.
"""
import json, os, struct, subprocess, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'assets', 'audio', 'source', 'supercar_revs.mp3')
OUT = os.path.join(HERE, '..', 'assets', 'audio')
R = 32000
RPM_PER_HZ = 15.0

# (start, end) seconds of the stretches, read off the pitch track
RISES = [(1.95, 2.17), (2.84, 3.22), (3.84, 4.14)]
FALLS = [(1.20, 1.93), (2.20, 2.82), (3.26, 3.84), (4.20, 6.45)]
IDLE = (7.0, 8.6)
IDLE_RPM = 850.0
ON_RPMS = [3500, 4200, 4800]
SMOOTH_BELOW = 3000      # on throttle below this, use the long smooth loops: rasp only at high revs
OFF_RPMS = [1300, 2000, 2700, 3400, 4100, 4600]
LOOP_SEC = 0.7           # wanted length of each steady-pitch loop (short rising stretches give less)
XFADE = 0.07             # crossfade where the loop joins (longer = smoother, no flutter)


def load():
    raw = subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', SRC, '-ac', '1', '-ar', str(R), '-f', 's16le', '-'],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, '<i2').astype(float) / 32768


def track(y):
    N, H = 4096, 64
    win = np.hanning(N)
    freqs = np.fft.rfftfreq(N * 4, 1 / R)
    f0, prev = [], None
    for i in range((len(y) - N) // H):
        S = np.abs(np.fft.rfft(y[i * H:i * H + N] * win, N * 4))
        lo, hi = (35, 420) if prev is None else (max(35, prev * 0.85), min(450, prev * 1.18))
        m = (freqs >= lo) & (freqs <= hi)
        k = int(np.argmax(S * m))
        if k < 1 or not m[k]:
            f0.append(prev or 60.0); continue
        a, b, c = np.log(S[k - 1:k + 2] + 1e-9)
        den = a - 2 * b + c
        d = float(np.clip(0.5 * (a - c) / den, -0.5, 0.5)) if den < 0 else 0.0
        prev = (k + d) * R / (N * 4)
        f0.append(prev)
    t = (np.arange(len(f0)) * H + N / 2) / R
    f0 = np.convolve(np.array(f0), np.ones(9) / 9, 'same')
    return t, f0


def steady_loop(y, t, f0, span, target_hz):
    """Warp the part of `span` around target_hz to exactly target_hz, return a seamless loop."""
    a, b = span
    m = (t >= a) & (t <= b)
    ts, fs = t[m], f0[m]
    # phase in cycles along the stretch
    ph = np.concatenate([[0], np.cumsum((fs[1:] + fs[:-1]) / 2 * np.diff(ts))])
    j = int(np.argmin(np.abs(fs - target_hz)))          # where the sweep passes the target
    avail = ph[-1] - ph[0]                              # cycles the stretch holds
    cycles = int(min(target_hz * LOOP_SEC, avail - target_hz * XFADE * 1.3))
    need = cycles + target_hz * XFADE * 1.2
    c0 = ph[j] - need / 2
    c0 = max(ph[0], min(c0, ph[-1] - need))
    n_out = int(round(need / target_hz * R))
    c = c0 + np.arange(n_out) * target_hz / R           # steady cycles we want
    src_t = np.interp(c, ph, ts)                        # when the source reached those cycles
    out = np.interp(src_t * R, np.arange(len(y)), y)
    # cut `cycles` cycles and fold the extra tail over the start
    L = int(round(cycles / target_hz * R))
    X = min(len(out) - L, int(XFADE * R))
    loop = out[:L].copy()
    fade = np.sin(np.linspace(0, np.pi / 2, X)) ** 2
    loop[:X] = out[L:L + X] * (1 - fade) + loop[:X] * fade
    span_hz = (fs.min(), fs.max())
    return loop, span_hz


def plain_loop(y, span):
    a, b = int(span[0] * R), int(span[1] * R)
    seg = y[a:b]
    X = int(0.08 * R)
    L = len(seg) - X
    loop = seg[:L].copy()
    fade = np.sin(np.linspace(0, np.pi / 2, X)) ** 2
    loop[:X] = seg[L:] * (1 - fade) + loop[:X] * fade
    return loop


def write_wav(path, y, gain):
    y = y - y.mean()
    y = np.clip(y * gain, -1, 1)
    data = (y * 32767).astype('<i2').tobytes()
    frames = len(y)
    fmt = struct.pack('<HHIIHH', 1, 1, R, R * 2, 2, 16)
    smpl = struct.pack('<9I', 0, 0, int(1e9 / R), 60, 0, 0, 0, 1, 0) + struct.pack('<6I', 0, 0, 0, frames - 1, 0, 0)
    body = b'WAVE' + b'fmt ' + struct.pack('<I', len(fmt)) + fmt + b'data' + struct.pack('<I', len(data)) + data \
        + b'smpl' + struct.pack('<I', len(smpl)) + smpl
    with open(path, 'wb') as f:
        f.write(b'RIFF' + struct.pack('<I', len(body)) + body)


def best_span(spans, t, f0, hz):
    """The stretch whose pitch passes hz most comfortably (furthest from its ends)."""
    best, score = None, -1
    for s in spans:
        m = (t >= s[0]) & (t <= s[1])
        lo, hi = f0[m].min(), f0[m].max()
        if lo * 1.02 < hz < hi / 1.02:
            sc = min(hz / lo, hi / hz)
            if sc > score:
                best, score = s, sc
    return best


if __name__ == '__main__':
    y = load()
    t, f0 = track(y)
    peak = np.abs(y).max()
    info = {'rate': R, 'source': 'assets/audio/source/supercar_revs.mp3', 'idle': {'file': 'rec_idle.wav', 'rpm': IDLE_RPM},
            'on': [], 'off': []}
    write_wav(os.path.join(OUT, 'rec_idle.wav'), plain_loop(y, IDLE), 0.9 / peak * 2.2)
    for kind, rpms, spans in (('on', ON_RPMS, RISES), ('off', OFF_RPMS, FALLS)):
        for rpm in rpms:
            hz = rpm / RPM_PER_HZ
            span = best_span(spans, t, f0, hz)
            if span is None:
                print('no stretch for', kind, rpm); continue
            loop, rng = steady_loop(y, t, f0, span, hz)
            fn = f'rec_{kind}_{rpm}.wav'
            write_wav(os.path.join(OUT, fn), loop, 0.9 / peak)
            info[kind].append({'file': fn, 'rpm': rpm})
            print(fn, f'from {span}, pitch {rng[0]:.0f}-{rng[1]:.0f} Hz, {len(loop) / R:.3f}s')
    # low revs on throttle: the smooth (long) loops; the raspy on-throttle ones only higher up
    info['on'] = [e for e in info['off'] if e['rpm'] < SMOOTH_BELOW] + info['on']
    with open(os.path.join(OUT, 'engine.json'), 'w') as f:
        json.dump(info, f, indent=1)
