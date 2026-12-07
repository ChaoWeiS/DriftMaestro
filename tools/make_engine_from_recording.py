"""Cut engine loops for DriftMaestro from a free-revving recording.

The recording (assets/audio/source/dyno_turbo.mp3, an import car on a chassis dyno)
idles, pulls through three gears, holds a long pull in top gear with the turbo
coming in, then lifts off and falls back to idle. We:
  1. track the engine's main pitch line through it,
  2. take rising stretches as "on throttle" and falling ones as "off throttle",
  3. around each target engine speed, warp a short stretch to one steady pitch
     (following the tracked pitch cycle by cycle), and
  4. cut a whole number of cycles and crossfade the ends so it loops cleanly.
The game picks the two loops nearest the engine speed, pitches them to it and
crossfades, plus on/off throttle. The rpm labels are pitch x RPM_PER_HZ, chosen
so the idle line reads ~900 rpm; the game maps each car's idle..redline onto
idle..sound_top of these labels.

Needs ffmpeg and numpy. Writes assets/audio/rec_*.wav and assets/audio/engine.json.
"""
import json, os, struct, subprocess, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'assets', 'audio', 'source', 'dyno_turbo.mp3')
OUT = os.path.join(HERE, '..', 'assets', 'audio')
R = 32000
RPM_PER_HZ = 9.0

# (start, end) seconds of the stretches, read off the pitch track
RISES = [(2.4, 4.1), (5.0, 7.2), (8.0, 10.7), (11.4, 25.5)]   # 1st, 2nd, 3rd gear, then top gear + turbo
FALLS = [(25.65, 29.0)]                                      # lift off back to idle
SEED = (12.0, 140, 220)  # where to start tracking: time, and the band the main line is in there
IDLE = (0.45, 2.5)       # idle at the start: pitch held steady like the other loops
ON_RPMS = [1150, 1400, 1650, 1900, 2250, 2700, 3150, 3600]
SMOOTH_BELOW = 0         # on throttle below this, use the off-throttle loops instead (0 = off)
OFF_RPMS = [1100, 1550, 2050, 2700, 3300]
# Simple set (cleaner): a few long loops from nearly steady stretches, used both on and
# off throttle (off is played quieter and darker by the game). (span, pitch Hz, seconds)
SIMPLE = [((12.0, 16.0), 167.0, 3.0),    # top gear, pitch barely moving: the main sound
          ((23.5, 25.4), 370.0, 0.8)]    # turbo pull: the top of the rev range
OFF_GAIN = 0.5
IDLE_FROM_MAIN = True    # idle = the main loop played slower (same engine character); no separate idle loop
LOOP_SEC = 1.5           # wanted length of each steady-pitch loop (longer = less noticeable repeat)
XFADE = 0.12             # crossfade where the loop joins


def load():
    raw = subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', SRC, '-ac', '1', '-ar', str(R), '-f', 's16le', '-'],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, '<i2').astype(float) / 32768


def dewhistle(y, above=2500.0, n=1024, hop=128, thresh=2.4, k=61, widen=2):
    """Take out turbo whistle: narrow, steady tones well above the engine's noise.

    Short-time spectrum; above `above` Hz, any bin standing more than `thresh` x
    over the local spectral median (and its neighbours) is pulled down to that
    median. Broad rasp and engine harmonics stay; whistle lines go.
    """
    win = np.hanning(n)
    pad = np.concatenate([np.zeros(n), y, np.zeros(n)])
    frames = (len(pad) - n) // hop
    out = np.zeros(len(pad)); norm = np.zeros(len(pad))
    freqs = np.fft.rfftfreq(n, 1 / R)
    hi = freqs >= above
    for i in range(frames):
        seg = pad[i * hop:i * hop + n] * win
        X = np.fft.rfft(seg)
        mag = np.abs(X)
        padm = np.pad(mag, k // 2, mode='edge')
        med = np.median(np.lib.stride_tricks.sliding_window_view(padm, k), axis=1)
        peak = (mag > med * thresh) & hi
        for _ in range(widen):                  # a sweeping whistle smears over a few bins
            peak = peak | np.roll(peak, 1) | np.roll(peak, -1)
        g = np.where(peak, np.minimum(1.0, med / np.maximum(mag, 1e-12)), 1.0)
        out[i * hop:i * hop + n] += np.fft.irfft(X * g, n) * win
        norm[i * hop:i * hop + n] += win ** 2
    out = out / np.maximum(norm, 1e-6)
    return out[n:n + len(y)]


def track(y):
    """Follow the main pitch line forwards and backwards from SEED."""
    N, H = 4096, 64
    win = np.hanning(N)
    freqs = np.fft.rfftfreq(N * 4, 1 / R)
    frames = (len(y) - N) // H
    t = (np.arange(frames) * H + N / 2) / R
    spec = lambda i: np.abs(np.fft.rfft(y[i * H:i * H + N] * win, N * 4))
    i0 = int(np.argmin(np.abs(t - SEED[0])))
    S = spec(i0); m = (freqs > SEED[1]) & (freqs < SEED[2])
    seed = freqs[int(np.argmax(S * m))]
    f0 = np.zeros(frames)
    for step in (1, -1):
        f, i = seed, i0
        while 0 <= i < frames:
            S = spec(i); m = (freqs >= f * 0.9) & (freqs <= f * 1.1)
            k = int(np.argmax(S * m))
            if k > 0 and m[k]:
                a, b, c = np.log(S[k - 1:k + 2] + 1e-9); den = a - 2 * b + c
                d = float(np.clip(0.5 * (a - c) / den, -0.5, 0.5)) if den < 0 else 0.0
                f = (k + d) * R / (N * 4)
            f0[i] = f; i += step
    return t, np.convolve(f0, np.ones(9) / 9, 'same')


def steady_loop(y, t, f0, span, target_hz, loop_sec=None):
    """Warp the part of `span` around target_hz to exactly target_hz, return a seamless loop."""
    a, b = span
    m = (t >= a) & (t <= b)
    ts, fs = t[m], f0[m]
    # phase in cycles along the stretch
    ph = np.concatenate([[0], np.cumsum((fs[1:] + fs[:-1]) / 2 * np.diff(ts))])
    j = int(np.argmin(np.abs(fs - target_hz)))          # where the sweep passes the target
    avail = ph[-1] - ph[0]                              # cycles the stretch holds
    cycles = int(min(target_hz * (loop_sec or LOOP_SEC), avail - target_hz * XFADE * 1.6))
    need = cycles + target_hz * XFADE * 1.5
    c0 = ph[j] - need / 2
    c0 = max(ph[0], min(c0, ph[-1] - need))
    n_out = int(round(need / target_hz * R))
    c = c0 + np.arange(n_out) * target_hz / R           # steady cycles we want
    src_t = np.interp(c, ph, ts)                        # when the source reached those cycles
    out = flatten(np.interp(src_t * R, np.arange(len(y)), y))
    loop = seam(out, cycles, target_hz)
    span_hz = (fs.min(), fs.max())
    return loop, span_hz


def flatten(x, win_sec=0.15):
    """Even out the loudness over the stretch, so no swell repeats every time the loop comes round."""
    n = max(1, int(win_sec * R))
    env = np.sqrt(np.convolve(x * x, np.ones(n) / n, 'same') + 1e-9)
    env = np.maximum(env, env.mean() * 0.3)
    return x / env * env.mean()


def seam(out, cycles, hz):
    """Cut a whole number of cycles where the end matches the start best, and crossfade the join."""
    X = int(XFADE * R)
    best, best_c = None, -2
    for c in range(max(4, cycles - int(hz * 0.25)), cycles + 1):
        L = int(round(c / hz * R))
        if L + X > len(out):
            continue
        a, b = out[L:L + X], out[:X]
        corr = float(np.dot(a, b) / (np.linalg.norm(a) * np.linalg.norm(b) + 1e-12))
        if corr > best_c:
            best, best_c = L, corr
    L = best
    loop = out[:L].copy()
    fade = np.sin(np.linspace(0, np.pi / 2, X)) ** 2
    loop[:X] = out[L:L + X] * (1 - fade) + loop[:X] * fade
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
    """The stretch whose pitch passes hz most slowly (least warping), not too near its ends."""
    best, score = None, -1
    for s in spans:
        m = (t >= s[0]) & (t <= s[1])
        ts, fs = t[m], f0[m]
        if not (fs.min() * 1.02 < hz < fs.max() / 1.02):
            continue
        j = int(np.argmin(np.abs(fs - hz)))
        a, b = max(0, j - 20), min(len(fs) - 1, j + 20)
        rate = abs(fs[b] - fs[a]) / max(1e-3, ts[b] - ts[a]) / hz     # relative pitch change per second
        sc = 1 / (rate + 0.05)
        if sc > score:
            best, score = s, sc
    return best


TURBO_HZ = 5000.0


def turbo_whistle():
    """A seamless 1 s turbo whistle at TURBO_HZ: a tone that wavers a little, plus air rush.

    The game pitches it with boost and fades it in as the turbo spools.
    """
    n = R
    t = np.arange(n) / R
    # gentle wobble; whole-number rates keep the loop seamless
    wob = 0.004 * np.sin(2 * np.pi * 3 * t) + 0.002 * np.sin(2 * np.pi * 7 * t + 1.0)
    phase = 2 * np.pi * TURBO_HZ * t + 2 * np.pi * TURBO_HZ * np.cumsum(wob) / R
    phase -= (phase[-1] + 2 * np.pi * TURBO_HZ / R - 2 * np.pi * TURBO_HZ) * t   # close the loop exactly
    tone = np.sin(phase) + 0.12 * np.sin(2 * phase)
    rng = np.random.default_rng(3)
    spec = np.fft.rfft(rng.normal(0, 1, n))
    f = np.fft.rfftfreq(n, 1 / R)
    air = np.fft.irfft(spec * np.exp(-((f - TURBO_HZ * 0.9) / 900) ** 2), n)
    air /= np.abs(air).max()
    y = 0.75 * tone + 0.35 * air
    return y / np.abs(y).max()


def blow_off():
    """Blow-off valve: a burst of air that falls in pitch, with a flutter as it dies away."""
    n = int(0.65 * R)
    t = np.arange(n) / R
    rng = np.random.default_rng(5)
    noise = rng.normal(0, 1, n)
    out = np.zeros(n)
    blk = 256                                           # time-varying band-pass, block by block
    for i in range(0, n, blk):
        seg = noise[max(0, i - blk):i + blk * 2]
        S = np.fft.rfft(seg)
        f = np.fft.rfftfreq(len(seg), 1 / R)
        fc = 900 + 2100 * np.exp(-t[i] / 0.18)
        band = np.exp(-((f - fc) / (fc * 0.45)) ** 2) + 0.25 * np.exp(-((f - fc * 2.2) / (fc * 0.6)) ** 2)
        y = np.fft.irfft(S * band, len(seg))
        off = i - max(0, i - blk)
        out[i:i + blk] = y[off:off + blk][:len(out[i:i + blk])]
    env = (1 - np.exp(-t / 0.008)) * np.exp(-t / 0.22)
    flutter = 1 - 0.35 * (t > 0.12) * (0.5 + 0.5 * np.sin(2 * np.pi * 24 * t))
    y = out * env * flutter
    return y / np.abs(y).max()


if __name__ == '__main__':
    y = load()
    t, f0 = track(y)                                # track first, on the untouched recording
    y = dewhistle(dewhistle(y))                     # two passes: steady lines, then the fast turbo sweep
    peak = np.abs(y).max()
    info = {'rate': R, 'source': 'assets/audio/source/dyno_turbo.mp3', 'idle': {'file': 'rec_idle.wav', 'rpm': 0},
            'on': [], 'off': []}
    m = (t >= IDLE[0]) & (t <= IDLE[1])
    idle_hz = float(np.median(f0[m]))
    info['idle']['rpm'] = round(idle_hz * RPM_PER_HZ, 1)
    if IDLE_FROM_MAIN:
        info['idle']['file'] = None
    else:
        idle_loop, _ = steady_loop(y, t, f0, IDLE, idle_hz)
        write_wav(os.path.join(OUT, 'rec_idle.wav'), idle_loop, 0.9 / peak * 1.1)
        print('rec_idle.wav', f'{idle_hz:.1f} Hz, {len(idle_loop) / R:.2f}s')
    if SIMPLE:
        for span, hz, sec in SIMPLE:
            loop, rng = steady_loop(y, t, f0, span, hz, sec)
            rpm = round(hz * RPM_PER_HZ)
            fn = f'rec_main_{rpm}.wav'
            write_wav(os.path.join(OUT, fn), loop, 0.9 / peak)
            info['on'].append({'file': fn, 'rpm': rpm})
            print(fn, f'from {span}, pitch {rng[0]:.0f}-{rng[1]:.0f} Hz, {len(loop) / R:.2f}s')
        info['off'] = list(info['on'])
        info['off_gain'] = OFF_GAIN
    for kind, rpms, spans in (() if SIMPLE else (('on', ON_RPMS, RISES), ('off', OFF_RPMS, FALLS))):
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
    write_wav(os.path.join(OUT, 'turbo_whistle.wav'), turbo_whistle(), 0.8)
    write_wav(os.path.join(OUT, 'turbo_bov.wav'), blow_off(), 0.9)
    info['turbo'] = {'whistle': 'turbo_whistle.wav', 'whistle_hz': TURBO_HZ, 'blow_off': 'turbo_bov.wav'}
    # low revs on throttle: the smooth (long) loops; the raspy on-throttle ones only higher up
    info['on'] = [e for e in info['off'] if e['rpm'] < SMOOTH_BELOW] + info['on']
    with open(os.path.join(OUT, 'engine.json'), 'w') as f:
        json.dump(info, f, indent=1)
