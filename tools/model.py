"""GoldOracle per-item forecasts and weekly chart profiles."""
from statistics import median
import math

STEP = 6 * 3600          # 6-hour buckets
SEASON = 28              # one week of 6-hour buckets
PHI = 0.95               # trend damping: trends fade instead of running forever
GRID_A = (0.1, 0.25, 0.5, 0.8)
GRID_B = (0.0, 0.05, 0.15)
GRID_G = (0.05, 0.15, 0.3)


def bucket_series(rows, step=STEP):
    """rows: [(ts, price)] -> (first_bucket, [log price per bucket]), gaps forward-filled."""
    if not rows:
        return None, []
    by = {}
    for ts, p in rows:
        if p and p > 0:
            b = int(ts) // step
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


def candidates(y, end, steps, days):
    """Only observations available at the forecast origin. Log changes."""
    cur = y[end]
    recent = y[max(0, end - 3 * steps + 1):end + 1]
    center = median(recent)
    drift = (cur - y[end - 2 * steps]) / 2
    choices = {"flat": 0.0, "median": (center - cur) * 0.5,
               "trend": drift * min(days, 2) * 0.5}
    week = 7 * steps
    if end >= 2 * week and days < 7:
        # Typical movement over the same weekdays in the previous two weeks.
        choices["weekly"] = sum(y[end - w + days * steps] - y[end - w]
                                for w in (week, 2 * week)) / 4
    return {k: max(-0.2, min(0.2, v)) for k, v in choices.items()}


def evaluate(y, observed, steps, days):
    """Walk forward. A result becomes usable only once its due date has passed."""
    gap = days * steps
    scores, pending, errors, baseline, hits = {}, {}, [], [], []
    change, winner = 0.0, "flat"

    def direction(x):
        return 1 if x >= math.log(1.04) else -1 if x <= math.log(0.96) else 0

    # Compare one prediction per day at the same time of day as today's quote.
    for i in range((len(y) - 1) % steps, len(y), steps):
        if i not in observed:
            continue
        if i in pending:
            start, options, chosen = pending.pop(i)
            actual = y[i] - start
            for name, change in options.items():
                scores.setdefault(name, []).append((abs(actual - change), abs(actual)))
            errors.append(abs(actual - chosen))
            baseline.append(abs(actual))
            hits.append(direction(actual) == direction(chosen))
        if i < 3 * steps:
            continue
        options = candidates(y, i, steps, days)
        winner, best = "flat", 0.95
        for name in options:
            trials = scores.get(name, [])
            if name == "flat" or len(trials) < max(8, 2 * days):
                continue
            # Require improvement both early and recently. Separate the periods
            # by the horizon so their price changes do not overlap.
            split = len(trials) // 2
            left = trials[:split - (days - 1) // 2]
            right = trials[split + days // 2:]
            if any(sum(min(e, .35) for e, _ in part) >= sum(min(n, .35) for _, n in part)
                   for part in (left, right)):
                continue
            err, naive = zip(*trials)
            # A single large swing should not decide which method wins.
            ratio = sum(min(e, 0.35) for e in err) / max(1e-9, sum(min(e, 0.35) for e in naive))
            wins = sum(e < n for e, n in trials)
            if ratio < best and wins > len(trials) / 2:
                winner, best = name, ratio
        change = options[winner] * min(1.0, len(scores.get(winner, [])) / (4 * days + 8))
        pending[i + gap] = y[i], options, change

    n = len(errors)
    skill = 1 - sum(errors) / sum(baseline) if sum(baseline) else 0
    sigma = median(errors) * 1.4826 if n >= 6 else None
    return change, winner, skill, sum(hits) / n if n else 0, n, sigma


def model_item(rows, daily=False):
    """Use one resolution per fit. Missing intervals never count as outcomes."""
    steps = 1 if daily else 4
    step = 86400 // steps
    rows = [(int(t), p) for t, p in rows if p and p > 0]
    first, y = bucket_series(rows, step)
    observed = {t // step - first for t, p in rows}
    if len(observed) < 12:
        return None
    out = {}
    noise = [abs(y[i] - y[i-1]) for i in observed if i and i-1 in observed]
    for days in (1, 3, 7):
        change, method, skill, hit, n, sigma = evaluate(y, observed, steps, days)
        suffix = str(days)
        out["h"+suffix] = round(change, 4)
        out["method"+suffix] = method
        guess = min(0.35, (median(noise) if noise else 0.08) * (days * steps) ** 0.25)
        out["s"+suffix] = round(min(0.6, max(0.02, guess if sigma is None else sigma)), 4)
        if n:
            for key, value in (("skill", round(skill, 3)), ("hit", round(hit, 3)), ("bt", n)):
                out[key+suffix] = value
                if days == 7:
                    out[key] = value
    # The full-data seasonal fit is descriptive only, never used to score forecasts.
    if daily or len(observed) < 2 * SEASON + 4:
        return out
    p = fit(y)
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
