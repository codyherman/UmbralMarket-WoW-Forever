-- ItemTooltip: Umbral Market item hover lines (ported from the Alchemy Stocks tooltip), for every
-- item in the Umbral Market data, every profession's crafts, and anything you sold, bought or own.
-- Each line can be turned on or off in the Settings tab.
local _, NS = ...
local TT = {}
NS.ItemTooltip = TT

local floor, max = math.floor, math.max
local MUTED = "|cff8f8472"
local LABEL_R, LABEL_G, LABEL_B = 0.80, 0.75, 0.65
local UP, DOWN = "|cff4fd18b", "|cfff07a62"

local function Setting(key)
	if NS.GetSetting then return NS.GetSetting(key) end
	return true
end

local function Money(copper)
	if NS.FormatMoney then return NS.FormatMoney(copper) end
	return tostring(copper)
end

local function ItemIDFromLink(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end

-- ---------------------------------------------------------------------------
-- On hand: live bags (+ bank once the bank has been opened this session) and, when TSM is
-- loaded, TSM's saved bag / bank / mail / auction counts for every character on this realm.
-- ---------------------------------------------------------------------------
local bankSeen = false
TT.MarkBankSeen = function() bankSeen = true end

local function LiveCount(id, includeBank)
	local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
	if type(fn) ~= "function" then return nil end
	local ok, n = pcall(fn, id, includeBank and true or false)
	if ok and type(n) == "number" then return n end
	return nil
end

local function CurrentCharKey(db)
	local name, fullName, surname
	if NS.GetCharacterNames then
		name, fullName, surname = NS.GetCharacterNames()
	else
		if UnitName then name, surname = UnitName("player") end
		if (type(surname) ~= "string" or surname == "") and type(UnitNameUnmodified) == "function" then
			local ok, n2, s2 = pcall(UnitNameUnmodified, "player")
			if ok and type(s2) == "string" and s2 ~= "" then
				surname = s2
				if type(n2) == "string" and n2 ~= "" then name = name or n2 end
			end
		end
	end
	TT._surname = surname
	TT._fullName = fullName
	local realm, faction
	if NS.ResolveCharacterTSMRealm then
		realm, faction = NS.ResolveCharacterTSMRealm(db)
	else
		realm = GetRealmName and GetRealmName()
		faction = UnitFactionGroup and UnitFactionGroup("player")
	end
	if type(realm) ~= "string" or realm == "" then realm = nil end
	if type(faction) ~= "string" or faction == "" then faction = nil end
	if not (name and realm and faction) then return nil end
	return name, faction, realm
end

-- TradeSkillMasterDB is huge (price history etc.). Walking every key of it with a pattern match
-- for EVERY reagent lookup made each Shopping List / Queue refresh expensive, and a craft fires
-- several refreshes. Index the per-character inventory tables once per (db, realm, faction, char)
-- and reuse that short list.
local tsmInvIndex
local MarkCurrentChar
local BestBagMatch
local tsmVendorTables
local function HasResolvedMe(list)
	for _, e in ipairs(list) do
		if e.isMe then return true end
	end
	return false
end

local function TSMInventoryTables(db, me, faction, realm)
	if type(db) ~= "table" or type(realm) ~= "string" or realm == "" then return {} end
	local idx = tsmInvIndex
	local surname = TT._surname
	if idx and idx.db == db and idx.me == me and idx.faction == faction and idx.realm == realm and #idx.list > 0 then
		if not idx.meResolved or idx.surname ~= surname then
			MarkCurrentChar(idx.list, me, surname)
			idx.surname = surname
			idx.meResolved = HasResolvedMe(idx.list)
		end
		return idx.list
	end
	local list = {}
	for k, v in pairs(db) do
		if type(k) == "string" and type(v) == "table" then
			local who, fac, rl, field = k:match("^s@(.-) %- (.-) %- (.-)@internalData@(%a+)$")
			if who and rl and realm and rl:lower() == tostring(realm):lower()
				and (not faction or fac:lower() == tostring(faction):lower())
				and (field == "bagQuantity" or field == "bankQuantity" or field == "mailQuantity" or field == "auctionQuantity") then
				list[#list + 1] = { v = v, field = field, who = who }
			end
		end
	end
	MarkCurrentChar(list, me, surname)
	tsmInvIndex = { db = db, me = me, faction = faction, realm = realm, list = list, surname = surname, meResolved = HasResolvedMe(list) }
	return list
end

-- Live bag contents of the current character: { [itemID] = count }, or nil if bags can't be read.
local function LiveBagContents()
	local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
	local getID = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
	local getInfo = C_Container and C_Container.GetContainerItemInfo
	if type(numSlots) ~= "function" or (type(getID) ~= "function" and type(getInfo) ~= "function") then return nil end
	local out = {}
	for bag = 0, 5 do
		local ok, slots = pcall(numSlots, bag)
		if ok and type(slots) == "number" then
			for slot = 1, slots do
				local id, count
				if type(getInfo) == "function" then
					local ok2, info = pcall(getInfo, bag, slot)
					if ok2 and type(info) == "table" then id, count = tonumber(info.itemID), tonumber(info.stackCount) end
				end
				if not id and type(getID) == "function" then
					local ok3, v = pcall(getID, bag, slot)
					if ok3 then id = tonumber(v) end
				end
				if id then out[id] = (out[id] or 0) + (count or 1) end
			end
		end
	end
	return out
end

BestBagMatch = function(list, cands)
	local live = LiveBagContents()
	if not live or next(live) == nil then return nil end
	local scores, saved = {}, {}
	for _, w in ipairs(cands) do scores[w] = 0 end
	for _, e in ipairs(list) do
		if e.field == "bagQuantity" then
			local w = tostring(e.who or ""):lower()
			if scores[w] ~= nil then saved[w] = e.v end
		end
	end
	for _, w in ipairs(cands) do
		local t = saved[w]
		if type(t) == "table" then
			local score = 0
			for id, n in pairs(live) do
				local sn = tonumber(t["i:" .. id]) or 0
				if sn == n then score = score + 2 elseif sn > 0 then score = score + 1 end
			end
			scores[w] = score
		end
	end
	local best, bestScore, tie = nil, 0, false
	for _, w in ipairs(cands) do
		local sc = scores[w] or 0
		if sc > bestScore then best, bestScore, tie = w, sc, false
		elseif sc == bestScore and sc > 0 then tie = true end
	end
	if tie then return nil end
	return best
end

-- Which TSM character is the one logged in? TSM keys use the full RP name ("First Last") while
-- UnitName("player") can return only the first name ("First"). Match exactly, by first + surname
-- when the client gives one, or when exactly one saved character starts with "<first> ".
MarkCurrentChar = function(list, me, surname)
	local meL = tostring(me or ""):lower()
	local fullL = (type(surname) == "string" and surname ~= "") and (meL .. " " .. surname:lower()) or nil
	local exact = false
	for _, e in ipairs(list) do
		local w = tostring(e.who or ""):lower()
		if meL ~= "" and (w == meL or (fullL and w == fullL)) then exact = true end
	end
	local prefixOnly
	if not exact and meL ~= "" and not fullL then
		local seen, n, cands = {}, 0, {}
		for _, e in ipairs(list) do
			local w = tostring(e.who or ""):lower()
			if w:sub(1, #meL + 1) == meL .. " " and not seen[w] then
				seen[w] = true; n = n + 1; prefixOnly = w; cands[#cands + 1] = w
			end
		end
		if n ~= 1 then prefixOnly = nil end
		-- Several saved characters share this first name ("First Last" and "First Alt").
		-- Pick the one whose saved bag contents best match what is in your bags right now.
		if n > 1 then prefixOnly = BestBagMatch(list, cands) end
	end
	for _, e in ipairs(list) do
		local w = tostring(e.who or ""):lower()
		e.isMe = meL ~= "" and (w == meL or (fullL ~= nil and w == fullL) or (prefixOnly ~= nil and w == prefixOnly)) or false
	end
end

-- Settings > "Include alts" (default on). Off: only this character's own bags, bank, mail and auctions count.
local function IncludeAlts()
	if NS.GetSetting and NS.GetSetting("includeAlts") == false then return false end
	return true
end
TT.IncludeAlts = IncludeAlts

local function TSMInventory(id)
	local db = rawget(_G, "TradeSkillMasterDB")
	if type(db) ~= "table" then return nil end
	local me, faction, realm = CurrentCharKey(db)
	local parts = { bags = 0, bank = 0, mail = 0, ah = 0 }
	local foundMe, any = false, false
	local key = "i:" .. id
	local withAlts = IncludeAlts()
	for _, e in ipairs(TSMInventoryTables(db, me, faction, realm)) do
		do
			local v, field, isMe = e.v, e.field, e.isMe
			if withAlts or isMe then
				local n = tonumber(v[key]) or 0
				if field == "bagQuantity" then
					any = true
					if isMe then foundMe = true else parts.bags = parts.bags + n end
				elseif field == "bankQuantity" then
					any = true
					if isMe and bankSeen then foundMe = true else parts.bank = parts.bank + n end
				elseif field == "mailQuantity" then
					any = true; parts.mail = parts.mail + n
				elseif field == "auctionQuantity" then
					any = true; parts.ah = parts.ah + n
				end
			end
		end
	end
	if not any then return nil end
	-- current character: live counts win (bags always; bank only after the bank was opened)
	local liveBags = LiveCount(id, false) or 0
	parts.bags = parts.bags + liveBags
	if bankSeen then
		local liveAll = LiveCount(id, true) or liveBags
		parts.bank = parts.bank + math.max(0, liveAll - liveBags)
	end
	return parts
end

function TT:GetOnHand(id)
	local parts = TSMInventory(id)
	if not parts then
		local bags = LiveCount(id, false) or 0
		local all = LiveCount(id, true) or bags
		parts = { bags = bags, bank = math.max(0, all - bags), mail = 0, ah = 0 }
	end
	local total = parts.bags + parts.bank + parts.mail + parts.ah
	return total, parts
end

-- Per-character, per-location on-hand breakdown, using the same rules as GetOnHand:
-- current character bags are live; current bank is live once the bank was opened this session,
-- otherwise TSM's saved bank count; alts and mail / auctions come from TSM.
-- Returns { total = n, chars = { { name=, isMe=, bags=, bank=, mail=, ah= }, ... } } (current first).
function TT:GetOnHandLocations(id)
	id = tonumber(id)
	if not id then return { total = 0, chars = {} } end
	local me = UnitName and UnitName("player") or nil
	local chars, order = {}, {}
	local function Char(name, isMe)
		local k = tostring(name or "?"):lower()
		local c = chars[k]
		if not c then
			c = { name = name, isMe = isMe and true or false, bags = 0, bank = 0, mail = 0, ah = 0 }
			chars[k] = c
			order[#order + 1] = c
		end
		if isMe then c.isMe = true end
		return c
	end
	local db = rawget(_G, "TradeSkillMasterDB")
	local any = false
	local myName
	if type(db) == "table" then
		local meK, faction, realm = CurrentCharKey(db)
		local key = "i:" .. id
		for _, e in ipairs(TSMInventoryTables(db, meK, faction, realm)) do
			if not e.isMe and not IncludeAlts() then
				any = true
			else
			any = true
			local n = tonumber(e.v[key]) or 0
			local c = Char(e.who, e.isMe)
			if e.isMe then myName = e.who end
			if e.field == "bagQuantity" then
				if not e.isMe then c.bags = c.bags + n end
			elseif e.field == "bankQuantity" then
				if not (e.isMe and bankSeen) then c.bank = c.bank + n end
			elseif e.field == "mailQuantity" then
				c.mail = c.mail + n
			elseif e.field == "auctionQuantity" then
				c.ah = c.ah + n
			end
			end
		end
	end
	if not myName then
		myName = me or "You"
		if type(TT._surname) == "string" and TT._surname ~= "" and me then myName = me .. " " .. TT._surname end
	end
	local mine = Char(myName, true)
	mine.isMe = true
	local liveBags = LiveCount(id, false) or 0
	mine.bags = mine.bags + liveBags
	if any then
		if bankSeen then
			local liveAll = LiveCount(id, true) or liveBags
			mine.bank = mine.bank + math.max(0, liveAll - liveBags)
		end
	else
		local liveAll = LiveCount(id, true) or liveBags
		mine.bank = mine.bank + math.max(0, liveAll - liveBags)
	end
	local out, total = {}, 0
	for _, c in ipairs(order) do
		local n = c.bags + c.bank + c.mail + c.ah
		total = total + n
		if n > 0 then out[#out + 1] = c end
	end
	table.sort(out, function(a, b)
		if a.isMe ~= b.isMe then return a.isMe end
		return tostring(a.name):lower() < tostring(b.name):lower()
	end)
	return { total = total, chars = out }
end

local function OnHandText(total, p)
	local bits = {}
	if p.bags > 0 then bits[#bits + 1] = p.bags .. " bags" end
	if p.bank > 0 then bits[#bits + 1] = p.bank .. " bank" end
	if p.mail > 0 then bits[#bits + 1] = p.mail .. " mail" end
	if p.ah > 0 then bits[#bits + 1] = p.ah .. " AH" end
	local txt = tostring(total)
	if #bits > 0 then
		txt = txt .. "  " .. MUTED .. "(" .. table.concat(bits, ", ") .. ")|r"
	end
	return txt
end

-- ---------------------------------------------------------------------------
-- Craft profit: best profit per craft for any recipe that produces this item (any profession).
-- ---------------------------------------------------------------------------
-- Perf: index output item -> list of engine row REFERENCES (not copied profit numbers), so profit
-- that CraftsTab:ApplyVendorNet (or live re-pricing) writes in place on the same rows is read live.
-- Rebuilt when E.crafts / E.cooldowns are replaced or change length (house/data switches).
local craftProfitIndex = nil
local function CraftProfit(id)
	local E = NS.Engine
	if not E then return nil end
	local crafts = E.crafts or {}
	local cds = E.cooldowns or {}
	local idx = craftProfitIndex
	if not idx or idx.crafts ~= crafts or idx.cooldowns ~= cds
		or idx.nCrafts ~= #crafts or idx.nCooldowns ~= #cds then
		local byId = {}
		for _, list in ipairs({ crafts, cds }) do
			for i = 1, #list do
				local row = list[i]
				local rid = row and row.id
				if rid then
					local bucket = byId[rid]
					if bucket then
						bucket[#bucket + 1] = row
					else
						byId[rid] = { row }
					end
				end
			end
		end
		idx = { crafts = crafts, cooldowns = cds, nCrafts = #crafts, nCooldowns = #cds, byId = byId }
		craftProfitIndex = idx
	end
	local rows = idx.byId[id]
	if not rows then return nil end
	-- Best (highest) numeric profit among the recipes that produce this item, read live.
	local best
	for i = 1, #rows do
		local p = rows[i].profit
		if type(p) == "number" and (best == nil or p > best) then best = p end
	end
	return best
end

local function MyStats(id)
	local GT = NS.GoldTracker
	if not (GT and GT.GetItemStats) then return nil end
	local ok, st = pcall(GT.GetItemStats, GT, id)
	if ok and type(st) == "table" then return st end
	return nil
end

local function ShiftDown()
	if type(IsShiftKeyDown) ~= "function" then return false end
	local ok, v = pcall(IsShiftKeyDown)
	return ok and v and true or false
end

-- ---------------------------------------------------------------------------
-- v1.1.0: vendor buy price (what a vendor charges for one item).
-- Order: prices recorded from vendors you opened, TSM's vendorbuy price, TSM's saved
-- vendorItems table, then a small built-in list of common vendor goods.
-- ---------------------------------------------------------------------------
TT.VENDOR_PRICES = {
	[3371] = 4, [3372] = 200, [8925] = 2000,            -- vials (same as Alchemy Stocks)
	[2320] = 10, [2321] = 100, [4291] = 500, [8343] = 2000, [14341] = 5000, -- thread
	[4289] = 50,                                        -- salt
	[2880] = 100, [3466] = 2000,                        -- flux
	[3857] = 500,                                       -- coal
	[4470] = 38,                                        -- simple wood
	[2604] = 50, [2325] = 1000,                         -- dyes
	[8766] = 800,                                       -- Morning Glory Dew
}

local function Positive(v)
	v = tonumber(v)
	if v and v > 0 then return v end
	return nil
end

function TT:GetVendorBuy(id)
	id = tonumber(id)
	if not id then return nil end
	local db = rawget(_G, "UmbralMarketDB")
	if type(db) == "table" and type(db.vendorPrices) == "table" then
		local v = Positive(db.vendorPrices[id])
		if v then return v, "recorded" end
	end
	local api = rawget(_G, "TSM_API")
	if type(api) == "table" and type(api.GetCustomPriceValue) == "function" then
		local ok, v = pcall(api.GetCustomPriceValue, "vendorbuy", "i:" .. id)
		v = ok and Positive(v) or nil
		if v then return v, "tsm" end
	end
	local tsm = rawget(_G, "TradeSkillMasterDB")
	if type(tsm) == "table" then
		-- Same idea as the inventory index: find TSM's vendorItems tables once, not on every lookup.
		local vt = tsmVendorTables
		if not vt or vt.db ~= tsm or #vt.list == 0 then
			local list = {}
			for k, t in pairs(tsm) do
				if type(k) == "string" and type(t) == "table" and k:find("@internalData@vendorItems", 1, true) then
					list[#list + 1] = t
				end
			end
			vt = { db = tsm, list = list }
			tsmVendorTables = vt
		end
		for _, t in ipairs(vt.list) do
			local v = Positive(t["i:" .. id])
			if v then return v, "tsm" end
		end
	end
	local v = TT.VENDOR_PRICES[id]
	if v then return v, "builtin" end
	return nil
end

-- v1.1.0: shared vendor buy price lookup (tooltip "Vendor buy" + Crafts "Vendor net").
-- Returns copper per unit and the source ("recorded" | "tsm" | "builtin"), or nil.
function NS.GetVendorBuyPrice(itemID)
	return TT:GetVendorBuy(itemID)
end

-- Record unit prices of everything a vendor sells for plain gold (no extended cost).
-- WoW Forever 1.60.1 (modern client): the global GetMerchantItemInfo is gone; merchant item data comes
-- from C_MerchantFrame.GetItemInfo(index), which returns a table
-- { name, texture, price, stackCount, numAvailable, isPurchasable, isUsable, hasExtendedCost, ... }.
-- Legacy clients return those fields as separate values from GetMerchantItemInfo, where the 8th value
-- (not the 7th, which is isUsable) is the extended-cost flag. Same reading rules as CraftQueue.lua.
local function ReadMerchantPrice(cinfo, infoFn, i)
	if type(cinfo) == "function" then
		local ok, info = pcall(cinfo, i)
		if ok and type(info) == "table" then
			return info.price, info.stackCount, info.hasExtendedCost and true or false
		end
	end
	if type(infoFn) == "function" then
		local ok, a, _, price, quantity, _, _, _, extendedCost = pcall(infoFn, i)
		if not ok then return nil end
		if type(a) == "table" then
			return a.price, a.stackCount, a.hasExtendedCost and true or false
		end
		return price, quantity, (extendedCost and extendedCost ~= 0) and true or false
	end
	return nil
end

local function MerchantItemIDFor(idFn, linkFn, i)
	local id
	if type(idFn) == "function" then
		local okI, mid = pcall(idFn, i)
		if okI then id = tonumber(mid) end
	end
	if not id and type(linkFn) == "function" then
		local okL, link = pcall(linkFn, i)
		if okL and type(link) == "string" then
			id = tonumber(link:match("item:(%d+)"))
			if not id then
				local ci = rawget(_G, "C_Item")
				if type(ci) == "table" and type(ci.GetItemInfoInstant) == "function" then
					local okS, sid = pcall(ci.GetItemInfoInstant, link)
					if okS then id = tonumber(sid) end
				end
			end
		end
	end
	return id
end

function TT:ScanMerchant()
	local numFn = rawget(_G, "GetMerchantNumItems")
	local infoFn = rawget(_G, "GetMerchantItemInfo")
	local linkFn = rawget(_G, "GetMerchantItemLink")
	local idFn = rawget(_G, "GetMerchantItemID")
	local costInfoFn = rawget(_G, "GetMerchantItemCostInfo")
	local cm = rawget(_G, "C_MerchantFrame")
	local cinfo = (type(cm) == "table") and cm.GetItemInfo or nil
	if type(numFn) ~= "function" then return 0 end
	if type(cinfo) ~= "function" and type(infoFn) ~= "function" then return 0 end
	if type(linkFn) ~= "function" and type(idFn) ~= "function" then return 0 end
	local db = rawget(_G, "UmbralMarketDB")
	if type(db) ~= "table" then return 0 end
	if type(db.vendorPrices) ~= "table" then db.vendorPrices = {} end
	local okN, n = pcall(numFn)
	if not okN or type(n) ~= "number" then return 0 end
	local stored = 0
	for i = 1, n do
		local price, quantity, extendedCost = ReadMerchantPrice(cinfo, infoFn, i)
		if not extendedCost and type(costInfoFn) == "function" then
			local okC, costCount = pcall(costInfoFn, i)
			if okC and type(costCount) == "number" and costCount > 0 then extendedCost = true end
		end
		if type(price) == "number" and price > 0 and not extendedCost then
			local id = MerchantItemIDFor(idFn, linkFn, i)
			if id then
				local q = (type(quantity) == "number" and quantity >= 1) and quantity or 1
				db.vendorPrices[id] = math.floor(price / q)
				stored = stored + 1
			end
		end
	end
	return stored
end
TT.ScanMerchant = TT.ScanMerchant

TT.DEFAULT_ORDER = { "price", "avg7d", "sold", "myAvgSale", "myAvgBuy", "onHand", "vendorBuy", "craftProfit" }

-- Read stack count from a bag/slot if its item matches `expectId` (guards against false positives).
local function BagSlotCount(bag, slot, expectId)
	if type(bag) ~= "number" or type(slot) ~= "number" or slot < 1 then return nil end
	if C_Container and type(C_Container.GetContainerItemInfo) == "function" then
		local ok, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
		if ok and type(info) == "table" and type(info.stackCount) == "number" and info.stackCount > 0 then
			if not expectId or info.itemID == expectId or ItemIDFromLink(info.hyperlink) == expectId then
				return info.stackCount
			end
		end
	elseif type(GetContainerItemInfo) == "function" then
		local ok, _, count, _, _, _, _, link, _, _, itemID = pcall(GetContainerItemInfo, bag, slot)
		if ok and type(count) == "number" and count > 0 then
			if not expectId or itemID == expectId or ItemIDFromLink(link) == expectId then
				return count
			end
		end
	end
	return nil
end

-- Determine the hovered item's stack size from the tooltip or its owner frame (Blizzard bags, BetterBags, etc.).
function TT:GetHoveredStackCount(tooltip, id)
	if type(tooltip) ~= "table" then return 1 end
	if rawget(tooltip, "_umbralStackItem") == id and type(rawget(tooltip, "_umbralStackCount")) == "number" then
		return max(1, floor(tooltip._umbralStackCount))
	end
	local owner = type(tooltip.GetOwner) == "function" and tooltip:GetOwner() or nil
	if type(owner) == "table" then
		-- BetterBags item button data
		local d = rawget(owner, "data")
		if type(d) == "table" then
			local ii = rawget(d, "itemInfo")
			if type(ii) == "table" and type(ii.currentItemCount) == "number" and ii.currentItemCount > 0 then
				if not id or not ii.itemID or ii.itemID == id then
					return floor(ii.currentItemCount)
				end
			end
			if type(d.bagid) == "number" and type(d.slotid) == "number" then
				local c = BagSlotCount(d.bagid, d.slotid, id)
				if c then
					tooltip._umbralBag, tooltip._umbralSlot = d.bagid, d.slotid
					return floor(c)
				end
			end
		end
		-- Standard / BetterBags container button methods or fields
		local bag = (type(owner.GetBagID) == "function" and select(2, pcall(owner.GetBagID, owner))) or rawget(owner, "bagID")
		local slot = (type(owner.GetSlotID) == "function" and select(2, pcall(owner.GetSlotID, owner))) or rawget(owner, "slotID")
		if type(bag) == "number" and type(slot) == "number" then
			local c = BagSlotCount(bag, slot, id)
			if c then
				tooltip._umbralBag, tooltip._umbralSlot = bag, slot
				return floor(c)
			end
		end
		-- Classic Blizzard ContainerFrameItemButton / BankFrameItemButton (parent:GetID() = bag, self:GetID() = slot)
		local parent = type(owner.GetParent) == "function" and owner:GetParent() or nil
		if type(parent) == "table" and type(parent.GetID) == "function" and type(owner.GetID) == "function" then
			local okB, pBag = pcall(parent.GetID, parent)
			local okS, oSlot = pcall(owner.GetID, owner)
			if okB and okS and type(pBag) == "number" and type(oSlot) == "number" and oSlot >= 1 then
				local c = BagSlotCount(pBag, oSlot, id)
				if c then
					tooltip._umbralBag, tooltip._umbralSlot = pBag, oSlot
					return floor(c)
				end
			end
		end
		-- Generic fallback: button.count or button.Count:GetText()
		local direct = rawget(owner, "count") or rawget(owner, "itemCount")
		if type(direct) == "number" and direct > 1 and direct <= 9999 then
			return floor(direct)
		end
		local countFS = rawget(owner, "Count")
		if type(countFS) == "table" and type(countFS.GetText) == "function" then
			local okT, txt = pcall(countFS.GetText, countFS)
			local n = okT and tonumber(txt) or nil
			if n and n > 1 and n <= 9999 then return floor(n) end
		end
	end
	return 1
end

-- Builds the lines without drawing; returns a list of { left, right } or nil when nothing to show.
function TT:BuildLines(id, stackCount)
	id = tonumber(id)
	if not id then return nil end
	if Setting("tooltipEnabled") == false then return nil end
	if Setting("tooltipShiftOnly") == true and not ShiftDown() then return nil end
	local mult = 1
	if ShiftDown() and type(stackCount) == "number" and stackCount > 1 then
		mult = floor(stackCount)
	end
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	local item = E and E.byId and E.byId[id] or nil
	local livePrice, liveQty, liveAge, isLive
	if NS.GetLivePrice then livePrice, liveQty, liveAge, isLive = NS.GetLivePrice(id) end
	-- v1.1.0: Settings > Price Sources priority (defaults reproduce the live-then-snapshot price)
	local prefPrice, prefSrc, prefMeta
	local customSrc = false
	if NS.GetPreferredPrice then
		local ok, p, src, meta = pcall(NS.GetPreferredPrice, id, item and item.mkt or nil)
		if ok then prefPrice, prefSrc, prefMeta = p, src, meta end
		customSrc = NS.IsDefaultPriceSources ~= nil and not NS.IsDefaultPriceSources()
	end
	if customSrc then
		isLive = prefSrc == "live" and prefPrice ~= nil
	end
	local st = MyStats(id)
	local profit = CraftProfit(id)
	local total, parts = self:GetOnHand(id)
	local vendorBuy = NS.GetVendorBuyPrice and NS.GetVendorBuyPrice(id) or self:GetVendorBuy(id)
	local known = item ~= nil or isLive or (prefPrice ~= nil) or profit ~= nil or (st and (st.soldQty > 0 or st.boughtQty > 0)) or (total or 0) > 0
		or (vendorBuy ~= nil and Setting("tooltipShowVendorBuy") ~= false)
	if not known then return nil end

	local lines = {}
	local activeRaw = NS.GetMarketData()
	local meta = (E and E.meta) or (type(activeRaw) == "table" and activeRaw.meta) or {}
	local ts = meta.scanned or meta.ts or meta.generatedAt
	local age
	if isLive then
		local lbl = (NS.UmbralScan and NS.UmbralScan.FormatLiveAge) and NS.UmbralScan:FormatLiveAge(liveAge) or "Live"
		age = UP .. lbl .. "|r"
	elseif (prefSrc == "tsm" or prefSrc == "auctionator") and prefMeta and prefMeta.label then
		age = MUTED .. prefMeta.label .. "|r"
	else
		age = (ts and NS.FormatAgo) and (MUTED .. NS.FormatAgo(ts) .. "|r") or ""
	end
	local hdrLeft = (mult > 1) and ("|cfff3c95fTradewind|r " .. MUTED .. "(x" .. mult .. ")|r") or "|cfff3c95fTradewind|r"
	lines[#lines + 1] = { hdrLeft, age }

	-- v1.1.0: each enabled line is built by key, then drawn in the user's tooltipOrder.
	local built = {}
	local effPrice = (isLive and livePrice) or (item and item.mkt) or 0
	if prefPrice and prefPrice > 0 then
		effPrice = prefPrice
	elseif customSrc then
		effPrice = 0
	end
	if Setting("tooltipShowPrice") ~= false and effPrice > 0 then
		-- v1.1.0 polish: the % vs 7d now sits on the 7-day average line
		built.price = { "AH Price", Money(effPrice * mult) }
	end
	if item and Setting("tooltipShow7d") ~= false and (item.weekMed or 0) > 0 then
		local txt = Money(item.weekMed * mult)
		local weekMed = item.weekMed or 0
		local pctVal = (isLive and effPrice > 0) and ((effPrice / weekMed) - 1) or item.pct
		local effQty = (isLive and (liveQty or 0) > 0) and liveQty or (item.qty or 0)
		local pctTxt
		if type(pctVal) == "number" and effPrice > 0 and Setting("tooltipShowPct") ~= false then
			local pct = pctVal * 100
			local col = pct >= 0 and UP or DOWN
			pctTxt = col .. string.format("%+.1f%%", pct) .. "|r"
		end
		if pctTxt and effQty > 0 then
			txt = txt .. "  " .. MUTED .. "(|r" .. pctTxt .. MUTED .. " · " .. tostring(floor(effQty)) .. " listed)|r"
		elseif pctTxt then
			txt = txt .. "  " .. MUTED .. "(|r" .. pctTxt .. MUTED .. ")|r"
		elseif effQty > 0 then
			txt = txt .. "  " .. MUTED .. "(" .. tostring(floor(effQty)) .. " listed)|r"
		end
		built.avg7d = { "7-day average", txt }
	end
	if item and Setting("tooltipShowSold") ~= false and (item.spd or 0) > 0 then
		built.sold = { "Sold per day", string.format("%.1f", item.spd) }
	end
	if st and Setting("tooltipShowMyAvgSale") ~= false and (st.soldQty or 0) > 0 then
		built.myAvgSale = { "Your avg sale", Money(st.avgSaleCopper * mult) }  -- counts live in the Ledger
	end
	if st and Setting("tooltipShowMyAvgBuy") ~= false and (st.boughtQty or 0) > 0 then
		built.myAvgBuy = { "Your avg buy", Money(st.avgBuyCopper * mult) }  -- counts live in the Ledger
	end
	if Setting("tooltipShowOnHand") ~= false and (total or 0) > 0 then
		built.onHand = { "On hand", OnHandText(total, parts) }
	end
	if vendorBuy and Setting("tooltipShowVendorBuy") ~= false then
		built.vendorBuy = { "Vendor buy", Money(vendorBuy * mult) }
	end
	if profit ~= nil and Setting("tooltipShowCraftProfit") ~= false then
		local col = profit < 0 and DOWN or UP
		built.craftProfit = { "Profit per craft", col .. Money(profit * mult) .. "|r" }
	end
	local order = NS.GetTooltipOrder and NS.GetTooltipOrder() or TT.DEFAULT_ORDER
	for _, key in ipairs(order) do
		if built[key] then lines[#lines + 1] = built[key] end
	end
	if #lines <= 1 then return nil end
	return lines
end

-- Per-tooltip guard: one block per tooltip pass. Cleared when the tooltip is cleared or hidden.
function TT:Add(tooltip, id, stackCount)
	if type(tooltip) ~= "table" or type(tooltip.AddDoubleLine) ~= "function" then return false end
	id = tonumber(id)
	if not id then return false end
	if rawget(tooltip, "_umbralTipItem") == id then return false end
	local sc = tonumber(stackCount) or self:GetHoveredStackCount(tooltip, id)
	local ok, lines = pcall(TT.BuildLines, TT, id, sc)
	if not ok or not lines then return false end
	tooltip._umbralTipItem = id
	tooltip._umbralStackItem = id
	tooltip._umbralStackCount = sc
	for i, l in ipairs(lines) do
		if i == 1 then
			tooltip:AddDoubleLine(l[1], l[2], 1, 1, 1, 0.56, 0.52, 0.45)
		else
			tooltip:AddDoubleLine(l[1], l[2], LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
		end
	end
	if type(tooltip.Show) == "function" then pcall(tooltip.Show, tooltip) end
	return true
end

local function ClearGuard(tooltip)
	if type(tooltip) == "table" then
		tooltip._umbralTipItem = nil
		tooltip._umbralStackItem = nil
		tooltip._umbralStackCount = nil
		tooltip._umbralBag = nil
		tooltip._umbralSlot = nil
	end
end
TT.ClearGuard = ClearGuard

local function HookTooltip(tooltip)
	if type(tooltip) ~= "table" or rawget(tooltip, "_umbralTipHooked") then return end
	tooltip._umbralTipHooked = true
	if type(tooltip.HookScript) == "function" then
		if type(tooltip.HasScript) ~= "function" or tooltip:HasScript("OnTooltipCleared") then
			pcall(tooltip.HookScript, tooltip, "OnTooltipCleared", ClearGuard)
		end
		pcall(tooltip.HookScript, tooltip, "OnHide", ClearGuard)
		if not TT.usePostCall and (type(tooltip.HasScript) ~= "function" or tooltip:HasScript("OnTooltipSetItem")) then
			pcall(tooltip.HookScript, tooltip, "OnTooltipSetItem", function(self)
				local link
				if type(self.GetItem) == "function" then
					local ok, _, l = pcall(self.GetItem, self)
					if ok then link = l end
				end
				pcall(TT.Add, TT, self, ItemIDFromLink(link))
			end)
		end
	end
end

function TT:Init()
	if self.done then return end
	self.done = true
	local TDP = rawget(_G, "TooltipDataProcessor")
	local E = rawget(_G, "Enum")
	if type(TDP) == "table" and type(TDP.AddTooltipPostCall) == "function" and type(E) == "table"
		and type(E.TooltipDataType) == "table" and E.TooltipDataType.Item ~= nil then
		self.usePostCall = true
		pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Item, function(tooltip, data)
			if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
			local id = data and tonumber(data.id)
			if not id and tooltip and type(tooltip.GetItem) == "function" then
				local ok, _, link = pcall(tooltip.GetItem, tooltip)
				if ok then id = ItemIDFromLink(link) end
			end
			pcall(TT.Add, TT, tooltip, id)
		end)
	end
	HookTooltip(GameTooltip)
	HookTooltip(ItemRefTooltip)
	if type(CreateFrame) == "function" then
		local ok, f = pcall(CreateFrame, "Frame")
		if ok and f then
			pcall(f.RegisterEvent, f, "BANKFRAME_OPENED")
			pcall(f.RegisterEvent, f, "MERCHANT_SHOW")
			pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
			pcall(f.RegisterEvent, f, "MODIFIER_STATE_CHANGED")
			f:SetScript("OnEvent", function(_, event, key)
				if event == "MODIFIER_STATE_CHANGED" then
					if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
					if not (GameTooltip and GameTooltip.IsShown and GameTooltip:IsShown()) then return end
					if not rawget(GameTooltip, "_umbralTipItem") then return end
					local owner = GameTooltip.GetOwner and GameTooltip:GetOwner() or nil
					local bag, slot = rawget(GameTooltip, "_umbralBag"), rawget(GameTooltip, "_umbralSlot")
					if owner and type(owner.GetScript) == "function" then
						local onEnter = owner:GetScript("OnEnter")
						local over = (type(owner.IsMouseOver) ~= "function") or owner:IsMouseOver()
						if type(onEnter) == "function" and over then
							pcall(onEnter, owner)
							return
						end
					end
					if type(bag) == "number" and type(slot) == "number" and type(GameTooltip.SetBagItem) == "function" then
						pcall(GameTooltip.SetBagItem, GameTooltip, bag, slot)
					end
					return
				end
				if event == "BANKFRAME_OPENED" then bankSeen = true end
				if event == "MERCHANT_SHOW" then pcall(TT.ScanMerchant, TT) end
				-- tooltips created late still get hooked
				HookTooltip(GameTooltip)
				HookTooltip(ItemRefTooltip)
			end)
		end
	end
end

if type(CreateFrame) == "function" then
	TT:Init()
end
