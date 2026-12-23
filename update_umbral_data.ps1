# UmbralMarket standalone WoW Forever data updater
# Fetches live JSON from Umbral Market public API (US Roleplay PvP - Alliance, house 123)
# and writes Data\UmbralData.lua for the UmbralMarket WoW Forever addon.
# Windows PowerShell 5.1 compatible, zero external dependencies.
# Data by Umbral Market (https://umbralmarket.com/forever)

[CmdletBinding()]
param(
    [string]$AddonDir = 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\UmbralMarket',
    [string]$StateDir = (Join-Path $env:LOCALAPPDATA 'AlchemyStocksWatcher'),
    [string]$Region = 'us',
    [string]$Set = 'E',
    [string]$Faction = 'alliance',
    [int]$House = 123,
    [int]$MinIntervalMinutes = 55,
    [switch]$Force,
    [switch]$SkipSelfUpdate,
    [string]$RepoOwner = 'codyherman',
    [string]$RepoName = 'UmbralMarket-WoW-Forever',
    [string]$RepoBranch = 'main'
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Web.Extensions

# ---------------------------------------------------------------------------
# Auto-updater: pulls the latest UmbralMarket release from GitHub
# (https://github.com/codyherman/UmbralMarket-WoW-Forever, branch main).
# Checks version.txt, and when it differs from the installed version downloads
# the branch zip and updates the addon files + this script.
# Never overwrites or deletes Data\UmbralData.lua (live market data).
# Any failure here only prints a warning, so the hourly market-price refresh
# below always runs. Use -SkipSelfUpdate to turn the check off.
# ---------------------------------------------------------------------------
if (-not $SkipSelfUpdate) {
    $umUpdZip = $null
    $umUpdDir = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $umUpdUA = 'UmbralMarketUpdater/1.0'

        # Local version file: next to this script, else inside the addon folder.
        $umUpdLocalFile = $null
        if ($PSScriptRoot) {
            $umUpdLocalFile = Join-Path $PSScriptRoot 'version.txt'
        }
        if ((-not $umUpdLocalFile -or -not (Test-Path -LiteralPath $umUpdLocalFile)) -and $AddonDir) {
            $umUpdLocalFile = Join-Path $AddonDir 'version.txt'
        }

        # 1. Remote version (must be exactly X.Y.Z, otherwise skip)
        $umUpdVerUrl = 'https://raw.githubusercontent.com/' + $RepoOwner + '/' + $RepoName + '/' + $RepoBranch + '/version.txt?t=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $umUpdResp = Invoke-WebRequest -Uri $umUpdVerUrl -UseBasicParsing -TimeoutSec 15 -UserAgent $umUpdUA
        $umUpdRemote = $umUpdResp.Content
        if ($umUpdRemote -is [byte[]]) { $umUpdRemote = [System.Text.Encoding]::UTF8.GetString($umUpdRemote) }
        $umUpdRemote = ([string]$umUpdRemote).TrimStart([char]0xFEFF).Trim()

        if ($umUpdRemote -match '^\d+\.\d+\.\d+$') {
            # 2. Local version (missing file => update)
            $umUpdLocal = ''
            $umUpdLocalExists = $false
            if ($umUpdLocalFile -and (Test-Path -LiteralPath $umUpdLocalFile)) {
                $umUpdLocalExists = $true
                try {
                    $umUpdLocal = ([string](Get-Content -LiteralPath $umUpdLocalFile -Raw)).TrimStart([char]0xFEFF).Trim()
                } catch { $umUpdLocal = '' }
            }

            if ((-not $umUpdLocalExists) -or ($umUpdRemote -ne $umUpdLocal)) {
                # 3. Download branch zip to temp
                $umUpdTempBase = $env:TEMP
                if ([string]::IsNullOrWhiteSpace($umUpdTempBase)) { $umUpdTempBase = [System.IO.Path]::GetTempPath() }
                $umUpdZip = Join-Path $umUpdTempBase ('UmbralMarket_update_' + $PID + '.zip')
                $umUpdDir = Join-Path $umUpdTempBase ('UmbralMarket_update_' + $PID)
                foreach ($umUpdOld in @($umUpdZip, $umUpdDir)) {
                    if (Test-Path -LiteralPath $umUpdOld) { Remove-Item -LiteralPath $umUpdOld -Recurse -Force -ErrorAction SilentlyContinue }
                }

                $umUpdZipUrl = 'https://github.com/' + $RepoOwner + '/' + $RepoName + '/archive/refs/heads/' + $RepoBranch + '.zip'
                Invoke-WebRequest -Uri $umUpdZipUrl -OutFile $umUpdZip -UseBasicParsing -TimeoutSec 30 -UserAgent $umUpdUA

                # 4. Verify the download is a real zip (size > 1 KB and "PK" magic bytes)
                $umUpdZipOk = $false
                if (Test-Path -LiteralPath $umUpdZip) {
                    $umUpdLen = (Get-Item -LiteralPath $umUpdZip).Length
                    if ($umUpdLen -gt 1024) {
                        $umUpdFs = [System.IO.File]::OpenRead($umUpdZip)
                        try {
                            $umUpdB0 = $umUpdFs.ReadByte()
                            $umUpdB1 = $umUpdFs.ReadByte()
                        } finally { $umUpdFs.Dispose() }
                        if ($umUpdB0 -eq 0x50 -and $umUpdB1 -eq 0x4B) { $umUpdZipOk = $true }
                    }
                }
                if (-not $umUpdZipOk) { throw 'Downloaded release is not a valid zip file.' }

                # 5. Extract
                New-Item -ItemType Directory -Path $umUpdDir -Force | Out-Null
                Expand-Archive -LiteralPath $umUpdZip -DestinationPath $umUpdDir -Force

                # 6. Locate the repo root (first folder containing UmbralMarket\UmbralMarket.toc)
                $umUpdRoot = $null
                $umUpdCandidates = New-Object System.Collections.ArrayList
                [void]$umUpdCandidates.Add($umUpdDir)
                foreach ($umUpdSub in (Get-ChildItem -LiteralPath $umUpdDir -Directory -Recurse)) {
                    [void]$umUpdCandidates.Add($umUpdSub.FullName)
                }
                foreach ($umUpdCand in $umUpdCandidates) {
                    $umUpdToc = Join-Path (Join-Path $umUpdCand 'UmbralMarket') 'UmbralMarket.toc'
                    if (Test-Path -LiteralPath $umUpdToc) { $umUpdRoot = $umUpdCand; break }
                }
                if (-not $umUpdRoot) { throw 'Release zip does not contain UmbralMarket\UmbralMarket.toc.' }

                # 7. Copy addon files, explicitly skipping Data\UmbralData.lua
                if ([string]::IsNullOrWhiteSpace($AddonDir)) { throw 'AddonDir is empty.' }
                if (-not (Test-Path -LiteralPath $AddonDir)) { New-Item -ItemType Directory -Path $AddonDir -Force | Out-Null }
                $umUpdSrc = (Resolve-Path -LiteralPath (Join-Path $umUpdRoot 'UmbralMarket')).Path.TrimEnd('\', '/')
                foreach ($umUpdFile in (Get-ChildItem -LiteralPath $umUpdSrc -Recurse -File -Force)) {
                    $umUpdRel = $umUpdFile.FullName.Substring($umUpdSrc.Length).TrimStart('\', '/')
                    $umUpdRelNorm = $umUpdRel.Replace('/', '\')
                    if ($umUpdRelNorm -ieq 'Data\UmbralData.lua') { continue }
                    $umUpdRelOs = $umUpdRelNorm.Replace('\', [string][System.IO.Path]::DirectorySeparatorChar)
                    $umUpdDest = Join-Path $AddonDir $umUpdRelOs
                    $umUpdDestDir = Split-Path -Parent $umUpdDest
                    if (-not (Test-Path -LiteralPath $umUpdDestDir)) { New-Item -ItemType Directory -Path $umUpdDestDir -Force | Out-Null }
                    Copy-Item -LiteralPath $umUpdFile.FullName -Destination $umUpdDest -Force
                }

                # 8. Update this updater script itself
                $umUpdNewScript = Join-Path $umUpdRoot 'update_umbral_data.ps1'
                if ((Test-Path -LiteralPath $umUpdNewScript) -and $PSCommandPath) {
                    $umUpdSame = $false
                    try {
                        $umUpdSame = ((Resolve-Path -LiteralPath $umUpdNewScript).Path -eq (Resolve-Path -LiteralPath $PSCommandPath).Path)
                    } catch { $umUpdSame = $false }
                    if (-not $umUpdSame) {
                        $umUpdStaged = $PSCommandPath + '.new'
                        Copy-Item -LiteralPath $umUpdNewScript -Destination $umUpdStaged -Force
                        Move-Item -LiteralPath $umUpdStaged -Destination $PSCommandPath -Force
                    }
                }

                # 9. Record the installed version next to the script and in the addon folder
                $umUpdUtf8 = New-Object System.Text.UTF8Encoding($false)
                $umUpdVerTargets = New-Object System.Collections.ArrayList
                if ($PSScriptRoot) { [void]$umUpdVerTargets.Add((Join-Path $PSScriptRoot 'version.txt')) }
                if ($AddonDir) { [void]$umUpdVerTargets.Add((Join-Path $AddonDir 'version.txt')) }
                $umUpdSeen = @()
                foreach ($umUpdVf in $umUpdVerTargets) {
                    $umUpdVfDir = Split-Path -Parent $umUpdVf
                    $umUpdVfKey = $umUpdVf
                    if ($umUpdVfDir) { $umUpdVfKey = (Join-Path $umUpdVfDir '.').ToLowerInvariant() + 'version.txt' }
                    if ($umUpdSeen -contains $umUpdVfKey) { continue }
                    $umUpdSeen += $umUpdVfKey
                    if ($umUpdVfDir -and -not (Test-Path -LiteralPath $umUpdVfDir)) { New-Item -ItemType Directory -Path $umUpdVfDir -Force | Out-Null }
                    [System.IO.File]::WriteAllText($umUpdVf, $umUpdRemote + [char]10, $umUpdUtf8)
                }
            }
        }
    } catch {
        Write-Warning "UmbralMarket auto-update skipped: $_"
    } finally {
        foreach ($umUpdTmp in @($umUpdZip, $umUpdDir)) {
            if ($umUpdTmp -and (Test-Path -LiteralPath $umUpdTmp)) {
                try { Remove-Item -LiteralPath $umUpdTmp -Recurse -Force -ErrorAction SilentlyContinue } catch { }
            }
        }
    }
}

if (-not (Test-Path $StateDir)) {
    New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
}
$StampFile = Join-Path $StateDir 'umbral_addon_last_sync.txt'
$OutFile = Join-Path (Join-Path $AddonDir 'Data') 'UmbralData.lua'

if (-not $Force -and (Test-Path $StampFile) -and (Test-Path $OutFile)) {
    try {
        $lastTs = [long](Get-Content -Path $StampFile -Raw).Trim()
        $nowTs = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        if (($nowTs - $lastTs) -lt ($MinIntervalMinutes * 60)) {
            exit 0
        }
    } catch { }
}

$UA = 'UmbralMarketAddon/1.0 (+CodyHarmon)'
$Serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Serializer.MaxJsonLength = 67108864

function Get-UmbralJson {
    param([string]$Url)
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [System.Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', $UA)
    $wc.Headers.Add('Accept', 'application/json')
    try {
        $raw = $wc.DownloadString($Url)
        return $Serializer.DeserializeObject($raw)
    } finally {
        $wc.Dispose()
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

$recList = if ($recipesRaw -is [System.Collections.IDictionary] -and $recipesRaw.ContainsKey('recipes')) { $recipesRaw['recipes'] } else { $recipesRaw }
$selectedRecipes = New-Object System.Collections.ArrayList
$craftCandidates = New-Object System.Collections.ArrayList
$neededIds = @{}
$seenProds = @{}

foreach ($rec in $recList) {
    $name = ([string]$rec['name']).Trim()
    $lname = $name.ToLowerInvariant()
    $prodObj = $rec['product']
    if ($null -eq $prodObj) { continue }
    $prod = [int]$prodObj
    $qty = if ($null -ne $rec['qty'] -and [int]$rec['qty'] -gt 0) { [int]$rec['qty'] } else { 1 }
    $reagents = $rec['reagents']
    if ($null -eq $reagents -or $reagents.Count -eq 0) { continue }

    $cdDays = 0
    if ($cooldownDays.ContainsKey($lname)) {
        $cdDays = $cooldownDays[$lname]
    }

    $prodItem = $plainItems[$prod]
    $prodPrice = if ($null -ne $prodItem -and $null -ne $prodItem.mkt) { [double]$prodItem.mkt } else { 0.0 }
    $prodSpd   = if ($null -ne $prodItem -and $null -ne $prodItem.spd) { [double]$prodItem.spd } else { 0.0 }

    $matsCost = 0.0
    $matsOk = $true
    $rgArr = @()
    foreach ($rg in $reagents) {
        $rid = [int]$rg[0]
        $rqty = [int]$rg[1]
        $rgArr += ,@($rid, $rqty)
        $ri = $plainItems[$rid]
        if ($null -eq $ri -or $null -eq $ri.mkt -or [double]$ri.mkt -le 0) {
            $matsOk = $false
        } else {
            $matsCost += ([double]$ri.mkt * $rqty)
        }
    }

    $profStr = [string]$rec['profession']
    if ($profStr.Length -gt 0) {
        $profStr = $profStr.Substring(0,1).ToUpperInvariant() + $profStr.Substring(1)
    }
    $recId = if ($null -ne $rec['recipe']) { [int]$rec['recipe'] } elseif ($null -ne $rec['spell']) { [int]$rec['spell'] } else { 0 }
    $recObj = @{
        id = $recId; name = $name; prof = $profStr; prod = $prod; qty = $qty; cd = $cdDays; reagents = $rgArr
    }

    if ($cdDays -gt 0) {
        [void]$selectedRecipes.Add($recObj)
        $seenProds[$prod] = $true
        $neededIds[$prod] = $true
        foreach ($rg in $rgArr) { $neededIds[$rg[0]] = $true }
    } elseif ($prodPrice -gt 0 -and $matsOk -and $prodSpd -ge 3.0) {
        $profit = [Math]::Round($prodPrice * $qty * 0.95 - $matsCost)
        if ($profit -ge 10000) {
            [void]$craftCandidates.Add(@{ profit = $profit; spd = $prodSpd; rec = $recObj })
        }
    }
}

$sortedCrafts = $craftCandidates | Sort-Object -Property @{Expression={ $_.profit }; Descending=$true}, @{Expression={ $_.spd }; Descending=$true}
$keptCrafts = 0
foreach ($c in $sortedCrafts) {
    $r = $c.rec
    if ($seenProds.ContainsKey($r.prod)) { continue }
    $seenProds[$r.prod] = $true
    [void]$selectedRecipes.Add($r)
    $neededIds[$r.prod] = $true
    foreach ($rg in $r.reagents) { $neededIds[$rg[0]] = $true }
    $keptCrafts++
    if ($keptCrafts -ge 45) { break }
}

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
    if ([int]$h['house'] -eq $House) {
        $housePrices = $h['prices']
        break
    }
}

$nowUnix = [long][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$sb = New-Object System.Text.StringBuilder (2500000)
[void]$sb.AppendLine('-- Auto-generated by UmbralMarket update_umbral_data.ps1')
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

[void]$sb.AppendLine('  recipes = {')
foreach ($rec in $selectedRecipes) {
    $rgParts = @()
    foreach ($rg in $rec.reagents) {
        $rgParts += ('{' + $rg[0] + ',' + $rg[1] + '}')
    }
    [void]$sb.AppendLine('    {id=' + $rec.id + ',name=' + (Format-LuaStr $rec.name) + ',prof=' + (Format-LuaStr $rec.prof) + ',prod=' + $rec.prod + ',qty=' + $rec.qty + ',cd=' + $rec.cd + ',reagents={' + ($rgParts -join ',') + '}},')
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
[System.IO.File]::WriteAllText($StampFile, [string]$nowUnix, $utf8NoBom)
