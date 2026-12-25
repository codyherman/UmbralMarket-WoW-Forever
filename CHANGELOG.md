# Changelog

All notable changes to **UmbralMarket** are documented here.

## [1.1.1] - 2026-12-24
### Added
- **Price Sources priority list** in **Settings**: drag to reorder and toggle **Live UmbralScan**, **Umbral Market**, **TSM**, and **Auctionator**, with live status tags (`Live` / `Loaded` / `Not installed`). Tooltips, Crafts, Craft Queue, Raid Guide, Auction House, and Favorites all follow your chosen order.
- **Shift-hover stack prices on tooltips:** holding Shift while hovering a stack in your bags (BetterBags and default bags) shows `(xN)` in the tooltip header and multiplies all gold prices by the stack size, updating live as Shift is pressed or released.
### Changed
- **Crafts detail card layout polish:** an aligned 3-row grid with a height-matched profit pill, a unified action bar (`Queue`, `Quick Add`, `Craft`, `N craftable`, and the compact chart icon button on the same baseline), and a bronze divider above the KPI strip.
- **Full character names in the Toons dropdown:** shows full first and last RP character names, with a wider dropdown button and menu to prevent clipping.
### Fixed
- **AH chart volume bar spacing:** translucent stock volume bars now clamp against adjacent bars so bars near **Now** never overlap.

## [1.1.0] - 2026-12-24
### Added
- **Player Gold Dashboard** as the new front page: track your gold over time in **Clean**, **Exact**, and **Bars** display modes, drag to zoom into a time range, seed history from TradeSkillMaster, and see your current gold in the window header.
- **Customizable Item Tooltips & Settings tab:** market info on item tooltips (including vendor buy price and `% vs 7d` against the 7-day average), with toggleable `%` badges and hover explanations. In **Settings**, drag tooltip lines to reorder them and watch a live preview of the real WoW tooltip update as you go.
- **Live in-game Auction House scanner** (`UmbralScan`) that records current Auction House prices and listed quantities from inside the game.
- **Craft Queue:** queue recipes to craft, with a docked full-height, collapsible Auction House Shopping List (choose a list from the **Lists** dropdown, and click a reagent to search the Auction House with its quantity filled in), a docked Profession Queue panel, and an automatic Vendor Buy prompt for queued reagents that vendors sell.
- **Inline profit overlays** inside Blizzard's Profession and Profession Trainer windows.
- **Custom named Shopping Lists** in **Favorites** with one-click **Send to AH**.
- **Translucent AH stock volume bars** along the bottom of the price history chart, showing how much of the item was listed on the Auction House, across all timeframes (`24h`, `3d`, `7d`, `30d`, `1y`).
### Changed
- **Taller Auction House detail chart**, with the `Dec 22` / `Now` axis label overlap and the cut-off `30D RANGE` label fixed.
- **Redesigned Crafts detail card:** a compact profit box in the top-right corner with a toggleable `%` margin, a compact mini graph icon button that opens the item's price chart, and a `Queue` / `Quick Add` / `Craft` action bar.
- **Crafts table:** columns can be moved and resized, and a **Filters** dropdown groups the sort and filter options (Sort by profit, Profitable only, Vendor net, Hide < 1 sold/day).
- **Raid Guide:** live Auction House pricing, plus one-click **Queue** and **+ AH** buttons.
- **Hourly history:** the updater and the private hourly feed now also record listed quantities (`id:price:listed`) so volume bars fill in over time; older `id:price` history is still read.

## [1.0.9] - 2026-12-23
### Fixed
- **Chart Y-axis labels:** The gold `7d ...` label no longer overlaps the high or low price labels when the 7-day average line sits near the top or bottom of the chart. It is nudged clear (at least 14px apart) and stays inside the axis label area; on very short charts it is hidden instead.
- **Chart footer overlap:** The chart footer text is shortened (e.g. `24h hourly (3 pts, building up) - hover for details`) and its right edge is anchored 12px before the date range label, so the two never overlap, even on narrow windows.
- **Favorites counter:** The Favorites header now counts merged `Market + Craft` favorites separately and lists only non-zero parts (e.g. `2 favorites (2 market & craft)` or `4 favorites (1 market, 1 craft, 2 market & craft)`), instead of showing `0 crafts` for merged items.

## [1.0.8] - 2026-12-23
### Fixed
- **Recipe hover stutter:** Cached profession, skill-line, and multi-character known-recipe lookups in **Cooldowns & Crafts**, eliminating mouseover hitching when moving across recipe rows (~530 ms down to ~0.2 ms per hover).
### Changed
- **Chart timeframes:** Rebuilt price history charts so each timeframe plots its own timeline buckets and tick marks:
  - **24h:** Hourly increments
  - **3d:** 6-hour increments (4 per day)
  - **7d / 30d:** Daily increments across the full window
- **Hourly snapshot tracking:** Both the in-game addon and `update_umbral_data.ps1` now record hourly snapshots so 24h and 3d charts fill in with hourly data automatically (falling back to daily points on the timeline until hourly history builds up).

## [1.0.7] - 2026-12-23
### Added
- **Toggleable Toons dropdown** in **Cooldowns & Crafts** to view known recipes and cooldowns across selected characters, with class-colored checkboxes, `All Toons` / `This Toon` quick actions, tooltip `Known by:` lines, multi-character cooldown timers, and muted `[AltName]` tags for alt-only recipes.
- **Addon version** displayed in the bottom-left window footer alongside the Umbral Market attribution.
### Fixed
- **Duplicate Favorites:** Deduplicated items in the **Favorites** tab that appear in both Market Grid and Cooldowns & Crafts so each starred item renders once with combined market and craft details.

## [1.0.6] - 2026-12-23
### Added
- **Remaining cooldown timers** shown next to cooldown duration in Cooldowns & Crafts (e.g., `48h 1d 19h left` or `Ready`), refreshing automatically.
- **Dedicated Gathering row** separating Mining, Fishing, Herbalism, and Skinning from crafting professions.
### Fixed
- **Known-recipe accuracy:** Gated all known-recipe detection by the character's owned professions (including secondary professions) and purged stale cross-profession entries; scoped Known / Not Known counts to active filters.

## [1.0.5] - 2026-12-22
### Added
- Initial public GitHub and CurseForge release of **UmbralMarket** for WoW Forever (Interface `16001`), featuring Market Grid, Bubble Chart, Cooldowns & Crafts, Raid Guide, Favorites, Classic gold beveled window styling, and the optional Windows PowerShell hourly price updater (`update_umbral_data.ps1`).
