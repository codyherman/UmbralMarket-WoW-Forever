# Tradewind (UmbralMarket) standalone WoW Forever price-data updater (PRICES ONLY)
# Fetches live JSON from the Umbral Market public API for your selected WoW Forever auction house
# (read automatically from SavedVariables\UmbralMarket.lua) and writes ONLY Data\UmbralData.lua.
# Never modifies addon code, never overwrites Data\UmbralMultiData.lua, and never self-updates.
# Windows PowerShell 5.1 compatible, zero external dependencies.
# Data by Umbral Market (https://umbralmarket.com/forever)
# Copyright (c) 2026 charmonic_. All Rights Reserved. Provided as-is with no warranty.

[CmdletBinding()]
param(
    [string]$AddonDir = '',
    [string]$StateDir = (Join-Path $env:LOCALAPPDATA 'TradewindUpdater'),
    [string]$Region = 'us',
    [string]$Set = 'E',
    [string]$Faction = 'alliance',
    [int]$House = 123,
    [int]$MinIntervalMinutes = 55,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Web.Extensions

function Find-WoWForeverAddonDir {
    param([string]$HintDir)
    if (-not [string]::IsNullOrWhiteSpace($HintDir)) {
        if (Test-Path -LiteralPath $HintDir -PathType Container) { return $HintDir }
        throw ('Specified -AddonDir does not exist: ' + $HintDir)
    }
    # 1. If script is sitting inside the addon folder itself
    if ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'UmbralMarket.toc') -PathType Leaf)) {
        return $PSScriptRoot
    }
    $candidates = New-Object System.Collections.ArrayList
    # 2. Windows Registry (Blizzard Entertainment\World of Warcraft)
    foreach ($regPath in @(
        'HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft',
        'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft'
    )) {
        try {
            $ip = (Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue).InstallPath
            if ($ip) {
                $base = $ip.TrimEnd('\')
                if ($base -match '_forever_$') {
                    [void]$candidates.Add((Join-Path $base 'Interface\AddOns\UmbralMarket'))
                } else {
                    [void]$candidates.Add((Join-Path $base '_forever_\Interface\AddOns\UmbralMarket'))
                    $parent = Split-Path -Parent $base
                    if ($parent) { [void]$candidates.Add((Join-Path $parent '_forever_\Interface\AddOns\UmbralMarket')) }
                }
            }
        } catch { }
    }
    # 3. Common install folders across local filesystem drives
    $roots = @('C:')
    try {
        $drives = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { $_.Root.TrimEnd('\') })
        if ($drives.Count -gt 0) { $roots = $drives }
    } catch { }
    foreach ($drv in $roots) {
        foreach ($rel in @(
            'Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket',
            'Program Files\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket',
            'Games\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket',
            'World of Warcraft\_forever_\Interface\AddOns\UmbralMarket',
            'Blizzard\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket'
        )) {
            [void]$candidates.Add((Join-Path ($drv + '\') $rel))
        }
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c 'UmbralMarket.toc') -PathType Leaf)) {
            return $c
        }
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Container)) {
            return $c
        }
    }
    throw 'Could not automatically locate World of Warcraft\_forever_\Interface\AddOns\UmbralMarket. Pass -AddonDir "<full path to Interface\AddOns\UmbralMarket>".'
}

$AddonDir = Find-WoWForeverAddonDir -HintDir $AddonDir

# ---------------------------------------------------------------------------
# Auto-detect the user's selected realm/house from SavedVariables\UmbralMarket.lua
# (checks top-level realmSelection and per-character realmSelectionByChar)
# unless -Region / -Set / -Faction / -House were explicitly passed on the command line.
# ---------------------------------------------------------------------------
$umHouseMap = @{
    'A:alliance' = 110; 'A:horde' = 113
    'B:alliance' = 111; 'B:horde' = 114
    'D:alliance' = 119; 'D:horde' = 120
    'E:alliance' = 123; 'E:horde' = 124
}
$callerExplicitHouse = $PSBoundParameters.ContainsKey('Region') -or $PSBoundParameters.ContainsKey('Set') -or $PSBoundParameters.ContainsKey('Faction') -or $PSBoundParameters.ContainsKey('House')
if (-not $callerExplicitHouse -and $AddonDir) {
    try {
        $addOnsDir = Split-Path -Parent $AddonDir
        $ifaceDir = if ($addOnsDir) { Split-Path -Parent $addOnsDir } else { $null }
        $wowFlavorDir = if ($ifaceDir) { Split-Path -Parent $ifaceDir } else { $null }
        $wtfAcctDir = if ($wowFlavorDir) { Join-Path (Join-Path $wowFlavorDir 'WTF') 'Account' } else { $null }
        if ($wtfAcctDir -and (Test-Path -LiteralPath $wtfAcctDir -PathType Container)) {
            $svFiles = @(Get-ChildItem -LiteralPath $wtfAcctDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $cand = Join-Path (Join-Path $_.FullName 'SavedVariables') 'UmbralMarket.lua'
                if (Test-Path -LiteralPath $cand -PathType Leaf) { Get-Item -LiteralPath $cand }
            } | Sort-Object -Property LastWriteTimeUtc -Descending)
            foreach ($svf in $svFiles) {
                $svText = [System.IO.File]::ReadAllText($svf.FullName, [System.Text.Encoding]::UTF8)
                $foundBlock = $null
                $mBlock = [regex]::Match($svText, '(?:\["realmSelection"\]|realmSelection)\s*=\s*\{([^\}]*)\}')
                if ($mBlock.Success) {
                    $foundBlock = $mBlock.Groups[1].Value
                } else {
                    # Fallback: scan realmSelectionByChar entries and pick the most recently updated
                    $mChar = [regex]::Matches($svText, '(?:\["region"\]|region)\s*=\s*"(us|eu)"[^\}]*(?:\["set"\]|set)\s*=\s*"([ABDE])"[^\}]*(?:\["faction"\]|faction)\s*=\s*"(alliance|horde)"')
                    if ($mChar.Count -gt 0) { $foundBlock = $mChar[$mChar.Count - 1].Value }
                }
                if ($foundBlock) {
                    $mReg = [regex]::Match($foundBlock, '(?:\["region"\]|region)\s*=\s*"([^"]+)"')
                    $mSet = [regex]::Match($foundBlock, '(?:\["set"\]|set)\s*=\s*"([^"]+)"')
                    $mFac = [regex]::Match($foundBlock, '(?:\["faction"\]|faction)\s*=\s*"([^"]+)"')
                    if ($mReg.Success -and $mSet.Success -and $mFac.Success) {
                        $candReg = $mReg.Groups[1].Value.Trim().ToLowerInvariant()
                        $candSet = $mSet.Groups[1].Value.Trim().ToUpperInvariant()
                        $candFac = $mFac.Groups[1].Value.Trim().ToLowerInvariant()
                        $mapKey = $candSet + ':' + $candFac
                        if (($candReg -eq 'us' -or $candReg -eq 'eu') -and $umHouseMap.ContainsKey($mapKey)) {
                            $Region = $candReg
                            $Set = $candSet
                            $Faction = $candFac
                            $House = [int]$umHouseMap[$mapKey]
                            break
                        }
                    }
                }
            }
        }
    } catch { }
}
$Region = $Region.Trim().ToLowerInvariant()
$Set = $Set.Trim().ToUpperInvariant()
$Faction = $Faction.Trim().ToLowerInvariant()
$umMapKey = $Set + ':' + $Faction
if ($umHouseMap.ContainsKey($umMapKey)) { $House = [int]$umHouseMap[$umMapKey] }
$HouseKey = $Region + ':' + $Set + ':' + $Faction

if (-not (Test-Path $StateDir)) {
    New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
}
$StampFile = Join-Path $StateDir 'umbral_addon_last_sync.txt'
$OutFile = Join-Path (Join-Path $AddonDir 'Data') 'UmbralData.lua'

if (-not $Force -and (Test-Path $StampFile) -and (Test-Path $OutFile)) {
    try {
        $stampRaw = (Get-Content -LiteralPath $StampFile -Raw).Trim()
        $stampParts = $stampRaw.Split('|')
        $lastTs = [long]$stampParts[0]
        $lastHouse = if ($stampParts.Count -gt 1) { $stampParts[1].Trim() } else { '' }
        $nowCheck = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        if ($lastHouse -eq $HouseKey -and ($nowCheck - $lastTs) -lt ($MinIntervalMinutes * 60)) {
            exit 0
        }
    } catch { }
}

$Serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Serializer.MaxJsonLength = 67108864
$UA = 'Tradewind-Updater/1.2.1 (WoW Forever; prices-only)'

function Get-UmbralJson {
    param([string]$Url)
    $maxRetries = 3
    $backoffs = @(5, 15, 30)
    for ($attempt = 0; $attempt -le $maxRetries; $attempt++) {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = 'GET'
        $req.UserAgent = $UA
        $req.Accept = 'application/json'
        $req.Headers.Add('Accept-Encoding', 'gzip, deflate')
        $req.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
        $req.Timeout = 30000
        $req.ReadWriteTimeout = 30000
        try {
            $resp = $req.GetResponse()
            try {
                $stream = $resp.GetResponseStream()
                $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
                try {
                    $raw = $reader.ReadToEnd()
                } finally {
                    $reader.Dispose()
                }
                return $Serializer.DeserializeObject($raw)
            } finally {
                $resp.Close()
            }
        } catch [System.Net.WebException] {
            $wex = $_.Exception
            $status = 0
            $retryAfterSec = 0
            if ($wex.Response -is [System.Net.HttpWebResponse]) {
                $status = [int]$wex.Response.StatusCode
                try {
                    $ra = $wex.Response.Headers['Retry-After']
                    if ($ra -and [int]::TryParse($ra.Trim(), [ref]$retryAfterSec)) {
                        if ($retryAfterSec -lt 1) { $retryAfterSec = 1 }
                        if ($retryAfterSec -gt 120) { $retryAfterSec = 120 }
                    }
                } catch { }
            }
            if (($status -eq 429 -or $status -eq 503) -and $attempt -lt $maxRetries) {
                $waitSec = if ($retryAfterSec -gt 0) { $retryAfterSec } else { $backoffs[$attempt] }
                Write-Warning ("HTTP " + $status + " from " + $Url + "; backing off " + $waitSec + "s (retry " + ($attempt + 1) + "/" + $maxRetries + ")...")
                Start-Sleep -Seconds $waitSec
                continue
            }
            throw
        }
    }
}

function Format-LuaStr {
    param([object]$Val)
    if ($null -eq $Val) { return '""' }
    $s = [string]$Val
    $s = $s.Replace('\', '\\').Replace('"', '\"').Replace(([string][char]13), '').Replace(([string][char]10), '\n')
    return '"' + $s + '"'
}

function Format-LuaNum {
    param([object]$Val, [string]$Default = '0')
    if ($null -eq $Val) { return $Default }
    if ($Val -is [bool]) {
        if ($Val) { return 'true' } else { return 'false' }
    }
    $d = [double]$Val
    if ([Math]::Abs($d - [Math]::Round($d)) -lt 0.00001) {
        return ([long][Math]::Round($d)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
    }
    return $d.ToString('0.####', [System.Globalization.CultureInfo]::InvariantCulture)
}

$base = 'https://umbralmarket.com/api/forever/v1'
$itemsUrl = "$base/items?region=$Region&set=$Set&faction=$Faction"
$histUrl  = "$base/history?region=$Region&house=$House"
$recUrl   = "$base/recipes"
$raidUrl  = 'https://umbralmarket.com/api/forever/raid-cost'

$itemsRaw   = Get-UmbralJson $itemsUrl
$histRaw    = Get-UmbralJson $histUrl
$recipesRaw = Get-UmbralJson $recUrl
$raidRaw    = Get-UmbralJson $raidUrl

$fields = @($itemsRaw['fields'])
$fIdx = @{}
for ($i = 0; $i -lt $fields.Count; $i++) {
    $fIdx[$fields[$i]] = $i
}

$plainItems = @{}
foreach ($row in $itemsRaw['rows']) {
    $sfx = $row[$fIdx['sfx']]
    if ($null -ne $sfx -and [string]$sfx -ne '' -and [string]$sfx -ne '0') { continue }
    $iid = [int]$row[$fIdx['id']]
    $plainItems[$iid] = @{
        id    = $iid
        name  = $row[$fIdx['name']]
        q     = $row[$fIdx['q']]
        icon  = $row[$fIdx['icon']]
        cls   = $row[$fIdx['cls']]
        sub   = $row[$fIdx['sub']]
        minp  = $row[$fIdx['minp']]
        mkt   = $row[$fIdx['mkt']]
        med   = $row[$fIdx['med']]
        qty   = $row[$fIdx['qty']]
        n     = $row[$fIdx['n']]
        chg24 = $row[$fIdx['chg24']]
        spd   = $row[$fIdx['sold_per_day']]
        sr    = $row[$fIdx['sale_rate']]
        avg   = $row[$fIdx['avg_sale']]
    }
}

$cooldownDays = @{
    'mooncloth' = 4
    'transmute: arcanite' = 2
    'transmute: legionite' = 2
    'transmute: air to fire' = 1
    'transmute: earth to life' = 1
    'transmute: earth to water' = 1
    'transmute: elemental fire' = 1
    'transmute: fire to earth' = 1
    'transmute: iron to gold' = 1
    'transmute: life to earth' = 1
    'transmute: mithril to truesilver' = 1
    'transmute: undeath to water' = 1
    'transmute: water to air' = 1
    'transmute: water to undeath' = 1
}

# Keep EVERY craftable recipe from the API (cooldowns + all crafts), including recipes whose
# product or reagents have no Auction House price right now (the addon shows a dash for unknown
# profit instead of hiding the recipe). Recipes with no product item (enchants applied to gear,
# campfire) have no AH sell price, so they are listed with a dash as well.
$recList = if ($recipesRaw -is [System.Collections.IDictionary] -and $recipesRaw.ContainsKey('recipes')) { $recipesRaw['recipes'] } else { $recipesRaw }
$profNames = if ($recipesRaw -is [System.Collections.IDictionary] -and $recipesRaw.ContainsKey('professions')) { $recipesRaw['professions'] } else { $null }
$selectedRecipes = New-Object System.Collections.ArrayList
$neededIds = @{}
$seenRec = @{}

foreach ($rec in $recList) {
    $name = ([string]$rec['name']).Trim()
    $lname = $name.ToLowerInvariant()
    $reagents = $rec['reagents']
    if ($name -eq '' -or $null -eq $reagents -or $reagents.Count -eq 0) { continue }
    $prod = if ($null -ne $rec['product']) { [int]$rec['product'] } else { 0 }
    $qty = if ($null -ne $rec['qty'] -and [int]$rec['qty'] -gt 0) { [int]$rec['qty'] } else { 1 }
    $recId = if ($null -ne $rec['recipe']) { [int]$rec['recipe'] } elseif ($null -ne $rec['spell']) { [int]$rec['spell'] } else { 0 }
    if ($seenRec.ContainsKey($recId)) { continue }
    $seenRec[$recId] = $true

    $cdDays = 0
    if ($cooldownDays.ContainsKey($lname)) {
        $cdDays = $cooldownDays[$lname]
    }

    $rgArr = @()
    foreach ($rg in $reagents) {
        $rgArr += ,@([int]$rg[0], [int]$rg[1])
    }

    $profKey = [string]$rec['profession']
    $profStr = $profKey
    if ($null -ne $profNames -and $profNames -is [System.Collections.IDictionary] -and $profNames.ContainsKey($profKey)) {
        $profStr = [string]$profNames[$profKey]
    } elseif ($profStr.Length -gt 0) {
        $profStr = $profStr.Substring(0,1).ToUpperInvariant() + $profStr.Substring(1)
    }
    $spellId = if ($null -ne $rec['spell']) { [int]$rec['spell'] } else { 0 }
    $recObj = @{
        id = $recId; spell = $spellId; name = $name; prof = $profStr; prod = $prod; qty = $qty; cd = $cdDays; reagents = $rgArr
    }
    [void]$selectedRecipes.Add($recObj)
    if ($prod -gt 0) { $neededIds[$prod] = $true }
    foreach ($rg in $rgArr) { $neededIds[$rg[0]] = $true }
}

$selectedRecipes = @($selectedRecipes | Sort-Object -Property @{Expression={ [string]$_.prof }}, @{Expression={ [string]$_.name }}, @{Expression={ [int]$_.id }})

if ($null -ne $raidRaw['items']) {
    foreach ($k in $raidRaw['items'].Keys) {
        $neededIds[[int]$k] = $true
    }
}

$allItems = New-Object System.Collections.ArrayList
foreach ($kv in $plainItems.GetEnumerator()) {
    $iid = $kv.Key
    $it = $kv.Value
    $mkt = if ($null -ne $it.mkt) { [double]$it.mkt } else { 0.0 }
    $spd = if ($null -ne $it.spd) { [double]$it.spd } else { 0.0 }
    $gpd = $mkt * $spd
    [void]$allItems.Add(@{ gpd = $gpd; id = $iid; item = $it })
}

$finalItems = $allItems | Sort-Object -Property @{Expression={ $_.gpd }; Descending=$true}

$days = @($histRaw['days'])
$histItems = $histRaw['items']

$housePrices = @{}
foreach ($h in $raidRaw['houses']) {
    $hReg = if ($h.ContainsKey('region') -and $null -ne $h['region']) { ([string]$h['region']).ToLowerInvariant() } else { '' }
    if (($hReg -eq $Region) -and ([int]$h['house'] -eq $House)) {
        $housePrices = $h['prices']
        break
    }
}

$nowUnix = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$sb = New-Object System.Text.StringBuilder (2500000)
[void]$sb.AppendLine('-- Auto-generated by Tradewind update_umbral_data.ps1')
[void]$sb.AppendLine('-- Data by Umbral Market (https://umbralmarket.com/forever)')
[void]$sb.AppendLine('UmbralMarketData = {')
[void]$sb.AppendLine('  meta = {')
[void]$sb.AppendLine('    region = ' + (Format-LuaStr $itemsRaw['region']) + ',')
[void]$sb.AppendLine('    set = ' + (Format-LuaStr $itemsRaw['set']) + ',')
[void]$sb.AppendLine('    label = ' + (Format-LuaStr $itemsRaw['label']) + ',')
[void]$sb.AppendLine('    faction = ' + (Format-LuaStr $itemsRaw['faction']) + ',')
[void]$sb.AppendLine('    house = ' + (Format-LuaNum $itemsRaw['house'] '123') + ',')
[void]$sb.AppendLine('    ts = ' + (Format-LuaNum $itemsRaw['ts'] '0') + ',')
[void]$sb.AppendLine('    scanned = ' + (Format-LuaNum $itemsRaw['scanned'] '0') + ',')
[void]$sb.AppendLine('    generatedAt = ' + $nowUnix + ',')
[void]$sb.AppendLine('    credit = "Data by Umbral Market (umbralmarket.com/forever)",')
[void]$sb.AppendLine('  },')

$dayStrs = @()
foreach ($d in $days) { $dayStrs += (Format-LuaNum $d '0') }
[void]$sb.AppendLine('  days = {' + ($dayStrs -join ',') + '},')

[void]$sb.AppendLine('  items = {')
foreach ($entry in $finalItems) {
    $iid = $entry.id
    $r = $entry.item
    $hSeries = $null
    $idKey = [string]$iid
    if ($null -ne $histItems -and $histItems.ContainsKey($idKey)) {
        $hSeries = $histItems[$idKey]
    }
    $hParts = New-Object System.Collections.ArrayList
    if ($null -ne $hSeries) {
        foreach ($pt in $hSeries) {
            if ($null -eq $pt -or $null -eq $pt[1]) {
                [void]$hParts.Add('false')
            } else {
                $hm = Format-LuaNum $pt[1] '0'
                $hq = Format-LuaNum $pt[3] '0'
                [void]$hParts.Add('{' + $hm + ',' + $hq + '}')
            }
        }
    }
    $line = '    [' + $iid + ']={id=' + $iid +
        ',name=' + (Format-LuaStr $r.name) +
        ',q=' + (Format-LuaNum $r.q '1') +
        ',icon=' + (Format-LuaStr $r.icon) +
        ',cls=' + (Format-LuaNum $r.cls '0') +
        ',sub=' + (Format-LuaNum $r.sub '0') +
        ',minp=' + (Format-LuaNum $r.minp '0') +
        ',mkt=' + (Format-LuaNum $r.mkt '0') +
        ',med=' + (Format-LuaNum $r.med '0') +
        ',qty=' + (Format-LuaNum $r.qty '0') +
        ',n=' + (Format-LuaNum $r.n '0') +
        ',chg24=' + (Format-LuaNum $r.chg24 '0') +
        ',spd=' + (Format-LuaNum $r.spd '0') +
        ',sr=' + (Format-LuaNum $r.sr '0') +
        ',avg=' + (Format-LuaNum $r.avg '0') +
        ',h={' + ($hParts -join ',') + '}},'
    [void]$sb.AppendLine($line)
}
[void]$sb.AppendLine('  },')

# ---------------------------------------------------------------------------
# v1.0.8: hourly price snapshots for the 24h (hourly) and 3d (6-hour) charts.
# The bulk history endpoint only has one point per day. Each refresh already downloads the
# latest scan of the whole house (/items), so its market price of every tracked item is appended
# to a rolling 8-day hourly history kept in the state folder, and written to UmbralData.lua as
#   hourly = { ts = {...}, items = { [itemID] = {v1, v2, ...} } }   (false = not listed)
# No extra API requests are made. Any problem here only skips the hourly block.
# ---------------------------------------------------------------------------
try {
    $hourlyName = if ($HouseKey -ieq 'us:E:alliance') { 'umbral_hourly_history.txt' } else { 'umbral_hourly_history_' + $Region + '_' + $Set + '_' + $Faction + '.txt' }
    $HourlyFile = Join-Path $StateDir $hourlyName
    $snapTs = 0
    if ($null -ne $itemsRaw['ts']) { $snapTs = [long]$itemsRaw['ts'] }
    if ($snapTs -le 0) { $snapTs = $nowUnix }
    $snapTs = [long]([Math]::Floor($snapTs / 3600) * 3600)
    $keepAfter = $snapTs - (8 * 86400)
    $tracked = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($entry in $finalItems) { [void]$tracked.Add([int]$entry.id) }

    # previous snapshots: "ts|id:price,id:price,..." (v1.1.0 also writes "id:price:listed")
    $hist = New-Object System.Collections.ArrayList   # each: @{ ts = ..; p = hashtable }
    if (Test-Path -LiteralPath $HourlyFile) {
        foreach ($ln in [System.IO.File]::ReadAllLines($HourlyFile)) {
            $bar = $ln.IndexOf('|')
            if ($bar -lt 1) { continue }
            $t = [long]0
            if (-not [long]::TryParse($ln.Substring(0, $bar), [ref]$t)) { continue }
            if ($t -lt $keepAfter -or $t -gt $snapTs) { continue }
            $h = @{}
            foreach ($pair in $ln.Substring($bar + 1).Split(',')) {
                if ($pair -eq '') { continue }
                $c = $pair.IndexOf(':')
                $e = $pair.IndexOf('=')
                if ($e -ge 1 -and ($c -lt 1 -or $e -lt $c)) { $c = $e }
                if ($c -lt 1) { continue }
                # v1.1.0: value is "price" (legacy) or "price:listed"
                $h[[int]$pair.Substring(0, $c)] = $pair.Substring($c + 1)
            }
            [void]$hist.Add(@{ ts = $t; p = $h })
        }
    }
    # current snapshot replaces an earlier one from the same hour
    for ($i = $hist.Count - 1; $i -ge 0; $i--) { if ([long]$hist[$i].ts -eq $snapTs) { $hist.RemoveAt($i) } }
    $cur = @{}
    foreach ($entry in $finalItems) {
        $m = $entry.item.mkt
        if ($null -ne $m -and [double]$m -gt 0) {
            $val = (Format-LuaNum $m '0')
            # v1.1.0: append the listed count as "price:listed" when the scan has one
            $lq = $entry.item.qty
            if ($null -ne $lq) {
                try { $val = $val + ':' + ([string][long][Math]::Round([double]$lq)) } catch { }
            }
            $cur[[int]$entry.id] = $val
        }
    }
    [void]$hist.Add(@{ ts = $snapTs; p = $cur })
    $hist = @($hist | Sort-Object -Property @{Expression={ [long]$_.ts }})

    $lines = New-Object System.Collections.ArrayList
    foreach ($snp in $hist) {
        $parts = New-Object System.Collections.ArrayList
        foreach ($k in $snp.p.Keys) { [void]$parts.Add(([string]$k) + ':' + $snp.p[$k]) }
        [void]$lines.Add(([string]$snp.ts) + '|' + ($parts -join ','))
    }
    [System.IO.File]::WriteAllLines($HourlyFile, [string[]]$lines.ToArray())

    if ($hist.Count -gt 0) {
        $tsParts = New-Object System.Collections.ArrayList
        foreach ($snp in $hist) { [void]$tsParts.Add([string]$snp.ts) }
        [void]$sb.AppendLine('  hourly = {')
        [void]$sb.AppendLine('    ts = {' + ($tsParts -join ',') + '},')
        [void]$sb.AppendLine('    items = {')
        $ids = @($tracked | Sort-Object)
        foreach ($iid in $ids) {
            $vals = New-Object System.Collections.ArrayList
            $any = $false
            foreach ($snp in $hist) {
                if ($snp.p.ContainsKey([int]$iid)) {
                    $hv = [string]$snp.p[[int]$iid]
                    $hc = $hv.IndexOf(':')
                    if ($hc -gt 0) {
                        # "price:listed" -> {price,listed}; the addon reads both forms
                        [void]$vals.Add('{' + $hv.Substring(0, $hc) + ',' + $hv.Substring($hc + 1) + '}')
                    } else {
                        [void]$vals.Add($hv)
                    }
                    $any = $true
                } else { [void]$vals.Add('false') }
            }
            if ($any) { [void]$sb.AppendLine('      [' + $iid + '] = {' + ($vals -join ',') + '},') }
        }
        [void]$sb.AppendLine('    },')
        [void]$sb.AppendLine('  },')
    }
} catch {
    Write-Warning "UmbralMarket hourly history skipped: $_"
}

[void]$sb.AppendLine('  recipes = {')
foreach ($rec in $selectedRecipes) {
    $rgParts = @()
    foreach ($rg in $rec.reagents) {
        $rgParts += ('{' + $rg[0] + ',' + $rg[1] + '}')
    }
    [void]$sb.AppendLine('    {id=' + $rec.id + ',spell=' + $rec.spell + ',name=' + (Format-LuaStr $rec.name) + ',prof=' + (Format-LuaStr $rec.prof) + ',prod=' + $rec.prod + ',qty=' + $rec.qty + ',cd=' + $rec.cd + ',reagents={' + ($rgParts -join ',') + '}},')
}
[void]$sb.AppendLine('  },')

[void]$sb.AppendLine('  raidCost = {')
[void]$sb.AppendLine('    hours = ' + (Format-LuaNum $raidRaw['hours'] '2') + ',')
[void]$sb.AppendLine('    reviewed = ' + (Format-LuaStr $raidRaw['reviewed']) + ',')
[void]$sb.AppendLine('    nights = {')
foreach ($nt in $raidRaw['nights']) {
    [void]$sb.AppendLine('      {id=' + (Format-LuaStr $nt['id']) + ',label=' + (Format-LuaStr $nt['label']) + ',sub=' + (Format-LuaStr $nt['sub']) + '},')
}
[void]$sb.AppendLine('    },')

[void]$sb.AppendLine('    items = {')
$raidItemKeys = @($raidRaw['items'].Keys | Sort-Object { [int]$_ })
foreach ($k in $raidItemKeys) {
    $it = $raidRaw['items'][$k]
    [void]$sb.AppendLine('      [' + ([int]$k) + ']={name=' + (Format-LuaStr $it['name']) + ',q=' + (Format-LuaNum $it['q'] '1') + ',icon=' + (Format-LuaStr $it['icon']) + ',effect=' + (Format-LuaStr $it['effect']) + ',status=' + (Format-LuaStr $it['status']) + '},')
}
[void]$sb.AppendLine('    },')

function Format-RaidLines {
    param($Arr)
    $out = @()
    if ($null -ne $Arr) {
        foreach ($ln in $Arr) {
            $ids = @()
            foreach ($x in $ln['items']) { $ids += [string]([int]$x) }
            $fl = if ($ln.ContainsKey('flask') -and $ln['flask']) { ',flask=true' } else { '' }
            $out += ('{items={' + ($ids -join ',') + '},qty=' + (Format-LuaNum $ln['qty'] '0') + ',progress=' + (Format-LuaNum $ln['progress'] '0') + $fl + '}')
        }
    }
    return '{' + ($out -join ',') + '}'
}

[void]$sb.AppendLine('    roles = {')
foreach ($role in $raidRaw['roles']) {
    $gl = if ($role.ContainsKey('group_label')) { $role['group_label'] } else { $role['label'] }
    [void]$sb.AppendLine('      {id=' + (Format-LuaStr $role['id']) + ',label=' + (Format-LuaStr $role['label']) + ',group_label=' + (Format-LuaStr $gl) + ',lines=' + (Format-RaidLines $role['lines']) + ',optional=' + (Format-RaidLines $role['optional']) + '},')
}
[void]$sb.AppendLine('    },')

[void]$sb.AppendLine('    group = {')
[void]$sb.AppendLine('      raids = {')
foreach ($rd in $raidRaw['group']['raids']) {
    $spParts = @()
    foreach ($sk in $rd['split'].Keys) {
        $spParts += ($sk + '=' + ([int]$rd['split'][$sk]))
    }
    [void]$sb.AppendLine('        {id=' + (Format-LuaStr $rd['id']) + ',label=' + (Format-LuaStr $rd['label']) + ',size=' + ([int]$rd['size']) + ',split={' + ($spParts -join ',') + '}},')
}
[void]$sb.AppendLine('      },')
[void]$sb.AppendLine('    },')

[void]$sb.AppendLine('    prices = {')
$pParts = @()
if ($null -ne $housePrices) {
    foreach ($pk in ($housePrices.Keys | Sort-Object { [int]$_ })) {
        $pv = $housePrices[$pk]
        if ($null -ne $pv) {
            $pParts += ('[' + ([int]$pk) + ']=' + ([int]$pv))
        }
    }
}
[void]$sb.AppendLine('      ' + ($pParts -join ','))
[void]$sb.AppendLine('    },')
[void]$sb.AppendLine('  },')
[void]$sb.AppendLine('}')

$dataDir = Split-Path -Parent $OutFile
if (-not (Test-Path $dataDir)) {
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
}
$tmpFile = $OutFile + '.tmp'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($tmpFile, $sb.ToString(), $utf8NoBom)
Move-Item -Path $tmpFile -Destination $OutFile -Force
[System.IO.File]::WriteAllText($StampFile, ([string]$nowUnix + '|' + $HouseKey), $utf8NoBom)
