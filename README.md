# Tradewind (WoW Forever)

**Tradewind** (internal addon folder: `UmbralMarket`) is an unofficial World of Warcraft (WoW Forever, Interface `16001`) Auction House market dashboard, crafting profit analyzer, and gold tracker supporting **all 16 US & EU WoW Forever auction houses**.

## Where to get it

- **CurseForge download** ([curseforge.com/wow/addons/umbral-market](https://www.curseforge.com/wow/addons/umbral-market)): includes the bundled price history for all 16 auction houses (`UmbralMarket\Data\UmbralMultiData.lua`, full daily history), so Tradewind works out of the box for every house.
- **This GitHub repository:** contains the addon code only, with **no bundled price data** (there is no `Data/` folder here). A GitHub copy gets live prices for your selected auction house from the optional prices-only updater below, which writes `UmbralMarket\Data\UmbralData.lua`. Without the updater, a GitHub copy has no price data at all, so the market overview, charts, favorites, raid, and crafts lists stay empty until the updater writes its first snapshot. Live in-game `Tradewind Scan` scans and TradeSkillMaster (TSM) / Auctionator prices only reprice items that are already in a snapshot; they do not fill in the item list on their own. If you switch to a different auction house on a GitHub copy, the saved snapshot for the previous house is not shown for the new house; the lists stay empty until the next updater run writes the newly selected house.

## Features

- **All 16 WoW Forever Auction Houses (US & EU):** Supports PvP, PvE, Roleplay, and Roleplay PvP realms for both Alliance and Horde, with a per-character Realm Picker (`/tradewind realm` or Settings -> Change Realm).
- **Full Price History:** The CurseForge download ships full daily price history for all 16 auction houses in a compact format, decoded only for your active house.
- **Player Gold Dashboard:** Net worth trend chart, earnings/spending summary, and mailbox/AH activity feed (scoped per realm and faction; reads TSM4 history automatically when installed or tracks natively standalone).
- **Market Overview & Bubble Chart:** 7-day week-mark dips & spikes, biggest markets by gold/day, selling-out alerts, and interactive price/volume sparklines (24h, 3d, 7d, 30d, 1y).
- **Cooldowns & Crafts + Profession Overlay:** Craft profit rankings weighing sell rate (sold/day) alongside profit margin, Craft Queue with shopping lists, vendor-buy prompts, and live AH scan overlay (`Tradewind Scan`, with neutral Blackwater AH protection).
- **Automatic Stale Fallback:** When snapshot data is older than 6 hours, Tradewind automatically falls back to live `Tradewind Scan`, TradeSkillMaster (TSM), or Auctionator prices and labels the active source.
- **Slash Commands:** `/tradewind` or `/um` (toggle window), `/tradewind dash`, `/tradewind crafts`, `/tradewind raid`, `/tradewind realm`, `/tradewind reset`.

## Contents

| File | Purpose |
| --- | --- |
| `UmbralMarket/` | The addon folder (`.toc`, Lua files, and `LICENSE`). No price data is included here. |
| `update_tradewind_prices.ps1` | Optional Windows PowerShell 5.1 prices-only updater. |
| `version.txt` | Current release version. |
| `LICENSE` | All Rights Reserved license. |
| `CHANGELOG.md` | Release notes. |

## Optional Live Price Updater (External Program Notice)

`update_tradewind_prices.ps1` is an optional standalone Windows PowerShell 5.1 script. It reads your selected auction house from the addon's SavedVariables (`WTF\Account\<account>\SavedVariables\UmbralMarket.lua`), downloads that house's public JSON price snapshot from Umbral Market, and writes **only** `UmbralMarket\Data\UmbralData.lua`.

- **Prices only:** It never modifies addon code, never overwrites `Data\UmbralMultiData.lua`, and never updates itself. Addon updates come only from CurseForge or a manual download.
- **Disclaimer:** `update_tradewind_prices.ps1` is an optional external script provided as-is with no warranty. It is plain text; review it before running it.

### Updater setup (Windows)

1. Copy the `UmbralMarket` folder into your WoW Forever AddOns folder:
   `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket`
2. Put `update_tradewind_prices.ps1` in a folder of your choice, for example `%LOCALAPPDATA%\TradewindUpdater\`. Wherever you keep the script, it stores its own small state files (last sync time and hourly history) in `%LOCALAPPDATA%\TradewindUpdater\`.
3. Log in to WoW Forever once and `/reload` or log out, so the addon saves your selected auction house. Then run the updater once to download the first prices:
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\TradewindUpdater\update_tradewind_prices.ps1" -Force
   ```
4. Schedule it hourly so it runs hidden, without a flashing console window:
   ```powershell
   $script = "$env:LOCALAPPDATA\TradewindUpdater\update_tradewind_prices.ps1"
   $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" -Argument "--headless powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`"" -WorkingDirectory "$env:LOCALAPPDATA\TradewindUpdater"
   $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Hours 1)
   Register-ScheduledTask -TaskName "TradewindPriceUpdater" -Action $action -Trigger $trigger -Force
   ```
5. In game, enable **Tradewind** in the AddOns list and `/reload` after a price refresh to see new prices.

If your addon lives somewhere other than the default path, add `-AddonDir "<path to AddOns\UmbralMarket>"` to the command in step 3, and add the same `-AddonDir` argument inside the scheduled task arguments in step 4.

## Credits & Attribution

- **Data by Umbral Market** — [umbralmarket.com/forever](https://umbralmarket.com/forever)
- **Pricing data from TradeSkillMaster** — [tradeskillmaster.com](https://tradeskillmaster.com)
- Tradewind is an **unofficial** WoW Forever addon and is not affiliated with or endorsed by Blizzard Entertainment, Umbral Market, or TradeSkillMaster.

## License

Copyright (c) 2026 `charmonic_`. **All Rights Reserved.**

See `LICENSE` for full terms. Provided "as-is" with no warranty. Third-party pricing data remains subject to its respective providers' terms.
