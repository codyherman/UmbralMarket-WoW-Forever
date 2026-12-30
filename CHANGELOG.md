# Changelog

All notable changes to **UmbralMarket** are documented here.

## [1.2.3] - 2026-12-30
### Added
- **Alt mats mailing:** when you open the bank on a different character that holds reagents your Craft Queue still needs, a prompt lists the item, quantity, and recipient, and one click moves those mats from the bank into your bags. At the mailbox a second prompt fills the outgoing mail with the attachments and recipient; you always click **Send** yourself, and nothing is ever sent automatically. Queued crafts remember which character queued them.
- **Alt inventory settings:** new **Include alts (count alts in inventory totals)** and **Prompt alts to mail mats for queued crafts** options in **Settings**. Turning off **Include alts** counts only this character's own bags, bank, mail, and auctions in item tooltips.
- **`/tradewind assignqueue`:** assigns queued crafts saved before owners were recorded to the current character.
### Fixed
- **Slowdown while playing:** known-recipe scans do less repeated work and are coalesced on spell and skill changes, the default auction house lookup is cached briefly, the Gold Dashboard no longer fully reloads on every money, mail, or Auction House event when it is not visible, and Craft Queue updates skip recipe lookups when the queue is empty or the entry already names its spell.
- **Live craftable counts:** the craftable amounts on the profession window list (for example `Elixir [20]`) now update while crafting and when your bags change, instead of staying at the values from when the rows were built.
- **Raid Guide layout:** rows, labels, and buttons in the Raid Guide now fit the window at every size, with long labels shrunk or shortened and shown in full on hover. An invalid saved window size is repaired automatically, while valid sizes you chose are kept.

## [1.2.2] - 2026-12-28
### Fixed
- **Post-Auction House FPS drop:** the commodity buy-warning poller no longer keeps running after closing the Auction House from a commodity buy page.
- **Faster Auction House searches and item tooltips:** recipe lookups are indexed, and Craft Queue reagent summaries and TSM realm lookups are cached.
- **TSM realm resolution:** fixed a ruleset-matching edge case.

## [1.2.1] - 2026-12-27
### Changed
- **Website link:** the addon's website link (`X-Website`) now points to the Tradewind CurseForge page (https://www.curseforge.com/wow/addons/tradewind).

## [1.2.0] - 2026-12-27
### Added
- **All 16 WoW Forever auction houses:** Tradewind now supports every US & EU realm type (PvP, PvE, Roleplay, and Roleplay PvP) for both Alliance and Horde, with a per-character **Realm Picker** (`/tradewind realm` or **Settings -> Change Realm**). New characters default to their own region, faction, and realm type.
- **Full price history for all 16 houses:** the CurseForge download bundles the full daily price history for every house in a compact `Data\UmbralMultiData.lua`, decoded only for your active house. This GitHub copy ships no bundled price data; the optional updater supplies live prices for your selected house.
- **Credits in Settings:** visible **Data by Umbral Market** and **Pricing data from TradeSkillMaster** credits, and the addon is marked unofficial.
- **`LICENSE`:** All Rights Reserved, copyright 2026 `charmonic_`, with an as-is / no-warranty disclaimer and a third-party data notice.
### Changed
- **Renamed to Tradewind:** the player-facing title, window, tooltips, minimap tooltip, chat messages, and settings labels now say **Tradewind**. The internal folder `UmbralMarket` and saved data (`UmbralMarketDB`) are unchanged, so existing settings carry over. `/tradewind` is added alongside `/um` and `/umbral`.
- **Lower memory use:** chart history is decoded only when needed and saved hourly snapshots are trimmed to 72 hours.
- **Stale snapshot fallback:** when snapshot data is older than 6 hours, Tradewind falls back to live `Tradewind Scan`, TSM, or Auctionator prices across Overview, Bubble, Charts, and the profession overlay.
- **Public updater is prices-only:** the public updater is now `update_tradewind_prices.ps1` (the old `update_umbral_data.ps1` is no longer in this repository). It refreshes only `Data\UmbralData.lua` for your selected auction house and never changes addon code, `Data\UmbralMultiData.lua`, or itself. It adds WoW Forever AddOns auto-detection, gzip downloads, and HTTP 429 backoff.
### Fixed
- **Scroll bar error:** Opening the Tradewind window no longer throws `Blizzard_SharedXML/SecureScrollTemplates.lua:24: attempt to call a nil value`. The scroll bar handler is attached before the scroll position is set.
- **Cross-house isolation:** gold history is kept per realm and faction, and live scans and hourly snapshots are kept per auction house, with automatic migration of older saved data.
- **Neutral auction houses:** scans at the neutral Blackwater Auction House (Booty Bay, Gadgetzan, Everlook) no longer overwrite faction house prices, and partial or stopped scans no longer wipe a recent full scan.
- **TSM gold and inventory detection on WoW Forever:** Tradewind now resolves your character's realm ruleset and full character name when the client reports an empty or internal realm name, so TSM gold history, tooltip inventory counts, and first-launch realm defaults work reliably even with multiple realms in TSM.

## [1.1.4] - 2026-12-27
### Added
- **Sell rate in the profession window:** a **Sell rate** line under **Profit** on the recipe detail pane, e.g. `Sell rate: 49% (128/day)`, shown when the item has sale data.
- **Scrollbars** on the **Craft Queue**, the **Shopping List**, and the profession **Queue** panel. The Craft Queue recipe list now scrolls (5 rows visible) instead of being cut off.
- **Buy warning** on the Auction House commodities Buy page: a small callout under the Buy button when the live Total Price is meaningfully above the Shopping List estimate (`Over list by +1g 40s (+12%)`), or when the quantity is more than the list still needs (`Buying 40 (list needs 20)`). Display only; it never touches the Buy button.
- **Vendor buy panel:** when you visit a vendor, a panel lists each Shopping List item the vendor sells, with the count and cost, plus **Buy All** and **No Thanks**.
### Changed
- **Chart alignment:** date ticks and AH stock bars now line up with their data points, and **Now** is centered on the last point. Multi-day ranges (`3d`, `7d`, `30d`) show short weekday labels such as `Dec 20 (Sun)` when they fit.
- **Bought Shopping List materials** grey out and move to the bottom of the list.
- **Shopping List Cost column** no longer wraps: columns were respaced, and vendor items show a compact `v` tag instead of `vendor`.
- **Profession window recipe matching** now prefers the recipe name before the output item, so recipes that share an output are told apart.
### Fixed
- **AH purchases** now count toward your Shopping List right away, before you pick them up from the mailbox.
- **AH quantity auto-fill** now updates Total Price, and later refreshes no longer overwrite a quantity you typed.
- **Shopping List footer** stays on screen when the Auction House extends below the bottom of the screen, and footer totals keep silver on amounts over 100g (e.g. `172g 79s` instead of `172g`).
- **Transmutes** queue the actual transmute instead of the smelting recipe with the same output (e.g. **Transmute: Iron to Gold** vs **Smelt Gold**). Queue entries saved by the old lookup are repaired.
- **Craft Next** and **Craft All** work reliably and craft the exact queued recipe. The quick quantity is now an editable box, the queue no longer decrements twice for one craft, and clicks are ignored while a craft is already casting.
- **Stutter between crafts:** profession list refreshes and known-recipe scans are coalesced, wait until the current cast finishes, and skip rebuilding the list when only reagent counts changed. Queue panels redraw once per burst, and only visible panels are redrawn.
- **Vendor buy prompt** works on WoW Forever 1.60.1, where the old merchant API was removed, and retries briefly when merchant data arrives late. Vendor prices are recorded for tooltips again.
- **Craft Queue tooltip** shows where each material is (your bags, bank, mail, AH, and alts) and says when materials need to be grabbed from elsewhere, e.g. `Have all mats (grab from bank/alts)`.
- **Own inventory double count:** your own TSM inventory is no longer counted again as an alt when the game reports only your first name.

## [1.1.3] - 2026-12-25
- **Silent background price sync:** Scheduled task now runs via `conhost.exe --headless` (zero console window flash), and `update_umbral_data.ps1` automatically migrates existing `UmbralMarketUpdater` tasks on their next hourly run.
- **Profession header Last scan placement:** Pinned the `Last scan` timestamp directly inside the top title bar immediately beside the profession icon.

## [1.1.2] - 2026-12-25
### Added
- **Profession window sorting and filtering:** Blizzard's own **Filter** dropdown in the profession window now has an **Umbral Market** section with **Sort by profit** and **Profitable only**. Sorting keeps Blizzard's recipe categories and orders recipes within each one, and **Profitable only** hides recipes that are not profitable along with categories it empties.
- **Add to Queue in the profession window:** a quantity box and an **Add to Queue** button on the recipe detail pane queue the selected recipe, and its reagents go to the Craft Queue shopping list. The docked Profession Queue panel uses the same two-line rows as the main Queue panel (spend and profit per recipe) with **Total spend**, **Still to buy**, and **Total profit** in the footer.
- **"Last scan: <age>" in the profession window header:** shows how old the price data is (for example `Last scan: 12m ago`) next to the profession title, and updates while the window stays open. Hovering it shows which source the prices come from (in-game AH scan, Umbral Market snapshot, or TSM).
- **Columns menu on the Crafts table:** a **Columns** button (or right-clicking any column header) opens a menu to show, hide, and reorder Crafts table columns, with **Reset Columns**. The remaining columns resize to fill the table width.
- **Coin emblems:** gold, silver, and copper amounts now use Blizzard's coin icons instead of `g` / `s` / `c` letters, across the addon and the profession window.
### Fixed
- **Recipe ID collisions in the profession window and Craft Queue:** internal recipe row ids could match an unrelated recipe's spell id, so some recipes (for example **Rage Potion** and **Great Rage Potion**) showed the wrong item and prices. Recipes are now matched by spell id, output item, and name before the internal row id.
- **Profession window cost / sell / profit summary:** the summary was drawn as one multi-line text block, which WoW Forever showed as a single truncated line. **Cost**, **Sell (net)**, and **Profit** are now three separate lines, with the coin icons aligned to the text.
- **Gold Dashboard trends:** a character stored under a short name is merged into its full character name for every character, not only the one logged in, and brief dips in **All Characters** that recover by the next day no longer distort the trend. A sustained drop still shows.
- **Tooltip placement:** column header tooltips in the Auction House view now open above the header.
### Changed
- **Automatic updates stay enabled:** removed the opt-out switch from `update_umbral_data.ps1` that let the updater's self-update be turned off, so the updater always checks for and installs new addon versions.
- **Faster profession window:** recipe profit lookups are indexed and cached instead of rescanning every recipe on each row update, scroll, and click.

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
