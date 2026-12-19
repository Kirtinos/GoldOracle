"""Companion model test: synthetic prices with a Wednesday-evening bump, a lead market, and a full export."""
import sys, math, random, time, sqlite3
import os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools"))
import model, fetch_auctions as fa
random.seed(1)
now = int(time.time())
# 24 days of hourly prices: weekly bump on Wednesday evenings, slow downtrend, noise
rows = []
for h in range(24 * 24):
    ts = now - (24 * 24 - h) * 3600
    t = time.gmtime(ts)
    wed_evening = 1.15 if (t.tm_wday == 2 and 16 <= t.tm_hour < 24) else 1.0
    p = 30000 * (1 - 0.004 * h / 24) * wed_evening * (1 + random.gauss(0, 0.02))
    rows.append((ts, int(p)))
m = model.model_item(rows)
print({k: m[k] for k in m if k not in ("peak", "trough")})
print("peak:", [time.strftime("%a %H:00", time.gmtime(t)) for t in m["peak"]], "trough:", [time.strftime("%a %H:00", time.gmtime(t)) for t in m["trough"]])
# lead: US moved +15% in 24h, we moved 0
lead = [(now - 24 * 3600, 30000), (now - 600, 34500)]
own = [(now - 24 * 3600, 30000), (now - 600, 30000)]
print("lead gap", model.lead_gap(own, lead, now))
# full export path with a synthetic DB
import tempfile
tmp = tempfile.mkdtemp()
fa.DATA_DIR = tmp
os.makedirs(os.path.join(tmp, "addon"), exist_ok=True)
import shutil
shutil.copy(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Items.lua"), os.path.join(tmp, "addon"))
import os
db = fa.open_db()
db.executemany("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", [(ts, "113", 8846, p, p, 100, 5) for ts, p in rows])
db.executemany("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", [(ts, "lead:us:pvp:horde", 8846, p, p, 100, 5) for ts, p in lead])
db.execute("INSERT OR REPLACE INTO meta VALUES ('last_113', ?)", (str(now),))
db.commit()
cfg = {"addon_dir": os.path.join(tmp, "addon"), "wtf_dir": "", "region": "eu", "faction": "Horde", "model": True}
t0 = time.time()
n = fa.export(db, cfg, "113", None, {"113": "Horde Auction House"}, now, [("lead:us:pvp:horde", "US PvP Horde")])
assert n >= 1, "export wrote no items"
assert 'method1="' in fa.lua_model(m) and 'bt3=' in fa.lua_model(m)
daily = [(d*86400, 1000 + d*10) for d in range(35)]
assert model.model_item(daily, daily=True)["method7"] == "trend"
flat = model.model_item([(t, 1000) for t, _ in daily], daily=True)
assert flat["method7"] == "flat" and flat["h7"] == 0
assert model.model_item(daily[::4], daily=True) is None
# Each reported test must match a fresh forecast made with only the prefix.
for days in (1, 3, 7):
    path = [(t, p if k < 20 else 1500-k*12) for k,(t,p) in enumerate(daily)]
    first, y = model.bucket_series(path, 86400)
    full = model.evaluate(y, set(range(len(y))), 1, days)
    err = naive = 0
    for end in range(3, len(y)-days):
        change = model.evaluate(y[:end+1], set(range(end+1)), 1, days)[0]
        move = y[end+days]-y[end]
        err += abs(change-move)
        naive += abs(move)
    assert abs(full[2] - (1-err/naive)) < 1e-8
assert model.model_item(daily[:18], daily=True)["method7"] == "flat"
print("adaptive selection and walk-forward scores: ok")
print("exported", n, "items in", round(time.time() - t0, 2), "s")
