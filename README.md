# UmbralMarket for WoW Forever

**UmbralMarket** is an in-game Auction House market tracker addon for **WoW Forever** (US Roleplay PvP - Alliance), plus a small Windows PowerShell script that refreshes its market data every hour.

Market data comes from [Umbral Market](https://umbralmarket.com/forever) and is written to `UmbralMarket\Data\UmbralData.lua` by the updater script. Open the addon in game with `/um` (or `/umbral`), or click its minimap button.

## Features (v1.0.1)

### Market Grid
- Highlight tiles for Biggest Market, Best Cooldown, Cheap Today, Goin' Up, and Selling Out.
- Filter buttons (All Markets, Cheap Today, Goin' Up, Top Earners, Selling Out), category buttons, and a search box.
- A sortable table with resizable columns: #, Item, Price Now, vs Week Mark, 7-Day Trend (sparkline), Gold / Day, Sold / Day, Sale %, and Stock / Flag.
- **Customizable columns:** drag any column header left or right to move it (a gold line shows where it will land; a normal click still sorts). Use the **Columns** button on the filter bar, or right-click any column header, to show or hide columns and move them with the < > buttons. **Item** can be moved but is always shown. **Reset Default** puts the columns back. Your column order and choices are saved between sessions.
- Clicking a top summary card jumps straight to that item: it clears the category, search, and Favorites-only filters, switches to the matching view, selects the item, scrolls to its row, and shows it in the detail pane. The Best Cooldown card opens the Cooldowns & Crafts tab at that recipe.
- The detail pane under the table shows a clean 2 x 3 stat grid: Price Now (with % vs the 7-day average), 7-Day Avg, Sold / Day, Gold / Day, AH Stock, and the low-high range for the selected chart period.
- **Hover any column header** for a short tooltip explaining what that column means.
- Click a row to open its price history chart in the detail pane below (24h / 3d / 7d / 30d / 1y). Click it again to deselect.

### Favorites
- Click the **star** on any row, or the star next to the item name in the detail pane, to pin or unpin an item.
- The **Favorites (n)** button on the filter bar shows only your pinned items. It still respects search, category, and sorting.
- Favorites are saved between sessions.

### Cooldowns & Crafts
- Its own tab, split into **Cooldowns** and **Crafts (repeatable)** sections and grouped by **profession**.
- Profession buttons (only professions that have recipes) plus Cooldowns / Crafts filters and search.
- Columns: Profession, Cooldown (Daily, 48h, ...), Mats (AH), Sell Price, Profit after the 5% AH cut, Margin, Profit / Day, and Sold / Day. Hover a column header for an explanation.
- The detail pane lists each recipe's reagents with their Auction House prices. Hover a reagent icon for its item tooltip, and Shift-click to link it in chat.
- The Best Cooldown tile on the Market Grid and `/um cd` open this tab.

### Colors
- Price movement uses stock-ticker colors: **up / positive change = green**, **down / negative change = red**. This applies to % changes, badges, sparklines, charts, trend tags, highlight tiles, and the Bubble Chart.

### Bubble Chart
- A scatter chart of % vs the 7-day week mark (X) against Gold / Day (Y). Bubble size is Sold / Day. Click a bubble to inspect it in the Market Grid.

### Raid Guide
- Raid consumable calculator with the cheapest alternative picked automatically, plus 10/20/40-man raid split totals.

### Look and commands
- BetterBags-style Classic gold frame. The window can be resized and moved, and columns can be resized.
- Commands: `/um` (toggle), `/um cheap | dear | low | cd | crafts | favorites | bubble | raid | reset`, `/um reset` resets the layout.

## Contents

| File | Purpose |
| --- | --- |
| `UmbralMarket/` | The addon folder (`.toc` + Lua files). `Data/UmbralData.lua` is created by the updater on its first run. |
| `update_umbral_data.ps1` | Hourly data updater with a built-in GitHub auto-updater. |
| `version.txt` | Current release version, used by the auto-updater. |

## Quick setup

1. Copy the `UmbralMarket` folder into your WoW Forever AddOns folder:
   `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket`
2. Put `update_umbral_data.ps1` and `version.txt` together in a folder of your choice (for example `C:\Users\<you>\UmbralMarketUpdater\`).
3. Run it once to download the first market data:
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\<you>\UmbralMarketUpdater\update_umbral_data.ps1" -Force
   ```
4. Schedule it hourly with Task Scheduler (runs hidden):
   ```powershell
   schtasks /Create /TN "UmbralMarketUpdater" /SC HOURLY /F /TR "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"C:\Users\<you>\UmbralMarketUpdater\update_umbral_data.ps1\""
   ```
5. In game, enable **UmbralMarket** in the AddOns list and `/reload` after each data refresh to see new prices.

If your addon lives somewhere other than the default path, pass `-AddonDir "<path to AddOns\UmbralMarket>"`.

## Auto-updates

Each time `update_umbral_data.ps1` runs, it first checks this repository for a newer release:

1. It downloads `version.txt` from the `main` branch and compares it with the installed `version.txt`.
2. If the versions differ, it downloads the latest `main` branch zip from GitHub.
3. It checks that the download is a real zip, extracts it, and copies the new `UmbralMarket` addon files into your AddOns folder.
4. It replaces the installed `update_umbral_data.ps1` with the new version and writes the new version number to `version.txt`.

`Data\UmbralData.lua` (your live market data) and your SavedVariables are **never** overwritten or deleted by an update.

If GitHub is unreachable or returns something unexpected, the update is skipped with a warning and the hourly market data refresh still runs. To turn auto-updates off, add `-SkipSelfUpdate`.

## Releasing a new version

Update the addon files, bump `version.txt` (for example `1.0.2`) and the `## Version:` line in `UmbralMarket.toc`, then push to `main`. Installed copies pick up the change on their next hourly run.

Data by Umbral Market (https://umbralmarket.com/forever).
