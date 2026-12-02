"""Reference mirror of the SprintCore maths.

Each function follows the Swift source line for line. It exists because the
Swift could not be compiled where it was first written: running this file
checks the algorithms and produces the expected values the Swift tests assert.
It is not part of the app.

Run:  python3 Tools/reference/reference.py   (numpy and scipy are optional)
"""
import math
from decimal import Decimal, ROUND_HALF_UP, getcontext

getcontext().prec = 38  # Foundation's Decimal carries 38 significant digits


# ---------- LinearAlgebra.swift ----------
def solve(a, b):
    n = len(b)
    m = [row[:] for row in a]
    rhs = b[:]
    scale = max(abs(v) for row in m for v in row)
    if scale <= 0:
        return None
    for col in range(n):
        pivot, best = col, abs(m[col][col])
        for row in range(col + 1, n):
            if abs(m[row][col]) > best:
                best, pivot = abs(m[row][col]), row
        if best <= 1e-13 * scale:
            return None
        if pivot != col:
            m[pivot], m[col] = m[col], m[pivot]
            rhs[pivot], rhs[col] = rhs[col], rhs[pivot]
        for row in range(col + 1, n):
            factor = m[row][col] / m[col][col]
            if factor != 0:
                for k in range(col, n):
                    m[row][k] -= factor * m[col][k]
                rhs[row] -= factor * rhs[col]
    x = [0.0] * n
    for row in range(n - 1, -1, -1):
        total = rhs[row]
        for k in range(row + 1, n):
            total -= m[row][k] * x[k]
        x[row] = total / m[row][row]
    return x


def least_squares(rows, values):
    width = len(rows[0])
    ata = [[0.0] * width for _ in range(width)]
    atb = [0.0] * width
    for row, value in zip(rows, values):
        for i in range(width):
            atb[i] += row[i] * value
            for j in range(width):
                ata[i][j] += row[i] * row[j]
    return solve(ata, atb)


def mul3(a, b):
    return [sum(a[r * 3 + k] * b[k * 3 + c] for k in range(3)) for r in range(3) for c in range(3)]


def inv3(m):
    a, b, c, d, e, f, g, h, i = m
    det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
    return [
        (e * i - f * h) / det, (c * h - b * i) / det, (b * f - c * e) / det,
        (f * g - d * i) / det, (a * i - c * g) / det, (c * d - a * f) / det,
        (d * h - e * g) / det, (b * g - a * h) / det, (a * e - b * d) / det,
    ]


# ---------- Homography.swift ----------
def normalisation(points):
    n = len(points)
    cx = sum(p[0] for p in points) / n
    cy = sum(p[1] for p in points) / n
    mean = sum(math.hypot(p[0] - cx, p[1] - cy) for p in points) / n
    s = math.sqrt(2) / mean
    return (cx, cy, s)


def fit_homography(source, target):
    ns, nt = normalisation(source), normalisation(target)
    rows, values = [], []
    for s, t in zip(source, target):
        ax, ay = (s[0] - ns[0]) * ns[2], (s[1] - ns[1]) * ns[2]
        bx, by = (t[0] - nt[0]) * nt[2], (t[1] - nt[1]) * nt[2]
        rows.append([ax, ay, 1, 0, 0, 0, -bx * ax, -bx * ay]); values.append(bx)
        rows.append([0, 0, 0, ax, ay, 1, -by * ax, -by * ay]); values.append(by)
    h = least_squares(rows, values)
    normalised = h + [1.0]
    ts = [ns[2], 0, -ns[2] * ns[0], 0, ns[2], -ns[2] * ns[1], 0, 0, 1]
    tt_inv = [1 / nt[2], 0, nt[0], 0, 1 / nt[2], nt[1], 0, 0, 1]
    combined = mul3(tt_inv, mul3(normalised, ts))
    return [v / combined[8] for v in combined]


def apply_h(m, p):
    w = m[6] * p[0] + m[7] * p[1] + m[8]
    return ((m[0] * p[0] + m[1] * p[1] + m[2]) / w, (m[3] * p[0] + m[4] * p[1] + m[5]) / w)


# ---------- GroundCalibration.swift ----------
def ground_along(g, pixel_x, across):
    return (pixel_x * (g[7] * across + g[8]) - g[1] * across - g[2]) / (g[0] - pixel_x * g[6])


# ---------- LineCalibration.swift ----------
def fit_line(marks):  # marks: (distance, px, py)
    xs = [m[1] for m in marks]
    centre = sum(xs) / len(xs)
    scale = max(abs(x - centre) for x in xs)
    s = [(x - centre) / scale for x in xs]
    c = least_squares([[1, v, v * v] for v in s], [m[0] for m in marks])
    residuals = [c[0] + c[1] * v + c[2] * v * v - m[0] for v, m in zip(s, marks)]
    return c, centre, scale, residuals


def line_metres(cal, pixel_x):
    c, centre, scale, _ = cal
    s = (pixel_x - centre) / scale
    return c[0] + c[1] * s + c[2] * s * s


# ---------- Filters.swift ----------
def median(values):
    v = sorted(values)
    mid = len(v) // 2
    return v[mid] if len(v) % 2 == 1 else (v[mid - 1] + v[mid]) / 2


def scaled_mad(values, centre):
    return 1.4826 * median([abs(v - centre) for v in values])


def hampel(values, half_window=3, sigmas=3.0):
    out, replaced = values[:], []
    for i in range(len(values)):
        window = values[max(0, i - half_window): min(len(values) - 1, i + half_window) + 1]
        med = median(window)
        spread = scaled_mad(window, med)
        if spread <= 0:
            continue
        if abs(values[i] - med) > sigmas * spread:
            out[i] = med
            replaced.append(i)
    return out, replaced


def low_pass(values, sample_rate, cutoff):
    if len(values) < 6 or not (0 < cutoff < 0.4 * sample_rate):
        return values[:]
    wc = math.tan(math.pi * cutoff / sample_rate) / 0.802
    k1, k2 = math.sqrt(2) * wc, wc * wc
    a0 = k2 / (1 + k1 + k2)
    a1, a2 = 2 * a0, a0
    k3 = 2 * a0 / k2
    b1, b2 = -2 * a0 + k3, 1 - 2 * a0 - k3

    def one_pass(x):
        y = [0.0] * len(x)
        y[0] = x[0]
        y[1] = a0 * x[1] + a1 * x[0] + a2 * x[0] + b1 * y[0] + b2 * x[0]
        for n in range(2, len(x)):
            y[n] = a0 * x[n] + a1 * x[n - 1] + a2 * x[n - 2] + b1 * y[n - 1] + b2 * y[n - 2]
        return y

    pad = min(len(values) - 1, max(6, math.ceil(sample_rate / cutoff)))
    first, last = values[0], values[-1]
    padded = [2 * first - values[i] for i in range(pad, 0, -1)] + values[:]
    padded += [2 * last - values[i] for i in range(len(values) - 2, len(values) - 2 - pad, -1)]
    forward = one_pass(padded)
    backward = one_pass(forward[::-1])[::-1]
    return backward[pad: pad + len(values)]


# ---------- StartDetector.swift ----------
def detect_start(samples, set_window=0.5, onset_threshold=0.02, confirm_threshold=0.10,
                 sustain=0.10, noise_multiplier=4.0):
    t0 = samples[0][0]
    set_samples = []
    for t, x in samples:
        if t <= t0 + set_window:
            set_samples.append(x)
        else:
            break
    if len(set_samples) < 3:
        return None
    set_position = median(set_samples)
    noise = scaled_mad(set_samples, set_position)
    onset = max(onset_threshold, noise_multiplier * noise)
    confirm = max(confirm_threshold, onset)
    confirmed = None
    for i in range(len(samples)):
        if samples[i][1] - set_position > confirm:
            held, reached = True, False
            for j in range(i, len(samples)):
                if samples[j][0] - samples[i][0] >= sustain:
                    reached = True
                    break
                if samples[j][1] - set_position <= confirm:
                    held = False
                    break
            if held and reached:
                confirmed = i
                break
    if confirmed is None:
        return None
    start = confirmed
    while start > 0 and samples[start - 1][1] - set_position > onset:
        start -= 1
    times, roots = [], []
    for i in range(start, len(samples)):
        d = samples[i][1] - set_position
        if d > 0.30:
            break
        if d > 0:
            times.append(samples[i][0]); roots.append(math.sqrt(d))
    extrapolated = None
    if len(times) >= 5:
        mt, mr = sum(times) / len(times), sum(roots) / len(roots)
        sxx = sum((t - mt) ** 2 for t in times)
        sxy = sum((t - mt) * (r - mr) for t, r in zip(times, roots))
        if sxx > 0 and sxy / sxx > 0:
            extrapolated = mt - mr / (sxy / sxx)
    return dict(index=start, time=samples[start][0], set_position=set_position, noise=noise,
                onset=onset, extrapolated=extrapolated)


# ---------- Splits.swift ----------
def monotonic(samples):
    out, furthest = [], -math.inf
    for t, x in samples:
        if x > furthest:
            out.append((t, x)); furthest = x
    return out


def crossing_time(distance, samples):
    f = monotonic(samples)
    for i in range(1, len(f)):
        (t0, x0), (t1, x1) = f[i - 1], f[i]
        if x0 < distance <= x1:
            return t0 + (distance - x0) / (x1 - x0) * (t1 - t0)
    return None


def top_speed(samples, window=0.1):
    best, j = None, 0
    for i in range(len(samples)):
        j = max(j, i)
        while j < len(samples) and samples[j][0] - samples[i][0] < window - 1e-9:
            j += 1
        if j >= len(samples):
            break
        elapsed = samples[j][0] - samples[i][0]
        if elapsed <= 0:
            continue
        speed = (samples[j][1] - samples[i][1]) / elapsed
        if best is None or speed > best[0]:
            best = (speed, (samples[i][0] + samples[j][0]) / 2, (samples[i][1] + samples[j][1]) / 2)
    return best


def windowed_speeds(samples, window=0.1):
    out, i = [], 0
    while i < len(samples):
        j = i
        while j < len(samples) and samples[j][0] - samples[i][0] < window - 1e-9:
            j += 1
        if j >= len(samples):
            break
        elapsed = samples[j][0] - samples[i][0]
        if elapsed > 0:
            out.append(((samples[i][0] + samples[j][0]) / 2, (samples[j][1] - samples[i][1]) / elapsed))
        i = j
    return out


def peak_acceleration(samples, window=0.1):
    s = windowed_speeds(samples, window)
    peak = -math.inf
    for k in range(1, len(s)):
        e = s[k][0] - s[k - 1][0]
        if e > 0:
            peak = max(peak, (s[k][1] - s[k - 1][1]) / e)
    return peak


# ---------- PSRFormula.swift ----------
D = Decimal


def fraction(anchor, value):
    zero, hundred = anchor
    span, distance = hundred - zero, value - zero
    if span < 0:
        span, distance = -span, -distance
    distance = min(max(distance, D(0)), span)
    return distance, span


def round_half_up(value):
    tidy = value.quantize(D("0.000000001"), rounding=ROUND_HALF_UP)
    return int(tidy.quantize(D("1"), rounding=ROUND_HALF_UP))


def combine(parts, divisor=None):
    total = D(0)
    for value, anchor, weight in parts:
        num, den = fraction(anchor, value)
        multiplier = D(100) if divisor is not None else weight * 100
        total += (multiplier * num) / den
    if divisor is not None:
        total = total / divisor
    return round_half_up(total)


A = dict(
    contact=(D(180), D(90)), ratio=(D("0.4"), D("1.2")), osc=(D(8), D(3)),
    length=(D(1), D("2.2")), position=(D(20), D(0)), freq=(D(3), D(5)),
    speed1=(D(4), D(7)), speed2=(D("5.5"), D("9.5")),
)


def psr(i, split):
    third, half, quarter = D(1) / D(3), D("0.5"), D("0.25")
    speed_anchor = A["speed1"] if split == 1 else A["speed2"]
    return dict(
        reactivity=combine([(i["gct"], A["contact"], third), (i["ratio"], A["ratio"], third),
                            (i["osc"], A["osc"], third)], divisor=D(3)),
        projection=combine([(i["length"], A["length"], D("0.6")), (i["pos"], A["position"], D("0.4"))]),
        switching=combine([(i["freq"], A["freq"], half), (i["ratio"], A["ratio"], half)]),
        economy=combine([(i["speed"], speed_anchor, half), (i["gct"], A["contact"], quarter),
                         (i["osc"], A["osc"], quarter)]),
        length_sub=round_half_up(D(100) * fraction(A["length"], i["length"])[0] / fraction(A["length"], i["length"])[1]),
        freq_sub=round_half_up(D(100) * fraction(A["freq"], i["freq"])[0] / fraction(A["freq"], i["freq"])[1]),
    )


# ---------- Synthetic scene shared with the Swift tests ----------
def camera(focal=2742.0, width=3840, height=2160, distance=17.5, cam_height=1.2, centre_along=10.0,
           pitch_deg=0.0):
    """Pinhole camera, side-on, looking across the lane. Returns project(along, across, up)."""
    pitch = math.radians(pitch_deg)

    def project(along, across, up):
        x = along - centre_along
        depth = distance + across
        y = up - cam_height
        # pitch about the horizontal axis (positive looks down)
        depth_c = depth * math.cos(pitch) - y * math.sin(pitch)
        y_c = depth * math.sin(pitch) + y * math.cos(pitch)
        return (width / 2 + focal * x / depth_c, height / 2 - focal * y_c / depth_c)

    return project


def lcg_noise(count, amplitude, seed=20261202):
    """Uniform noise in ±amplitude from a 64-bit linear congruential generator."""
    state, out = seed, []
    for _ in range(count):
        state = (state * 6364136223846793005 + 1442695040888963407) & 0xFFFFFFFFFFFFFFFF
        out.append(((state >> 11) / 9007199254740992.0 - 0.5) * 2 * amplitude)
    return out


def run_position(t, start=1.0, vmax=9.0, tau=0.9, x0=-0.3):
    """Mono-exponential sprint: speed = vmax·(1 − e^(−t/τ)) from `start` seconds."""
    if t <= start:
        return x0
    e = t - start
    return x0 + vmax * (e - tau * (1 - math.exp(-e / tau)))


def analytic_crossing(distance, **kw):
    lo, hi = kw.get("start", 1.0), 10.0
    for _ in range(80):
        mid = (lo + hi) / 2
        if run_position(mid, **kw) < distance:
            lo = mid
        else:
            hi = mid
    return (lo + hi) / 2


if __name__ == "__main__":
    print("== PSR worked example (brief section 8) ==")
    first = dict(gct=D(146), ratio=D("0.8"), osc=D("4.6"), length=D("1.67"), pos=D(10),
                 freq=D("3.77"), speed=D("6.29"))
    second = dict(gct=D(113), ratio=D("1.4"), osc=D("5.6"), length=D("2.00"), pos=D(4),
                  freq=D("3.62"), speed=D("7.25"))
    p1, p2 = psr(first, 1), psr(second, 2)
    print(" 0-10:", p1)
    print("10-20:", p2)
    assert (p1["economy"], p1["projection"], p1["switching"], p1["reactivity"]) == (65, 54, 44, 52)
    assert (p2["economy"], p2["projection"], p2["switching"], p2["reactivity"]) == (52, 82, 66, 74)

    print("\n== Ground calibration, level camera ==")
    lane = 1.22
    project = camera()
    marks = [((d, 0.0), project(d, 0.0, 0.0)) for d in (0, 5, 10, 15, 20)]
    marks += [((d, lane), project(d, lane, 0.0)) for d in (0, 10, 20)]
    g = fit_homography([m[0] for m in marks], [m[1] for m in marks])
    gi = inv3(g)
    worst = max(math.hypot(*(a - b for a, b in zip(apply_h(gi, px), gr))) for gr, px in marks)
    print(" worst marker residual (m):", worst)
    foot = project(7.3, 0.4, 0.0)
    print(" foot at (7.3, 0.4) ->", apply_h(gi, foot))
    hip = project(7.3, 0.61, 1.0)
    print(" hip above (7.3, 0.61) -> along", ground_along(g, hip[0], 0.61))
    print(" pixels per metre near line / far line:",
          project(11, 0, 0)[0] - project(10, 0, 0)[0], project(11, lane, 0)[0] - project(10, lane, 0)[0])

    print("\n== Single-line calibration: parallax for an athlete off the line ==")
    line = fit_line([(d, *project(d, 0.0, 0.0)) for d in (0, 5, 10, 15, 20)])
    print(" residuals:", [round(r, 9) for r in line[3]])
    for along in (0.0, 5.0, 20.0):
        px = project(along, 0.61, 1.0)[0]
        print(f"  true {along:5.2f} m, mid-lane hip -> single line {line_metres(line, px):7.3f} m,"
              f" ground {ground_along(g, px, 0.61):7.3f} m")

    print("\n== Ground calibration, camera pitched 3 degrees down ==")
    project3 = camera(pitch_deg=3.0)
    marks3 = [((d, 0.0), project3(d, 0.0, 0.0)) for d in (0, 5, 10, 15, 20)]
    marks3 += [((d, lane), project3(d, lane, 0.0)) for d in (0, 10, 20)]
    g3 = fit_homography([m[0] for m in marks3], [m[1] for m in marks3])
    for along in (0.0, 5.0, 20.0):
        px = project3(along, 0.61, 1.0)[0]
        print(f"  true {along:5.2f} m, hip 1.0 m up -> {ground_along(g3, px, 0.61):7.4f} m")

    print("\n== Timing on a synthetic run, 240 fps, linear camera at 160 px/m ==")
    fps = 240.0
    times = [k / fps for k in range(int(4.2 * fps))]
    # Deterministic noise of up to 6 mm (about one pixel at 160 px/m), from the
    # same generator as the Swift test, so both see the same numbers.
    truth = [run_position(t) for t in times]
    noise = lcg_noise(len(truth), amplitude=0.006)
    noisy = [x + n for x, n in zip(truth, noise)]
    pixels = [100 + 160 * x for x in noisy]
    line2 = fit_line([(d, 100 + 160 * d, 900.0) for d in (0, 5, 10, 15, 20)])
    metres = [line_metres(line2, p) for p in pixels]
    cleaned, replaced = hampel(metres)
    smooth = low_pass(cleaned, fps, 15)
    samples = list(zip(times, smooth))
    start = detect_start(samples)
    print(" start:", start)
    running = samples[start["index"]:]
    for d in (5, 10, 20):
        got, want = crossing_time(d, running), analytic_crossing(d)
        print(f"  {d:2d} m: crossing {got:.4f} s, analytic {want:.4f} s, diff {1000 * (got - want):+.2f} ms,"
              f" split from detected start {got - start['time']:.3f} s, from true start {want - 1.0:.3f} s")
    ts = top_speed(running)
    print(" top speed:", ts, " analytic speed at 20 m:",
          9.0 * (1 - math.exp(-(analytic_crossing(20) - 1.0) / 0.9)))
    print(" peak acceleration (0.1 s windows):", peak_acceleration(running))
    print(" hampel replaced:", len(replaced))

    print("\n== Low-pass against scipy.filtfilt (interior samples) ==")
    try:
        import numpy as np
        from scipy.signal import butter, filtfilt
        b, a = butter(2, (15 / 0.802) / (fps / 2))
        ref = filtfilt(b, a, np.array(cleaned))
        diff = np.abs(ref - np.array(smooth))[60:-60].max()
        print(" max interior difference (m):", diff)
        h_np, *_ = np.linalg.lstsq(
            np.array([[gx, gy, 1, 0, 0, 0, -px * gx, -px * gy] for (gx, gy), (px, py) in marks]
                     + [[0, 0, 0, gx, gy, 1, -py * gx, -py * gy] for (gx, gy), (px, py) in marks]),
            np.array([px for _, (px, py) in marks] + [py for _, (px, py) in marks]), rcond=None)
        print(" homography vs numpy lstsq, max element difference:",
              max(abs(x - y) for x, y in zip(g[:8], h_np)))
    except ImportError:
        print(" numpy/scipy not installed; skipped")
