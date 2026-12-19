# GoldOracle (WoW: Forever)

A personal gold-making addon. It reads Blizzard hotfix notes, spots silent changes
in game and estimates whether item prices will rise or fall over the next ~7 days.

## Install
1. Copy the `GoldOracle` folder to
   `World of Warcraft\_forever_\Interface\AddOns\`
2. Start the game (a new addon needs a full restart, not just /reload).
3. Type `/go` to open Today or `/go help` for the command list.

## GoldOracle 0.30
**Today** brings together trading opportunities, open purchases and alerts.
Select an item for details or Shift-click to open Market. Use `/go invest`
to check how long you have held items and what price covers the auction cut.
Purchases are matched to sales oldest first for each character. Transfers and
consumption can leave open purchases. Check your bags before listing.
Older pooled records stay separate. Cash flow includes unmatched transactions.

Use **A-** and **A+** to adjust window scale. Settings includes text size,
fonts and themes. Optional key bindings open Today and move between tabs.
The window remembers its position. Escape closes it. Farming and Planning
have been removed. News still uses zone and item associations in Items.lua.

## Getting the hotfix news in
Addons can't use the internet, so there are two ways:

**A. Paste (no setup):** open the hotfix post on the Blizzard forum, copy the text,
type `/go paste`, click the box, press Ctrl+V, then click **Analyze**.

**B. Automatic:** `run_companion.bat` (see "Market data setup") fetches the news every
hour along with the auction data. New posts load when you `/reload` or log in.
The script reads Blizzard's public "Blizzard Tracker" feed of staff posts and keeps
threads whose titles mention Forever and a hotfix or patch. If Blizzard changes the
forum layout, use `--file saved_notes.txt` instead.

## How the forecast works
Every hotfix line that names an item (or "flasks", "elixirs", "potions") becomes a signal:

| Change in the notes | Expected price effect |
|---|---|
| Recipe needs fewer reagents | Reagents fall (less demand). Product falls (cheaper to make) |
| Vendor sell price cut | Falls, but only if the auction price is near the vendor price |
| Vendor now sells it | Falls (supply ceiling) |
| Drops more often / crate now contains it | Falls (more supply) |
| Removed / no longer drops | Rises (less supply) |
| Consumable lasts longer | Falls (fewer used per raid) |
| Item "remains" / "unchanged" | Ignored for that note |

On top of that it uses:
- **Changes it sees in game.** Each time you open a profession window it compares recipe
  reagent counts with last time. At login it compares vendor prices. This catches changes
  Blizzard left out of the notes, like the December 7 vendor price cut.
- **Related items.** For example, an Arcane Crystal change also moves Arcanite Bar.
- **Your price history** from `/go scan`, comparing the last day with the three days before.
- **The raid week.** Consumables get a small boost as reset nears.
- **The Black Market ceiling.** Black Lotus and Arcane Crystal never forecast above 50g
  (45g with `/go bartering on`).

A signal's weight halves every 10 days. Use `/go explain <item>` to see the reasons.

## For friends: no keys, no setup

Your GitHub workflow builds the addon's data files whenever Blizzard has new auction data (it checks
twice an hour) and publishes them on the
repository's **data** release. A friend's companion just downloads them. This needs the
repository to be public, and works for players on the same auction house as you.

### One download for Windows

1. Download **GoldOracleCompanion.exe** from the GoldOracle Companion release.
   Keep it outside the AddOns folder, for example on the Desktop.
2. Run it and click **Install GoldOracle**. If prompted, choose your World of
   Warcraft folder. The app installs the bundled addon with its first download
   of prices, news and history. No Python, API keys or config editing required.
3. Start or restart WoW Forever and type `/go`.

An internet connection is required. The shared feed is for the same EU Horde
auction house. Keep the companion open for 30-minute checks. Use `/reload`
after price updates. Restart WoW when the addon file list changes.
**Start with Windows** is optional. The companion remembers the chosen folder.

## CurseForge

The CurseForge package is the addon only. `.pkgmeta` leaves out `tools/`, `tests/` and `.github/`, because CurseForge doesn't accept runnable files like `.bat` or `.exe` in addons. The companion stays a download from this repository's Releases.

Keep the companion **outside** the addon folder: the CurseForge app replaces `AddOns\GoldOracle` on every update. The exe finds the addon folder by itself.

Releasing:
1. Create the project on CurseForge (World of Warcraft → Addon). Set its **Source** link to this repository.
2. Create a CurseForge API token, and add it to this repository as the secret `CF_API_KEY`.
3. Put the project ID in both `.toc` files: `## X-Curse-Project-ID: 123456`.
4. Push a version tag, for example `git tag v0.19.2 && git push origin v0.19.2`. The **CurseForge release** workflow builds the package and uploads it.

An update from the CurseForge app also replaces `MarketData.lua`, `NewsData.lua` and `PastPrices.lua` with empty ones. The companion writes them again on its next update, usually within the hour; then `/reload`.

## Companion app (v0.19.2)

`GoldOracleCompanion.exe` does the same as `run_companion.bat`, in a window instead of a console:

- **Cards:** market data (items, and how old the file is), next update, last update (worked or not) and where prices come from (GitHub or Blizzard).
- **Buttons:** Update now, Settings (opens `config.ini`), Data folder, and Past prices again.
- **Start with Windows:** a tick box; it then starts minimised.
- **Log:** the same lines the console showed.

Get it from the repository's **Releases → GoldOracle Companion**, and put it in the addon's `tools` folder, next to `fetch_auctions.py`. GitHub builds it from `tools/companion_app.py`. It isn't signed, so Windows may say "Windows protected your PC" the first time: click **More info → Run anyway**. `run_companion.bat` still works if you'd rather not use the exe.

## Market data setup (Windows, about 10 minutes, once)
This lets the addon use Blizzard's hourly auction data for the Horde house and
Blackwater instead of only your own scans. It's needed for sell-through numbers.

**1. Get a free Battle.net API client**
1. Go to https://develop.battle.net and log in with your Battle.net account.
2. Open **API Access** and click **Create Client**. If it asks, turn on an authenticator.
3. Client name: `GoldOracle`. Redirect URL: `http://localhost`.
   Intended use: "Personal addon helper that reads auction house data."
4. Save. Copy the **Client ID** and the **Client Secret**.
   Treat the secret like a password: it only goes into the config file on your PC.

**2. Install Python**
Download Python 3 from https://www.python.org/downloads/. In the installer, tick
**"Add python.exe to PATH"**.

**3. Fill in the config**
1. Double-click `check_setup.bat` in `GoldOracle\tools`. The first time, it creates your
   settings file at `%LOCALAPPDATA%\GoldOracle\config.ini` and opens it in Notepad.
   It lives outside the addon folder, so updates never delete it.
2. Paste the Client ID and Secret, and check that `addon_dir` points to your GoldOracle
   folder. Region `eu` and faction `Horde` are already set. Save and close.

**4. Test it**
Double-click `check_setup.bat`. It should list the Forever auction houses, including a
Horde house and Blackwater.
- If it lists several Horde houses, put the ID of yours in `faction_house_id` in
  `config.ini`.
- If you get an error, the API paths may have changed. These endpoints are
  community-mapped, not officially documented. Send me what it prints.

**5. Run it**
Double-click `run_companion.bat` and leave the window open (minimized is fine). Every
hour it fetches hotfix news and auction data. In game, data loads when you log in or
type `/reload`.

- Sales history builds up over time. Sales per day appear after about 6 hours of data
  and become reliable after a few days.
- If Windows says "Permission denied" when writing to the AddOns folder, right-click
  `run_companion.bat` and choose "Run as administrator".
- Settings, market history and backups are all kept in `%LOCALAPPDATA%\GoldOracle`.
  `open_data_folder.bat` opens it.

## What has changed since launch (v0.11)
GoldOracle ships with a summary of Blizzard's changes to WoW: Forever from launch
(Nov 4) to Dec 11. Examples:
- The 1-copper auction deposit
- Quest gold from level 48
- The end of the vendor shuffle
- Halved dungeon resets
- Harder-hitting enemies
- The silent vendor price cut
- The raid opening
- The Dec 11 flask, elixir and supply crate changes

On first login these become dated price signals. Older ones count for less as they
age. Each item's forecast panel shows the changes that touched it.
- `/go history` lists the timeline and the announced roadmap (Hardcore in winter,
  the spring and summer updates).
- `/go history Gromsblood` lists the changes for one item.
- New hotfixes keep coming in through the companion or `/go paste` as before.

## Look and feel (v0.18)
- **Rounded, soft windows** with dark cards on a coloured background and a soft shadow
  in the bottom-right corner.
- **Settings** (header button):
  - **Theme:** Astral (violet and gold skyline, default), Gold (amber to burnt orange), Horde (Horde red), Arcane (deep purple) or
    Frost (deep blue) and Noir (near-black with gold, v0.19). Click a preview card; it switches straight away, no `/reload`.
  - **Text size** (11-20), **window size** and **body font** (clean Arial or classic
    Friz). These also apply at once; a new text size spaces the list rows after `/reload`.
  - Optional modules with on/off switches.
  - Also `/go set fontsize 15`, `/go set scale 110`, `/go set theme frost`.
- **Lists** (Forecast, Operations, Ledger, Tools): item icons with a quality-coloured ring,
  scroll with the mouse wheel, and click a column header to sort.
  - Hover a row for the item tooltip.
  - Shift-click a row to link the item in chat.
  - Right-click a row for options: price chart, explain, watch, price alerts, find on the
    auction house, cancel an undercut auction.
  - Double-click a deal in Operations to find it.
- **Forecast tab:** filter pills with counts (All, Buy, Sell, Rising, Falling, Watched,
  New posts), a details card with one row per reason and a small chart (click it for the
  big one). Drag the handle between the list and the details to resize them.
- **Event calendar:** upcoming events as cards with a countdown. Right-click one to
  remove it.

## Updating the addon (your history is kept)
To update, close WoW, delete the old `GoldOracle` folder in AddOns, unzip the new one
and start WoW. Nothing is lost, because none of your history lives in the addon folder:

**From v0.16.2 on, unzip over the old folder and `/reload` is enough.** WoW only loads
files that existed when the game started, so updates no longer add files: v0.16.2 added
six spare files that later versions fill in. v0.16.2 itself is the last update that needs
a full restart. **v0.18 is the next one:** it adds images (rounded corners) and one file,
so restart WoW once after installing it. If a /reload ever isn't enough, GoldOracle says so
("Update not finished: restart WoW"); your data is always safe on disk. Until the restart
the windows just have square corners.

| What | Where it's kept |
|---|---|
| Prices, forecasts and grades, ledger, alerts, events, settings | WoW saves these in `WTF\Account\<account>\SavedVariables\GoldOracle.lua` |
| Companion settings (`config.ini`), market history, fetched news | `%LOCALAPPDATA%\GoldOracle` |
| Daily backups of the WoW file above (last 14 days) | `%LOCALAPPDATA%\GoldOracle\backups`: made by `run_companion.bat`, `import_past_prices.bat` or `backup_now.bat` (no Battle.net keys needed) |

- After an update, the addon prints what it kept, for example "Updated 0.8 -> 0.9.1.
  Your history is kept: ...". `/go data` shows the same any time.
- Newer versions never wipe saved data. If the saved format ever changes, the addon
  converts it.
- If you had a `config.ini` in the old `tools` folder, the companion moves it to the
  safe place automatically the next time it runs. Do that before deleting the old
  folder, or just copy `config.ini` somewhere first.
- `MarketData.lua` and `NewsData.lua` in the new folder start empty. They refill the
  moment you start `run_companion.bat`. Your price history inside WoW isn't affected.

**Backups:**
- WoW only saves addon data when you log out, `/reload` or disconnect. A game crash
  loses that session's changes, so `/reload` after a big trading session.
- WoW also keeps a `GoldOracle.lua.bak` next to the saved file.
- If the saved file is ever lost or damaged, close WoW and double-click
  `restore_backup.bat`. It lists the daily backups and puts back the one you pick. Your
  current file is kept as a copy first.

## Sell-through
With market data, every tracked item shows:
- how many sell per day on your faction house
- how many are listed
- how many days of stock that is
- the cheapest price on Blackwater compared with your house

Your own sell-through from the ledger is shown too. It appears in tooltips and the
forecast window, and feeds two other features:
- **Forecasts:** lots of stock and few sales pushes the forecast down, and stock that
  sells out pushes it up.

Sales are estimated by comparing hourly snapshots. A listing that disappears while
it still had hours left probably sold. Cancelled listings look the same, so items with
lots of undercutting read a little high.

## Ledger (v0.16)
`/go ledger` (or the Ledger tab) is a bank statement for all your characters.

**Tiles:** money in, money out and net for the chosen period (7 days, 30 days, all time),
and your net worth now: gold on all characters plus what their bags and banks are worth
at market value. **Click the net worth card** to show one character instead (every
character you've logged in with GoldOracle on); the chart follows. A character's own
history starts in v0.18; before that its gold is rebuilt from the ledger.

**Overview:** money in and money out by category, biggest first, with bars.
- In: Herbalism, Mining, Skinning, Cloth, Enchanting materials, Potions/flasks/elixirs,
  Elementals, Other auction sales, Raw gold (looted), Quest rewards, Vendoring,
  Incoming trade, Mail from players, Other income.
- Out: Repairs, Auction house purchases, Auction deposits, Vendor purchases, Outgoing
  trade, Mail sent and postage, Flight paths, Training, Other spending.

The game only says "your gold changed", so each change is put in a category from what you
were doing at that moment: at a vendor (selling, buying, repairing), at the mailbox (an
auction sale counts under what you sold, read from the sale mail), at the auction house
(buying, or a deposit right after posting), trading, at a flight master or trainer,
looting, or handing in a quest. Anything else goes under "Other". Recording starts with
v0.16; earlier changes weren't recorded.

**Transactions:** every change, newest first: when, which character, category, amount.

**Auction items:** what you sold through the auction house, per item: how many sold,
what you earned after the 5% cut, what they cost you (for items you bought to resell),
profit, and your sold rate (sold out of everything that left the auction house: sold,
expired or cancelled). Open the mailbox before taking mail with another addon, so each
mail is seen once.

**Net worth chart** along the bottom, recorded as you play (at most every 30 minutes):
zoom with the mouse wheel, drag to move, hover to read a value.

## How good are the forecasts?
Once a day the addon saves each forecast. Seven days later it compares it with the
real price, from your scans or the market data, and adjusts itself:
- Each rule (recipe changes, vendor prices, price momentum, raid week, stock vs sales
  and so on) has a weight.
- Rules that keep getting it right gain weight, up to 3. Rules that keep getting it
  wrong fade toward 0.

`/go accuracy` shows the hit rate and the average miss. It also compares that with
simply guessing "no change", so you can tell whether the forecasts are worth
following. Each item's tooltip shows its own track record. `/go weights reset` starts
the learning over.

## How the forecasts work (v0.9)
Each item's forecast blends several inputs. Every input has a weight that is tuned
as forecasts are graded.

| Input | What it adds |
|---|---|
| **Hotfix and patch notes** | Rules like "fewer reagents, the reagent falls" |
| **Changes spotted in game** | Recipe amounts and vendor prices |
| **Statistical model** (companion) | Trend plus a learned weekly pattern for every item with market history |
| **Other markets** | US PvP Horde moved and yours hasn't yet: expect part of that move |
| **Events** | Raid resets, new raids, launches, your own events |
| **Stock vs sales** | Lots of stock and few sales pushes the price down |
| **Black Market price cap** | Nothing is forecast above it |

**Statistical model:**
- **How it works** ? For each item and time frame, GoldOracle compares a trend,
  a partial return toward the recent median, and (for shorter forecasts) a weekly
  pattern against a steady price. It can use older daily market prices while it
  builds up four weeks of local scans. Missing prices never count as test results.
- **Backtest** ? Each replay uses only results already available on that date.
  A method must beat a steady price in two separate periods and win most comparisons.
  Otherwise the statistical forecast stays flat. News, events and supply can still
  move the final forecast. Confidence also uses your last 20 graded directions
  for that item and time frame.
- **Confidence** estimates whether the direction will be right (up, down or
  stable within 4%). Hover over a Forecast row or the chart's Confidence card.
  Few tests, old prices and low or unknown sales reduce the initial score.
  Starting in 0.30.1 the addon saves both the initial score and the one shown.
  It learns from graded calls across items in ten-point bands, separately for
  steady and moving prices and for each horizon. Sparse bands start with 20
  observations' worth of weight at their midpoint. Neighboring bands are
  smoothed to keep scores in order. Older grades still inform item records.
  `/go accuracy` compares average confidence shown with actual direction hits.
- **Weekly pattern:** rows show when the item is usually cheapest and priciest, in your
  local time. When the forecast uses an item's weekly pattern, the built-in raid-reset
  rule is skipped so it isn't counted twice.

**Time frames:** 1, 3 or 7 days. Use the buttons at the bottom right of the
Forecast tab, or `/go horizon 7`. Each time frame has its own track record in
`/go accuracy`.

**Ranges:** every forecast shows a range the price should land in about 70% of the
time. It comes from the model's backtested error, or from your own price history if
there's no model yet.

**BUY / SELL / HOLD:**
- **BUY:** +8% or more is expected, the bottom of the range is no worse than -2%, and
  reselling still clears 5% after the auction cut.
- **SELL:** -5% or worse is expected.
- **HOLD:** anything else.

When an item you watch or own changes to BUY or SELL, you get an alert at login.

**Event calendar:** the Events button on the Forecast tab, or `/go events`. Weekly raid
resets are built in, and you can switch them off there. Add your own events by type:

| Type | What it moves |
|---|---|
| Raid | Flasks, potions, elixirs, fire materials (+8%) |
| Fire raid | Fire materials and Greater Fire Protection Potions (+15%) |
| Launch | Herbs, ore, bars, cloth, leather (+10%) |
| Custom | Items you pick (+10%) |

Demand builds over the 7 days before an event and fades over the 3 days after.
Example: `/go event add 2027-01-15 launch Hardcore`.

**Other markets:** set by `lead_markets` in `config.ini` (default `us:pvp:horde`).
Each extra market adds one download an hour. Leave it empty to turn this off.

## Optional modules
These are off by default so the window stays uncluttered. Click **Modules** in the
header (or `/go modules`) and tick the ones you want, or use `/go module <name> on|off`.
Crafting, Cooldowns, Price alerts and Enchanting share a **Tools** tab, which only
appears when at least one of them is on.

| Module | What it does |
|---|---|
| **Crafting advisor** (`/go crafting`) | For every recipe your characters know: material cost, what the result sells for after the cut, profit now and next week (from the forecasts), how many you can make from what you own, and advice: craft and sell, craft and hold, craft only to order, or sell the materials. "Price-check materials" scans everything it needs. |
| **Cooldowns** (`/go cooldowns`) | Transmutes, Mooncloth, Cured Rugged Hide and Salt Shaker on every character, with time left and profit per use. You get a chat and on-screen alert when one comes ready, and a summary at login. |
| **Price alerts** (`/go alert Black Lotus < 11g`) | A sound plus a chat and on-screen alert when an item goes under (`<`) or over (`>`) your price. Checked on every scan and search, and on the market data at login. The same alert repeats at most every 30 minutes. `/go alert list` and `/go alert remove 2` manage them. |
| **Disenchant snipes** | Adds gear listed at least 15% below what it disenchants into to the Operations snipes, marked [DE]. |
| **Enchanting services** (`/go enchants`) | Enchants can't be listed on the auction house in Forever. For each enchant you know, it shows the material cost and a price with your fee (default 15%, at least 1g), plus a trade chat line ready to copy. |

**Notes:**
- Recipes are picked up when you open each profession window once on each character.
- Disenchant values follow the original game's disenchanting tables. Forever may have
  changed them, so treat them as estimates. They're only as good as your prices for
  dusts, essences and shards, so price-check those first.

## Operations
`/go operations` (or the Operations button) has five tabs:

| Tab | What it finds |
|---|---|
| **Snipes** | Materials and consumables listed 30%+ under their normal price, and anything (gear too) listed below what a vendor pays. Vendor snipes are guaranteed profit: buy it, then sell it to any vendor. |
| **Arbitrage** | Price gaps between the Horde house and Blackwater after the 5% and 15% cuts (25%+ by default), with how many are listed and sold per day. |
| **Undercuts** | Your auctions that someone has undercut, with a repost price. Cancel from here and repost. |
| **Resets** | Thin markets where buying the cheap listings and relisting at the normal price pays off within a few days. |
| **Sell bags** | What in your bags is worth selling: price, duration, auction house or vendor, and the best hours to post. |

**Normal price** is the median of 14 days of market data, falling back to your own
scans over 7 days. It's always capped at the Black Market vendor's price, so you never
buy Black Lotus or Arcane Crystal above 50g.

**How deals are found:**
- **Snipe pass** button or `/go snipe`: checks your watchlist and the
  100 busiest items in the market data, then stops.
- **Full scan:** checks the whole auction house, at most once per 15 minutes.
- **Your own searches:** anything you look up in the auction house is checked too.

**How buying works:** select a deal, click **Find on AH**, then click **Buy N for X**.
For stackable items, a second click confirms the final price. If the price moved, the
button changes to "Price moved: cancel".
- Every purchase and cancel is one click from you. The addon never buys, cancels or
  re-scans on its own, which keeps it within Blizzard's rules.
- It won't suggest buying more than about 3 days of sales of an item.
- It won't suggest spending more than your spend cap on one purchase.

**Settings:** `/go set snipe 30` (percent under normal), `/go set spend 200` (gold per
purchase), `/go set profit 1` (minimum gold profit), `/go set arb 25` (Blackwater
spread), `/go set pricing match` or `undercut`. Matching is the default, because on
Forever the newest listing at the same price reportedly sells first.

With the auction house open, item tooltips also show a "Sell:" line with the suggested
price.

### How the sniper judges a deal
- **Normal price:** the median of what the item actually *sold* for over 7 days, from
  the companion. If that isn't available yet, it falls back to listing history, then
  your own scans.
- **Real resale price:** it works out buying the cheap listings and relisting just
  under the next listing up (never above normal). Profit is after the 5% cut and a
  rough deposit.
- **Falling markets:** if the cheapest five listings are all well under normal, the
  deal is shown with a "falling market" warning and ranked lower. A falling forecast
  lowers the expected resale price too.
- **Typos:** a listing at 1/10 of normal or less is marked [TYPO] and always ranked
  first, with a loud alert (on by default).
- **Ranking:** by return on the gold you spend, weighted by how fast the item resells.
  Each row shows the profit, the return % and about how many days to resell.
- **Blackwater:** when you're at the Booty Bay, Gadgetzan or Everlook auction house,
  deals are judged by resale on your Horde house and marked [BW]. Prices seen there
  are kept separate from your Horde price history.

**Buy top deal (Page Up):** each press is one step: find the deal, then buy, then confirm.
- At first login GoldOracle binds Page Up if it's free.
- If Page Up is taken, it tells you what it's bound to. `/go bindkey` takes it anyway,
  or choose another key in Key Bindings > AddOns > GoldOracle. There's also a key for
  "Snipe pass".

**Sniper settings** (button in the Snipes tab, or `/go set ...`):

| Setting | Default | What it does |
|---|---|---|
| Smart snipe pass | off | Checks items that produced deals before first, and mostly skips items that never do (1 in 5 passes still checks them) |
| Learn from my results | off | Needs 3+ flips of an item. Stricter where your flips lost money, looser where they made over 30% |
| Sound on a new deal | off | Plays a sound when the top deal changes |
| Loud alert on typo listings | on | Raid-warning sound and on-screen message |

You can also set:
- the snipe % (default 30)
- the spend cap (default 200g)
- **max % of your gold per purchase** (off by default; the lower of this and the spend
  cap applies)
- the minimum profit (default 1g)

## Flip: buy at the cheap hour, sell at the dear one (v0.19)

Prices follow a daily rhythm. Farmers list in the morning and at night, so there are more listings and prices drop. Buyers log on in the evening, so things sell and prices climb. GoldOracle learns each item's day from the hourly snapshots, which the companion and the cloud collection already take. For each hour it looks at:

- the cheapest price, compared with that day's middle price;
- how many are listed;
- how many sold.

From that it picks a **best hour to buy**: the cheapest hour, with ties going to the hour with the most listings. It also picks a **best hour to sell**: the dearest hour among the hours when the item actually sells. Hours are shown in your own time.

The **Flip** tab (or `/go flip`):

- **Today's flips**: every item whose daily swing is worth trading after the 5% cut. Each one shows when to buy, what to pay, when to sell, what to ask, profit each, and gold per day. "How many" is about a quarter of what sells around the sell hour, kept within your spend cap.
- **My flips**: the flips you picked (*Add to my flips*). Each shows the next step (buy or sell), when its window opens, and what you bought, hold and earned so far, from the Ledger.
- **Results**: every flip sale in the last 30 days, with what you paid, what you got and your return.
- The chart shows the item's day: the price line, bars for sales (or listings), the buy and sell windows shaded, and the current hour marked.
- **Reminders**: a chat line and a soft sound when a buy or sell window opens for one of your flips. You can turn them off on the tab.
- **Find on AH** searches the item. Buying is still one click per purchase, by you.

The Forecast details also get an "hours" row, and `/go hours <item>` prints the cheapest and dearest hours in chat.

The companion needs about 4 days of hourly data, with most hours seen, before an item gets a day profile. It looks back up to 21 days. Without the companion, your own scans can teach it too, if you price-check at different hours over a few days.

## Market tab (the whole auction house)

Every item on your auction house, not just the ones you track. Search by name, sort by most
sold, price or amount listed, and pick an item to see:

- 30 days of its price, with how many were listed (hourly for the last 2 days, every 4 hours
  to 2 weeks, then daily, which keeps the data small)
- how many sold in the last 24 hours
- its day: the cheapest and dearest hours, in your time, with the hours it sells most

**Alt-click** any item (bags, bank, chat links, GoldOracle's lists) to show just that item.
Edit or clear the search box to search by name again.
"Track it" adds the item to your tracked list, for forecasts and alerts in the Forecast tab.
The first time you open the tab, GoldOracle loads the names of items the game hasn't shown you
yet in the background (the footer counts them down). History builds up from the day you
update: an item shows 30 days once the companion has seen it for 30 days.

## Item tooltips (v0.19.1)

Every item with a price gets three short lines:

- `Auction: 12g 34s`: the cheapest listing, from your newest scan or the companion's market data, whichever is newer.
- `Last 24h: 15 sold`: how many sold on your auction house in the last 24 hours. This needs the companion.
- `Latest: 5h`: how old that price is, in hours, or in days (`3d`) once it's two days or more.

Tracked items also get the `GoldOracle: BUY/SELL/HOLD` line. Hold Shift for the full forecast. `/go tooltip off` hides all of it.

## Commands
`/go`, `/go check`, `/go history`, `/go operations`, `/go snipe`, `/go set ...`, `/go ledger`, `/go flip`, `/go hours <item>`, `/go accuracy`, `/go weights reset`, `/go paste`, `/go scan`, `/go full`, `/go add <item>`, `/go remove <item>`,
`/go list`, `/go explain <item>`, `/go news`, `/go region us|eu`, `/go bartering on|off`,
`/go tooltip on|off`, `/go clear`

## Rules it follows
It only searches the auction house, and only when you press a button. It never posts,
buys or cancels, scans on its own, or works around Blizzard's search limits.

## Limits
- Forecasts come from fixed rules, not a trained model. Treat them as a starting point.
- Item IDs are the vanilla ones. Items new to Forever are learned from your scans.
- Tested against a simulated WoW API, not the live client. If something errors in game,
  turn on `/console scriptErrors 1` and send me the message.

## Price chart (v0.14, redesigned in v0.18)

Click an item on the Forecast tab and its chart opens in its own window (right-click the
item and choose "Price chart" to open it again; Escape closes it; drag the bottom-right
corner to resize it).

- **Cards:** price now and today's change, 30-day average, 30-day high and low, the
  forecast with its likely range, and how confident it is.
- **The chart:** price with a soft fill, the highest point, a "now" marker, the forecast as
  a dashed line inside a fan for the likely range, flags for hotfixes, blue posts and
  calendar events (hover for what it was, click to copy the link), your crafting cost as
  a dotted floor, and how many were listed (recorded from your scans from v0.18 on).
- **Switches:** 7d / 30d / 90d / All, and Events, Forecast, Volume, Crafting floor on or off.
- **Compare:** draws another item on top, scaled to start at the same price.
- **Watch** adds it to your Watched list. **Price alert** sets an alert (needs the Price
  alerts module; the button offers to turn it on).
- **Side panel:** what's moving it, what's coming up on the calendar for it, and your own
  trades of it.
- **Mouse:** wheel zooms around the cursor, drag moves, hover shows date, price, listed
  and the difference from now, right-click resets.

## Collecting prices while your PC is off (v0.17)

Normally the companion only records prices while your PC is on, so hours it's off are
missing. Instead, a job on your GitHub repository can collect them every hour, and your
PC downloads what it missed whenever the companion runs. Snapshots are kept 10 days.

It uses GitHub Actions: GitHub Free includes 2,000 minutes a month for private
repositories; this job uses roughly 750-1,500 (about one to two minutes an hour).

**Setup (once, about 10 minutes):**
1. **Battle.net API client.** On https://develop.battle.net sign in, open *API Access*
   and *Create Client*: any name, no redirect URL needed. Copy the **Client ID** and
   **Client Secret**.
2. **Put them on GitHub as secrets.** Your repository -> *Settings -> Secrets and
   variables -> Actions -> New repository secret*: name `BNET_CLIENT_ID` with the ID,
   then `BNET_CLIENT_SECRET` with the secret. Secrets can't be read back, not even by you.
3. **Test it.** Repository -> *Actions* -> *Collect auction prices* -> *Run workflow*.
   After a minute it should show a green tick and a `market-snapshot-...` file under
   *Artifacts*. From then on it runs every hour by itself. (If you're not EU Horde PvP,
   add repository *variables* `GO_REGION` and `GO_FACTION`.)
4. **A read-only token for your PC.** github.com -> your picture -> *Settings ->
   Developer settings -> Personal access tokens -> Fine-grained tokens -> Generate new
   token*: name "GoldOracle cloud", *Only select repositories* -> GoldOracle,
   *Permissions -> Actions: Read-only*. Copy it (starts with `github_pat_`).
5. **Tell the companion.** In `config.ini` (`open_data_folder.bat`):
   ```
   [cloud]
   enabled = on
   repo = Kirtinos/GoldOracle
   github_token = github_pat_...
   ```
6. Run `run_companion.bat` as usual. It prints "cloud: N new hourly snapshot(s) from
   GitHub" and writes MarketData.lua as before.

**Several auction houses with the same name.** A ruleset can have several "Horde Auction
House"s (and Blackwater houses), one per group of realms, and Blizzard's list doesn't say
which is yours. Until it knows, the job collects all of them (only the items GoldOracle
tracks, to stay small). Your PC's companion then compares each house's prices with your
own in-game scans and prints "your faction auction house is 115", and suggests adding it
as repository variable `GO_FACTION_HOUSE_ID` (*Settings -> Secrets and variables ->
Actions -> Variables*), so the job only fetches your house and uses fewer minutes. It
needs a few of your scans from around the same hour: open the auction house, press
*Price check*, log out (so WoW saves them), then run the companion. Blackwater works the
same way with a Price check at Blackwater.

With `[cloud]` on, the PC doesn't ask Blizzard itself (that would count sales twice), so
your PC's config.ini doesn't need the Battle.net keys. Treat the GitHub token like a
password; it can only read this repository's job results.

## Past prices (v0.15)

Blizzard only shows the auction house as it is right now, so your history normally starts
the day you first run the companion. To fill in the past, double-click
`tools\import_past_prices.bat` once (Python needed, **no Battle.net keys needed**). It
downloads about the last month of daily prices for your auction house in one download
from Umbral Market's free WoW: Forever price API and writes `PastPrices.lua` into the addon
folder. Then `/reload` in game. `run_companion.bat` also does this on its first run.

Your `config.ini` needs `addon_dir` set (the `[game]` section) for this.

- Older than two weeks, the addon keeps one price per day per item, so a month fits easily.
- It downloads only once. To download again: `import_past_prices.bat --again`.
  Set `history_import = off` in config.ini to stop the companion doing it.
- Set `ruleset` in config.ini if you don't play on PvP (normal, pvp, rp, rppvp).
- **Data by Umbral Market** (https://umbralmarket.com/forever). Their terms ask for this
  credit wherever the prices are shown: it's in the Settings window and on the chart.

## Wowhead news (v0.17.3)

Besides Blizzard's own posts, the news fetcher (`run_companion.bat`) reads WoW: Forever
articles from Wowhead's news feed: their headline and summary, which Wowhead publishes in
its RSS feed (full articles aren't downloaded). The same readers handle them: item changes,
dates for the calendar, raids, zones and professions linked to items.

- Wowhead's copies of Blizzard posts are skipped; those come from Blizzard directly.
- Wowhead often reports datamined or unconfirmed changes, so its signals count 70% as
  much as Blizzard's. Their reasons start with "Wowhead:" and link to the article.
- `[news] wowhead = off` in config.ini turns it off; `wowhead_feed` sets the feed address
  if the automatic choice ever stops working.

## Holidays from the in-game calendar (v0.17.2)

GoldOracle reads the game's own calendar at login (quietly, no window opens) and puts its
holidays on the event calendar with their real start and end. Holidays that move prices
push the forecast for their items: demand builds before the start, holds while the holiday
runs and eases off after it ends.

- **Darkmoon Faire:** leathers, bars and the beast drops used for ticket turn-ins.
- **Feast of Winter Veil:** Small Egg (Egg Nog and the cookies for Greatfather Winter).
- Other holidays are shown on the calendar and charts but don't move forecasts.

Like other events, they have their own weight in forecast grading, so it learns how much
they really matter.

## Announcements and blue posts (v0.13)

Besides hotfixes, GoldOracle reads Blizzard's announcements and other blue posts:

- **Dates go on the event calendar.** "Blackwing Lair opens on January 13" adds a raid
  event, and the forecast raises demand for raid consumables in the week before it.
  Maintenance and restart dates are ignored. These events say "from a blue post" in the
  calendar; remove a wrong one with `/go event remove <number>`.
- **Named things link to items.** A raid named in a post links to raid consumables,
  a zone to its local materials, a profession to its materials,
  Argent Dawn to its turn-ins. "Herb nodes in Felwood respawn faster" lowers the forecast
  for Felwood's herbs; "new alchemy recipes" raises herbs.
- **They count less than hotfixes** and have their own line in forecast grading
  ("Announcements and blue posts"), so their weight is learned from how prices really move.
  If a hotfix line names the item directly, the hotfix wins.
- Each such reason has a [source] link to the post, like hotfixes.

The companion now also fetches Forever posts about raids, phases, roadmaps, events and
professions, not only hotfixes.

## Crafting cost floor (v0.12.8)

When a crafted item sells for less than 85% of break-even including the auction
cut, the forecast allows a small rise for reduced restocking. It can still predict
a fall or a price well below cost. Your own recipes from
profession windows are used first; flasks, main potions, Arcanite and Mooncloth are built in
with Forever's current amounts.

## Keeping up with Blizzard (v0.12)
- **`/go check`:** tests every game function GoldOracle uses and reports which
  feature is affected if one is missing. It also compares your game client's
  interface number with the one GoldOracle is marked for, and shows how fresh the
  market data and hotfix news are. If something is wrong at login, you get a one-line
  warning pointing to it.
- **Data files**, separate from the code, so game changes are quick to apply:

  | File | What it holds |
  |---|---|
  | `Items.lua` | Known items, recipe links, Black Market price caps |
  | `History.lua` | Blizzard's changes since launch (`ns.HistoryVersion`). Adding entries and bumping the version loads them once on everyone's next login. |
  | `Disenchant.lua` | Disenchant tables |

- **Patch-day routine:**
  1. Run `/go check` and `check_setup.bat`.
  2. Update `## Interface:` in both `.toc` files and `ns.TOC_INTERFACE` in `Health.lua`.
  3. Add the patch's economy changes to `History.lua`.
  4. Run `tests/run_tests.sh`.

## For developers: tests
`tests/run_tests.sh` builds a tiny Lua 5.4 host, runs the whole addon against a
simulated WoW API (`tests/addon_test.lua`), and tests the companion's forecasting model
and export (`tests/companion/model_test.py`). It needs gcc, liblua5.4 and Python 3.

**Looking at the windows without the game:** `tests/render` runs the addon against fake
frames that really lay out (anchors, sizes, layers) and draws every window to a PNG:

```
cd tests && ./run_tests.sh            # builds tests/lua-host
cd render && mkdir -p out && OUT=out GOLDORACLE_DIR=../.. ../lua-host scenes.lua && python3 render.py out/*.json
```

Set `THEME=horde` (or arcane, frost) to switch the theme live before drawing. It needs
Pillow. The pictures are close to the game but not exact (fonts and textures differ).
