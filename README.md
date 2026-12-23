# UmbralMarket for WoW Forever

**UmbralMarket** is an in-game Auction House market tracker addon for **WoW Forever** (US Roleplay PvP - Alliance), plus a small Windows PowerShell script that refreshes its market data every hour.

The addon shows 7-day week-mark dips and spikes, a bubble scatter chart, selling-out alerts, cooldown craft profits, and a raid consumable calculator. Market data comes from [Umbral Market](https://umbralmarket.com/forever) and is written to `UmbralMarket\Data\UmbralData.lua` by the updater script.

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

Update the addon files, bump `version.txt` (for example `1.0.1`) and the `## Version:` line in `UmbralMarket.toc`, then push to `main`. Installed copies pick up the change on their next hourly run.

Data by Umbral Market (https://umbralmarket.com/forever).
