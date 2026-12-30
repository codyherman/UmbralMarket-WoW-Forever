-- GoldTracker: TSM4 live SavedVariables reader + native standalone gold/activity tracker & analytics API.
local _, NS = ...
local GT = {}
NS.GoldTracker = GT

local floor, abs, max, min = math.floor, math.abs, math.max, math.min

GT.TIMEFRAMES = {
	{ id = "1D",  label = "1D",  sec = 86400 },
	{ id = "1W",  label = "1W",  sec = 7 * 86400 },
	{ id = "1M",  label = "1M",  sec = 30 * 86400 },
	{ id = "3M",  label = "3M",  sec = 90 * 86400 },
	{ id = "6M",  label = "6M",  sec = 180 * 86400 },
	{ id = "1Y",  label = "1Y",  sec = 365 * 86400 },
	{ id = "ALL", label = "ALL", sec = nil },
}

local TF_SEC = {}
for _, tf in ipairs(GT.TIMEFRAMES) do
	TF_SEC[tf.id] = tf.sec
end

local MAX_NATIVE_LOG = 2000
local MAX_NATIVE_ACTIVITY = 1000
local SESSION_WINDOW_SEC = 300 -- 5-minute mailbox/AH grouping window

-- Internal lazy cache (rebuilt only when dirty or TSM data length changes)
local statsGen = 0 -- v1.1.0: bumped on each cache rebuild (item stats index)
local cache = {
	dirty = true,
	sig = nil,
	hasTSM = false,
	dataSource = "Live Tracking",
	realm = nil,
	faction = nil,
	charGold = {},      -- [charName] = copper
	charClass = {},     -- [charName] = classFile
	goldLogs = {},      -- [charName] = { { t = unixSec, v = copper }, ... } sorted by t asc
	sales = {},         -- { { itemID, qty, stack, unitPrice, copper, char, other, t, source }, ... }
	buys = {},          -- { { itemID, qty, stack, unitPrice, copper, char, other, t, source }, ... }
	cancelled = {},     -- { { itemID, qty, stack, char, t }, ... }
	expired = {},       -- { { itemID, qty, stack, char, t }, ... }
}

local function Now(override)
	if type(override) == "number" and override > 0 then return override end
	return (time and time()) or 0
end

local function CharacterRealmFactionKey()
	local realm, faction
	if type(GetRealmName) == "function" then
		local ok, r = pcall(GetRealmName)
		if ok and type(r) == "string" and r ~= "" then realm = r end
	end
	if type(UnitFactionGroup) == "function" then
		local ok, f = pcall(UnitFactionGroup, "player")
		if ok and type(f) == "string" and f ~= "" then faction = f end
	end
	if realm and faction then return realm .. "::" .. faction end
	if realm then return realm .. "::Unknown" end
	if faction then return "Unknown::" .. faction end
	return "__default__"
end

local function HasGoldData(tbl)
	if type(tbl) ~= "table" then return false end
	return (type(tbl.charGold) == "table" and next(tbl.charGold) ~= nil)
		or (type(tbl.goldLog) == "table" and next(tbl.goldLog) ~= nil)
		or (type(tbl.activity) == "table" and #tbl.activity > 0)
end

local function EnsureNativeDB()
	local db = NS.db
	if type(db) ~= "table" then
		if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
		db = UmbralMarketDB
		NS.db = db
	end
	local rfKey = CharacterRealmFactionKey()
	if type(db.goldTrackerByRealm) ~= "table" then db.goldTrackerByRealm = {} end
	-- One-time migration of legacy un-scoped db.goldTracker into the current character's realm/faction bucket
	if type(db.goldTracker) == "table" and not db.goldTracker.realmFactionKey then
		if HasGoldData(db.goldTracker) and not db.goldTrackerByRealm[rfKey] then
			db.goldTracker.realmFactionKey = rfKey
			db.goldTrackerByRealm[rfKey] = db.goldTracker
		end
	end
	local gt = db.goldTrackerByRealm[rfKey]
	if type(gt) ~= "table" then
		gt = { realmFactionKey = rfKey, charGold = {}, charClass = {}, goldLog = {}, activity = {} }
		db.goldTrackerByRealm[rfKey] = gt
	end
	gt.realmFactionKey = rfKey
	if type(gt.charGold) ~= "table" then gt.charGold = {} end
	if type(gt.charClass) ~= "table" then gt.charClass = {} end
	if type(gt.goldLog) ~= "table" then gt.goldLog = {} end
	if type(gt.activity) ~= "table" then gt.activity = {} end
	-- Keep db.goldTracker pointed at the character's realm/faction bucket for backward compatibility
	db.goldTracker = gt
	return gt
end

local function ParseItemID(itemString)
	if type(itemString) == "number" then return floor(itemString) end
	if type(itemString) ~= "string" then return nil end
	local id = itemString:match("^i:(%d+)") or itemString:match("item:(%d+)") or itemString:match("^(%d+)$")
	return id and tonumber(id) or nil
end

local function SplitCSVLine(line)
	local out = {}
	local n = 0
	local start = 1
	local len = #line
	while start <= len + 1 do
		local comma = line:find(",", start, true)
		n = n + 1
		if comma then
			out[n] = line:sub(start, comma - 1)
			start = comma + 1
		else
			out[n] = line:sub(start)
			break
		end
	end
	return out, n
end

local function NormalizeTimestamp(rawT)
	local n = tonumber(rawT)
	if not n or n <= 0 then return nil end
	-- TSM goldLog stores minute timestamps (~29,920,000); unix seconds are > 1,000,000,000
	if n < 100000000 then
		return floor(n * 60)
	end
	return floor(n)
end

local function ParseGoldLogCSV(csv, outPoints)
	if type(csv) ~= "string" or csv == "" then return end
	local first = true
	for line in csv:gmatch("[^\r\n]+") do
		if first then
			first = false
			-- If first line doesn't look like a header, parse it too
			if tonumber(line:match("^([^,]+)")) then
				local a, b = line:match("^([^,]+),([^,]+)")
				local t = NormalizeTimestamp(a)
				local v = tonumber(b)
				if t and v and v >= 0 then
					outPoints[#outPoints + 1] = { t = t, v = floor(v) }
				end
			end
		else
			local a, b = line:match("^([^,]+),([^,]+)")
			local t = NormalizeTimestamp(a)
			local v = tonumber(b)
			if t and v and v >= 0 then
				outPoints[#outPoints + 1] = { t = t, v = floor(v) }
			end
		end
	end
end

local function ParseTradeCSV(csv, target, isSale)
	if type(csv) ~= "string" or csv == "" then return end
	local first = true
	-- Header: itemString,stackSize,quantity,price,otherPlayer,player,time,source
	for line in csv:gmatch("[^\r\n]+") do
		if first then
			first = false
			if line:find("^itemString,") then
				-- skip header
			else
				local f = SplitCSVLine(line)
				local itemID = ParseItemID(f[1])
				local stack = tonumber(f[2]) or 1
				local qty = tonumber(f[3]) or 0
				local unitPrice = tonumber(f[4]) or 0
				local other = f[5] or ""
				local charName = f[6] or ""
				local t = NormalizeTimestamp(f[7])
				local src = f[8] or ""
				if t and qty > 0 and charName ~= "" then
					target[#target + 1] = {
						itemID = itemID,
						stack = stack,
						qty = qty,
						unitPrice = unitPrice,
						copper = floor(unitPrice * qty + 0.5),
						other = other,
						char = charName,
						t = t,
						source = src,
						isSale = isSale,
					}
				end
			end
		else
			local f = SplitCSVLine(line)
			local itemID = ParseItemID(f[1])
			local stack = tonumber(f[2]) or 1
			local qty = tonumber(f[3]) or 0
			local unitPrice = tonumber(f[4]) or 0
			local other = f[5] or ""
			local charName = f[6] or ""
			local t = NormalizeTimestamp(f[7])
			local src = f[8] or ""
			if t and qty > 0 and charName ~= "" then
				target[#target + 1] = {
					itemID = itemID,
					stack = stack,
					qty = qty,
					unitPrice = unitPrice,
					copper = floor(unitPrice * qty + 0.5),
					other = other,
					char = charName,
					t = t,
					source = src,
					isSale = isSale,
				}
			end
		end
	end
end

local function ParseCancelExpireCSV(csv, target)
	if type(csv) ~= "string" or csv == "" then return end
	local first = true
	-- Header: itemString,stackSize,quantity,player,time
	for line in csv:gmatch("[^\r\n]+") do
		if first then
			first = false
			if not line:find("^itemString,") then
				local f = SplitCSVLine(line)
				local itemID = ParseItemID(f[1])
				local stack = tonumber(f[2]) or 1
				local qty = tonumber(f[3]) or 0
				local charName = f[4] or ""
				local t = NormalizeTimestamp(f[5])
				if t and qty > 0 and charName ~= "" then
					target[#target + 1] = { itemID = itemID, stack = stack, qty = qty, char = charName, t = t }
				end
			end
		else
			local f = SplitCSVLine(line)
			local itemID = ParseItemID(f[1])
			local stack = tonumber(f[2]) or 1
			local qty = tonumber(f[3]) or 0
			local charName = f[4] or ""
			local t = NormalizeTimestamp(f[5])
			if t and qty > 0 and charName ~= "" then
				target[#target + 1] = { itemID = itemID, stack = stack, qty = qty, char = charName, t = t }
			end
		end
	end
end

local function NormRealm(name)
	if type(name) ~= "string" then return nil end
	return (name:lower():gsub("%s+", ""):gsub("'", ""):gsub("%-", ""))
end

-- Collect realm names that actually appear in TSM keys, with the faction used alongside them.
local function CollectTSMRealms(tsm)
	local realms = {} -- [realm] = faction or false
	local factions = {} -- [realm] = { [faction] = true }
	local function note(realm, faction)
		if not realm then return end
		if realms[realm] == nil then realms[realm] = false end
		if type(faction) == "string" and faction ~= "" then
			realms[realm] = realms[realm] or faction
			factions[realm] = factions[realm] or {}
			factions[realm][faction] = true
		end
	end
	for k in pairs(tsm) do
		if type(k) == "string" then
			local r = k:match("^r@([^@]+)@internalData@")
			if r then note(r, nil) end
			local _, f, r2 = k:match("^s@([^@]+) %- ([^@]+) %- ([^@]+)@internalData@")
			if r2 then note(r2, f) end
			local f3, r3 = k:match("^f@([^@]+) %- ([^@]+)@internalData@")
			if r3 then note(r3, f3) end
		end
	end
	return realms, factions
end

local function SoleFaction(factions, realm)
	local set = realm and factions and factions[realm]
	if type(set) ~= "table" then return nil end
	local only, n = nil, 0
	for f in pairs(set) do
		only = f
		n = n + 1
	end
	if n == 1 then return only end
	return nil
end

local function DetectRealmAndFaction(tsm)
	if NS.ResolveCharacterTSMRealm then
		local realm, faction = NS.ResolveCharacterTSMRealm(tsm)
		return realm or "Unknown", faction or "Unknown"
	end
	local realm = (type(GetRealmName) == "function" and GetRealmName()) or nil
	local faction = (type(UnitFactionGroup) == "function" and UnitFactionGroup("player")) or nil
	if realm == "" then realm = nil end
	if faction == "" then faction = nil end
	return realm or "Unknown", faction or "Unknown"
end

local function ComputeTSMSignature(tsm, realm, faction)
	if type(tsm) ~= "table" then return "none" end
	local rPrefix = "r@" .. realm .. "@internalData@"
	local fPrefix = "f@" .. faction .. " - " .. realm .. "@internalData@"
	local s1 = tsm[rPrefix .. "csvSales"] or tsm[fPrefix .. "csvSales"]
	local s2 = tsm[rPrefix .. "csvBuys"] or tsm[fPrefix .. "csvBuys"]
	local s3 = tsm[rPrefix .. "csvCancelled"] or tsm[fPrefix .. "csvCancelled"]
	local s4 = tsm[rPrefix .. "csvExpired"] or tsm[fPrefix .. "csvExpired"]
	local parts = {
		type(s1) == "string" and #s1 or 0,
		type(s2) == "string" and #s2 or 0,
		type(s3) == "string" and #s3 or 0,
		type(s4) == "string" and #s4 or 0,
	}
	local logLen = 0
	local moneySum = 0
	local suffix = " - " .. faction .. " - " .. realm .. "@internalData@"
	for k, v in pairs(tsm) do
		if type(k) == "string" and k:sub(1, 2) == "s@" then
			if k:find(suffix .. "goldLog", 1, true) and type(v) == "string" then
				logLen = logLen + #v
			elseif k:find(suffix .. "money", 1, true) and type(v) == "number" then
				moneySum = moneySum + v
			end
		end
	end
	parts[5] = logLen
	parts[6] = moneySum
	return table.concat(parts, ":")
end

GT.TSM_SIG_THROTTLE_SEC = 3.0

function GT:InvalidateCache()
	cache.dirty = true
	cache.lastCheckAt = 0
	if NS.InvalidateTSMRealmCache then NS.InvalidateTSMRealmCache() end
end

function GT:ResolveItem(itemID, fallbackName)
	local id = tonumber(itemID)
	if id and NS.Engine and NS.Engine.byId and NS.Engine.byId[id] then
		local it = NS.Engine.byId[id]
		return {
			itemID = id,
			name = it.name or fallbackName or ("Item #" .. id),
			icon = NS.IconPath(it.icon),
			quality = it.q or 1,
		}
	end
	if id then
		local name, _, quality, _, _, _, _, _, _, texture
		if C_Item and type(C_Item.GetItemInfo) == "function" then
			local ok, n, _, q, _, _, _, _, _, _, tex = pcall(C_Item.GetItemInfo, id)
			if ok and n then name, quality, texture = n, q, tex end
		end
		if not name and type(GetItemInfo) == "function" then
			local ok, n, _, q, _, _, _, _, _, _, tex = pcall(GetItemInfo, id)
			if ok and n then name, quality, texture = n, q, tex end
		end
		if name then
			return {
				itemID = id,
				name = name,
				icon = texture or "Interface\Icons\INV_Misc_QuestionMark",
				quality = quality or 1,
			}
		end
	end
	return {
		itemID = id,
		name = fallbackName or (id and ("Item #" .. id) or "Unknown Item"),
		icon = "Interface\Icons\INV_Misc_QuestionMark",
		quality = 1,
	}
end

local function DedupeAndSortLog(pts)
	if #pts <= 1 then return pts end
	table.sort(pts, function(a, b) return a.t < b.t end)
	local out = {}
	for i = 1, #pts do
		local p = pts[i]
		local prev = out[#out]
		if prev and floor(prev.t / 60) == floor(p.t / 60) then
			-- keep latest value in same minute
			prev.t = p.t
			prev.v = p.v
		else
			out[#out + 1] = p
		end
	end
	return out
end

-- ---------------------------------------------------------------------------
-- Canonical player name (WoW Forever RP names are "First Surname").
-- On WoW Forever, UnitName("player") returns the first name and the surname as a SECOND value,
-- so UnitName("player") alone can be just the first name while TSM stores the full RP name.
-- ---------------------------------------------------------------------------
local function SurnameSeparator()
	local c = Constants and Constants.CharacterNameSeparatorConsts
	local sep = c and c.CHARACTERNAME_SURNAME_SEPARATOR
	if type(sep) == "string" and sep ~= "" then return sep end
	return " "
end

local function StripRealm(name)
	if type(name) ~= "string" then return nil end
	local n = name:match("^([^%-]+)") or name
	n = n:gsub("^%s+", ""):gsub("%s+$", "")
	if n == "" then return nil end
	return n
end

-- Full name straight from the client, if it exposes the surname.
local function ClientFullName()
	local nameFns = { UnitNameUnmodified, UnitName }
	for i = 1, 2 do
		local fn = nameFns[i]
		if type(fn) == "function" then
			local ok, first, surname = pcall(fn, "player")
			if ok and type(first) == "string" and first ~= "" and type(surname) == "string" and surname ~= "" then
				return StripRealm(first .. SurnameSeparator() .. surname)
			end
		end
	end
	if type(UnitFullName) == "function" then
		local ok, n = pcall(UnitFullName, "player")
		n = ok and StripRealm(n) or nil
		if n and n:find(" ") then return n end
	end
	if type(GetUnitName) == "function" then
		for _, showServer in ipairs({ true, false }) do
			local ok, n = pcall(GetUnitName, "player", showServer)
			n = ok and StripRealm(n) or nil
			if n and n:find(" ") then return n end
		end
	end
	return nil
end

-- known: [name] = { money = copper or nil, lastT = unix or nil }
-- Returns canonicalName, rawShortName (rawShortName only when it differs and should be cleaned up)
function GT:ResolvePlayerName(known, liveMoney)
	if type(UnitName) ~= "function" then return nil end
	local raw = UnitName("player")
	if type(raw) ~= "string" or raw == "" then return nil end
	known = known or {}

	local full = ClientFullName()
	if full and full ~= raw then
		-- trust the client's full name; if TSM spells it differently only by case, use TSM's key
		if known[full] == nil then
			for k in pairs(known) do
				if type(k) == "string" and k:lower() == full:lower() then full = k; break end
			end
		end
		return full, raw
	end
	if raw:find(" ") then return raw end
	-- Only an exact key that came from TSM is a real character with just that first name.
	-- A native-only short key is the phantom duplicate this fix removes.
	if known[raw] ~= nil and known[raw].fromTSM then
		return raw
	end

	local prefix = raw .. " "
	local best, bestDiff, bestT
	for k, info in pairs(known) do
		if type(k) == "string" and k:sub(1, #prefix) == prefix then
			local money = info and info.money
			local diff = (type(money) == "number" and type(liveMoney) == "number") and abs(money - liveMoney) or 1e18
			local lastT = (info and info.lastT) or 0
			if not best or diff < bestDiff or (diff == bestDiff and lastT > bestT) then
				best, bestDiff, bestT = k, diff, lastT
			end
		end
	end
	if best then return best, raw end
	return raw
end

-- Build the known-character set from cache (TSM) + native store.
local function KnownCharacters(native)
	local known = {}
	local function Touch(name)
		if type(name) ~= "string" or name == "" then return nil end
		known[name] = known[name] or {}
		return known[name]
	end
	for name, v in pairs(cache.charGold) do local e = Touch(name); if e then e.fromTSM = true; if e.money == nil then e.money = v end end end
	for name, pts in pairs(cache.goldLogs) do
		local e = Touch(name)
		if e then e.fromTSM = true end
		if e and type(pts) == "table" and #pts > 0 then
			e.lastT = pts[#pts].t
			if e.money == nil then e.money = pts[#pts].v end
		end
	end
	if type(native) == "table" then
		for _, tbl in ipairs({ native.charGold, native.goldLog }) do
			if type(tbl) == "table" then for name in pairs(tbl) do Touch(name) end end
		end
		if type(native.charGold) == "table" then
			for name, v in pairs(native.charGold) do if known[name] and known[name].money == nil then known[name].money = v end end
		end
		if type(native.goldLog) == "table" then
			for name, log in pairs(native.goldLog) do
				local e = known[name]
				if e and type(log) == "table" and #log > 0 then
					local last = log[#log]
					local t = type(last) == "table" and NormalizeTimestamp(last[1] or last.t) or nil
					if t and (not e.lastT or t > e.lastT) then e.lastT = t end
				end
			end
		end
	end
	return known
end

-- Merge/delete a phantom short-name key ("First") into the canonical character ("First Last").
local function CleanPhantomName(native, raw, canon)
	if type(native) ~= "table" or not raw or not canon or raw == canon then return end
	if type(native.goldLog) == "table" and type(native.goldLog[raw]) == "table" then
		local dst = native.goldLog[canon]
		if type(dst) ~= "table" then dst = {}; native.goldLog[canon] = dst end
		local have = {}
		for i = 1, #dst do
			local e = dst[i]
			local t = type(e) == "table" and NormalizeTimestamp(e[1] or e.t)
			if t then have[floor(t / 60)] = true end
		end
		for i = 1, #native.goldLog[raw] do
			local e = native.goldLog[raw][i]
			if type(e) == "table" then
				local t = NormalizeTimestamp(e[1] or e.t)
				local v = tonumber(e[2] or e.v)
				if t and v and not have[floor(t / 60)] then
					dst[#dst + 1] = { floor(t / 60), floor(v) }
					have[floor(t / 60)] = true
				end
			end
		end
		table.sort(dst, function(a, b) return (a[1] or 0) < (b[1] or 0) end)
		while #dst > MAX_NATIVE_LOG do table.remove(dst, 1) end
		native.goldLog[raw] = nil
	end
	if type(native.charGold) == "table" then
		if native.charGold[canon] == nil and native.charGold[raw] ~= nil then
			native.charGold[canon] = native.charGold[raw]
		end
		native.charGold[raw] = nil
	end
	if type(native.charClass) == "table" then
		if native.charClass[canon] == nil and native.charClass[raw] ~= nil then
			native.charClass[canon] = native.charClass[raw]
		end
		native.charClass[raw] = nil
	end
	if type(native.activity) == "table" then
		for i = 1, #native.activity do
			local ev = native.activity[i]
			if type(ev) == "table" and ev.char == raw then ev.char = canon end
		end
	end
	-- drop phantom entries already merged into the session cache
	cache.charGold[raw] = nil
	cache.goldLogs[raw] = nil
	cache.charClass[raw] = nil
end

-- Canonical name for the logged-in player, using current cache + native data.
function GT:GetPlayerName()
	local native = EnsureNativeDB()
	local live = (type(GetMoney) == "function") and GetMoney() or nil
	local canon, raw = self:ResolvePlayerName(KnownCharacters(native), live)
	if canon and raw then CleanPhantomName(native, raw, canon) end
	return canon
end

function GT:EnsureLoaded()
	local tsm = rawget(_G, "TradeSkillMasterDB")
	local realm, faction = DetectRealmAndFaction(tsm)
	local now = (type(GetTime) == "function" and GetTime()) or nil
	local throttle = GT.TSM_SIG_THROTTLE_SEC or 3.0
	if not cache.dirty and cache.loaded and cache.tsm == tsm
		and cache.realm == realm and cache.faction == faction
		and now and cache.lastCheckAt and now >= cache.lastCheckAt
		and (now - cache.lastCheckAt) < throttle then
		return
	end
	local sig = ComputeTSMSignature(tsm, realm, faction)
	cache.lastCheckAt = now or 0
	if not cache.dirty and cache.loaded and cache.tsm == tsm
		and cache.sig == sig and cache.realm == realm and cache.faction == faction then
		return
	end

	cache.dirty = false
	cache.loaded = true
	cache.tsm = tsm
	statsGen = statsGen + 1
	cache.sig = sig
	cache.realm = realm
	cache.faction = faction
	cache.hasTSM = false
	cache.charGold = {}
	cache.charClass = {}
	cache.goldLogs = {}
	cache.sales = {}
	cache.buys = {}
	cache.cancelled = {}
	cache.expired = {}

	-- 1. Read TSM4 SavedVariables defensively
	local tsmGold, tsmLogs = {}, {}
	if type(tsm) == "table" then
		pcall(function()
			local rPrefix = "r@" .. realm .. "@internalData@"
			local fPrefix = "f@" .. faction .. " - " .. realm .. "@internalData@"
			local sSuffixLog = " - " .. faction .. " - " .. realm .. "@internalData@goldLog"
			local sSuffixMoney = " - " .. faction .. " - " .. realm .. "@internalData@money"

			-- Per-character goldLog & money (TSM4 s@<Char> - <Faction> - <Realm>@internalData@...)
			for k, v in pairs(tsm) do
				if type(k) == "string" and k:sub(1, 2) == "s@" then
					local logPos = k:find(sSuffixLog, 3, true)
					if logPos and logPos + #sSuffixLog - 1 == #k and type(v) == "string" then
						local charName = k:sub(3, logPos - 1)
						if charName ~= "" then
							local pts = cache.goldLogs[charName] or {}
							ParseGoldLogCSV(v, pts)
							if #pts > 0 then
								cache.goldLogs[charName] = pts
								cache.hasTSM = true
							end
						end
					else
						local monPos = k:find(sSuffixMoney, 3, true)
						if monPos and monPos + #sSuffixMoney - 1 == #k and type(v) == "number" then
							local charName = k:sub(3, monPos - 1)
							if charName ~= "" then
								cache.charGold[charName] = floor(v)
								cache.hasTSM = true
							end
						end
					end
				end
			end

			-- Fallback: f@<Faction> - <Realm>@internalData@goldLog (table or CSV)
			local fGoldLog = tsm[fPrefix .. "goldLog"]
			if type(fGoldLog) == "table" then
				for charName, csv in pairs(fGoldLog) do
					if type(charName) == "string" and type(csv) == "string" then
						local pts = cache.goldLogs[charName] or {}
						ParseGoldLogCSV(csv, pts)
						if #pts > 0 then
							cache.goldLogs[charName] = pts
							cache.hasTSM = true
						end
					end
				end
			end

			-- Realm accounting CSVs (with faction-scope fallback)
			local csvSales = tsm[rPrefix .. "csvSales"] or tsm[fPrefix .. "csvSales"]
			local csvBuys = tsm[rPrefix .. "csvBuys"] or tsm[fPrefix .. "csvBuys"]
			local csvCancelled = tsm[rPrefix .. "csvCancelled"] or tsm[fPrefix .. "csvCancelled"]
			local csvExpired = tsm[rPrefix .. "csvExpired"] or tsm[fPrefix .. "csvExpired"]

			if type(csvSales) == "string" and #csvSales > 0 then
				ParseTradeCSV(csvSales, cache.sales, true)
				if #cache.sales > 0 then cache.hasTSM = true end
			end
			if type(csvBuys) == "string" and #csvBuys > 0 then
				ParseTradeCSV(csvBuys, cache.buys, false)
				if #cache.buys > 0 then cache.hasTSM = true end
			end
			if type(csvCancelled) == "string" and #csvCancelled > 0 then
				ParseCancelExpireCSV(csvCancelled, cache.cancelled)
				if #cache.cancelled > 0 then cache.hasTSM = true end
			end
			if type(csvExpired) == "string" and #csvExpired > 0 then
				ParseCancelExpireCSV(csvExpired, cache.expired)
				if #cache.expired > 0 then cache.hasTSM = true end
			end
		end)
	end

	-- 1b. Snapshot the TSM-only per-character gold + logs for seeding into UmbralMarketDB
	if type(tsm) == "table" then
		for k, v in pairs(cache.charGold) do tsmGold[k] = v end
		for k, pts in pairs(cache.goldLogs) do
			local copy = {}
			for i = 1, #pts do copy[i] = pts[i] end
			tsmLogs[k] = copy
		end
	end

	-- 2. Merge native UmbralMarketDB.goldTracker data without double-counting
	local native = EnsureNativeDB()

	-- 2b. Canonical player name (full "First Surname"), and self-heal phantom short-name keys
	local canonMe, rawMe
	do
		local live = (type(GetMoney) == "function") and GetMoney() or nil
		canonMe, rawMe = self:ResolvePlayerName(KnownCharacters(native), live)
		if canonMe and rawMe then
			CleanPhantomName(native, rawMe, canonMe)
			for _, list in ipairs({ cache.sales, cache.buys, cache.cancelled, cache.expired }) do
				for i = 1, #list do
					if list[i].char == rawMe then list[i].char = canonMe end
				end
			end
		end
	end

	for charName, cls in pairs(native.charClass) do
		if type(charName) == "string" and type(cls) == "string" then
			cache.charClass[charName] = cls
		end
	end
	for charName, copper in pairs(native.charGold) do
		if type(charName) == "string" and type(copper) == "number" then
			if cache.charGold[charName] == nil then
				cache.charGold[charName] = floor(copper)
			end
		end
	end
	for charName, logArr in pairs(native.goldLog) do
		if type(charName) == "string" and type(logArr) == "table" then
			local pts = cache.goldLogs[charName] or {}
			for i = 1, #logArr do
				local entry = logArr[i]
				if type(entry) == "table" then
					local t = NormalizeTimestamp(entry[1] or entry.t)
					local v = tonumber(entry[2] or entry.v)
					if t and v and v >= 0 then
						pts[#pts + 1] = { t = t, v = floor(v) }
					end
				end
			end
			if #pts > 0 then
				cache.goldLogs[charName] = pts
			end
		end
	end

	-- Build dedupe sets for TSM activity so native activity doesn't double-count
	local seenSale, seenBuy, seenCancel, seenExpire = {}, {}, {}, {}
	local function KeyOf(charName, itemID, qty, t)
		return (charName or "") .. ":" .. tostring(itemID or 0) .. ":" .. tostring(qty or 0) .. ":" .. tostring(floor((t or 0) / 60))
	end
	for _, r in ipairs(cache.sales) do seenSale[KeyOf(r.char, r.itemID, r.qty, r.t)] = true end
	for _, r in ipairs(cache.buys) do seenBuy[KeyOf(r.char, r.itemID, r.qty, r.t)] = true end
	for _, r in ipairs(cache.cancelled) do seenCancel[KeyOf(r.char, r.itemID, r.qty, r.t)] = true end
	for _, r in ipairs(cache.expired) do seenExpire[KeyOf(r.char, r.itemID, r.qty, r.t)] = true end

	for i = 1, #native.activity do
		local ev = native.activity[i]
		if type(ev) == "table" and ev.t and ev.char then
			local k = KeyOf(ev.char, ev.itemID, ev.qty, ev.t)
			if ev.kind == "sale" and not seenSale[k] then
				seenSale[k] = true
				cache.sales[#cache.sales + 1] = {
					itemID = ev.itemID,
					name = ev.name,
					qty = ev.qty or 1,
					stack = ev.qty or 1,
					unitPrice = (ev.qty and ev.qty > 0) and floor((ev.copper or 0) / ev.qty) or (ev.copper or 0),
					copper = floor(ev.copper or 0),
					other = ev.other or "",
					char = ev.char,
					t = ev.t,
					source = ev.source or "Mail",
					isSale = true,
				}
			elseif ev.kind == "buy" and not seenBuy[k] then
				seenBuy[k] = true
				cache.buys[#cache.buys + 1] = {
					itemID = ev.itemID,
					name = ev.name,
					qty = ev.qty or 1,
					stack = ev.qty or 1,
					unitPrice = (ev.qty and ev.qty > 0) and floor((ev.copper or 0) / ev.qty) or (ev.copper or 0),
					copper = floor(ev.copper or 0),
					other = ev.other or "",
					char = ev.char,
					t = ev.t,
					source = ev.source or "Mail",
					isSale = false,
				}
			elseif ev.kind == "cancel" and not seenCancel[k] then
				seenCancel[k] = true
				cache.cancelled[#cache.cancelled + 1] = {
					itemID = ev.itemID,
					name = ev.name,
					qty = ev.qty or 1,
					stack = ev.qty or 1,
					char = ev.char,
					t = ev.t,
				}
			elseif ev.kind == "expire" and not seenExpire[k] then
				seenExpire[k] = true
				cache.expired[#cache.expired + 1] = {
					itemID = ev.itemID,
					name = ev.name,
					qty = ev.qty or 1,
					stack = ev.qty or 1,
					char = ev.char,
					t = ev.t,
				}
			end
		end
	end

	-- 3. Overlay live logged-in player's exact GetMoney()
	if type(UnitName) == "function" and type(GetMoney) == "function" then
		local me = canonMe
		local liveMoney = GetMoney()
		if me and me ~= "" and type(liveMoney) == "number" then
			cache.charGold[me] = floor(liveMoney)
			if type(UnitClass) == "function" then
				local _, cls = UnitClass("player")
				if cls then cache.charClass[me] = cls end
			end
		end
	end

	-- 3b. Canonicalize short RP names for EVERY character, not only the logged-in one.
	-- WoW Forever UnitName("player") can be just the first name, so native snapshots may be stored
	-- under the short name while TSM stores the full RP name. If the player is currently on an
	-- alt, the logged-in cleanup never sees that phantom, and All Characters would treat
	-- the short name as a separate character. Merge a short key into the full name when the match
	-- is unique, or when balances identify one candidate.
	do
		local names = {}
		for name in pairs(cache.charGold) do names[name] = true end
		for name in pairs(cache.goldLogs) do names[name] = true end
		for name in pairs(native.charGold) do names[name] = true end
		for name in pairs(native.goldLog) do names[name] = true end
		local shorts = {}
		for name in pairs(names) do
			if type(name) == "string" and name ~= "" and not name:find(" ") then
				shorts[#shorts + 1] = name
			end
		end
		table.sort(shorts)
		for _, raw in ipairs(shorts) do
			local prefix = raw .. " "
			local cands = {}
			for name in pairs(names) do
				if type(name) == "string" and name ~= raw and name:sub(1, #prefix) == prefix then
					cands[#cands + 1] = name
				end
			end
			local canon
			if #cands == 1 then
				canon = cands[1]
			elseif #cands > 1 then
				local rawMoney = cache.charGold[raw]
				if rawMoney == nil and type(native.charGold) == "table" then rawMoney = native.charGold[raw] end
				local best, bestDiff
				if type(rawMoney) == "number" then
					for _, name in ipairs(cands) do
						local m = cache.charGold[name]
						if type(m) == "number" then
							local diff = abs(m - rawMoney)
							if not best or diff < bestDiff then best, bestDiff = name, diff end
						end
					end
				end
				-- Only merge when the balance clearly identifies one character.
				if best and bestDiff <= 10000 then canon = best end
				if not canon then
					-- Fall back to gold-log agreement: the short key belongs to the full name
					-- whose recorded balances match it at the same minutes.
					local rawLog = cache.goldLogs[raw]
					if type(rawLog) == "table" and #rawLog > 0 then
						local bestScore, second = 0, 0
						local bestName
						for _, name in ipairs(cands) do
							local log = cache.goldLogs[name]
							local score = 0
							if type(log) == "table" then
								local byMin = {}
								for i = 1, #log do byMin[floor(log[i].t / 60)] = log[i].v end
								for i = 1, #rawLog do
									local v = byMin[floor(rawLog[i].t / 60)]
									if v ~= nil and abs(v - rawLog[i].v) <= 10000 then score = score + 1 end
								end
							end
							if score > bestScore then
								second = bestScore
								bestScore = score
								bestName = name
							elseif score > second then
								second = score
							end
						end
						if bestName and bestScore >= 1 and bestScore > second then canon = bestName end
					end
				end
			end
			if canon then
				CleanPhantomName(native, raw, canon)
				-- merge any cache-only short log that was not in native
				if cache.goldLogs[raw] then
					local dst = cache.goldLogs[canon] or {}
					for i = 1, #cache.goldLogs[raw] do dst[#dst + 1] = cache.goldLogs[raw][i] end
					cache.goldLogs[canon] = dst
					cache.goldLogs[raw] = nil
				end
				if cache.charGold[canon] == nil and cache.charGold[raw] ~= nil then
					cache.charGold[canon] = cache.charGold[raw]
				end
				cache.charGold[raw] = nil
				if cache.charClass[canon] == nil and cache.charClass[raw] ~= nil then
					cache.charClass[canon] = cache.charClass[raw]
				end
				cache.charClass[raw] = nil
				names[raw] = nil
				for _, list in ipairs({ cache.sales, cache.buys, cache.cancelled, cache.expired }) do
					for i = 1, #list do
						if list[i].char == raw then list[i].char = canon end
					end
				end
			end
		end
	end

	-- 4. Dedupe & sort each character's goldLog and ensure charGold exists for every character in goldLogs
	for charName, pts in pairs(cache.goldLogs) do
		pts = DedupeAndSortLog(pts)
		cache.goldLogs[charName] = pts
		if cache.charGold[charName] == nil and #pts > 0 then
			cache.charGold[charName] = pts[#pts].v
		end
	end

	cache.dataSource = cache.hasTSM and "TSM + Live" or "Live Tracking"

-- v1.1.0: per-item sale / buy stats for item tooltips ("Your avg sale" / "Your avg buy").
-- Indexed by itemID once per cache rebuild, so a hover is a single table lookup.
local itemStatsIndex, itemStatsSig = nil, nil
-- statsGen declared near the cache

local function AddStat(idx, list, qKey, tKey, aKey)
	for i = 1, #list do
		local r = list[i]
		local id = tonumber(r.itemID)
		local q = tonumber(r.qty) or 0
		if id and id > 0 and q > 0 then
			local e = idx[id]
			if not e then
				e = { soldQty = 0, totalSoldCopper = 0, avgSaleCopper = 0, boughtQty = 0, totalBoughtCopper = 0, avgBuyCopper = 0 }
				idx[id] = e
			end
			local total = tonumber(r.copper) or ((tonumber(r.unitPrice) or 0) * q)
			e[qKey] = e[qKey] + q
			e[tKey] = e[tKey] + total
		end
	end
end

local EMPTY_STATS = { soldQty = 0, avgSaleCopper = 0, totalSoldCopper = 0, boughtQty = 0, avgBuyCopper = 0, totalBoughtCopper = 0 }

-- Returns a copy: { soldQty, avgSaleCopper, totalSoldCopper, boughtQty, avgBuyCopper, totalBoughtCopper }
function GT:GetItemStats(itemID)
	itemID = tonumber(itemID)
	local ok = pcall(GT.EnsureLoaded, GT)
	if not ok or not itemID then
		local c = {}
		for k, v in pairs(EMPTY_STATS) do c[k] = v end
		return c
	end
	if not itemStatsIndex or itemStatsSig ~= statsGen then
		local idx = {}
		AddStat(idx, cache.sales or {}, "soldQty", "totalSoldCopper")
		AddStat(idx, cache.buys or {}, "boughtQty", "totalBoughtCopper")
		for _, e in pairs(idx) do
			if e.soldQty > 0 then e.avgSaleCopper = floor(e.totalSoldCopper / e.soldQty + 0.5) end
			if e.boughtQty > 0 then e.avgBuyCopper = floor(e.totalBoughtCopper / e.boughtQty + 0.5) end
		end
		itemStatsIndex, itemStatsSig = idx, statsGen
	end
	local e = itemStatsIndex[itemID] or EMPTY_STATS
	local c = {}
	for k, v in pairs(e) do c[k] = v end
	return c
end

	-- 5. Seed TSM gold history + balances into UmbralMarketDB.goldTracker so the data
	-- survives TSM being disabled or uninstalled later. Only rewrites when TSM data changed.
	-- v1.1.0 setting: autoImportTSM = false skips copying TSM gold history into UmbralMarketDB
	local autoImport = not (NS.GetSetting and NS.GetSetting("autoImportTSM") == false)
	if type(tsm) == "table" and autoImport then
		pcall(GT.SeedFromTSM, GT, native, tsmGold, tsmLogs)
		-- keep the logged-in character's saved balance equal to live GetMoney()
		if type(GetMoney) == "function" then
			local me, live = canonMe, GetMoney()
			if me and me ~= "" and type(live) == "number" then native.charGold[me] = floor(live) end
		end
	end
end

-- Merge TSM per-character balances and gold logs into the native store (dedupe by minute).
function GT:SeedFromTSM(native, tsmGold, tsmLogs)
	native = native or EnsureNativeDB()
	local parts = {}
	for name, v in pairs(tsmGold) do parts[#parts + 1] = name .. "=" .. tostring(v) end
	for name, pts in pairs(tsmLogs) do
		local last = pts[#pts]
		parts[#parts + 1] = name .. "#" .. #pts .. "@" .. tostring(last and last.t or 0) .. ":" .. tostring(last and last.v or 0)
	end
	if #parts == 0 then return false end
	table.sort(parts)
	local sig = table.concat(parts, "|")
	if native.tsmSeedSig == sig then return false end

	for name, v in pairs(tsmGold) do
		if type(name) == "string" and type(v) == "number" then
			native.charGold[name] = floor(v)
		end
	end

	for name, pts in pairs(tsmLogs) do
		if type(name) == "string" and type(pts) == "table" then
			local byMinute = {}
			local existing = native.goldLog[name]
			if type(existing) == "table" then
				for i = 1, #existing do
					local e = existing[i]
					if type(e) == "table" then
						local t = NormalizeTimestamp(e[1] or e.t)
						local v = tonumber(e[2] or e.v)
						if t and v then byMinute[floor(t / 60)] = { floor(t / 60), floor(v) } end
					end
				end
			end
			-- TSM values win for the same minute (they are the source being imported)
			for i = 1, #pts do
				local p = pts[i]
				if p.t and p.v then byMinute[floor(p.t / 60)] = { floor(p.t / 60), floor(p.v) } end
			end
			local merged = {}
			for _, e in pairs(byMinute) do merged[#merged + 1] = e end
			table.sort(merged, function(a, b) return a[1] < b[1] end)
			while #merged > MAX_NATIVE_LOG do table.remove(merged, 1) end
			native.goldLog[name] = merged
			if native.charGold[name] == nil and #merged > 0 then
				native.charGold[name] = merged[#merged][2]
			end
		end
	end

	native.tsmSeedSig = sig
	native.tsmSeededAt = Now()
	return true
end

function GT:GetDataSource()
	self:EnsureLoaded()
	return cache.dataSource, cache.hasTSM
end

-- Record a native gold snapshot for the currently logged-in character
function GT:RecordSnapshot(nowOverride)
	if type(UnitName) ~= "function" or type(GetMoney) ~= "function" then return end
	local money = GetMoney()
	local me = self:GetPlayerName()
	if not me or me == "" or type(money) ~= "number" then return end
	money = floor(money)

	local native = EnsureNativeDB()
	native.charGold[me] = money
	if type(UnitClass) == "function" then
		local _, cls = UnitClass("player")
		if cls then native.charClass[me] = cls end
	end

	local now = Now(nowOverride)
	if now <= 0 then
		cache.dirty = true
		return
	end
	local minute = floor(now / 60)
	local logArr = native.goldLog[me]
	if type(logArr) ~= "table" then
		logArr = {}
		native.goldLog[me] = logArr
	end
	local last = logArr[#logArr]
	if last and last[1] == minute then
		last[2] = money
	elseif not last or last[2] ~= money or (minute - last[1]) >= 60 then
		logArr[#logArr + 1] = { minute, money }
		if #logArr > MAX_NATIVE_LOG then
			table.remove(logArr, 1)
		end
	end
	cache.dirty = true
end

-- Record a native mail/AH activity entry (used when TSM is not installed or for live session capture)
function GT:RecordActivity(kind, itemID, name, qty, copper, other, nowOverride)
	if type(UnitName) ~= "function" then return end
	local me = self:GetPlayerName()
	if not me or me == "" then return end
	local native = EnsureNativeDB()
	local act = native.activity
	act[#act + 1] = {
		kind = kind,
		itemID = itemID,
		name = name,
		qty = qty or 1,
		copper = floor(copper or 0),
		other = other or "",
		char = me,
		t = Now(nowOverride),
		source = "Auction",
	}
	if #act > MAX_NATIVE_ACTIVITY then
		table.remove(act, 1)
	end
	cache.dirty = true
end

-- Returns sorted character list { { name, gold, classFile }, ... } and totalCopper across all characters
function GT:GetCharacters()
	self:EnsureLoaded()
	local list = {}
	local total = 0
	for name, gold in pairs(cache.charGold) do
		local g = floor(gold or 0)
		list[#list + 1] = {
			name = name,
			gold = g,
			classFile = cache.charClass[name],
		}
		total = total + g
	end
	table.sort(list, function(a, b)
		if a.gold ~= b.gold then return a.gold > b.gold end
		return a.name < b.name
	end)
	return list, total
end

local function MatchesChar(charFilter, charName)
	if not charFilter or charFilter == "" or charFilter == "ALL" then return true end
	return charName == charFilter
end

-- Build forward-filled combined gold series across selected character(s)
local function BuildFullGoldSeries(charFilter, now)
	local selectedChars = {}
	for name in pairs(cache.charGold) do
		if MatchesChar(charFilter, name) then
			selectedChars[#selectedChars + 1] = name
		end
	end
	for name in pairs(cache.goldLogs) do
		if MatchesChar(charFilter, name) and cache.charGold[name] == nil then
			selectedChars[#selectedChars + 1] = name
		end
	end
	if #selectedChars == 0 then return {}, 0 end

	-- Single character fast path
	if #selectedChars == 1 then
		local cname = selectedChars[1]
		local src = cache.goldLogs[cname] or {}
		local pts = {}
		for i = 1, #src do
			pts[i] = { t = src[i].t, v = src[i].v }
		end
		local cur = cache.charGold[cname] or (#pts > 0 and pts[#pts].v or 0)
		if now > 0 and (#pts == 0 or pts[#pts].t < now - 60 or pts[#pts].v ~= cur) then
			pts[#pts + 1] = { t = now, v = cur }
		end
		return pts, cur
	end

	-- Multi-character forward-fill merge: at every timestamp event, sum every character's latest known gold
	local events = {}
	local currentTotal = 0
	for _, cname in ipairs(selectedChars) do
		currentTotal = currentTotal + (cache.charGold[cname] or 0)
		local log = cache.goldLogs[cname]
		if log then
			for i = 1, #log do
				events[#events + 1] = { t = log[i].t, c = cname, v = log[i].v }
			end
		end
	end
	table.sort(events, function(a, b) return a.t < b.t end)

	local running = {}
	local sum = 0
	local pts = {}
	local i = 1
	local n = #events
	while i <= n do
		local t = events[i].t
		-- process all events at the same timestamp together
		while i <= n and events[i].t == t do
			local ev = events[i]
			local prev = running[ev.c] or 0
			sum = sum - prev + ev.v
			running[ev.c] = ev.v
			i = i + 1
		end
		pts[#pts + 1] = { t = t, v = sum }
	end

	if now > 0 and (#pts == 0 or pts[#pts].t < now - 60 or pts[#pts].v ~= currentTotal) then
		pts[#pts + 1] = { t = now, v = currentTotal }
	end

	-- All Characters: brief intra-day crashes that recover are usually gold that left one
	-- wallet before the receiving alt (or the same wallet, after a buy/sell cycle) was
	-- snapshotted again. They are not the account trend that Clean's daily close shows.
	-- Lift a point only when both the preceding and following day are clearly higher,
	-- so a sustained drop (gold actually spent and still gone) stays.
	if #selectedChars > 1 and #pts > 2 then
		local W = 24 * 3600
		local function MedianRange(a, b)
			local vals = {}
			for k = a, b do vals[#vals + 1] = pts[k].v end
			if #vals == 0 then return nil end
			table.sort(vals)
			return vals[floor((#vals + 1) / 2)]
		end
		local lifted = {}
		for i = 1, #pts do lifted[i] = pts[i].v end
		for i = 2, #pts - 1 do
			local t = pts[i].t
			local a = i - 1
			while a > 1 and pts[a - 1].t >= t - W do a = a - 1 end
			if pts[a].t < t - W then a = a + 1 end
			local b = i + 1
			while b < #pts and pts[b + 1].t <= t + W do b = b + 1 end
			if b <= #pts and pts[b].t > t + W then b = b - 1 end
			local pm = (a <= i - 1) and MedianRange(a, i - 1) or nil
			local fm = (b >= i + 1) and MedianRange(i + 1, b) or nil
			if pm and fm then
				local floorV = min(pm, fm)
				if pts[i].v < floorV * 0.7 and (floorV - pts[i].v) >= 20000 then
					lifted[i] = floorV
				end
			end
		end
		for i = 1, #pts do pts[i].v = lifted[i] end
	end

	return pts, currentTotal
end

-- Downsample preserving bucket min/max so chart stays crisp and fast
local function DownsampleSeries(pts, maxPts)
	local n = #pts
	if n <= maxPts then return pts end
	local out = { pts[1] }
	local interior = n - 2
	local buckets = floor((maxPts - 2) / 2)
	if buckets < 1 then buckets = 1 end
	local step = interior / buckets
	for b = 0, buckets - 1 do
		local s = 2 + floor(b * step)
		local e = 2 + floor((b + 1) * step) - 1
		if e >= n then e = n - 1 end
		if s <= e then
			local minP, maxP = pts[s], pts[s]
			for j = s + 1, e do
				if pts[j].v < minP.v then minP = pts[j] end
				if pts[j].v > maxP.v then maxP = pts[j] end
			end
			if minP == maxP then
				out[#out + 1] = minP
			elseif minP.t < maxP.t then
				out[#out + 1] = minP
				out[#out + 1] = maxP
			else
				out[#out + 1] = maxP
				out[#out + 1] = minP
			end
		end
	end
	out[#out + 1] = pts[n]
	return out
end

local function ValueAtTime(fullPts, targetT)
	if #fullPts == 0 then return 0 end
	if targetT <= fullPts[1].t then return fullPts[1].v end
	local lastV = fullPts[1].v
	for i = 1, #fullPts do
		if fullPts[i].t > targetT then break end
		lastV = fullPts[i].v
	end
	return lastV
end

local StartOfLocalDay

-- Returns { points, minV, maxV, high52w, low52w, dailyChange, currentGold, t0, t1, baseT0, baseT1, zoomed, rawCount }
-- v1.1.0 zoom: optional customStartT + customEndT slice the raw history to that window.
-- Backward compatible: if only the 3rd argument is given, it is treated as nowOverride (tests / refresh clock).
function GT:GetGoldSeries(charFilter, timeframeKey, customStartT, customEndT, nowOverride)
	self:EnsureLoaded()
	if customEndT == nil and type(customStartT) == "number" then
		nowOverride = customStartT
		customStartT = nil
	end
	local customZoom = type(customStartT) == "number" and type(customEndT) == "number" and customEndT > customStartT
	local now = Now(nowOverride)
	local fullPts, currentGold = BuildFullGoldSeries(charFilter, now)
	if #fullPts == 0 then
		return {
			points = {},
			minV = 0,
			maxV = 0,
			high52w = currentGold,
			low52w = currentGold,
			dailyChange = 0,
			currentGold = currentGold,
			t0 = now,
			t1 = now,
			baseT0 = now,
			baseT1 = now,
			zoomed = false,
			rawCount = 0,
		}
	end

	-- Determine effective "now" from latest point if time() is unavailable
	if now <= 0 then now = fullPts[#fullPts].t end

	-- 52-week high & low
	-- v1.1.0: 52W high / low use end-of-day closing totals (plus the live balance), so brief
	-- intraday spikes (buying sprees, gold in transit between alts) don't inflate the high.
	local cut52w = now - 365 * 86400
	local high52w, low52w
	local dayStart = StartOfLocalDay(max(cut52w, fullPts[1].t))
	while dayStart <= now do
		local closeT = min(dayStart + 86400, now)
		if closeT >= cut52w then
			local v = ValueAtTime(fullPts, closeT)
			if not high52w or v > high52w then high52w = v end
			if not low52w or v < low52w then low52w = v end
		end
		dayStart = dayStart + 86400
	end
	if currentGold then
		if not high52w or currentGold > high52w then high52w = currentGold end
		if not low52w or currentGold < low52w then low52w = currentGold end
	end
	high52w = high52w or currentGold
	low52w = low52w or currentGold

	-- Daily change (current gold minus gold 24h ago)
	local val24hAgo = ValueAtTime(fullPts, now - 86400)
	local dailyChange = currentGold - val24hAgo

	-- Slice to requested timeframe
	local span = TF_SEC[timeframeKey or "ALL"]
	local sliced = {}
	if span then
		local cutoff = now - span
		local anchorVal = ValueAtTime(fullPts, cutoff)
		local addedAnchor = false
		for i = 1, #fullPts do
			local p = fullPts[i]
			if p.t >= cutoff then
				if not addedAnchor and p.t > cutoff and fullPts[1].t < cutoff then
					sliced[#sliced + 1] = { t = cutoff, v = anchorVal }
				end
				addedAnchor = true
				sliced[#sliced + 1] = p
			end
		end
		if #sliced == 0 then
			sliced[1] = { t = cutoff, v = anchorVal }
			sliced[2] = { t = now, v = currentGold }
		end
	else
		for i = 1, #fullPts do sliced[i] = fullPts[i] end
	end

	-- Preset timeframe window (used by the chart to know the full span to zoom back out to)
	local baseT0 = sliced[1] and sliced[1].t or now
	local baseT1 = sliced[#sliced] and sliced[#sliced].t or now
	if span then
		baseT0 = now - span
		if fullPts[1].t > baseT0 then baseT0 = fullPts[1].t end
		baseT1 = now
	end

	local zoomed = false
	local rawCount = #sliced
	local exactT0, exactT1
	if customZoom then
		-- keep the exact requested window so the chart X axis runs from zoomStartT to zoomEndT
		local zs, ze = customStartT, customEndT
		if ze > zs then
			exactT0, exactT1 = zs, ze
			local z = {}
			-- carry the last known balance from right before zs so the line starts at the left edge
			local anchorVal = ValueAtTime(fullPts, zs)
			z[1] = { t = zs, v = anchorVal }
			for i = 1, #fullPts do
				local p = fullPts[i]
				if p.t > zs and p.t <= ze then
					z[#z + 1] = p
				end
			end
			-- carry the balance forward to the right edge when nothing changed after the last point in view
			local endVal = ValueAtTime(fullPts, ze)
			if #z == 0 or z[#z].t < ze then
				z[#z + 1] = { t = ze, v = endVal }
			end
			if #z == 1 then
				z[1] = { t = zs, v = endVal }
				z[2] = { t = ze, v = endVal }
			end
			sliced = z
			zoomed = true
			rawCount = #z
		end
	end

	-- Resolution: preset views keep the existing 160-point display. Zoomed windows show every raw point
	-- when they fit (<= 600), otherwise a finer min/max-preserving reduction (no smoothing, values unchanged).
	local maxPts = 160
	if zoomed then
		maxPts = (#sliced <= 600) and #sliced or 600
	end
	local pts = (#sliced <= maxPts) and sliced or DownsampleSeries(sliced, maxPts)
	local minV, maxV = pts[1].v, pts[1].v
	for i = 2, #pts do
		if pts[i].v < minV then minV = pts[i].v end
		if pts[i].v > maxV then maxV = pts[i].v end
	end

	return {
		points = pts,
		minV = minV,
		maxV = maxV,
		high52w = high52w,
		low52w = low52w,
		dailyChange = dailyChange,
		currentGold = currentGold,
		t0 = (zoomed and exactT0) or pts[1].t,
		t1 = (zoomed and exactT1) or pts[#pts].t,
		baseT0 = baseT0,
		baseT1 = baseT1,
		zoomed = zoomed,
		rawCount = rawCount,
	}
end

-- v1.1.0 Clean Bars: bucket size for the visible span.
function GT.BarBucketSeconds(spanSec)
	spanSec = spanSec or 0
	if spanSec <= 36 * 3600 then return 3600 end            -- hourly
	if spanSec <= 7 * 86400 then return 6 * 3600 end          -- 6-hour
	if spanSec <= 45 * 86400 then return 86400 end            -- daily
	if spanSec <= 180 * 86400 then return 7 * 86400 end       -- weekly
	return 14 * 86400                                         -- bi-weekly
end

-- Returns bars for the visible window, plus the same window metadata as GetGoldSeries.
-- Each bar: { t, tEnd, v (close), open, high, low, delta }
-- customStartT/customEndT follow GetGoldSeries rules (3rd arg alone = nowOverride).
function GT:GetGoldBars(charFilter, timeframeKey, customStartT, customEndT, nowOverride)
	local series = self:GetGoldSeries(charFilter, timeframeKey, customStartT, customEndT, nowOverride)
	if customEndT == nil and type(customStartT) == "number" then
		nowOverride = customStartT
	end
	local now = Now(nowOverride)
	local fullPts = BuildFullGoldSeries(charFilter, now)
	local bars = {}
	series.bars = bars
	if #fullPts == 0 then
		series.minV, series.maxV = 0, 0
		return series
	end
	local startT, endT = series.t0, series.t1
	if not startT or not endT or endT <= startT then
		startT, endT = fullPts[1].t, fullPts[#fullPts].t
	end
	if endT <= startT then endT = startT + 3600 end
	local span = endT - startT
	local bucket = GT.BarBucketSeconds(span)
	series.bucketSec = bucket

	-- align first bucket to a bucket boundary (local-time offset ignored; boundaries are even divisions of epoch)
	local firstStart = startT - (startT % bucket)
	local prevClose = ValueAtTime(fullPts, startT)
	local idx = 1
	local n = #fullPts
	local bs = firstStart
	while bs < endT do
		local be = bs + bucket
		local visStart = max(bs, startT)
		local visEnd = min(be, endT)
		local openV = (bs <= startT) and ValueAtTime(fullPts, startT) or prevClose
		local hi, lo = openV, openV
		-- advance through points inside (visStart, visEnd]
		while idx <= n and fullPts[idx].t <= visStart do idx = idx + 1 end
		while idx <= n and fullPts[idx].t <= visEnd do
			local v = fullPts[idx].v
			if v > hi then hi = v end
			if v < lo then lo = v end
			idx = idx + 1
		end
		local closeV = ValueAtTime(fullPts, visEnd)
		if closeV > hi then hi = closeV end
		if closeV < lo then lo = closeV end
		bars[#bars + 1] = {
			t = visStart,
			tEnd = visEnd,
			v = closeV,
			open = openV,
			high = hi,
			low = lo,
			delta = closeV - prevClose,
		}
		prevClose = closeV
		bs = be
	end
	if #bars > 0 then
		local mn, mx = bars[1].low, bars[1].high
		for i = 1, #bars do
			if bars[i].low < mn then mn = bars[i].low end
			if bars[i].high > mx then mx = bars[i].high end
		end
		series.minV, series.maxV = mn, mx
	end
	return series
end

-- v1.1.0 Clean line: adaptive bucket size for the visible span (like TSM's smoothed chart).
function GT.CleanBucketSeconds(spanSec)
	spanSec = spanSec or 0
	if spanSec > 90 * 86400 then return 7 * 86400 end
	if spanSec > 14 * 86400 then return 86400 end
	if spanSec > 3 * 86400 then return 6 * 3600 end
	if spanSec > 12 * 3600 then return 3600 end
	return 0 -- raw points
end

-- Returns the window metadata of GetGoldSeries, with points replaced by end-of-bucket gold totals
-- (carry-forward across empty buckets). series.clean = true; series.bucketSec = bucket (0 = raw).
function GT:GetGoldClean(charFilter, timeframeKey, customStartT, customEndT, nowOverride)
	local series = self:GetGoldSeries(charFilter, timeframeKey, customStartT, customEndT, nowOverride)
	if customEndT == nil and type(customStartT) == "number" then nowOverride = customStartT end
	local now = Now(nowOverride)
	local fullPts = BuildFullGoldSeries(charFilter, now)
	series.clean = true
	if #fullPts == 0 then series.bucketSec = 0; return series end
	local startT, endT = series.t0, series.t1
	if not startT or not endT or endT <= startT then startT, endT = fullPts[1].t, fullPts[#fullPts].t end
	local bucket = GT.CleanBucketSeconds(endT - startT)
	series.bucketSec = bucket
	if bucket <= 0 then
		-- raw detail: every raw point inside the window
		local raw = {}
		local anchor = ValueAtTime(fullPts, startT)
		raw[1] = { t = startT, v = anchor }
		for i = 1, #fullPts do
			local p = fullPts[i]
			if p.t > startT and p.t <= endT then raw[#raw + 1] = { t = p.t, v = p.v } end
		end
		if raw[#raw].t < endT then raw[#raw + 1] = { t = endT, v = ValueAtTime(fullPts, endT) } end
		series.points = raw
	else
		local off = 0
		if bucket >= 86400 then
			-- align day / week buckets to local midnight
			local mid = StartOfLocalDay(startT)
			off = mid % bucket
			if bucket == 7 * 86400 then off = mid % bucket end
		end
		local pts = {}
		local bs = startT - ((startT - off) % bucket)
		while bs < endT do
			local be = bs + bucket
			local visEnd = min(be, endT)
			-- point sits at the bucket end (or window end for the last, partial bucket)
			pts[#pts + 1] = { t = visEnd, v = ValueAtTime(fullPts, visEnd) }
			bs = be
		end
		-- start the line at the left edge with the balance known at the window start
		if #pts == 0 or pts[1].t > startT then
			table.insert(pts, 1, { t = startT, v = ValueAtTime(fullPts, startT) })
		end
		series.points = pts
	end
	local mn, mx = series.points[1].v, series.points[1].v
	for i = 2, #series.points do
		local v = series.points[i].v
		if v < mn then mn = v end
		if v > mx then mx = v end
	end
	series.minV, series.maxV = mn, mx
	return series
end

function StartOfLocalDay(ts)
	if type(date) == "function" then
		local ok, dt = pcall(date, "*t", ts)
		if ok and type(dt) == "table" and type(time) == "function" then
			dt.hour, dt.min, dt.sec = 0, 0, 0
			local ok2, mid = pcall(time, dt)
			if ok2 and type(mid) == "number" then return mid end
		end
	end
	return ts - (ts % 86400)
end

function GT:GetSummaryStats(charFilter, timeframeKey, nowOverride)
	self:EnsureLoaded()
	local now = Now(nowOverride)
	-- If running offline/mock without real time(), anchor to newest record timestamp
	if now <= 0 then
		for _, r in ipairs(cache.sales) do if r.t > now then now = r.t end end
		for _, r in ipairs(cache.buys) do if r.t > now then now = r.t end end
	end

	local span = TF_SEC[timeframeKey or "ALL"]
	local cutoff = span and (now - span) or 0
	local todayStart = StartOfLocalDay(now)

	local totalEarned = 0
	local totalSoldQty = 0
	local soldByItem = {}
	local topSaleCopper = 0
	local topSaleRec = nil
	local todaySales = 0
	local earliestT = nil

	for i = 1, #cache.sales do
		local r = cache.sales[i]
		if MatchesChar(charFilter, r.char) then
			if r.t >= todayStart then
				todaySales = todaySales + r.copper
			end
			if r.t >= cutoff then
				totalEarned = totalEarned + r.copper
				totalSoldQty = totalSoldQty + (r.qty or 0)
				if not earliestT or r.t < earliestT then earliestT = r.t end
				if r.copper > topSaleCopper then
					topSaleCopper = r.copper
					topSaleRec = r
				end
				if r.itemID then
					local agg = soldByItem[r.itemID]
					if not agg then
						agg = { itemID = r.itemID, name = r.name, copper = 0, qty = 0 }
						soldByItem[r.itemID] = agg
					end
					agg.copper = agg.copper + r.copper
					agg.qty = agg.qty + (r.qty or 0)
				end
			end
		end
	end

	local totalSpent = 0
	local totalBoughtQty = 0
	local boughtByItem = {}
	local topPurchaseCopper = 0
	local topPurchaseRec = nil
	local todayBuys = 0

	for i = 1, #cache.buys do
		local r = cache.buys[i]
		if MatchesChar(charFilter, r.char) then
			if r.t >= todayStart then
				todayBuys = todayBuys + r.copper
			end
			if r.t >= cutoff then
				totalSpent = totalSpent + r.copper
				totalBoughtQty = totalBoughtQty + (r.qty or 0)
				if not earliestT or r.t < earliestT then earliestT = r.t end
				if r.copper > topPurchaseCopper then
					topPurchaseCopper = r.copper
					topPurchaseRec = r
				end
				if r.itemID then
					local agg = boughtByItem[r.itemID]
					if not agg then
						agg = { itemID = r.itemID, name = r.name, copper = 0, qty = 0 }
						boughtByItem[r.itemID] = agg
					end
					agg.copper = agg.copper + r.copper
					agg.qty = agg.qty + (r.qty or 0)
				end
			end
		end
	end

	-- Compute active day span within the window (at least 1 day)
	local daysSpan = 1
	if earliestT and now > earliestT then
		local actualDays = (now - earliestT) / 86400
		if span then
			daysSpan = max(1, min(span / 86400, actualDays))
		else
			daysSpan = max(1, actualDays)
		end
	end

	local bestSold, bestBought = nil, nil
	for _, agg in pairs(soldByItem) do
		if not bestSold or agg.copper > bestSold.copper then bestSold = agg end
	end
	for _, agg in pairs(boughtByItem) do
		if not bestBought or agg.copper > bestBought.copper then bestBought = agg end
	end

	local function EnrichItem(agg)
		if not agg then return nil end
		local info = self:ResolveItem(agg.itemID, agg.name)
		return {
			itemID = agg.itemID,
			name = info.name,
			icon = info.icon,
			quality = info.quality,
			copper = agg.copper,
			qty = agg.qty,
		}
	end

	local topSaleItem = topSaleRec and EnrichItem({ itemID = topSaleRec.itemID, name = topSaleRec.name, copper = topSaleRec.copper, qty = topSaleRec.qty }) or nil
	local topPurchaseItem = topPurchaseRec and EnrichItem({ itemID = topPurchaseRec.itemID, name = topPurchaseRec.name, copper = topPurchaseRec.copper, qty = topPurchaseRec.qty }) or nil

	local totalProfit = totalEarned - totalSpent
	local profitMarginPct = (totalEarned > 0) and (totalProfit / totalEarned) or nil

	return {
		totalEarned = totalEarned,
		avgEarnedPerDay = floor(totalEarned / daysSpan + 0.5),
		topSoldItem = EnrichItem(bestSold),
		totalSpent = totalSpent,
		avgSpentPerDay = floor(totalSpent / daysSpan + 0.5),
		topBoughtItem = EnrichItem(bestBought),
		totalProfit = totalProfit,
		avgProfitPerDay = floor(totalProfit / daysSpan + 0.5),
		profitMarginPct = profitMarginPct,
		avgDailySalesCount = totalSoldQty / daysSpan,
		totalSoldQty = totalSoldQty,
		totalBoughtQty = totalBoughtQty,
		topSaleCopper = topSaleCopper,
		topSaleItem = topSaleItem,
		topPurchaseCopper = topPurchaseCopper,
		topPurchaseItem = topPurchaseItem,
		todayNetCopper = todaySales - todayBuys,
		todaySalesCopper = todaySales,
		todayBuysCopper = todayBuys,
		daysSpan = daysSpan,
	}
end

-- Returns grouped mailbox/AH activity sessions, newest first
function GT:GetActivityFeed(charFilter, categoryFilter, limit, nowOverride)
	self:EnsureLoaded()
	categoryFilter = categoryFilter or "all"
	limit = limit or 60

	local events = {}
	if categoryFilter == "all" or categoryFilter == "sales" then
		for i = 1, #cache.sales do
			local r = cache.sales[i]
			if MatchesChar(charFilter, r.char) then
				events[#events + 1] = {
					kind = "sale",
					char = r.char,
					t = r.t,
					itemID = r.itemID,
					name = r.name,
					qty = r.qty or 1,
					copper = r.copper or 0,
				}
			end
		end
	end
	if categoryFilter == "all" or categoryFilter == "buys" then
		for i = 1, #cache.buys do
			local r = cache.buys[i]
			if MatchesChar(charFilter, r.char) then
				events[#events + 1] = {
					kind = "buy",
					char = r.char,
					t = r.t,
					itemID = r.itemID,
					name = r.name,
					qty = r.qty or 1,
					copper = r.copper or 0,
				}
			end
		end
	end
	if categoryFilter == "all" then
		for i = 1, #cache.cancelled do
			local r = cache.cancelled[i]
			if MatchesChar(charFilter, r.char) then
				events[#events + 1] = {
					kind = "cancel",
					char = r.char,
					t = r.t,
					itemID = r.itemID,
					name = r.name,
					qty = r.qty or 1,
					copper = 0,
				}
			end
		end
		for i = 1, #cache.expired do
			local r = cache.expired[i]
			if MatchesChar(charFilter, r.char) then
				events[#events + 1] = {
					kind = "expire",
					char = r.char,
					t = r.t,
					itemID = r.itemID,
					name = r.name,
					qty = r.qty or 1,
					copper = 0,
				}
			end
		end
	end

	-- Sort newest first so we can group into 5-minute sessions per character and stop at limit
	table.sort(events, function(a, b) return a.t > b.t end)

	local sessions = {}
	local activeByChar = {}

	for i = 1, #events do
		local ev = events[i]
		local sess = activeByChar[ev.char]
		if not sess or (sess.minT - ev.t) > SESSION_WINDOW_SEC then
			if #sessions >= limit then
				-- We still allow older events to fold into existing open sessions, just don't create new ones
				sess = nil
			else
				sess = {
					character = ev.char,
					timestamp = ev.t,
					minT = ev.t,
					soldCount = 0,
					soldCopper = 0,
					boughtCount = 0,
					boughtCopper = 0,
					cancelledCount = 0,
					expiredCount = 0,
					netCopper = 0,
					_itemMap = {},
					items = {},
				}
				sessions[#sessions + 1] = sess
				activeByChar[ev.char] = sess
			end
		end

		if sess then
			if ev.t < sess.minT then sess.minT = ev.t end
			if ev.kind == "sale" then
				sess.soldCount = sess.soldCount + ev.qty
				sess.soldCopper = sess.soldCopper + ev.copper
				sess.netCopper = sess.netCopper + ev.copper
			elseif ev.kind == "buy" then
				sess.boughtCount = sess.boughtCount + ev.qty
				sess.boughtCopper = sess.boughtCopper + ev.copper
				sess.netCopper = sess.netCopper - ev.copper
			elseif ev.kind == "cancel" then
				sess.cancelledCount = sess.cancelledCount + ev.qty
			elseif ev.kind == "expire" then
				sess.expiredCount = sess.expiredCount + ev.qty
			end

			local ik = ev.kind .. ":" .. tostring(ev.itemID or ev.name or "?")
			local agg = sess._itemMap[ik]
			if not agg then
				agg = {
					kind = ev.kind,
					itemID = ev.itemID,
					name = ev.name,
					qty = 0,
					copper = 0,
				}
				sess._itemMap[ik] = agg
			end
			agg.qty = agg.qty + ev.qty
			agg.copper = agg.copper + ev.copper
		end
	end

	-- Finalize sorted item lists per session for tooltips
	for i = 1, #sessions do
		local s = sessions[i]
		local list = {}
		for _, agg in pairs(s._itemMap) do
			local info = self:ResolveItem(agg.itemID, agg.name)
			list[#list + 1] = {
				kind = agg.kind,
				itemID = agg.itemID,
				name = info.name,
				icon = info.icon,
				quality = info.quality,
				qty = agg.qty,
				copper = agg.copper,
			}
		end
		table.sort(list, function(a, b)
			if a.copper ~= b.copper then return a.copper > b.copper end
			return a.qty > b.qty
		end)
		s.items = list
		s._itemMap = nil
	end

	return sessions
end

-- WoW event hooks for native live tracking (only when running inside WoW)
if type(CreateFrame) == "function" then
	local evf = CreateFrame("Frame")
	evf:RegisterEvent("PLAYER_LOGIN")
	evf:RegisterEvent("PLAYER_MONEY")
	evf:RegisterEvent("MAIL_CLOSED")
	evf:RegisterEvent("AUCTION_HOUSE_CLOSED")
	evf:SetScript("OnEvent", function(_, event)
		pcall(function()
			GT:RecordSnapshot()
			GT:InvalidateCache()
			local dashShown = NS.DashboardTab and NS.DashboardTab.frame and NS.DashboardTab.frame:IsVisible()
			-- Load (and seed from TSM) once at login even if the Dashboard is never opened;
			-- on money/mail/AH events, defer full reload until the Dashboard or tooltip needs it.
			if event == "PLAYER_LOGIN" or dashShown then
				GT:EnsureLoaded()
			end
			if dashShown then
				NS.DashboardTab:Refresh()
			end
		end)
	end)

	-- Defensive standalone mail hooks (captures AH sales/buys/cancels/expires even without TSM)
	if type(hooksecurefunc) == "function" then
		pcall(function()
			if type(TakeInboxMoney) == "function" then
				hooksecurefunc("TakeInboxMoney", function(index)
					pcall(function()
						if type(GetInboxInvoiceInfo) ~= "function" then return end
						local invoiceType, itemName, playerName, bid, buyout, deposit, consignment = GetInboxInvoiceInfo(index)
						if invoiceType == "seller" then
							local _, _, _, _, money = GetInboxHeaderInfo(index)
							local net = (money and money > 0) and money or ((buyout or bid or 0) - (consignment or 0))
							if net > 0 then
								GT:RecordActivity("sale", nil, itemName, 1, net, playerName)
							end
						end
					end)
				end)
			end
			if type(TakeInboxItem) == "function" then
				hooksecurefunc("TakeInboxItem", function(index, attachIndex)
					pcall(function()
						if type(GetInboxInvoiceInfo) ~= "function" or type(GetInboxHeaderInfo) ~= "function" then return end
						local invoiceType, itemName, playerName, bid, buyout = GetInboxInvoiceInfo(index)
						local _, _, _, subject = GetInboxHeaderInfo(index)
						local name, itemID, _, count
						if type(GetInboxItem) == "function" then
							name, itemID, _, count = GetInboxItem(index, attachIndex or 1)
						end
						count = count or 1
						if invoiceType == "buyer" then
							GT:RecordActivity("buy", itemID, name or itemName, count, buyout or bid or 0, playerName)
						elseif type(subject) == "string" then
							local sl = subject:lower()
							if sl:find("cancelled") or sl:find("canceled") then
								GT:RecordActivity("cancel", itemID, name or itemName, count, 0, "")
							elseif sl:find("expired") then
								GT:RecordActivity("expire", itemID, name or itemName, count, 0, "")
							end
						end
					end)
				end)
			end
		end)
	end
end
