"""
GoldOracle forecasting model (standard library only).

Per item it fits a damped Holt-Winters model to the log of the market price in
6-hour steps, with a weekly season (28 steps) once there are two weeks of data.
Smoothing parameters are picked by a small grid search on one-step-ahead error.
A rolling backtest then scores 7-day forecasts against "no change" so the addon
knows how much to trust the model for that item.
"""
import math

STEP = 6 * 3600          # 6-hour buckets
SEASON = 28              # one week of 6-hour buckets
HORIZONS = {"h1": 4, "h3": 12, "h7": 28}
PHI = 0.95               # trend damping: trends fade instead of running forever
GRID_A = (0.1, 0.25, 0.5, 0.8)
GRID_B = (0.0, 0.05, 0.15)
GRID_G = (0.05, 0.15, 0.3)
Z70 = 1.04               # 70% interval half-width in standard deviations


def bucket_series(rows):
    """rows: [(ts, price)] -> (first_bucket, [log price per 6h bucket]), gaps forward-filled."""
    if not rows:
        return None, []
    by = {}
    for ts, p in rows:
        if p and p > 0:
            b = int(ts) // STEP
            by.setdefault(b, []).append(math.log(p))
    if not by:
        return None, []
    first, last = min(by), max(by)
    out, prev = [], None
    for b in range(first, last + 1):
        if b in by:
            prev = sum(by[b]) / len(by[b])
        out.append(prev)
    return first, out


def _filter(y, alpha, beta, gamma, seasonal, upto=None):
    n = len(y) if upto is None else upto
    m = SEASON
    if seasonal:
        level = sum(y[:m]) / m
        trend = (sum(y[m:2 * m]) / m - level) / m
        season = [y[i] - level for i in range(m)]
        start = m
    else:
        level, trend, season, start = y[0], 0.0, None, 1
    sse, errs = 0.0, []
    for t in range(start, n):
        s = season[t % m] if seasonal else 0.0
        pred = level + PHI * trend + s
        e = y[t] - pred
        errs.append(e)
        sse += e * e
        new_level = alpha * (y[t] - s) + (1 - alpha) * (level + PHI * trend)
        trend = beta * (new_level - level) + (1 - beta) * PHI * trend
        if seasonal:
            season[t % m] = gamma * (y[t] - new_level) + (1 - gamma) * s
        level = new_level
    return (level, trend, season, n - 1), sse, errs


def _forecast(state, h, with_season=True):
    level, trend, season, last = state
    damp = sum(PHI ** i for i in range(1, h + 1))
    s = season[(last + h) % SEASON] if (season and with_season) else 0.0
    return level + damp * trend + s


def fit(y):
    """Best parameters by one-step error. Returns dict or None."""
    n = len(y)
    if n < 12:
        return None
    seasonal = n >= 2 * SEASON + 4
    best = None
    for a in GRID_A:
        for b in GRID_B:
            for g in (GRID_G if seasonal else (0.0,)):
                state, sse, errs = _filter(y, a, b, g, seasonal)
                if errs and (best is None or sse < best[0]):
                    best = (sse, a, b, g, state, errs)
    if not best:
        return None
    _, a, b, g, state, errs = best
    sigma = math.sqrt(sum(e * e for e in errs) / max(1, len(errs) - 1))
    return {"alpha": a, "beta": b, "gamma": g, "seasonal": seasonal, "state": state, "sigma": sigma}


def backtest(y, params, horizon=HORIZONS["h7"], every=4):
    """Rolling-origin 7-day forecasts vs 'no change'. Returns (skill, hit_rate, n)."""
    seasonal = params["seasonal"]
    min_origin = 2 * SEASON + 4 if seasonal else 12
    err_m = err_n = 0.0
    hits = tests = 0
    for origin in range(min_origin, len(y) - horizon, every):
        state, _, _ = _filter(y, params["alpha"], params["beta"], params["gamma"], seasonal, upto=origin)
        f = _forecast(state, horizon)
        now, actual = y[origin - 1], y[origin - 1 + horizon]
        err_m += abs(actual - f)
        err_n += abs(actual - now)
        dm, da = f - now, actual - now
        if (abs(dm) < 0.04 and abs(da) < 0.04) or (dm * da > 0 and abs(da) >= 0.04):
            hits += 1
        tests += 1
    if tests == 0 or err_n == 0:
        return None, None, 0
    return 1 - err_m / err_n, hits / tests, tests


def horizon_errors(y, params, every=2):
    """How far off the model really was at each horizon, from rolling-origin forecasts on
    the item's own history: {key: typical log error}. Robust (median-based), so one sudden
    shock doesn't widen every range. One-step noise scaled by sqrt(h) overstates it a lot:
    the cheapest listing jitters hour to hour, but that jitter doesn't add up over a week."""
    seasonal = params["seasonal"]
    min_origin = 2 * SEASON + 4 if seasonal else 12
    out = {}
    for key, h in HORIZONS.items():
        errs = []
        for origin in range(min_origin, len(y) - h + 1, every):
            state, _, _ = _filter(y, params["alpha"], params["beta"], params["gamma"], seasonal, upto=origin)
            errs.append(abs(y[origin - 1 + h] - _forecast(state, h)))
        if len(errs) >= 6:
            errs.sort()
            med = errs[len(errs) // 2]
            out[key] = med * 1.4826          # median absolute error -> standard deviation
    return out


def model_item(rows):
    """rows: [(ts, market price)] for one item and house. Returns a dict for export, or None."""
    first, y = bucket_series(rows)
    if len(y) < 12:
        return None
    p = fit(y)
    if not p:
        return None
    out = {}
    real = horizon_errors(y, p)
    for key, h in HORIZONS.items():
        change = _forecast(p["state"], h) - y[-1]            # log change from now
        out[key] = round(change, 4)
        # the range: the model's measured error at that horizon; without enough history to
        # measure it, the one-step error grown more slowly than sqrt(h), and capped
        guess = min(0.35, p["sigma"] * h ** 0.25)
        out["s" + key[1:]] = round(min(0.6, max(0.02, real.get(key, guess))), 4)
    skill, hit, n = backtest(y, p)
    if skill is not None:
        out["skill"], out["hit"], out["bt"] = round(skill, 3), round(hit, 3), n
    # Weekly pattern: the 6-hour blocks where the price is usually highest and lowest
    season = p["state"][2]
    if season:
        amp = max(season) - min(season)
        if amp >= 0.03:
            last_bucket = first + len(y) - 1
            def latest_ts(slot):
                b = last_bucket - ((last_bucket - slot) % SEASON)
                return b * STEP
            order = sorted(range(SEASON), key=lambda i: season[i])
            # season index i applies to series position t with t % 28 == i; map to absolute bucket slot
            to_slot = lambda i: (first + i) % SEASON
            out["peak"] = [latest_ts(to_slot(i)) for i in order[-2:][::-1]]
            out["trough"] = [latest_ts(to_slot(i)) for i in order[:2]]
            out["amp"] = round(amp, 3)
    return out


def lead_gap(own_rows, lead_rows, now):
    """24h move in a leading market vs yours. Returns (gap, lead_move) in log terms or None."""
    def move(rows):
        rows = [r for r in rows if r[1] and r[1] > 0]
        if not rows:
            return None
        latest = max(rows)
        old = [r for r in rows if latest[0] - 30 * 3600 <= r[0] <= latest[0] - 18 * 3600]
        if not old or now - latest[0] > 3 * 3600:
            return None
        base = sum(math.log(r[1]) for r in old) / len(old)
        return math.log(latest[1]) - base
    lm, om = move(lead_rows), move(own_rows)
    if lm is None or om is None or abs(lm) < 0.08:
        return None
    return lm - om, lm
