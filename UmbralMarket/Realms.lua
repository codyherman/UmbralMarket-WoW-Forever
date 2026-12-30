-- Realms: WoW Forever 16-house catalog (US/EU x PvP/PvE/Roleplay/Roleplay PvP x Alliance/Horde),
-- per-character realm choice, auto-detection, lazy decoding of Data\UmbralMultiData.lua,
-- lazy per-item history decoding, house switching, and legacy compatibility.
-- Data by Umbral Market (https://umbralmarket.com/forever)
local _, NS = ...

local floor, tonumber, tostring = math.floor, tonumber, tostring

NS.REALM_REGIONS = {
	{ id = "us", label = "US" },
	{ id = "eu", label = "EU" },
}

NS.REALM_SETS = {
	{ id = "A", ruleset = "pvp",    label = "PvP",          houses = { alliance = 110, horde = 113 } },
	{ id = "B", ruleset = "normal", label = "PvE",          houses = { alliance = 111, horde = 114 } },
	{ id = "D", ruleset = "rp",     label = "Roleplay",     houses = { alliance = 119, horde = 120 } },
	{ id = "E", ruleset = "rppvp",  label = "Roleplay PvP", houses = { alliance = 123, horde = 124 } },
}

NS.REALM_FACTIONS = {
	{ id = "alliance", label = "Alliance" },
	{ id = "horde",    label = "Horde" },
}

local REGION_BY_ID = {}
for _, r in ipairs(NS.REALM_REGIONS) do REGION_BY_ID[r.id] = r end

local SET_BY_ID = {}
local SET_BY_RULESET = {}
local HOUSE_TO_SET_FACTION = {}
for _, s in ipairs(NS.REALM_SETS) do
	SET_BY_ID[s.id] = s
	SET_BY_RULESET[s.ruleset] = s
	for fac, hid in pairs(s.houses) do
		HOUSE_TO_SET_FACTION[hid] = { set = s.id, faction = fac }
	end
end

local FACTION_BY_ID = {}
for _, f in ipairs(NS.REALM_FACTIONS) do FACTION_BY_ID[f.id] = f end

-- Build canonical 16-house lookup table
NS.REALM_HOUSES = {}
for _, r in ipairs(NS.REALM_REGIONS) do
	for _, s in ipairs(NS.REALM_SETS) do
		for _, f in ipairs(NS.REALM_FACTIONS) do
			local hid = s.houses[f.id]
			local key = r.id .. ":" .. s.id .. ":" .. f.id
			NS.REALM_HOUSES[key] = {
				key = key,
				region = r.id,
				regionLabel = r.label,
				set = s.id,
				ruleset = s.ruleset,
				label = s.label,
				faction = f.id,
				factionLabel = f.label,
				house = hid,
				displayName = string.format("%s %s · %s (House %d)", r.label, s.label, f.label, hid),
				shortName = string.format("%s %s · %s", r.label, s.label, f.label),
			}
		end
	end
end

local DEFAULT_HOUSE_KEY = "us:E:alliance"
NS.DEFAULT_HOUSE_KEY = DEFAULT_HOUSE_KEY

local function NormRegion(v)
	if type(v) ~= "string" then return nil end
	local s = v:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if REGION_BY_ID[s] then return s end
	return nil
end

local function NormSet(v)
	if type(v) ~= "string" then return nil end
	local s = v:gsub("^%s+", ""):gsub("%s+$", "")
	local up = s:upper()
	if SET_BY_ID[up] then return up end
	local lo = s:lower()
	if SET_BY_RULESET[lo] then return SET_BY_RULESET[lo].id end
	if lo == "pve" then return "B" end
	if lo == "roleplay" then return "D" end
	if lo == "roleplay pvp" or lo == "rp-pvp" then return "E" end
	return nil
end

local function NormFaction(v)
	if type(v) ~= "string" then return nil end
	local s = v:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if FACTION_BY_ID[s] then return s end
	return nil
end

function NS.MakeHouseKey(region, set, faction)
	local r = NormRegion(region)
	local s = NormSet(set)
	local f = NormFaction(faction)
	if not (r and s and f) then return nil end
	return r .. ":" .. s .. ":" .. f
end

function NS.GetHouseInfo(regionOrKey, set, faction)
	if set == nil and faction == nil and type(regionOrKey) == "string" then
		local direct = NS.REALM_HOUSES[regionOrKey]
		if direct then return direct end
		local r, s, f = regionOrKey:match("^([^:]+):([^:]+):([^:]+)$")
		if r and s and f then
			local k = NS.MakeHouseKey(r, s, f)
			return k and NS.REALM_HOUSES[k] or nil
		end
		return nil
	end
	local k = NS.MakeHouseKey(regionOrKey, set, faction)
	return k and NS.REALM_HOUSES[k] or nil
end

function NS.HouseKeyFromMeta(meta)
	if type(meta) ~= "table" then return nil end
	local r = NormRegion(meta.region) or "us"
	local s = NormSet(meta.set) or NormSet(meta.ruleset) or NormSet(meta.label)
	local f = NormFaction(meta.faction)
	if (not s or not f) and tonumber(meta.house) then
		local hit = HOUSE_TO_SET_FACTION[tonumber(meta.house)]
		if hit then
			s = s or hit.set
			f = f or hit.faction
		end
	end
	if not (r and s and f) then return nil end
	return NS.MakeHouseKey(r, s, f)
end

-- Stable per-character key for realm selection. Prefers UnitGUID("player") because WoW Forever
-- UnitName("player") can return only the first name for multi-word RP character names.
function NS.GetCharacterRealmInfo()
	local guid, name, realm, faction
	if type(UnitGUID) == "function" then
		local ok, g = pcall(UnitGUID, "player")
		if ok and type(g) == "string" and g ~= "" then guid = g end
	end
	if type(UnitName) == "function" then
		local ok, n = pcall(UnitName, "player")
		if ok and type(n) == "string" and n ~= "" and n ~= "Unknown" then name = n end
	end
	if type(GetRealmName) == "function" then
		local ok, r = pcall(GetRealmName)
		if ok and type(r) == "string" and r ~= "" then realm = r end
	end
	if type(UnitFactionGroup) == "function" then
		local ok, f = pcall(UnitFactionGroup, "player")
		if ok and type(f) == "string" and f ~= "" then faction = NormFaction(f) end
	end
	local charKey
	if guid then
		charKey = guid
	elseif realm or name then
		charKey = (realm or "UnknownRealm") .. "::" .. (name or "UnknownChar") .. "::" .. (faction or "unknown")
	else
		charKey = "__default__"
	end
	return {
		charKey = charKey,
		guid = guid,
		name = name,
		realm = realm,
		faction = faction,
	}
end

function NS.GetRealmCharKey()
	if type(UnitGUID) == "function" then
		local ok, g = pcall(UnitGUID, "player")
		if ok and type(g) == "string" and g ~= "" then return g end
	end
	local name, realm, faction
	if type(UnitName) == "function" then
		local ok, n = pcall(UnitName, "player")
		if ok and type(n) == "string" and n ~= "" and n ~= "Unknown" then name = n end
	end
	if type(GetRealmName) == "function" then
		local ok, r = pcall(GetRealmName)
		if ok and type(r) == "string" and r ~= "" then realm = r end
	end
	if type(UnitFactionGroup) == "function" then
		local ok, f = pcall(UnitFactionGroup, "player")
		if ok and type(f) == "string" and f ~= "" then faction = NormFaction(f) end
	end
	if realm or name then
		return (realm or "UnknownRealm") .. "::" .. (name or "UnknownChar") .. "::" .. (faction or "unknown")
	end
	return "__default__"
end

-- Auto-detect region, faction, and (when reliably named) realm type from WoW client APIs.
function NS.DetectRealmDefaults()
	local region, regionDetected = "us", false
	if type(GetCurrentRegionName) == "function" then
		local ok, rn = pcall(GetCurrentRegionName)
		local nr = ok and NormRegion(rn) or nil
		if nr then region, regionDetected = nr, true end
	end
	if not regionDetected and type(GetCurrentRegion) == "function" then
		local ok, rid = pcall(GetCurrentRegion)
		if ok and rid == 1 then region, regionDetected = "us", true
		elseif ok and rid == 3 then region, regionDetected = "eu", true end
	end
	if not regionDetected and type(GetCVar) == "function" then
		local ok, portal = pcall(GetCVar, "portal")
		local nr = ok and NormRegion(portal) or nil
		if nr then region, regionDetected = nr, true end
	end

	local faction, factionDetected = "alliance", false
	if type(UnitFactionGroup) == "function" then
		local ok, fg = pcall(UnitFactionGroup, "player")
		local nf = ok and NormFaction(fg) or nil
		if nf then faction, factionDetected = nf, true end
	end

	local set, setDetected = nil, false
	local ruleset = NS.DetectCharacterRuleset()
	local detectedSet = NS.RulesetToSet(ruleset)
	if detectedSet then
		set, setDetected = detectedSet, true
	end

	return {
		region = region,
		regionDetected = regionDetected,
		set = set or "B",
		setDetected = setDetected,
		faction = faction,
		factionDetected = factionDetected,
	}
end

-- Returns true if the user already has saved Tradewind/UmbralMarket data from before realm selection existed.
function NS.HasExistingSavedData(db)
	db = db or NS.db or rawget(_G, "UmbralMarketDB")
	if type(db) ~= "table" then return false end
	if db.v110DashboardDefaulted then return true end
	if type(db.liveScan) == "table" and (tonumber(db.liveScan.ts) or 0) > 0 then return true end
	if type(db.hourlySnap) == "table" and type(db.hourlySnap.ts) == "table" and #db.hourlySnap.ts > 0 then return true end
	if type(db.favorites) == "table" and next(db.favorites) ~= nil then return true end
	if type(db.knownCrafts) == "table" and next(db.knownCrafts) ~= nil then return true end
	if type(db.craftQueue) == "table" and next(db.craftQueue) ~= nil then return true end
	if type(db.goldTracker) == "table" and next(db.goldTracker) ~= nil then return true end
	-- Top-level aliases are stripped before SavedVariables are written, so check the buckets too.
	if type(db.liveScanByHouse) == "table" then
		for _, ls in pairs(db.liveScanByHouse) do
			if type(ls) == "table" and (tonumber(ls.ts) or 0) > 0 then return true end
		end
	end
	if type(db.hourlySnapByHouse) == "table" then
		for _, h in pairs(db.hourlySnapByHouse) do
			if type(h) == "table" and type(h.ts) == "table" and #h.ts > 0 then return true end
		end
	end
	if type(db.goldTrackerByRealm) == "table" then
		for _, gt in pairs(db.goldTrackerByRealm) do
			if type(gt) == "table" and ((type(gt.charGold) == "table" and next(gt.charGold) ~= nil)
				or (type(gt.goldLog) == "table" and next(gt.goldLog) ~= nil)
				or (type(gt.activity) == "table" and #gt.activity > 0)) then
				return true
			end
		end
	end
	return false
end

-- Returns the saved selection record for the current character (or legacy account-wide record when
-- no per-character table exists yet and the character's faction matches or is unavailable).
local function GetCharSelectionRecord(db)
	if type(db) ~= "table" then return nil end
	local charKey = NS.GetRealmCharKey()
	if type(db.realmSelectionByChar) == "table" then
		local rec = db.realmSelectionByChar[charKey]
		if type(rec) == "table" then return rec end
		-- If other characters already have entries, do NOT silently inherit another character's house!
		if next(db.realmSelectionByChar) ~= nil then return nil end
	end
	-- Legacy compatibility: single account-wide db.realmSelection before per-char migration
	if type(db.realmSelection) == "table" then
		local det = NS.DetectRealmDefaults()
		local selFac = NormFaction(db.realmSelection.faction)
		if (not det.factionDetected) or (not selFac) or (det.faction == selFac) then
			return db.realmSelection
		end
	end
	return nil
end

-- Adds regionDetected/setDetected/factionDetected so the first-launch picker can label
-- "(detected)". A flag is only set when detection succeeded AND the preselected value
-- is the detected one (a saved or existing-user choice may differ from detection).
local function WithDetectedFlags(t)
	local det = NS.DetectRealmDefaults()
	t.regionDetected = (det.regionDetected and t.region == det.region) and true or false
	t.setDetected = (det.setDetected and t.set == det.set) and true or false
	t.factionDetected = (det.factionDetected and t.faction == det.faction) and true or false
	return t
end

function NS.GetInitialPickerDefaults()
	local db = NS.db or rawget(_G, "UmbralMarketDB")
	local rec = GetCharSelectionRecord(db)
	if type(rec) == "table" then
		local info = NS.GetHouseInfo(rec.region, rec.set, rec.faction)
		if info then
			return WithDetectedFlags({
				region = info.region,
				set = info.set,
				faction = info.faction,
				reason = "saved",
			})
		end
	end
	local det = NS.DetectRealmDefaults()
	local hasOtherChars = type(db) == "table" and type(db.realmSelectionByChar) == "table" and next(db.realmSelectionByChar) ~= nil
	local live = rawget(_G, "UmbralMarketData")
	local liveKey = (type(live) == "table") and NS.HouseKeyFromMeta(live.meta) or nil
	local liveInfo = liveKey and NS.REALM_HOUSES[liveKey] or nil
	if (not hasOtherChars) and NS.HasExistingSavedData(db) then
		if liveInfo then
			return WithDetectedFlags({
				region = liveInfo.region,
				set = liveInfo.set,
				faction = liveInfo.faction,
				fromExisting = true,
				reason = "existing_user",
			})
		end
		return WithDetectedFlags({
			region = "us",
			set = "E",
			faction = "alliance",
			fromExisting = true,
			reason = "existing_user",
		})
	end
	if liveInfo and ((not det.factionDetected) or liveInfo.faction == det.faction) and ((not det.regionDetected) or liveInfo.region == det.region) then
		return WithDetectedFlags({
			region = liveInfo.region,
			set = det.setDetected and det.set or liveInfo.set,
			faction = liveInfo.faction,
			reason = "live_data",
		})
	end
	return WithDetectedFlags({
		region = det.region,
		set = det.set,
		faction = det.faction,
		reason = "detected",
	})
end

local _defHouseInfo, _defHouseDb, _defHouseChar, _defHouseLive, _defHouseLiveMeta, _defHouseOther, _defHouseLegacy
local _defHouseReg, _defHouseFac, _defHouseRealm, _defHouseHasData, _defHouseAt

local function ClearDefaultHouseCache()
	_defHouseInfo = nil
	_defHouseDb = nil
	_defHouseChar = nil
	_defHouseLive = nil
	_defHouseLiveMeta = nil
	_defHouseOther = nil
	_defHouseLegacy = nil
	_defHouseReg = nil
	_defHouseFac = nil
	_defHouseRealm = nil
	_defHouseHasData = nil
	_defHouseAt = nil
end

function NS.GetSelectedHouse()
	local db = NS.db or rawget(_G, "UmbralMarketDB")
	local rec = GetCharSelectionRecord(db)
	if type(rec) == "table" then
		local info = NS.GetHouseInfo(rec.region, rec.set, rec.faction)
		if info then return info end
	end
	local charKey = NS.GetRealmCharKey()
	local live = rawget(_G, "UmbralMarketData")
	local liveMeta = type(live) == "table" and live.meta or nil
	local hasOtherChars = type(db) == "table" and type(db.realmSelectionByChar) == "table" and next(db.realmSelectionByChar) ~= nil
	local legacyRec = type(db) == "table" and db.realmSelection or nil
	local regVal = (type(GetCurrentRegionName) == "function" and select(2, pcall(GetCurrentRegionName)))
		or (type(GetCurrentRegion) == "function" and select(2, pcall(GetCurrentRegion))) or ""
	local facVal = (type(UnitFactionGroup) == "function" and select(2, pcall(UnitFactionGroup, "player"))) or ""
	local realmVal = (type(GetRealmName) == "function" and select(2, pcall(GetRealmName))) or ""
	local nowT = (type(GetTime) == "function" and GetTime()) or 0
	if _defHouseInfo and _defHouseDb == db and _defHouseChar == charKey
		and _defHouseLive == live and _defHouseLiveMeta == liveMeta
		and _defHouseOther == hasOtherChars and _defHouseLegacy == legacyRec
		and _defHouseReg == regVal and _defHouseFac == facVal and _defHouseRealm == realmVal
		and _defHouseAt and nowT >= _defHouseAt and (nowT - _defHouseAt) < 1.0 then
		return _defHouseInfo
	end

	local result
	local det = NS.DetectRealmDefaults()
	-- If this is a new character on a different faction/region, default to their own detected house
	if hasOtherChars or det.factionDetected or det.regionDetected or det.setDetected then
		local def = NS.GetInitialPickerDefaults()
		local info = def and NS.GetHouseInfo(def.region, def.set, def.faction)
		if info then result = info end
	end
	if not result then
		local liveKey = (type(live) == "table") and NS.HouseKeyFromMeta(live.meta) or nil
		if liveKey and NS.REALM_HOUSES[liveKey] then
			result = NS.REALM_HOUSES[liveKey]
		else
			result = NS.REALM_HOUSES[DEFAULT_HOUSE_KEY]
		end
	end
	_defHouseInfo = result
	_defHouseDb = db
	_defHouseChar = charKey
	_defHouseLive = live
	_defHouseLiveMeta = liveMeta
	_defHouseOther = hasOtherChars
	_defHouseLegacy = legacyRec
	_defHouseReg = regVal
	_defHouseFac = facVal
	_defHouseRealm = realmVal
	_defHouseAt = nowT
	return result
end

function NS.GetSelectedHouseKey()
	local info = NS.GetSelectedHouse()
	return info and info.key or DEFAULT_HOUSE_KEY
end

function NS.GetPreviousHouse()
	local db = NS.db or rawget(_G, "UmbralMarketDB")
	if type(db) ~= "table" then return nil end
	local charKey = NS.GetRealmCharKey()
	local p
	if type(db.previousRealmSelectionByChar) == "table" then
		local rec = db.previousRealmSelectionByChar[charKey]
		if type(rec) == "table" then
			p = rec
		elseif next(db.previousRealmSelectionByChar) == nil and type(db.previousRealmSelection) == "table" then
			-- Legacy account-wide record, only while no character has its own previous house yet
			p = db.previousRealmSelection
		end
		-- Other characters have entries: never offer another character's previous house.
	elseif type(db.previousRealmSelection) == "table" then
		p = db.previousRealmSelection
	end
	if type(p) ~= "table" then return nil end
	local info = NS.GetHouseInfo(p.region, p.set, p.faction)
	if not info then return nil end
	if info.key == NS.GetSelectedHouseKey() then return nil end
	return info
end

function NS.NeedsRealmPicker()
	local db = NS.db or rawget(_G, "UmbralMarketDB")
	if type(db) ~= "table" then return false end
	local rec = GetCharSelectionRecord(db)
	if type(rec) == "table" and rec.confirmed == true then
		return false
	end
	return true
end

-- ---------------------------------------------------------------------------
-- Lazy per-item history decoding
-- Avoids allocating ~384,000 tiny 2-element tables for 48-day history at login.
-- ---------------------------------------------------------------------------
function NS.DecodeItemHistory(r)
	if type(r) ~= "table" then return {} end
	if type(r.h) == "table" then return r.h end
	local hstr = r.hRaw
	if type(hstr) ~= "string" or hstr == "" then
		r.h = {}
		return r.h
	end
	local hist = {}
	local idx = 1
	local pos = 1
	local len = #hstr
	while pos <= len + 1 do
		local sep = hstr:find(";", pos, true)
		local tok = sep and hstr:sub(pos, sep - 1) or hstr:sub(pos)
		if tok == "" then
			hist[idx] = false
		else
			local col = tok:find(":", 1, true)
			if col then
				hist[idx] = { tonumber(tok:sub(1, col - 1)) or 0, tonumber(tok:sub(col + 1)) or 0 }
			else
				hist[idx] = { tonumber(tok) or 0, 0 }
			end
		end
		idx = idx + 1
		if not sep then break end
		pos = sep + 1
	end
	r.h = hist
	return hist
end

-- Extracts only the last daysBack positive prices and qtys without decoding all 48 days into tables.
function NS.ExtractRecentHistory(r, totalDays, daysBack)
	local prices, qtys = {}, {}
	if type(r) ~= "table" then return prices, qtys end
	daysBack = daysBack or 7
	if type(r.h) == "table" then
		local h = r.h
		local total = #h
		local startIdx = math.max(1, total - daysBack + 1)
		for i = startIdx, total do
			local pt = h[i]
			if type(pt) == "table" then
				if pt[1] and pt[1] > 0 then prices[#prices + 1] = pt[1] end
				if pt[2] and pt[2] >= 0 then qtys[#qtys + 1] = pt[2] end
			end
		end
		return prices, qtys
	end
	local hstr = r.hRaw
	if type(hstr) ~= "string" or hstr == "" then return prices, qtys end
	-- Trailing empty tokens were stripped by the generator; align against totalDays if known,
	-- or simply scan the last daysBack semicolon-separated tokens of hstr.
	local len = #hstr
	local seps = 0
	local startPos = 1
	for i = len, 1, -1 do
		if hstr:byte(i) == 59 then -- ';'
			seps = seps + 1
			if seps == daysBack then
				startPos = i + 1
				break
			end
		end
	end
	local pos = startPos
	while pos <= len + 1 do
		local sep = hstr:find(";", pos, true)
		local tok = sep and hstr:sub(pos, sep - 1) or hstr:sub(pos)
		if tok ~= "" then
			local col = tok:find(":", 1, true)
			local p, q
			if col then
				p = tonumber(tok:sub(1, col - 1)) or 0
				q = tonumber(tok:sub(col + 1)) or 0
			else
				p = tonumber(tok) or 0
				q = 0
			end
			if p > 0 then prices[#prices + 1] = p end
			if q >= 0 then qtys[#qtys + 1] = q end
		end
		if not sep then break end
		pos = sep + 1
	end
	return prices, qtys
end

-- ---------------------------------------------------------------------------
-- Lazy decoder for Data\UmbralMultiData.lua
-- Keeps only the shared catalog, active region's TSM metrics, and ONE decoded
-- house table in memory at any time.
-- ---------------------------------------------------------------------------
local _catalogCache, _catalogSource
local _tsmCache, _tsmRegion, _tsmSource
local _decodedKey, _decodedData, _decodedSource

local function GetSharedCatalog(multi)
	local shared = type(multi) == "table" and multi.shared
	if type(shared) ~= "table" or type(shared.catalog) ~= "string" then return {} end
	if _catalogCache and _catalogSource == shared.catalog then return _catalogCache end
	local cat = {}
	for line in shared.catalog:gmatch("[^\n]+") do
		local id, q, cls, sub, icon, name = line:match("^(%d+)|(%d+)|(%d+)|(%d+)|([^|]*)|(.*)$")
		if id then
			cat[tonumber(id)] = {
				name = name,
				q = tonumber(q) or 1,
				icon = icon or "",
				cls = tonumber(cls) or 0,
				sub = tonumber(sub) or 0,
			}
		end
	end
	_catalogCache = cat
	_catalogSource = shared.catalog
	return cat
end

local function GetSharedTsm(multi, region)
	local shared = type(multi) == "table" and multi.shared
	local tsmTbl = type(shared) == "table" and shared.tsm
	local blob = type(tsmTbl) == "table" and tsmTbl[region]
	if type(blob) ~= "string" then return {} end
	if _tsmCache and _tsmRegion == region and _tsmSource == blob then return _tsmCache end
	local tsm = {}
	for line in blob:gmatch("[^\n]+") do
		local id, spd, sr, avg = line:match("^(%d+),([^,]+),([^,]+),([^,]+)$")
		if id then
			tsm[tonumber(id)] = { tonumber(spd) or 0, tonumber(sr) or 0, tonumber(avg) or 0 }
		end
	end
	_tsmCache = tsm
	_tsmRegion = region
	_tsmSource = blob
	return tsm
end

local function DecodeMultiHouse(multi, houseKey)
	if type(multi) ~= "table" or type(multi.houses) ~= "table" then return nil end
	local h = multi.houses[houseKey]
	if type(h) ~= "table" or type(h.blob) ~= "string" then return nil end
	if _decodedKey == houseKey and _decodedSource == h.blob and _decodedData then
		return _decodedData
	end

	local region = (type(h.meta) == "table" and NormRegion(h.meta.region)) or "us"
	local catalog = GetSharedCatalog(multi)
	local tsm = GetSharedTsm(multi, region)
	local shared = multi.shared or {}
	local items = {}

	for line in h.blob:gmatch("[^\n]+") do
		local bar = line:find("|", 1, true)
		local head = bar and line:sub(1, bar - 1) or line
		local id, minp, mkt, med, qty, n, chg24 = head:match("^(%d+),([^,]+),([^,]+),([^,]+),([^,]+),([^,]+),([^,]+)$")
		if id then
			local iid = tonumber(id)
			local c = catalog[iid]
			local t = tsm[iid]
			items[iid] = {
				id = iid,
				name = c and c.name or ("Item " .. tostring(iid)),
				q = c and c.q or 1,
				icon = c and c.icon or "",
				cls = c and c.cls or 0,
				sub = c and c.sub or 0,
				minp = tonumber(minp) or 0,
				mkt = tonumber(mkt) or 0,
				med = tonumber(med) or 0,
				qty = tonumber(qty) or 0,
				n = tonumber(n) or 0,
				chg24 = tonumber(chg24) or 0,
				spd = t and t[1] or 0,
				sr = t and t[2] or 0,
				avg = t and t[3] or 0,
				hRaw = bar and line:sub(bar + 1) or nil,
			}
		end
	end

	local raidShared = shared.raidCost
	local raidCost
	if type(raidShared) == "table" then
		raidCost = {
			items = raidShared.items,
			roles = raidShared.roles,
			group = raidShared.group,
			prices = h.raidPrices or {},
		}
	end

	local decoded = {
		meta = h.meta or {},
		days = h.days or {},
		items = items,
		recipes = shared.recipes or {},
		raidCost = raidCost,
		_source = "bundled",
		_houseKey = houseKey,
	}

	_decodedKey = houseKey
	_decodedData = decoded
	_decodedSource = h.blob
	return decoded
end

local function MetaTimestamp(meta)
	if type(meta) ~= "table" then return 0 end
	return tonumber(meta.scanned or meta.ts or meta.generatedAt) or 0
end

-- Returns the active house's market data table (same shape as legacy UmbralMarketData).
-- Prefers live Data\UmbralData.lua when it matches the selected house and is at least as fresh;
-- otherwise lazily decodes the selected house from Data\UmbralMultiData.lua;
-- falls back to legacy single-house UmbralMarketData when UmbralMultiData.lua is not present.
-- UmbralMarketData is only used when its meta names the selected house, or when the meta has no
-- house tag at all (untagged legacy/fixture data). A snapshot tagged for a different house is
-- never returned, whether or not UmbralMultiData.lua is loaded; callers then see no snapshot.
function NS.GetActiveMarketData()
	local live = rawget(_G, "UmbralMarketData")
	local multi = rawget(_G, "UmbralMarketMultiData")
	local activeKey = NS.GetSelectedHouseKey()

	local liveMatches = false
	local liveUsable = false
	if type(live) == "table" and type(live.items) == "table" then
		local liveKey = NS.HouseKeyFromMeta(live.meta)
		if liveKey == activeKey then
			liveMatches = true
			liveUsable = true
		elseif liveKey == nil then
			-- Untagged snapshot: legacy single-house install or unit test fixture
			liveUsable = true
		end
	end

	local multiHouse = (type(multi) == "table" and type(multi.houses) == "table") and multi.houses[activeKey] or nil
	if liveMatches then
		if multiHouse and MetaTimestamp(multiHouse.meta) > MetaTimestamp(live.meta) then
			return DecodeMultiHouse(multi, activeKey)
		end
		return live
	end

	if multiHouse then
		return DecodeMultiHouse(multi, activeKey)
	end

	if liveUsable then
		return live
	end
	return nil
end

function NS.InvalidateDecodedHouse()
	_decodedKey = nil
	_decodedData = nil
	_decodedSource = nil
	ClearDefaultHouseCache()
end

function NS.GetHouseDataStatus(houseKey)
	houseKey = houseKey or NS.GetSelectedHouseKey()
	local live = rawget(_G, "UmbralMarketData")
	local multi = rawget(_G, "UmbralMarketMultiData")
	local liveMatches = type(live) == "table" and type(live.items) == "table" and NS.HouseKeyFromMeta(live.meta) == houseKey
	local multiHouse = (type(multi) == "table" and type(multi.houses) == "table") and multi.houses[houseKey] or nil
	local liveTs = liveMatches and MetaTimestamp(live.meta) or 0
	local multiTs = multiHouse and MetaTimestamp(multiHouse.meta) or 0

	if liveMatches and (not multiHouse or liveTs >= multiTs) then
		return { source = "live", ts = liveTs, label = "Live updater snapshot" }
	elseif multiHouse then
		return { source = "bundled", ts = multiTs, label = "Bundled snapshot" }
	elseif type(live) == "table" and type(live.items) == "table" and NS.HouseKeyFromMeta(live.meta) == nil then
		-- Only an untagged snapshot counts as legacy data for this house; a snapshot tagged
		-- for a different house is not data for the requested house.
		return { source = "legacy", ts = MetaTimestamp(live.meta), label = "Single-house snapshot" }
	end
	return { source = "none", ts = 0, label = "No snapshot data" }
end

function NS.RefreshAllViews()
	if NS.UI and NS.UI.UpdateHeaderMeta then pcall(NS.UI.UpdateHeaderMeta, NS.UI) end
	if NS.OverviewTab and NS.OverviewTab.frame then
		if NS.OverviewTab.Refresh then pcall(NS.OverviewTab.Refresh, NS.OverviewTab) end
		if NS.OverviewTab.RenderVisibleRows then pcall(NS.OverviewTab.RenderVisibleRows, NS.OverviewTab) end
	end
	if NS.CraftsTab then
		if NS.CraftsTab.InvalidateCache then pcall(NS.CraftsTab.InvalidateCache, NS.CraftsTab) end
		if NS.CraftsTab.frame and NS.CraftsTab.Refresh then pcall(NS.CraftsTab.Refresh, NS.CraftsTab, true) end
	end
	if NS.FavoritesTab and NS.FavoritesTab.frame and NS.FavoritesTab.Refresh then
		pcall(NS.FavoritesTab.Refresh, NS.FavoritesTab)
	end
	if NS.BubbleTab and NS.BubbleTab.frame and NS.BubbleTab.Refresh then
		pcall(NS.BubbleTab.Refresh, NS.BubbleTab)
	end
	if NS.RaidTab and NS.RaidTab.frame and NS.RaidTab.Refresh then
		pcall(NS.RaidTab.Refresh, NS.RaidTab)
	end
	if NS.DashboardTab and NS.DashboardTab.frame and NS.DashboardTab.Refresh then
		pcall(NS.DashboardTab.Refresh, NS.DashboardTab)
	end
	if NS.SettingsTab and NS.SettingsTab.frame and NS.SettingsTab.Refresh then
		pcall(NS.SettingsTab.Refresh, NS.SettingsTab)
	end
	if NS.CraftQueue and NS.CraftQueue.RefreshAll then
		pcall(NS.CraftQueue.RefreshAll, NS.CraftQueue)
	end
	if NS.ProfessionOverlay then
		local PO = NS.ProfessionOverlay
		-- Drop the overlay's cached recipe index and profits for the previous house, then redraw
		if PO.Invalidate then pcall(PO.Invalidate, PO) end
		if PO.RefreshProfession then pcall(PO.RefreshProfession, PO) end
		if PO.RefreshTrainer then pcall(PO.RefreshTrainer, PO) end
		if PO.UpdateScanLabel then pcall(PO.UpdateScanLabel, PO) end
	end
end

function NS.SwitchHouse(region, set, faction, opts)
	local info = NS.GetHouseInfo(region, set, faction)
	if not info then return false, "Unknown realm/house" end
	if type(NS.db) ~= "table" then
		if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
		NS.db = UmbralMarketDB
	end

	local cinfo = NS.GetCharacterRealmInfo()
	local charKey = cinfo.charKey
	if type(NS.db.realmSelectionByChar) ~= "table" then NS.db.realmSelectionByChar = {} end
	if type(NS.db.previousRealmSelectionByChar) ~= "table" then NS.db.previousRealmSelectionByChar = {} end

	local prev = GetCharSelectionRecord(NS.db)
	local prevInfo = (type(prev) == "table") and NS.GetHouseInfo(prev.region, prev.set, prev.faction) or nil
	if prevInfo and prevInfo.key ~= info.key then
		local prevRec = {
			region = prevInfo.region,
			set = prevInfo.set,
			faction = prevInfo.faction,
			house = prevInfo.house,
		}
		NS.db.previousRealmSelectionByChar[charKey] = prevRec
		NS.db.previousRealmSelection = prevRec
	end

	local nowTs = (type(time) == "function" and time()) or 0
	local newRec = {
		region = info.region,
		set = info.set,
		faction = info.faction,
		house = info.house,
		label = info.label,
		confirmed = true,
		updatedAt = nowTs,
		charName = cinfo.name,
		realmName = cinfo.realm,
	}
	NS.db.realmSelectionByChar[charKey] = newRec
	-- Keep top-level realmSelection synced to the most-recently-active character so
	-- update_umbral_data.ps1 can always detect the active house in SavedVariables.
	NS.db.realmSelection = newRec

	if _decodedKey ~= info.key then
		NS.InvalidateDecodedHouse()
	end
	if NS.InvalidateTSMRealmCache then
		NS.InvalidateTSMRealmCache()
	end
	if NS.CraftQueue and NS.CraftQueue.InvalidateSummaryCache then
		NS.CraftQueue:InvalidateSummaryCache()
	end

	if NS.Engine and NS.Engine.Build then
		NS.Engine:Build()
	end
	NS.RefreshAllViews()
	if not (opts and opts.silent) and NS.Print then
		NS.Print("Switched auction house to " .. info.displayName .. ".")
	end
	return true, info
end

function NS.RevertHouse(opts)
	local prev = NS.GetPreviousHouse()
	if not prev then return false, "No previous realm selection" end
	return NS.SwitchHouse(prev.region, prev.set, prev.faction, opts)
end
