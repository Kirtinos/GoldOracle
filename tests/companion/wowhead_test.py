"""Wowhead RSS: Forever articles only, blue-tracker copies skipped, first working feed used."""
import os
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import common  # noqa: E402
import fetch_news as fn  # noqa: E402

RSS = """<?xml version="1.0"?><rss version="2.0"><channel><title>Wowhead News</title>
<item><title>Black Lotus Drop Rate Reduced in WoW Forever Hotfixes</title>
<link>https://www.wowhead.com/forever/news/black-lotus-drop-rate-reduced-380001</link>
<description>&lt;p&gt;Black Lotus now drops less often from herb nodes in Silithus.&lt;/p&gt;</description>
<pubDate>Tue, 15 Dec 2026 18:00:00 +0000</pubDate><guid>380001</guid><category>Forever</category></item>
<item><title>Midnight Season 2 Tier Sets Revealed</title>
<link>https://www.wowhead.com/news/midnight-tier-sets-380002</link>
<description>Retail stuff</description><pubDate>Tue, 15 Dec 2026 17:00:00 +0000</pubDate><guid>380002</guid></item>
<item><title>WoW: Forever Hotfixes - December 14, 2026</title>
<link>https://www.wowhead.com/forever/blue-tracker/topic/eu/123</link>
<description>copy of a Blizzard post</description><pubDate>Mon, 14 Dec 2026 20:00:00 +0000</pubDate><guid>bt123</guid></item>
</channel></rss>"""

asked = []
def get(url):
    asked.append(url)
    if url.endswith("/forever"):
        raise OSError("404")
    return RSS

posts = fn.fetch_wowhead(get=get)
assert len(asked) == 2, asked                      # first address failed, second worked
assert len(posts) == 1, [p["title"] for p in posts]
p = posts[0]
assert p["source"] == "wowhead" and p["title"].startswith("Wowhead: Black Lotus")
assert "drops less often" in p["text"] and "<p>" not in p["text"]
assert p["date"] == 1797357600, p["date"]

tmp = tempfile.mkdtemp()
common.DATA_DIR = os.path.join(tmp, "data")
fn.write_news(tmp, posts)
lua = open(os.path.join(tmp, "NewsData.lua"), encoding="utf-8").read()
assert 'source = [[' in lua and "wowhead" in lua
print("wowhead test: ok")
