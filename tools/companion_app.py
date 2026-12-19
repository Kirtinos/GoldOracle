"""
GoldOracle Companion: the hourly update (news, past prices, auction data) in a small window
instead of a console. Built into GoldOracleCompanion.exe by .github/workflows/build-companion.yml;
also runs as a plain script: python companion_app.py

Keep the exe outside the addon folder and run it. Settings stay in
%LOCALAPPDATA%\\GoldOracle\\config.ini, exactly as with run_companion.bat.

Shared mode (friends): without a config.ini, nothing to set up. The app finds the WoW folder and
downloads the files GitHub builds (tools/cloud_publish.py) from the "data" release when they change.
"""
import configparser
import contextlib
import os
import queue
import re
import subprocess
import sys
import threading
import time
import tkinter as tk
import urllib.request
from tkinter import filedialog, ttk
from tkinter.scrolledtext import ScrolledText

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402
import updater  # noqa: E402

APP = "GoldOracle Companion"
INTERVAL_MIN = 30              # GitHub collects twice an hour when Blizzard has new data
SHARED_URL = "https://github.com/Kirtinos/GoldOracle/releases/download/data/"
SHARED_FILES = ("MarketData.lua", "NewsData.lua", "PastPrices.lua")
SHARED_INI = os.path.join(common.DATA_DIR, "shared.ini")

# Noir colours (the addon's near-black-and-gold theme)
BG, CARD, CARD_LINE = "#18120b", "#0d0a06", "#3b2f1c"
GOLD, TEXT, MUTED = "#f8d36b", "#eee6d6", "#aa9e8c"
GOOD, BAD = "#8cf09c", "#ff8f87"
FONT = "Segoe UI"


# Running the companion steps -------------------------------------------------------------
class _QueueWriter:
    """stdout/stderr of the companion steps go to the log window."""
    def __init__(self, q):
        self.q, self.buf = q, ""

    def write(self, s):
        self.buf += s
        while "\n" in self.buf:
            line, self.buf = self.buf.split("\n", 1)
            self.q.put(("log", line))

    def flush(self):
        if self.buf:
            self.q.put(("log", self.buf)); self.buf = ""


def run_steps(q, again=False):
    batch = {}
    common._pending.batch = batch
    try:
        ok = _generate(q, again)
        if ok:
            folders = {os.path.dirname(path) for path in batch}
            if len(folders) != 1:
                raise ValueError("Expected one addon folder for this refresh")
            common.install_data(folders.pop(), {os.path.basename(k): v for k, v in batch.items()})
    except Exception as exc:
        ok = False
        q.put(("log", f"Refresh failed: {exc}"))
    finally:
        del common._pending.batch
    q.put(("done", ok))


def _generate(q, again):
    """News, past prices, auction data: what run_companion.bat runs, one after another."""
    import fetch_auctions
    import fetch_news
    import history_import
    ok = True
    steps = [("News", fetch_news.main, []),
             ("Past prices", history_import.main, ["--again"] if again else []),
             ("Auction data", fetch_auctions.main, [])]
    writer = _QueueWriter(q)
    for name, fn, extra in steps:
        q.put(("step", name))
        saved = sys.argv
        sys.argv = [name] + extra
        try:
            with contextlib.redirect_stdout(writer), contextlib.redirect_stderr(writer):
                fn()
        except SystemExit as e:                    # the scripts stop with sys.exit on problems
            if e.code not in (None, 0):
                ok = False
                writer.write(f"{name}: {e.code}\n" if isinstance(e.code, str) else f"{name} stopped (code {e.code})\n")
        except Exception as e:                     # never let one step take the app down
            ok = False
            writer.write(f"{name} failed: {e}\n")
        finally:
            sys.argv = saved
            writer.flush()
    return ok


# Updates ------------------------------------------------------------------------------------
def check_updates(q, addon_dir, up=updater):
    """Newer addon: installed straight away (prices untouched). Newer app: offered as a button.
    Never stops the price update if GitHub can't be reached."""
    try:
        v = up.update_addon(addon_dir, log=lambda m: q.put(("log", m)))
        if v:
            q.put(("addon", v))
    except Exception as e:
        q.put(("log", f"Addon update check skipped ({e})"))
    try:
        url = up.app_update_url()
        if url:
            q.put(("app", url))
    except Exception:
        pass


# Shared mode -------------------------------------------------------------------------------
def shared_mode():
    """No config.ini: a friend's PC. Prices come ready-made from the shared release."""
    return not os.path.exists(common.CONFIG) and (common.FROZEN or not os.path.exists(common.LEGACY_CONFIG))


def _is_addon_dir(p):
    return bool(p) and os.path.isfile(os.path.join(p, "GoldOracle.toc"))


def install_target(path):
    """Accept the WoW root, Forever client, Interface, AddOns or GoldOracle."""
    from pathlib import Path
    if not path:
        return None
    p = Path(path).absolute()
    for root in (p / "_forever_", p, *list(p.parents)[:3]):
        if root.name.lower() != "_forever_":
            continue
        dest = root / "Interface" / "AddOns" / "GoldOracle"
        if p not in (root.parent, root, *dest.parents[:2], dest):
            continue
        if dest.parent.is_dir() or any((root / n).is_file() for n in ("Wow.exe", "WowForever.exe")):
            return str(dest)
    return None


def install_shared(addon_dir, data, fetch):
    """Stage price data and code together so failures leave no half-install."""
    import tempfile
    from pathlib import Path
    dest = Path(addon_dir)
    if install_target(dest) != str(dest) or dest.exists():
        raise ValueError("Choose WoW Forever. An existing incomplete GoldOracle folder must be moved aside first.")
    common.validate_data(data)
    if not re.search(rb"\b(?:allTs|generated)\s*=\s*[1-9]", data["MarketData.lua"]):
        raise ValueError("No price snapshot available yet. Try again later.")
    payload = updater.bundled_addon()
    if not payload:
        import json
        assets = json.loads(fetch(updater.RELEASE_API))["assets"]
        payload = fetch(next(a["browser_download_url"] for a in assets if a["name"] == "GoldOracle.zip"))
    version, files = updater.addon_files(payload)
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent, prefix=".goldoracle-") as tmp:
        stage = Path(tmp) / "GoldOracle"
        stage.mkdir()
        common.install_batch(stage, {**files, **data})
        stage.rename(dest)
    return ".".join(map(str, version))


def find_addon_dir():
    """The GoldOracle addon folder: saved choice, next to this program, or the usual WoW places."""
    cp = configparser.ConfigParser(interpolation=None)
    cp.read(SHARED_INI, encoding="utf-8")
    saved = cp.get("shared", "addon_dir", fallback="").strip()
    if _is_addon_dir(saved):
        return saved
    near = os.path.dirname(common.HERE)                      # exe in ...\GoldOracle\tools
    if _is_addon_dir(near):
        return near
    tail = os.path.join("World of Warcraft", "_forever_", "Interface", "AddOns", "GoldOracle")
    candidates = []
    for drive in "CDEFGH":
        for mid in ("", "Program Files (x86)", "Program Files", "Games", "Blizzard"):
            p = os.path.join(f"{drive}:\\", mid, tail)
            if _is_addon_dir(p):
                return p
            if install_target(p):
                candidates.append(p)
    return candidates[0] if len(candidates) == 1 else None


def save_addon_dir(path):
    common.ensure_data_dir()
    cp = configparser.ConfigParser(interpolation=None)
    cp["shared"] = {"addon_dir": path}
    with open(SHARED_INI, "w", encoding="utf-8") as fh:
        cp.write(fh)


DATA_API = "https://api.github.com/repos/Kirtinos/GoldOracle/releases/tags/data"


def shared_stamp(fetch, checks=None):
    """When the shared files were last published (one small request), or None."""
    try:
        import json as _json
        data = _json.loads(fetch(DATA_API))
        if checks is not None:
            checks["manifest"] = any(a.get("name") == "prices.sha256" for a in data.get("assets", []))
        return max((a.get("updated_at", "") for a in data.get("assets", [])), default="") or None
    except Exception:
        return None


def run_shared(q, addon_dir, url=SHARED_URL, fetch=None):
    """Download the shared files into the addon folder (each replaced only once it's complete).
    Skipped when nothing new was published since the last download."""
    fetch = fetch or (lambda u: urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": APP}), timeout=60).read())
    ok = True
    q.put(("step", "Shared data"))
    checks = {}
    stamp = shared_stamp(fetch, checks)
    cp = configparser.ConfigParser(interpolation=None)
    cp.read(SHARED_INI, encoding="utf-8")
    have = cp.get("shared", "stamp", fallback="")
    fresh_install = not _is_addon_dir(addon_dir)
    if (not fresh_install and stamp and stamp == have and market_status(addon_dir)[0]
            and all(os.path.isfile(os.path.join(addon_dir, n)) for n in SHARED_FILES)):
        q.put(("log", "Shared data: nothing new since the last download"))
        q.put(("done", True))
        return
    try:
        files = {name: fetch(url + name) for name in SHARED_FILES}
        if stamp and shared_stamp(fetch) != stamp:
            raise ValueError("Data release changed during download. Will retry next refresh.")
        if checks.get("manifest"):
            import hashlib
            expected = dict(line.split()[::-1] for line in fetch(url + "prices.sha256").decode().splitlines())
            if any(hashlib.sha256(data).hexdigest() != expected.get(name) for name, data in files.items()):
                raise ValueError("Mixed or incomplete data release. Keeping the last complete set.")
        if fresh_install:
            version = install_shared(addon_dir, files, fetch)
            q.put(("addon", version))
        else:
            common.install_data(addon_dir, files)
        q.put(("log", "Installed prices, news and history together."))
    except Exception as e:
        ok = False
        q.put(("log", f"Shared data refresh failed: {e}"))
    if ok and (stamp or fresh_install):
        try:
            common.ensure_data_dir()
            cp = configparser.ConfigParser(interpolation=None)
            cp.read(SHARED_INI, encoding="utf-8")
            if not cp.has_section("shared"):
                cp.add_section("shared")
            cp.set("shared", "addon_dir", str(addon_dir))
            cp.set("shared", "stamp", stamp or "")
            with open(SHARED_INI, "w", encoding="utf-8") as fh:
                cp.write(fh)
        except OSError:
            pass
    try:
        if common.backup_saved_variables(addon_dir, ""):
            q.put(("log", "Saved data backed up to " + os.path.join(common.DATA_DIR, "backups")))
    except OSError:
        pass
    q.put(("done", ok))


# Reading the current state --------------------------------------------------------------
def read_config():
    cp = configparser.ConfigParser(interpolation=None)
    try:
        cp.read(common.CONFIG, encoding="utf-8")
    except configparser.Error:
        pass
    g = lambda s, k, d="": cp.get(s, k, fallback=d).strip()
    return {"addon_dir": g("game", "addon_dir"), "cloud": g("cloud", "enabled", "off").lower() in ("on", "yes", "true", "1")}


def market_status(addon_dir):
    """(generated time, items) from MarketData.lua, or (None, 0)."""
    path = os.path.join(addon_dir or "", "MarketData.lua")
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError:
        return None, 0
    m = re.search(r"allTs = (\d+)", text) or re.search(r"generated = (\d+)", text)
    items = len(re.findall(r"^    \[\d+\] = \{", text, re.M))
    gen = int(m.group(1)) if m else None
    return (gen if gen else None), items



def cloud_status(fetch=updater._fetch):
    """Diagnose a stale public feed without reading local credentials."""
    import json
    from datetime import datetime
    url = "https://api.github.com/repos/Kirtinos/GoldOracle/actions/workflows/collect.yml/runs?status=completed&per_page=1"
    try:
        run = json.loads(fetch(url))["workflow_runs"][0]
        if run["conclusion"] != "success":
            return "Cloud collection failed or stopped. Check Actions > Collect auction prices."
        if time.time() - datetime.fromisoformat(run["updated_at"].replace("Z", "+00:00")).timestamp() > 7200:
            return "Cloud collection has not completed in two hours. Check the timer."
        jobs = json.loads(fetch(run["jobs_url"]))["jobs"]
        steps = {s["name"]: s["conclusion"] for job in jobs for s in job["steps"]}
        if steps.get("Collect") == "success" and steps.get("Upload the snapshot") == "skipped":
            return "Collector ran successfully. No new Blizzard snapshot on that run."
        if steps.get("Publish the shared data files") == "success":
            return "Cloud data published. Check the selected WoW folder and local refresh log."
    except (OSError, ValueError, KeyError, TypeError, IndexError):
        pass
    return "Could not verify cloud status. Check the update log and network."


def ago(t):
    s = max(0, time.time() - t)
    if s < 90:
        return "just now"
    if s < 3600:
        return f"{int(s // 60)} min ago"
    if s < 48 * 3600:
        return f"{int(s // 3600)} h ago"
    return f"{int(s // 86400)} days ago"


# Start with Windows -------------------------------------------------------------------------
def startup_file():
    appdata = os.environ.get("APPDATA", "")
    return os.path.join(appdata, "Microsoft", "Windows", "Start Menu", "Programs", "Startup", "GoldOracle Companion.cmd")


def set_startup(on):
    path = startup_file()
    if on:
        target = sys.executable if common.FROZEN else f'"{sys.executable}" "{os.path.abspath(__file__)}"'
        if common.FROZEN:
            target = f'"{target}"'
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(f'@echo off\nstart "" {target} --minimized\n')
    elif os.path.exists(path):
        os.remove(path)


# The window -----------------------------------------------------------------------------------
class App:
    def __init__(self, root, demo=False, test_setup=False):
        self.root, self.demo = root, demo
        self.q = queue.Queue()
        self.running = False
        self.next_run = time.time() + (3600 if demo else 2)     # first update right after opening
        self.last_ok, self.last_run = None, None
        self.shared = test_setup or (not demo and shared_mode())
        self.addon_dir = find_addon_dir() if self.shared and not test_setup else None
        self.installing = self.shared and not _is_addon_dir(self.addon_dir)
        self.restart = False
        root.title(APP)
        root.configure(bg=BG)
        root.geometry("820x600+10+10" if demo else "820x600")
        root.minsize(700, 480)
        self._build()
        if self.installing:
            self.write("WoW Forever   /   EU Horde   /   Shared prices and news. No keys required.", "good")
            self.write("Install to " + self.addon_dir if self.addon_dir else "Choose your World of Warcraft folder to get started.")
            self.b_now.configure(text="Install GoldOracle" if self.addon_dir else "Choose WoW folder")
        self._tick()
        self._drain()
        if demo:
            self._demo()

    # layout
    def _card(self, parent, title):
        f = tk.Frame(parent, bg=CARD, highlightbackground=CARD_LINE, highlightthickness=1)
        tk.Label(f, text=title.upper(), bg=CARD, fg=MUTED, font=(FONT, 8, "bold")).pack(anchor="w", padx=12, pady=(10, 0))
        v = tk.Label(f, text="-", bg=CARD, fg=TEXT, font=(FONT, 15, "bold"))
        v.pack(anchor="w", padx=12)
        s = tk.Label(f, text="", bg=CARD, fg=MUTED, font=(FONT, 9))
        s.pack(anchor="w", padx=12, pady=(0, 10))
        return f, v, s

    def _button(self, parent, text, cmd, primary=False):
        b = tk.Button(parent, text=text, command=cmd, relief="flat", cursor="hand2", font=(FONT, 10, "bold"),
                      bg=GOLD if primary else "#2a2114", fg="#201507" if primary else TEXT,
                      activebackground="#ffe08f" if primary else "#3a2e1b", activeforeground="#201507" if primary else TEXT,
                      padx=14, pady=6, bd=0, highlightthickness=0)
        return b

    def _build(self):
        r = self.root
        head = tk.Frame(r, bg=BG)
        head.pack(fill="x", padx=18, pady=(16, 8))
        tk.Label(head, text="Gold", bg=BG, fg=GOLD, font=("Georgia", 20, "bold")).pack(side="left")
        tk.Label(head, text="Oracle", bg=BG, fg=TEXT, font=("Georgia", 20, "bold")).pack(side="left")
        tk.Label(head, text="  companion", bg=BG, fg=MUTED, font=(FONT, 12)).pack(side="left", pady=(6, 0))
        self.status = tk.Label(head, text="", bg=BG, fg=MUTED, font=(FONT, 10))
        self.status.pack(side="right")
        self.dot = tk.Label(head, text="●", bg=BG, fg=GOOD, font=(FONT, 12))
        self.dot.pack(side="right", padx=(0, 6))

        cards = tk.Frame(r, bg=BG)
        cards.pack(fill="x", padx=18)
        for i in range(4):
            cards.columnconfigure(i, weight=1, uniform="c")
        c1, self.v_market, self.s_market = self._card(cards, "Market data")
        c2, self.v_next, self.s_next = self._card(cards, "Next update")
        c3, self.v_last, self.s_last = self._card(cards, "Last update")
        c4, self.v_mode, self.s_mode = self._card(cards, "Prices from")
        for i, c in enumerate((c1, c2, c3, c4)):
            c.grid(row=0, column=i, sticky="nsew", padx=(0 if i == 0 else 8, 0))

        bar = tk.Frame(r, bg=BG)
        bar.pack(fill="x", padx=18, pady=12)
        self.b_now = self._button(bar, "Update now", self.update_now, primary=True)
        self.b_now.pack(side="left")
        if self.shared:
            self._button(bar, "WoW folder…", self.choose_folder).pack(side="left", padx=(8, 0))
            self._button(bar, "Data folder", self.open_data).pack(side="left", padx=(8, 0))
        else:
            self._button(bar, "Settings", self.open_settings).pack(side="left", padx=(8, 0))
            self._button(bar, "Data folder", self.open_data).pack(side="left", padx=(8, 0))
            self._button(bar, "Past prices again", lambda: self.update_now(again=True)).pack(side="left", padx=(8, 0))
        self.b_app = self._button(bar, "Update app", self.update_app, primary=True)    # shown when there's a new one
        self.app_url = None
        self.startup = tk.BooleanVar(value=os.path.exists(startup_file()))
        tk.Checkbutton(bar, text="Start with Windows", variable=self.startup, command=self.toggle_startup,
                       bg=BG, fg=TEXT, selectcolor=CARD, activebackground=BG, activeforeground=TEXT,
                       font=(FONT, 10), bd=0, highlightthickness=0).pack(side="right")

        logf = tk.Frame(r, bg=CARD, highlightbackground=CARD_LINE, highlightthickness=1)
        logf.pack(fill="both", expand=True, padx=18, pady=(0, 10))
        tk.Label(logf, text="LOG", bg=CARD, fg=MUTED, font=(FONT, 8, "bold")).pack(anchor="w", padx=12, pady=(8, 2))
        self.log = ScrolledText(logf, bg=CARD, fg=TEXT, insertbackground=TEXT, relief="flat", bd=0,
                                font=("Consolas", 9), wrap="word", height=12)
        self.log.pack(fill="both", expand=True, padx=10, pady=(0, 10))
        self.log.tag_config("time", foreground=MUTED)
        self.log.tag_config("step", foreground=GOLD)
        self.log.tag_config("bad", foreground=BAD)
        self.log.tag_config("good", foreground=GOOD)
        self.log.configure(state="disabled")

        foot = tk.Label(r, text="Keep open for prices. Restart WoW after installing. Use /reload for price refreshes.",
                        bg=BG, fg=MUTED, font=(FONT, 9))
        foot.pack(anchor="w", padx=18, pady=(0, 10))
        self.refresh_cards()

    # log
    def write(self, line, tag=None):
        self.log.configure(state="normal")
        self.log.insert("end", time.strftime("%H:%M  "), "time")
        if tag is None:
            low = line.lower()
            tag = "bad" if ("failed" in low or "error" in low or "not found" in low) else None
        self.log.insert("end", line + "\n", tag)
        lines = int(self.log.index("end-1c").split(".")[0])
        if lines > 2000:
            self.log.delete("1.0", f"{lines - 2000}.0")
        self.log.see("end")
        self.log.configure(state="disabled")

    # actions
    def update_now(self, again=False):
        if self.running:
            return
        if self.shared and not self.addon_dir:
            self.choose_folder()
            return
        self.running = True
        self.b_now.configure(text="Updating…", state="disabled")
        self.write("Update started", "step")
        addon_dir = self.addon_dir if self.shared else read_config().get("addon_dir")

        def work():
            if not self.installing:
                check_updates(self.q, addon_dir)
            if self.shared:
                try:
                    run_shared(self.q, addon_dir)
                except Exception as exc:
                    self.q.put(("log", f"Shared refresh failed: {exc}"))
                    self.q.put(("done", False))
                if not _is_addon_dir(addon_dir):
                    return
            else:
                run_steps(self.q, again)
            stamp, _ = market_status(addon_dir)
            if (not stamp or time.time() - stamp > 21600) and (self.shared or read_config().get("cloud")):
                self.q.put(("log", cloud_status()))
        threading.Thread(target=work, daemon=True).start()

    def update_app(self):
        if not self.app_url:
            return
        self.write("Downloading the new app… it restarts by itself.", "step")
        self.b_app.configure(state="disabled", text="Updating…")

        def go():
            try:
                updater.apply_app_update(self.app_url)
                self.root.after(0, self.root.destroy)
            except Exception as e:
                self.q.put(("log", f"App update failed: {e}"))
        threading.Thread(target=go, daemon=True).start()

    def choose_folder(self):
        if self.running:
            return
        p = filedialog.askdirectory(title="Choose World of Warcraft or its _forever_ folder")
        if not p:
            return
        target = install_target(p)
        if not target:
            self.write("Could not find WoW Forever there. Select the folder containing _forever_.", "bad")
            return
        self.addon_dir = target
        self.installing = not _is_addon_dir(target)
        self.write("Install to " + target if self.installing else "Using " + target, "good")
        self.refresh_cards()
        if self.installing:
            self.b_now.configure(text="Install GoldOracle")
        else:
            save_addon_dir(target)
            self.update_now()

    def open_settings(self):
        common.ensure_data_dir()
        if not os.path.exists(common.CONFIG):
            self.write("No config.ini yet: press Update now once and it is created.", "bad")
            return
        os.startfile(common.CONFIG) if hasattr(os, "startfile") else None

    def open_data(self):
        path = common.ensure_data_dir()
        if hasattr(os, "startfile"):
            os.startfile(path)
        else:
            subprocess.Popen(["xdg-open", path])

    def toggle_startup(self):
        try:
            set_startup(self.startup.get())
            self.write("Starts with Windows (minimised)." if self.startup.get() else "No longer starts with Windows.", "good")
        except OSError as e:
            self.write(f"Could not change the startup setting: {e}", "bad")

    # state
    def refresh_cards(self):
        cfg = {"addon_dir": self.addon_dir, "cloud": True} if self.shared or self.demo else read_config()
        gen, items = market_status(cfg["addon_dir"]) if not self.demo else (time.time() - 12 * 60, 221)
        self.v_market.configure(text=f"{items} items" if gen else "none yet")
        stale = gen and time.time() - gen > 6 * 3600
        self.s_market.configure(text=(("Stale " if stale else "Scan ") + ago(gen)) if gen else "press Update now",
                                fg=BAD if stale else TEXT)
        if self.shared:
            self.v_mode.configure(text="Shared")
            self.s_mode.configure(text="ready-made, no keys needed" if self.addon_dir else "pick your WoW folder")
        else:
            self.v_mode.configure(text="GitHub" if (cfg["cloud"] or self.demo) else "Blizzard")
            self.s_mode.configure(text="hourly, even with the PC off" if (cfg["cloud"] or self.demo) else "while this window is open")
        if self.last_run:
            self.v_last.configure(text=time.strftime("%H:%M", time.localtime(self.last_run)),
                                  fg=GOOD if self.last_ok else BAD)
            self.s_last.configure(text="all steps worked" if self.last_ok else "a step failed: see the log")
        else:
            self.v_last.configure(text="-", fg=TEXT)
            self.s_last.configure(text="not yet this session")

    def _tick(self):
        left = self.next_run - time.time()
        if self.running:
            self.v_next.configure(text="now")
            self.s_next.configure(text="updating…")
            self.status.configure(text="Updating")
            self.dot.configure(fg=GOLD)
        elif self.installing:
            self.v_next.configure(text="Setup")
            self.s_next.configure(text="EU Horde / Forever")
            self.status.configure(text="Ready to install" if self.addon_dir else "Choose WoW folder")
            self.dot.configure(fg=GOLD)
        else:
            m = max(0, int(left // 60))
            self.v_next.configure(text=f"in {m} min" if m >= 1 else "in <1 min")
            self.s_next.configure(text=f"every {INTERVAL_MIN} minutes")
            failed = self.last_run and not self.last_ok
            self.status.configure(text="Refresh failed" if failed else "Running")
            self.dot.configure(fg=BAD if failed else GOOD)
            if left <= 0 and not self.demo:
                self.update_now()
        self.root.after(1000, self._tick)

    def _drain(self):
        try:
            while True:
                kind, val = self.q.get_nowait()
                if kind == "log":
                    if val.strip():
                        self.write(val.rstrip())
                elif kind == "step":
                    self.write(val, "step")
                elif kind == "addon":
                    self.restart = True
                    self.write(f"GoldOracle addon updated to v{val}. Restart WoW to load all files.", "good")
                elif kind == "app":
                    if not self.app_url:
                        self.app_url = val
                        self.b_app.pack(side="left", padx=(8, 0))
                        self.write("A new version of this app is out: click 'Update app'.", "good")
                elif kind == "done":
                    self.running = False
                    self.last_ok, self.last_run = val, time.time()
                    self.next_run = time.time() + INTERVAL_MIN * 60
                    if val:
                        self.installing = False
                    self.b_now.configure(text="Retry installation" if self.installing else "Update now", state="normal")
                    message = "Start or restart WoW, then type /go." if self.restart else "Update finished. In game: /reload"
                    self.restart = False
                    self.write(message if val else "Update finished with problems (see above).",
                               "good" if val else "bad")
                    self.refresh_cards()
        except queue.Empty:
            pass
        if not self.running and int(time.time()) % 60 == 0:
            self.refresh_cards()
        self.root.after(200, self._drain)

    def _demo(self):
        """Sample state for the build's preview screenshot (no network, nothing written)."""
        self.last_ok, self.last_run = True, time.time() - 4 * 60
        self.next_run = time.time() + 56 * 60
        for line, tag in [("Update started", "step"), ("News", "step"),
                          ("Wowhead: 15 WoW: Forever article(s)", None), ("23 matching post(s), 0 new. NewsData.lua now holds 24.", None),
                          ("Past prices", "step"), ("past prices: already downloaded", None),
                          ("PastPrices.lua written with 57 items.", None), ("Auction data", "step"),
                          ("cloud: 1 new hourly snapshot(s) from GitHub (newest from 16 Dec 21:08)", None),
                          ("MarketData.lua written with 221 items. In game: /reload or log in.", None),
                          ("Update finished. In game: /reload", "good")]:
            self.write(line, tag)
        self.refresh_cards()


def main():
    root = tk.Tk()
    try:
        icon = os.path.join(common.BUNDLE, "companion.ico")
        if os.path.exists(icon):
            root.iconbitmap(icon)
    except tk.TclError:
        pass
    if "--test-setup" in sys.argv:
        # Windows build smoke test. Never start the refresh worker or read user settings.
        root.withdraw()
        window = App(root, test_setup=True)
        assert window.installing and window.b_now.cget("text") == "Choose WoW folder"
        _, files = updater.addon_files(updater.bundled_addon())
        assert "Core.lua" in files and not updater.KEEP.intersection(files)
        root.update_idletasks()
        root.destroy()
        return
    App(root, demo="--demo" in sys.argv)
    if "--minimized" in sys.argv:
        root.iconify()
    root.mainloop()


if __name__ == "__main__":
    main()
