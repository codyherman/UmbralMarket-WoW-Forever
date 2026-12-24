# Changelog

All notable changes to **UmbralMarket** are documented here.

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
