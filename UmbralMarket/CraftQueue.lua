local ProfessionWindowOpen
-- CraftQueue: shared Craft Queue + Docked Auction House Shopping List + Docked Profession Queue panel.
-- Styled in UmbralMarket's BetterBags Classic gold-beveled dark aesthetic.
-- Supports WoW Forever 1.60.1 modern C_AuctionHouse / C_TradeSkillUI (primary) and Classic fallbacks.
local _, NS = ...
local CQ = {}
NS.CraftQueue = CQ

local C = NS.C
local T = NS.Theme
local floor, max, min = math.floor, math.max, math.min

local AH_CUT = 0.95
local EMERALD = "|cff4fd18b"
local CORAL   = "|cfff06458"
local GOLD    = "|cfff3c95f"
local MUTED   = "|cff8f8472"
local WHITE   = "|cffeae2d3"

CQ.ahHidden = false
CQ.profHidden = false
CQ.lastSearched = nil
CQ.searchCycleIdx = 0
CQ.collapsedProfs = {}
CQ.quickQty = 1
CQ.pendingCraft = nil   -- { id, recipeId, spell, startedAt, lastDecAt }
CQ.listeners = {}

local function Setting(key)
	if NS.GetSetting then return NS.GetSetting(key) end
	return true
end

local function Clock()
	return (type(GetTime) == "function" and GetTime()) or (type(time) == "function" and time()) or 0
end

local function Money(copper)
	if NS.FormatMoney then return NS.FormatMoney(copper, true) end
	return tostring(copper or 0) .. "c"
end

-- Footer totals keep silver even at 100g+ (compact Money drops it, so "172g 79s" became "172g").
local function FooterMoney(copper)
	if NS.FormatMoney then return NS.FormatMoney(copper, false) end
	return Money(copper)
end

local function PlainMoney(copper)
	local txt = Money(math.abs(copper or 0))
	return txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end

local function SignedProfit(copper)
	if type(copper) ~= "number" then return MUTED .. "--|r" end
	if copper > 0 then return EMERALD .. "+" .. PlainMoney(copper) .. "|r" end
	if copper < 0 then return CORAL .. "-" .. PlainMoney(copper) .. "|r" end
	return WHITE .. PlainMoney(0) .. "|r"
end

local function PlayerCharName()
	if type(UnitName) == "function" then
		local ok, n = pcall(UnitName, "player")
		if ok and type(n) == "string" and n ~= "" then return n end
	end
	return "Character"
end

local function EnsureQueueDB()
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	if type(db) ~= "table" then
		db = {}
		NS.db = db
	end
	if type(db.craftQueue) ~= "table" then db.craftQueue = {} end
	return db.craftQueue
end

function CQ:RegisterListener(fn)
	if type(fn) == "function" then self.listeners[#self.listeners + 1] = fn end
end

function CQ:NotifyChanged()
	if self.InvalidateSummaryCache then self:InvalidateSummaryCache() end
	for _, fn in ipairs(self.listeners) do pcall(fn) end
	if self.deferNotify then
		-- Craft completion: counts are updated now, panels redraw once (coalesced) shortly after.
		self:ScheduleQueueRefresh()
		return
	end
	self:RefreshAll()
	if NS.CraftsTab and NS.CraftsTab.UpdateQueueBadge then
		pcall(NS.CraftsTab.UpdateQueueBadge, NS.CraftsTab)
	end
end

-- ---------------------------------------------------------------------------
-- Live / Market / Vendor price & inventory helpers
-- ---------------------------------------------------------------------------
local function MarketPrice(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil, false end
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	-- v1.1.0: Settings > Price Sources priority (default: live UmbralScan, then Umbral Market)
	if NS.GetPreferredPrice then
		local it0 = E and E.byId and E.byId[itemID]
		local ok, p, src = pcall(NS.GetPreferredPrice, itemID, it0 and it0.mkt or nil)
		if ok then
			if type(p) == "number" and p > 0 then return p, src == "live" end
			if NS.IsDefaultPriceSources and not NS.IsDefaultPriceSources() then return nil, false end
		end
	end
	if NS.GetLivePrice then
		local lp = NS.GetLivePrice(itemID)
		if lp and lp > 0 then return lp, true end
	end
	local it = E and E.byId and E.byId[itemID]
	if it and (it.mkt or 0) > 0 then return it.mkt, false end
	return nil, false
end

local function VendorBuyPrice(itemID)
	if NS.GetVendorBuyPrice then
		local v = NS.GetVendorBuyPrice(itemID)
		if v and v > 0 then return v end
	end
	if NS.ItemTooltip and NS.ItemTooltip.GetVendorBuy then
		local v = NS.ItemTooltip:GetVendorBuy(itemID)
		if v and v > 0 then return v end
	end
	return nil
end

local function UseVendorNet()
	if NS.CraftsTab and NS.CraftsTab.GetCraftFilters then
		local ok, f = pcall(NS.CraftsTab.GetCraftFilters, NS.CraftsTab)
		if ok and type(f) == "table" and f.vendorNet ~= nil then return f.vendorNet and true or false end
	end
	return true
end

local function BestReagentCost(itemID)
	local ah = MarketPrice(itemID)
	local vend = VendorBuyPrice(itemID)
	if vend and (not ah or vend < ah) then
		return vend, true
	end
	if ah then return ah, false end
	if vend then return vend, true end
	return 0, false
end

-- AH purchases are delivered by mail, so bags do not change right away and TSM's mail count
-- only refreshes on logout. sessionBought credits confirmed AH purchases immediately.
-- Whenever the real on-hand count (bags/bank/mail/AH) rises, that rise is assumed to be the
-- purchased items arriving, so the same amount is removed from sessionBought (never double counted).
CQ.sessionBought = CQ.sessionBought or {}
CQ.lastBaseOnHand = CQ.lastBaseOnHand or {}

local function BaseOnHandCount(itemID)
	itemID = tonumber(itemID)
	if not itemID then return 0 end
	if NS.ItemTooltip and NS.ItemTooltip.GetOnHand then
		local ok, total = pcall(NS.ItemTooltip.GetOnHand, NS.ItemTooltip, itemID)
		if ok and type(total) == "number" then return total end
	end
	local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
	if type(fn) == "function" then
		local ok, n = pcall(fn, itemID, true)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

function CQ:ReconcileSessionBought(itemID)
	local bought = self.sessionBought[itemID] or 0
	local base = BaseOnHandCount(itemID)
	local prev = self.lastBaseOnHand[itemID]
	if bought > 0 and prev and base > prev then
		bought = max(0, bought - (base - prev))
		self.sessionBought[itemID] = bought > 0 and bought or nil
	end
	self.lastBaseOnHand[itemID] = base
	return bought, base
end

function CQ:SessionBoughtCount(itemID)
	itemID = tonumber(itemID)
	if not itemID or not self.sessionBought[itemID] then return 0 end
	local bought = self:ReconcileSessionBought(itemID)
	return bought or 0
end

local function OnHandCount(itemID)
	itemID = tonumber(itemID)
	if not itemID then return 0 end
	local base = BaseOnHandCount(itemID)
	local bought = CQ.sessionBought[itemID] and CQ:ReconcileSessionBought(itemID) or 0
	if not CQ.sessionBought[itemID] then CQ.lastBaseOnHand[itemID] = base end
	return base + (bought or 0)
end

-- Record a confirmed AH purchase (called on COMMODITY_PURCHASE_SUCCEEDED / buyout completed).
function CQ:CommitPendingPurchase(pending)
	pending = pending or self.pendingPurchase
	self.pendingPurchase = nil
	if not pending or not pending.itemID or (pending.qty or 0) <= 0 then return false end
	if pending.at and Clock() - pending.at > 60 then return false end
	local id = pending.itemID
	-- Make sure the baseline is captured BEFORE crediting, so the later arrival is seen as a rise.
	self:ReconcileSessionBought(id)
	self.sessionBought[id] = (self.sessionBought[id] or 0) + pending.qty
	self:NotifyChanged()
	return true
end

function CQ:InstallPurchaseHooks()
	if self.purchaseHooksInstalled then return true end
	local CAH = rawget(_G, "C_AuctionHouse")
	if type(hooksecurefunc) ~= "function" or type(CAH) ~= "table" then return false end
	local hooked = false
	-- hooksecurefunc only observes the call; Blizzard's secure purchase flow is untouched.
	if type(CAH.ConfirmCommoditiesPurchase) == "function" then
		local ok = pcall(hooksecurefunc, CAH, "ConfirmCommoditiesPurchase", function(itemID, qty)
			CQ.pendingPurchase = { itemID = tonumber(itemID), qty = floor(tonumber(qty) or 0), at = Clock(), confirmed = true }
		end)
		hooked = ok or hooked
	elseif type(CAH.StartCommoditiesPurchase) == "function" then
		-- Fallback only: Start happens before the confirmation dialog, so a cancel could leave it pending.
		pcall(hooksecurefunc, CAH, "StartCommoditiesPurchase", function(itemID, qty)
			CQ.pendingPurchase = { itemID = tonumber(itemID), qty = floor(tonumber(qty) or 0), at = Clock() }
		end)
	end
	if type(CAH.PlaceBid) == "function" and type(CAH.GetAuctionInfoByID) == "function" then
		pcall(hooksecurefunc, CAH, "PlaceBid", function(auctionID, bid)
			local ok, info = pcall(CAH.GetAuctionInfoByID, auctionID)
			if ok and type(info) == "table" then
				local id = (type(info.itemKey) == "table" and tonumber(info.itemKey.itemID)) or tonumber(info.itemID)
				local buyout = tonumber(info.buyoutAmount)
				-- Only buyouts deliver the item; plain bids may never win.
				if id and buyout and tonumber(bid) and tonumber(bid) >= buyout then
					CQ.pendingBid = { itemID = id, qty = tonumber(info.quantity) or 1, auctionID = auctionID, at = Clock() }
				end
			end
		end)
	end
	self.purchaseHooksInstalled = hooked
	return hooked
end

local function BagCount(itemID)
	itemID = tonumber(itemID)
	if not itemID then return 0 end
	local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
	if type(fn) == "function" then
		local ok, n = pcall(fn, itemID, false)
		if ok and type(n) == "number" then return n end
	end
	return OnHandCount(itemID)
end

local function ItemNameAndIcon(itemID, fallbackName, fallbackIcon)
	local E = NS.Engine
	local it = E and E.byId and E.byId[itemID]
	local name = fallbackName or (it and it.name)
	local icon = fallbackIcon or (it and it.icon)
	if (not name or not icon) and type(GetItemInfo) == "function" then
		local ok, n, _, _, _, _, _, _, _, _, ic = pcall(GetItemInfo, itemID)
		if ok then
			if not name and type(n) == "string" and n ~= "" then name = n end
			if not icon and ic then icon = ic end
		end
	end
	return name or ("Item " .. tostring(itemID)), icon
end

local function SetIconTexture(tex, icon)
	if not tex then return end
	if not icon or icon == "" then
		tex:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
	elseif type(icon) == "number" or tostring(icon):find("\\", 1, true) or tostring(icon):find("/", 1, true) then
		tex:SetTexture(icon)
	else
		tex:SetTexture("Interface\\Icons\\" .. tostring(icon))
	end
end

-- ---------------------------------------------------------------------------
-- Recipe lookup (Engine crafts/cooldowns + C_TradeSkillUI fallback)
-- ---------------------------------------------------------------------------
-- WAA-53: several recipes can share one output item (Transmute: Iron to Gold and Mining's
-- Smelt Gold both make Gold Bar 3577; Earth/Undeath to Water both make Essence of Water), and
-- UmbralData row ids share a number space with WoW spell ids (spell 11480 = Transmute: Mithril
-- to Truesilver, row id 11480 = Arcanite Rod). So a recipe is identified by its exact spell /
-- row id / recipe name FIRST; the output item id is only used when the caller gave no recipe
-- identity at all, or when exactly one recipe makes that item.
local function NormName(s)
	if type(s) ~= "string" then return nil end
	s = s:lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	s = s:gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then return nil end
	return s
end

local EMPTY_LIST = {}
local recipeIndexCache = nil

function CQ:InvalidateRecipeIndex()
	recipeIndexCache = nil
end

local function GetEngineRecipeIndex()
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	if not E then
		return { bySpell = {}, bySpellOrRecipeId = {}, byName = {}, byOutId = {} }
	end
	local crafts = E.crafts or EMPTY_LIST
	local cds = E.cooldowns or EMPTY_LIST
	local raw = NS.GetMarketData and NS.GetMarketData() or nil
	local idx = recipeIndexCache
	if idx and idx.crafts == crafts and idx.cooldowns == cds and idx.raw == raw
		and idx.nCrafts == #crafts and idx.nCooldowns == #cds then
		return idx
	end
	local bySpell, bySpellOrRecipeId, byName, byOutId = {}, {}, {}, {}
	local function addList(map, key, r)
		local t = map[key]
		if not t then t = {}; map[key] = t end
		t[#t + 1] = r
	end
	for _, list in ipairs({ crafts, cds }) do
		for i = 1, #list do
			local r = list[i]
			if type(r) == "table" then
				local sp = r.spell
				if sp and sp > 0 then
					addList(bySpell, sp, r)
					addList(bySpellOrRecipeId, sp, r)
				end
				local rid = r.recipeId
				if rid and rid ~= sp then
					addList(bySpellOrRecipeId, rid, r)
				end
				local nn = NormName(r.name)
				if nn then addList(byName, nn, r) end
				if r.id then addList(byOutId, r.id, r) end
			end
		end
	end
	idx = {
		crafts = crafts,
		cooldowns = cds,
		raw = raw,
		nCrafts = #crafts,
		nCooldowns = #cds,
		bySpell = bySpell,
		bySpellOrRecipeId = bySpellOrRecipeId,
		byName = byName,
		byOutId = byOutId,
	}
	recipeIndexCache = idx
	return idx
end

local function SameRecipe(a, b)
	if not a or not b then return false end
	if a == b then return true end
	if a.recipeId and b.recipeId then return a.recipeId == b.recipeId end
	if a.spell and b.spell then return a.spell == b.spell end
	return false
end

-- Pick the single recipe in cands that fits the other hints (name, profession, output item).
-- Returns nil when nothing fits or more than one still fits.
local function NarrowCandidates(cands, id, name, prof)
	if #cands == 0 then return nil end
	if #cands == 1 then return cands[1] end
	local n = NormName(name)
	if n then
		local f = {}
		for _, r in ipairs(cands) do if NormName(r.name) == n then f[#f + 1] = r end end
		if #f == 1 then return f[1] end
		if #f > 1 then cands = f end
	end
	if prof and prof ~= "" and prof ~= "Craft" then
		local f = {}
		for _, r in ipairs(cands) do if r.prof == prof then f[#f + 1] = r end end
		if #f == 1 then return f[1] end
		if #f > 1 then cands = f end
	end
	if id then
		local f = {}
		for _, r in ipairs(cands) do if r.id == id then f[#f + 1] = r end end
		if #f == 1 then return f[1] end
	end
	return nil
end

local function FilterRecipes(all, pred)
	local out = {}
	for i = 1, #all do if pred(all[i]) then out[#out + 1] = all[i] end end
	return out
end

-- Finds the engine recipe the caller means. Returns recipe, identityGiven.
local function FindEngineRecipe(id, recipeId, spell, name, prof)
	local idx = GetEngineRecipeIndex()
	local n = NormName(name)
	local nameHits = (n and idx.byName[n]) or EMPTY_LIST
	local nameHit = NarrowCandidates(nameHits, id, nil, prof)
	local identityGiven = (spell ~= nil) or (recipeId ~= nil) or (#nameHits > 0)

	-- 1) explicit WoW spell id
	if spell then
		local hits = (spell > 0 and idx.bySpell[spell]) or EMPTY_LIST
		local hit = NarrowCandidates(hits, id, name, prof)
		if hit then
			-- Saved entries written by the old output-item lookup can carry the transmute's
			-- name + Blizzard recipeID but the smelting recipe's spell. Trust the name when the
			-- stored recipeId backs the named recipe and not the spell-matched one.
			if nameHit and not SameRecipe(nameHit, hit) and recipeId then
				local backsName = (recipeId == nameHit.spell) or (recipeId == nameHit.recipeId)
				local backsHit = (recipeId == hit.spell) or (recipeId == hit.recipeId)
				if backsName and not backsHit then return nameHit, identityGiven end
			end
			return hit, identityGiven
		end
		if #hits == 0 and nameHit then return nameHit, identityGiven end
		if #hits > 0 then return nil, identityGiven end
	end

	-- 2) recipeId: CraftsTab / ProfessionOverlay rows store the UmbralData row id, while
	--    Blizzard's profession window passes its recipeID, which is the WoW spell id.
	if recipeId then
		if nameHit and (recipeId == nameHit.spell or recipeId == nameHit.recipeId) then
			return nameHit, identityGiven
		end
		local pool = idx.bySpellOrRecipeId[recipeId] or EMPTY_LIST
		local hit = NarrowCandidates(pool, id, name, prof)
		if hit then return hit, identityGiven end
		if nameHit then return nameHit, identityGiven end
		if #pool > 0 then return nil, identityGiven end
	end

	-- 3) exact recipe name
	if nameHit then return nameHit, identityGiven end
	if #nameHits > 0 then return nil, identityGiven end

	-- 4) output item id, only when no recipe identity was given or only one recipe makes it
	if id then
		local outs = idx.byOutId[id] or EMPTY_LIST
		if #outs == 1 then return outs[1], identityGiven end
		if #outs > 1 and not identityGiven then
			if prof and prof ~= "" and prof ~= "Craft" then
				local f = FilterRecipes(outs, function(r) return r.prof == prof end)
				if #f >= 1 then return f[1], identityGiven end
			end
			if n then
				local f = FilterRecipes(outs, function(r) return NormName(r.prodName) == n end)
				if #f == 1 then return f[1], identityGiven end
			end
			return outs[1], identityGiven
		end
	end
	return nil, identityGiven
end

-- Live schematic reagents for an exact Blizzard recipeID (spell id on WoW Forever).
local function SchematicReagents(rid)
	if not rid or not (C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeSchematic) == "function") then return nil end
	local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, rid, false)
	if not (ok and type(sch) == "table") then return nil end
	local list = {}
	if type(sch.reagentSlotSchematics) == "table" then
		for _, slot in ipairs(sch.reagentSlotSchematics) do
			if slot.required ~= false and type(slot.reagents) == "table" and slot.reagents[1] and slot.reagents[1].itemID then
				list[#list + 1] = { id = slot.reagents[1].itemID, qty = tonumber(slot.quantityRequired) or 1 }
			end
		end
	end
	return sch, list
end

function CQ:ResolveRecipe(recipeOrId)
	local id, recipeId, spell, name, prof, icon, mats, yield
	local blizzardID
	if type(recipeOrId) == "table" then
		id = tonumber(recipeOrId.id or recipeOrId.itemID or recipeOrId.outputItemID)
		recipeId = tonumber(recipeOrId.recipeId or recipeOrId.recipeID)
		spell = tonumber(recipeOrId.spell)
		name = recipeOrId.name
		prof = recipeOrId.prof or recipeOrId.profession
		icon = recipeOrId.icon
		mats = recipeOrId.mats or recipeOrId.matsDetail
		yield = tonumber(recipeOrId.yield or recipeOrId.craftQty)
		blizzardID = tonumber(recipeOrId.recipeID) -- Blizzard recipeID field only (spell id)
	else
		id = tonumber(recipeOrId)
	end
	if spell and spell <= 0 then spell = nil end

	local found, identityGiven = FindEngineRecipe(id, recipeId, spell, name, prof)
	if found then
		-- The matched recipe defines identity; never keep ids from a different recipe.
		id = id or found.id
		recipeId = found.recipeId or recipeId
		spell = (found.spell and found.spell > 0) and found.spell or spell
		name = found.name or name
		prof = (found.prof and found.prof ~= "") and found.prof or prof
		icon = icon or found.icon
		local fm = found.mats or found.matsDetail
		if fm and #fm > 0 then mats = fm end
		yield = yield or tonumber(found.yield or found.craftQty)
	end

	-- Enrich from C_TradeSkillUI schematic if reagents still missing. Use the exact Blizzard
	-- recipeID when the caller passed one, otherwise the resolved spell.
	if (not mats or #mats == 0) then
		local tryIds = {}
		if blizzardID then tryIds[#tryIds + 1] = blizzardID end
		if spell and spell ~= blizzardID then tryIds[#tryIds + 1] = spell end
		if not found and not spell and recipeId and recipeId ~= blizzardID then tryIds[#tryIds + 1] = recipeId end
		for _, rid in ipairs(tryIds) do
			local sch, list = SchematicReagents(rid)
			if sch then
				id = id or tonumber(sch.outputItemID)
				if not found then name = name or sch.name end
				icon = icon or sch.icon
				yield = yield or tonumber(sch.quantityMin)
				if list and #list > 0 then
					mats = list
					spell = spell or rid
					break
				end
			end
		end
	end

	if not id then return nil end
	local dispName, dispIcon = ItemNameAndIcon(id, name, icon)
	-- Keep the recipe name (e.g. "Transmute: Iron to Gold") instead of the product item name.
	if name and name ~= "" then dispName = name end
	return {
		id = id,
		recipeId = recipeId,
		spell = spell,
		name = dispName,
		prof = prof or "Craft",
		icon = dispIcon or icon,
		mats = mats or {},
		yield = (yield and yield > 0) and yield or 1,
		resolved = found ~= nil,
		identityGiven = identityGiven,
	}
end

-- Stable identity for a queued entry: resolved spell, else resolved row id, else output item.
function CQ:QueueKey(entry)
	if type(entry) ~= "table" then
		local n = tonumber(entry)
		return n and ("i:" .. n) or nil
	end
	local r = self:ResolveRecipe(entry)
	if r then
		if r.spell then return "s:" .. r.spell end
		if r.recipeId then return "r:" .. r.recipeId end
		if r.id then return "i:" .. r.id end
	end
	if entry.spell then return "s:" .. entry.spell end
	if entry.recipeId then return "r:" .. entry.recipeId end
	if entry.id then return "i:" .. entry.id end
	return nil
end

-- Finds queue entries addressed by a queue row / entry table (exact recipe) or by a bare
-- output item id (legacy callers: every entry producing that item).
local function MatchEntries(q, ref)
	local hits = {}
	if type(ref) == "table" then
		local key = CQ:QueueKey(ref)
		for i, entry in ipairs(q) do
			if CQ:QueueKey(entry) == key then hits[#hits + 1] = i end
		end
		if #hits == 0 and ref.id then
			for i, entry in ipairs(q) do
				if entry.id == tonumber(ref.id) then hits[#hits + 1] = i end
			end
			if #hits > 1 then hits = { hits[1] } end
		end
	else
		local itemID = tonumber(ref)
		if not itemID then return hits end
		for i, entry in ipairs(q) do
			if entry.id == itemID then hits[#hits + 1] = i end
		end
	end
	return hits
end

-- Rewrites saved entries so recipeId / spell / name / prof describe the recipe they resolve to
-- (repairs entries saved by the old output-item lookup). Safe to call repeatedly.
function CQ:NormalizeQueue()
	local q = EnsureQueueDB()
	for _, entry in ipairs(q) do
		local r = self:ResolveRecipe(entry)
		if r and r.resolved then
			entry.recipeId = r.recipeId or entry.recipeId
			entry.spell = r.spell or entry.spell
			if r.name then entry.name = r.name end
			if r.prof and r.prof ~= "Craft" then entry.prof = r.prof end
		end
	end
	return q
end

-- ---------------------------------------------------------------------------
-- Queue CRUD API
-- ---------------------------------------------------------------------------
function CQ:GetQueued()
	return EnsureQueueDB()
end

function CQ:GetCount(ref)
	local q = EnsureQueueDB()
	if type(ref) == "table" then
		local key = self:QueueKey(ref)
		local total, any = 0, false
		for _, entry in ipairs(q) do
			if self:QueueKey(entry) == key then total = total + (tonumber(entry.count) or 0); any = true end
		end
		-- No fallback to the output item: another recipe can make the same item.
		return total
	end
	local itemID = tonumber(ref)
	if not itemID then return 0 end
	local total, any = 0, false
	for _, entry in ipairs(q) do
		if entry.id == itemID then total = total + (tonumber(entry.count) or 0); any = true end
	end
	if not any then return 0 end
	return total
end

function CQ:TotalQueuedCount()
	local total = 0
	for _, entry in ipairs(EnsureQueueDB()) do
		total = total + (tonumber(entry.count) or 0)
	end
	return total
end

function CQ:Add(recipeOrId, qty)
	qty = floor(tonumber(qty) or 1)
	if qty <= 0 then return false end
	local r = self:ResolveRecipe(recipeOrId)
	if not r or not r.id then return false end
	local amBefore
	if NS.AltMail and NS.AltMail.BeforeAdd then amBefore = NS.AltMail:BeforeAdd(r) end
	local q = EnsureQueueDB()
	-- Dedupe by exact recipe (spell / row id), never by output item alone, so e.g.
	-- Smelt Gold and Transmute: Iron to Gold stay separate entries with their own reagents.
	local key = self:QueueKey({ id = r.id, recipeId = r.recipeId, spell = r.spell, name = r.name, prof = r.prof })
	for _, entry in ipairs(q) do
		if self:QueueKey(entry) == key then
			entry.count = (tonumber(entry.count) or 0) + qty
			if r.recipeId then entry.recipeId = r.recipeId end
			if r.spell then entry.spell = r.spell end
			if r.name then entry.name = r.name end
			if r.prof and r.prof ~= "Craft" then entry.prof = r.prof end
			if r.icon then entry.icon = r.icon end
			if amBefore and NS.AltMail.AfterAdd then pcall(NS.AltMail.AfterAdd, NS.AltMail, amBefore, entry, qty) end
			self:NotifyChanged()
			return true
		end
	end
	q[#q + 1] = {
		id = r.id,
		recipeId = r.recipeId,
		spell = r.spell,
		name = r.name,
		prof = r.prof,
		icon = r.icon,
		count = qty,
	}
	if amBefore and NS.AltMail.AfterAdd then pcall(NS.AltMail.AfterAdd, NS.AltMail, amBefore, q[#q], qty) end
	self:NotifyChanged()
	return true
end

-- ref: queue row / entry table (exact recipe) or bare output item id (legacy).
function CQ:SetQty(ref, qty)
	qty = floor(tonumber(qty) or 0)
	if type(ref) ~= "table" and not tonumber(ref) then return false end
	-- Alt mats mailing: per-character queue ownership (AltMail.lua).
	local amBefore
	if NS.AltMail and NS.AltMail.BeforeSetQty then amBefore = NS.AltMail:BeforeSetQty(ref) end
	if qty <= 0 then return self:Remove(ref) end
	local q = EnsureQueueDB()
	local hits = MatchEntries(q, ref)
	if #hits > 0 then
		q[hits[1]].count = qty
		if amBefore and NS.AltMail.AfterSetQty then pcall(NS.AltMail.AfterSetQty, NS.AltMail, amBefore) end
		self:NotifyChanged()
		return true
	end
	return self:Add(ref, qty)
end

function CQ:Remove(ref)
	if type(ref) ~= "table" and not tonumber(ref) then return false end
	local q = EnsureQueueDB()
	local hits = MatchEntries(q, ref)
	if #hits == 0 then return false end
	-- bare item id keeps legacy behaviour (removes every entry producing that item);
	-- a row table removes only that exact recipe.
	if type(ref) == "table" then hits = { hits[1] } end
	table.sort(hits)
	for i = #hits, 1, -1 do table.remove(q, hits[i]) end
	self:NotifyChanged()
	return true
end

function CQ:Clear()
	wipe(self.sessionBought)
	self.pendingPurchase = nil
	local q = EnsureQueueDB()
	local d = CQ.DirectDB and CQ.DirectDB() or {}
	if #q == 0 and next(d) == nil then return false end
	if NS.AltMail and NS.AltMail.NoteClear then pcall(NS.AltMail.NoteClear, NS.AltMail) end
	for i = #q, 1, -1 do q[i] = nil end
	for k in pairs(d) do d[k] = nil end
	self.lastSearched = nil
	self.searchCycleIdx = 0
	wipe(self.sessionBought)
	self.pendingPurchase = nil
	self:NotifyChanged()
	return true
end

-- ---------------------------------------------------------------------------
-- Reagent Summary & Profit Calculation
-- ---------------------------------------------------------------------------
function CQ:GetCraftableCount(entry, preResolved)
	-- First try live C_TradeSkillUI when profession window is open.
	-- Blizzard's recipeID is the WoW spell id, so ask with the resolved spell first
	-- (entry.recipeId may be the UmbralData row id).
	local resolved = preResolved or self:ResolveRecipe(entry)
	local rid = (resolved and resolved.spell) or entry.spell or entry.recipeId
	if rid and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeInfo) == "function" then
		local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
		if ok and type(info) == "table" and type(info.numAvailable) == "number" then
			return max(0, floor(info.numAvailable))
		end
	end
	-- Fallback: compute from reagents in bags
	local r = resolved
	if not r or not r.mats or #r.mats == 0 then return 0 end
	local avail
	for _, m in ipairs(r.mats) do
		local mid = tonumber(m.id or m.itemID)
		local need = tonumber(m.qty or m[2]) or 1
		if mid and need > 0 then
			local have = BagCount(mid)
			local can = floor(have / need)
			if not avail or can < avail then avail = can end
		end
	end
	return avail or 0
end

local summaryCache = nil

function CQ:InvalidateSummaryCache()
	summaryCache = nil
end

function CQ:GetReagentSummary()
	local q = EnsureQueueDB()
	local directMap = CQ.DirectDB and CQ.DirectDB() or nil
	if #q == 0 and (not directMap or next(directMap) == nil) then
		return {
			recipes = {},
			reagents = {},
			stillToBuyCopper = 0,
			totalProfitCopper = 0,
			totalSpendCopper = 0,
			direct = {},
			_byItem = {},
		}
	end

	local E = NS.Engine
	local craftsRef = E and E.crafts or nil
	local cdsRef = E and E.cooldowns or nil
	local rawRef = NS.GetMarketData and NS.GetMarketData() or nil
	local houseKey = NS.GetSelectedHouseKey and NS.GetSelectedHouseKey() or nil
	-- Live scan version: UmbralScan stores the scan time in the active house's liveScan.ts
	-- (US:GetLastScan()). The prices table reference is tracked too, so a new full scan that
	-- replaces ls.prices is noticed even if ts is unchanged. (A partial merge into the same
	-- prices table changes neither; UmbralScan:NotifyUpdated -> RefreshAll invalidates that.)
	local US = NS.UmbralScan
	local scanAt = (US and type(US.GetLastScan) == "function") and US:GetLastScan() or nil
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	local ls = type(db) == "table" and db.liveScan or nil
	local scanPricesRef = type(ls) == "table" and ls.prices or nil
	-- Price source settings live in db.settings.priceSourceOrder / .priceSourceEnabled
	-- (both tables are replaced whenever the setting changes).
	local st = (type(NS.db) == "table" and type(NS.db.settings) == "table") and NS.db.settings
		or (type(db) == "table" and db.settings or nil)
	local priceOrderRef = type(st) == "table" and st.priceSourceOrder or nil
	local priceEnabledRef = type(st) == "table" and st.priceSourceEnabled or nil
	local tsmRef = rawget(_G, "TradeSkillMasterDB")
	local sc = summaryCache
	if sc and sc.q == q and sc.nQ == #q and sc.directMap == directMap
		and sc.craftsRef == craftsRef and sc.cdsRef == cdsRef and sc.rawRef == rawRef
		and sc.houseKey == houseKey and sc.scanAt == scanAt and sc.scanPricesRef == scanPricesRef
		and sc.priceOrderRef == priceOrderRef and sc.priceEnabledRef == priceEnabledRef and sc.tsmRef == tsmRef then
		return sc.value
	end

	local recipes = {}
	local byMat = {}
	local totalProfit = 0

	for _, entry in ipairs(q) do
		local count = max(1, floor(tonumber(entry.count) or 1))
		local r = self:ResolveRecipe(entry)
		if r and r.resolved then
			entry.recipeId = r.recipeId or entry.recipeId
			entry.spell = r.spell or entry.spell
			if r.name then entry.name = r.name end
			if r.prof and r.prof ~= "Craft" then entry.prof = r.prof end
		end
		local matsCostOne = 0
		local breakdown = {}
		if r and r.mats then
			for _, m in ipairs(r.mats) do
				local mid = tonumber(m.id or m.itemID or m[1])
				local mqty = tonumber(m.qty or m[2]) or 1
				if mid and mqty > 0 then
					local unitCost, isVendor = BestReagentCost(mid)
					local needed = mqty * count
					local have = OnHandCount(mid)
					local bname = ItemNameAndIcon(mid, m.name, m.icon)
					breakdown[#breakdown + 1] = {
						itemID = mid, name = bname, perCraft = mqty, needed = needed, have = have,
						buy = max(0, needed - have), unitCost = unitCost, totalCost = unitCost * needed,
						isVendor = isVendor,
					}
					matsCostOne = matsCostOne + unitCost * mqty
					local agg = byMat[mid]
					if not agg then
						local mname, micon = ItemNameAndIcon(mid, m.name, m.icon)
						agg = {
							itemID = mid,
							name = mname,
							icon = micon,
							have = OnHandCount(mid),
							need = 0,
							toBuy = 0,
							unitCost = unitCost,
							totalCost = 0,
							isVendor = isVendor,
						}
						byMat[mid] = agg
					end
					agg.need = agg.need + mqty * count
				end
			end
		end

		local sellOne = MarketPrice(entry.id) or 0
		local yield = (r and r.yield) or 1
		local sellTotal = sellOne * yield
		local netSell = floor(sellTotal * AH_CUT + 0.5)
		local profitOne = (sellTotal > 0 and matsCostOne > 0) and (netSell - matsCostOne) or 0
		local profitTotal = profitOne * count
		totalProfit = totalProfit + profitTotal

		recipes[#recipes + 1] = {
			id = entry.id,
			recipeId = entry.recipeId or (r and r.recipeId),
			spell = entry.spell or (r and r.spell),
			name = entry.name or (r and r.name) or ("Item " .. tostring(entry.id)),
			prof = entry.prof or (r and r.prof) or "Craft",
			icon = entry.icon or (r and r.icon),
			count = count,
			craftable = self:GetCraftableCount(entry, r),
			profitOne = profitOne,
			profitTotal = profitTotal,
			spendTotal = matsCostOne * count,
			netSellTotal = netSell * count,
			mats = breakdown,
		}
	end

	-- v1.1.0: direct shopping items (sent from Shopping Lists / Raid Guide) merge in beside craft reagents
	local direct = {}
	if CQ.DirectDB then
		for itemID, qty in pairs(CQ.DirectDB()) do
			direct[#direct + 1] = { itemID = itemID, qty = qty }
			local agg = byMat[itemID]
			if not agg then
				local mname, micon = ItemNameAndIcon(itemID)
				local unitCost, isVendor = BestReagentCost(itemID)
				agg = {
					itemID = itemID, name = mname, icon = micon, have = OnHandCount(itemID), need = 0,
					toBuy = 0, unitCost = unitCost, totalCost = 0, isVendor = isVendor,
				}
				byMat[itemID] = agg
			end
			agg.need = agg.need + qty
			agg.directQty = (agg.directQty or 0) + qty
		end
	end
	table.sort(direct, function(a, b) return a.itemID < b.itemID end)

	local reagents = {}
	local stillToBuy = 0
	for _, agg in pairs(byMat) do
		agg.toBuy = max(0, agg.need - agg.have)
		agg.totalCost = agg.toBuy * (agg.unitCost or 0)
		if agg.toBuy > 0 then stillToBuy = stillToBuy + agg.totalCost end
		reagents[#reagents + 1] = agg
	end
	table.sort(reagents, function(a, b)
		-- Fulfilled materials (have >= need) always sink below everything still missing,
		-- vendor items included. Within each group the old order stays: AH items first,
		-- then by cost descending, then by name.
		local aDone = (a.have or 0) >= (a.need or 0)
		local bDone = (b.have or 0) >= (b.need or 0)
		if aDone ~= bDone then return bDone end
		if a.isVendor ~= b.isVendor then return not a.isVendor end
		if a.totalCost ~= b.totalCost then return a.totalCost > b.totalCost end
		return (a.name or "") < (b.name or "")
	end)

	local totalSpend = 0
	for _, r in ipairs(recipes) do totalSpend = totalSpend + (r.spendTotal or 0) end
	local result = {
		recipes = recipes,
		reagents = reagents,
		stillToBuyCopper = stillToBuy,
		totalProfitCopper = totalProfit,
		totalSpendCopper = totalSpend,
		direct = direct,
		_byItem = byMat,
	}
	summaryCache = {
		q = q,
		nQ = #q,
		directMap = directMap,
		craftsRef = craftsRef,
		cdsRef = cdsRef,
		rawRef = rawRef,
		houseKey = houseKey,
		scanAt = scanAt,
		scanPricesRef = scanPricesRef,
		priceOrderRef = priceOrderRef,
		priceEnabledRef = priceEnabledRef,
		tsmRef = tsmRef,
		value = result,
	}
	return result
end

-- ---------------------------------------------------------------------------
-- Auction House Search (taint-safe C_AuctionHouse primary, Classic fallback)
-- ---------------------------------------------------------------------------
local function SearchKeys(keys)
	if not (C_AuctionHouse and type(C_AuctionHouse.SearchForItemKeys) == "function") then return false end
	if not keys or #keys == 0 then return false end
	local sorts = {}
	if Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price ~= nil then
		sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
	end
	local ok = pcall(C_AuctionHouse.SearchForItemKeys, keys, sorts)
	return ok
end

local function SearchName(name)
	if not name or name == "" then return false end
	if C_AuctionHouse and type(C_AuctionHouse.SendBrowseQuery) == "function" then
		local sorts = {}
		if Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price ~= nil then
			sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
		end
		local ok = pcall(C_AuctionHouse.SendBrowseQuery, {
			searchString = name,
			sorts = sorts,
			filters = {},
			itemClassFilters = {},
		})
		return ok
	end
	-- Classic AuctionFrame fallback
	local bn = rawget(_G, "BrowseName")
	if bn and bn.SetText then pcall(bn.SetText, bn, name) end
	if type(AuctionFrameBrowse_Search) == "function" then
		local ok = pcall(AuctionFrameBrowse_Search)
		if ok then return true end
	end
	if type(QueryAuctionItems) == "function" then
		local ok = pcall(QueryAuctionItems, name, nil, nil, 0, nil, nil, false)
		return ok
	end
	return false
end

local function OffBuyTab(ah)
	local modes = rawget(_G, "AuctionHouseFrameDisplayMode")
	return modes and modes.Buy and ah and ah.displayMode and ah.displayMode ~= modes.Buy and true or false
end

-- Pre-fills the Auction House / Auctionator buy quantity input with qty so the user only needs to click Buy.
local NotifyCommodityQuantityChanged -- defined just below PrefillBuyQuantity
function CQ:PrefillBuyQuantity(qty)
	qty = floor(tonumber(qty) or 0)
	if qty <= 0 then return false end
	local filled = false
	-- 1) Blizzard modern AuctionHouseFrame CommoditiesBuyFrame (WoW Forever 1.60.1)
	local ah = rawget(_G, "AuctionHouseFrame")
	local cbf = ah and ah.CommoditiesBuyFrame
	local bd = cbf and cbf.BuyDisplay
	local qi = bd and bd.QuantityInput
	local focusBox = qi and (qi.InputBox or qi.EditBox)
	if focusBox and focusBox.HasFocus then
		local okF, focused = pcall(focusBox.HasFocus, focusBox)
		if okF and focused then return false end
	end
	if qi then
		if type(qi.SetQuantity) == "function" then
			local ok = pcall(qi.SetQuantity, qi, qty)
			if ok then filled = true end
		end
		local box = qi.InputBox or qi.EditBox
		if box then
			if type(box.SetNumber) == "function" then
				local ok = pcall(box.SetNumber, box, qty)
				if ok then filled = true end
			elseif type(box.SetText) == "function" then
				local ok = pcall(box.SetText, box, tostring(qty))
				if ok then filled = true end
			end
		end
		if filled then
			self.lastPrefill = { qty = qty, at = Clock() }
			if not NotifyCommodityQuantityChanged(bd, qi, qty) then
				self.priceRefreshPending = true
			end
		end
	end
	-- 2) Auctionator Buy Commodity quantity input (when Auctionator is active)
	local atBuy = rawget(_G, "AuctionatorBuyCommodityFrame")
	local atQty = atBuy and atBuy.DetailsContainer and atBuy.DetailsContainer.Quantity
	if atQty then
		local box = atQty.InputBox or atQty.EditBox or atQty
		if type(box.SetNumber) == "function" then
			local ok = pcall(box.SetNumber, box, qty)
			if ok then filled = true end
		elseif type(box.SetText) == "function" then
			local ok = pcall(box.SetText, box, tostring(qty))
			if ok then filled = true end
		end
	end
	return filled
end

-- Blizzard only recalculates Unit/Total Price when the quantity box changes from USER input:
-- AuctionHouseQuantityInputBoxMixin:OnTextChanged(userInput) calls inputChangedCallback only if
-- userInput is true, which triggers CommoditiesQuantitySelectionChanged ->
-- BuyDisplay:SetQuantitySelected(qty) -> AggregateSearchResultsByQuantity -> SetPrice.
-- A programmatic SetNumber leaves Total Price stuck at the old quantity's price, so replay
-- that same path after auto-filling.
function NotifyCommodityQuantityChanged(bd, qi, qty)
	if not bd then return false end
	-- Before results load, SetQuantitySelected would price the buy at 0; wait for results instead.
	if bd.resultsLoaded == false then return false end
	local box = qi and (qi.InputBox or qi.EditBox)
	local cb = (box and box.inputChangedCallback) or (qi and qi.inputChangedCallback)
	if type(cb) == "function" then
		if pcall(cb) then return true end
	end
	if box and type(box.GetScript) == "function" then
		local okS, handler = pcall(box.GetScript, box, "OnTextChanged")
		if okS and type(handler) == "function" then
			if pcall(handler, box, true) then return true end
		end
	end
	if type(bd.SetQuantitySelected) == "function" then
		if pcall(bd.SetQuantitySelected, bd, qty) then return true end
	end
	local ah = rawget(_G, "AuctionHouseFrame")
	local ev = rawget(_G, "AuctionHouseFrameMixin")
	ev = ev and ev.Event and ev.Event.CommoditiesQuantitySelectionChanged
	if ah and ev ~= nil and type(ah.TriggerEvent) == "function" then
		if pcall(ah.TriggerEvent, ah, ev, qty) then return true end
	end
	return false
end

function CQ:RefreshCommodityBuyPrice(qty)
	local ah = rawget(_G, "AuctionHouseFrame")
	local cbf = ah and ah.CommoditiesBuyFrame
	local bd = cbf and cbf.BuyDisplay
	if not bd then return false end
	local qi = bd.QuantityInput
	local box = qi and (qi.InputBox or qi.EditBox)
	-- Always reprice whatever is in the box now. Never write the old auto-fill quantity back.
	local current = (qi and type(qi.GetQuantity) == "function" and select(2, pcall(qi.GetQuantity, qi)))
		or (box and box.GetNumber and box:GetNumber()) or qty
	current = floor(tonumber(current) or 0)
	if current <= 0 then return false end
	if box and box.HasFocus then
		local okF, focused = pcall(box.HasFocus, box)
		-- While the user is typing, don't replay SetQuantitySelected (it can rewrite the box).
		if okF and focused then
			local cb = (box and box.inputChangedCallback) or (qi and qi.inputChangedCallback)
			if type(cb) == "function" then return pcall(cb) and true or false end
			return false
		end
	end
	return NotifyCommodityQuantityChanged(bd, qi, current)
end

function CQ:SelectCheapestClassicAuction(itemID, maxQty)
	if type(GetNumAuctionItems) ~= "function" or type(GetAuctionItemInfo) ~= "function" or type(SetSelectedAuctionItem) ~= "function" then
		return nil
	end
	local okN, n = pcall(GetNumAuctionItems, "list")
	if not okN or type(n) ~= "number" or n <= 0 then return nil end
	local bestIdx, bestUnit
	for i = 1, n do
		local ok, _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = pcall(GetAuctionItemInfo, "list", i)
		if ok and buyout and buyout > 0 then
			count = tonumber(count) or 1
			id = tonumber(id)
			if (not itemID or not id or id == itemID) and (not maxQty or maxQty <= 0 or count <= maxQty) then
				local unit = buyout / max(1, count)
				if not bestUnit or unit < bestUnit then
					bestUnit = unit
					bestIdx = i
				end
			end
		end
	end
	if bestIdx then pcall(SetSelectedAuctionItem, "list", bestIdx) end
	return bestIdx
end

local function DisplayedCommodityItemID()
	local ah = rawget(_G, "AuctionHouseFrame")
	local frame = ah and ah.CommoditiesBuyFrame
	if not frame then return nil, false end
	if frame.IsShown and not frame:IsShown() then return nil, false end
	if not frame.IsShown then
		local modes = rawget(_G, "AuctionHouseFrameDisplayMode")
		local dm = ah.displayMode
		if not (modes and dm and ((modes.CommoditiesBuy and dm == modes.CommoditiesBuy) or (modes.ItemBuy and dm == modes.ItemBuy))) then
			return nil, false
		end
	end
	local display = frame.BuyDisplay
	if display and type(display.GetItemID) == "function" then
		local ok, id = pcall(display.GetItemID, display)
		if ok and tonumber(id) then return tonumber(id), true end
	end
	return nil, true
end

-- Leave the old item's commodity buy page so the AH shows results for the newly clicked material.
function CQ:LeaveCommodityBuyView()
	local ah = rawget(_G, "AuctionHouseFrame")
	local modes = rawget(_G, "AuctionHouseFrameDisplayMode")
	if not (ah and modes and type(ah.SetDisplayMode) == "function") then return false end
	local dm = ah.displayMode
	local cbf = ah.CommoditiesBuyFrame
	local onBuyPage = (modes.CommoditiesBuy and dm == modes.CommoditiesBuy) or (modes.ItemBuy and dm == modes.ItemBuy)
		or (cbf and cbf.IsShown and cbf:IsShown())
	if onBuyPage and modes.Buy then
		local ok = pcall(ah.SetDisplayMode, ah, modes.Buy)
		return ok and true or false
	end
	return false
end

-- Apply the pending quantity prefill ONLY when the commodity buy page is showing exactly that item.
function CQ:TryApplyPrefill(eventItemID)
	local pp = self.pendingPrefill
	if not pp then return false end
	-- One write per shopping-list click. Later result/price events must not put Need back.
	if pp.applied then self.pendingPrefill = nil; return false end
	if Clock() > (pp.expires or 0) then self.pendingPrefill = nil; return false end
	eventItemID = tonumber(eventItemID)
	if eventItemID and eventItemID ~= pp.itemID then return false end
	local shownID, shown = DisplayedCommodityItemID()
	if not shown or shownID ~= pp.itemID then return false end
	local ah = rawget(_G, "AuctionHouseFrame")
	local bd = ah and ah.CommoditiesBuyFrame and ah.CommoditiesBuyFrame.BuyDisplay
	local qi = bd and bd.QuantityInput
	local box = qi and (qi.InputBox or qi.EditBox)
	if box and box.HasFocus then
		local okF, focused = pcall(box.HasFocus, box)
		if okF and focused then
			-- User is typing: leave their number alone and stop retrying this click.
			pp.applied = true
			self.pendingPrefill = nil
			return false
		end
	end
	local ok = self:PrefillBuyQuantity(pp.qty)
	if ok then
		pp.applied = true
		self.pendingPrefill = nil
		self.pendingAutoFill = { itemID = pp.itemID, qty = pp.qty, applied = true }
	end
	return ok
end

function CQ:SearchReagent(itemID, itemName, needQty)
	itemID = tonumber(itemID)
	local ah = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not (ah and ah.IsShown and ah:IsShown()) then return false end
	if NS.UmbralScan and NS.UmbralScan.running then
		if NS.Print then NS.Print("Wait for Tradewind Scan to finish before searching.") end
		return false
	end
	local qty = floor(tonumber(needQty) or 0)
	if qty <= 0 then
		local sum = self:GetReagentSummary()
		for _, m in ipairs(sum.reagents) do
			if m.itemID == itemID then qty = m.toBuy or 0; break end
		end
	end
	self.pendingBuy = (qty > 0) and { itemID = itemID, qty = qty, at = Clock() } or nil
	self.pendingPrefill = (qty > 0) and { itemID = itemID, qty = qty, expires = Clock() + 5 } or nil

	-- If another material's buy page is open, go back to the Buy list first.
	local shownID, shown = DisplayedCommodityItemID()
	if shown and shownID ~= itemID then self:LeaveCommodityBuyView() end

	local ok = false
	local at = rawget(_G, "Auctionator")
	if type(at) == "table" and at.API and at.API.v1 and type(at.API.v1.MultiSearchExact) == "function" then
		local name = itemName or select(1, ItemNameAndIcon(itemID))
		if name and name ~= "" then
			local atShop = rawget(_G, "AuctionatorShoppingTabFrame")
			if atShop and atShop.IsShown and atShop:IsShown() then
				ok = pcall(at.API.v1.MultiSearchExact, "UmbralMarket", { name })
			end
		end
	end
	if not ok then
		local key = NS.UmbralScan and NS.UmbralScan.GetItemKey and NS.UmbralScan:GetItemKey(itemID)
		-- Open the clicked material's own buy page directly when the AH supports it.
		if key and type(ah.SelectBrowseResult) == "function" then
			local okSel = pcall(ah.SelectBrowseResult, ah, { itemKey = key })
			if okSel then ok = true end
		end
		if not ok then ok = (key and SearchKeys({ key })) or SearchName(itemName or select(1, ItemNameAndIcon(itemID))) end
		if ok and key and type(ah.SelectBrowseResult) ~= "function" then
			-- results list shows the material; user clicks it to open the buy page
		end
	end
	if ok then
		self.lastSearched = itemID
		-- Only fill right away if the buy page already shows THIS item (never the old one).
		self:TryApplyPrefill(itemID)
		if C_Timer and C_Timer.After then
			C_Timer.After(0.12, function() CQ:TryApplyPrefill(itemID) end)
		end
		self:RefreshAHPanel()
	else
		self.pendingPrefill = nil
	end
	return ok
end

function CQ:SearchAllReagents()
	local ah = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not (ah and ah.IsShown and ah:IsShown()) then return 0 end
	local sum = self:GetReagentSummary()
	local todo = {}
	for _, r in ipairs(sum.reagents) do
		if r.toBuy > 0 and not r.isVendor then todo[#todo + 1] = r end
	end
	if #todo == 0 then return 0 end

	-- Primary: one multi-item C_AuctionHouse.SearchForItemKeys call
	if C_AuctionHouse and type(C_AuctionHouse.SearchForItemKeys) == "function" then
		local keys = {}
		for _, r in ipairs(todo) do
			local key = NS.UmbralScan and NS.UmbralScan.GetItemKey and NS.UmbralScan:GetItemKey(r.itemID)
			if key then keys[#keys + 1] = key end
		end
		if #keys > 0 and SearchKeys(keys) then
			self.lastSearched = nil
			self:RefreshAHPanel()
			return #keys
		end
	end

	-- Fallback: cycle through missing reagents one by one
	self.searchCycleIdx = (self.searchCycleIdx % #todo) + 1
	local pick = todo[self.searchCycleIdx]
	return self:SearchReagent(pick.itemID, pick.name) and 1 or 0
end

-- ---------------------------------------------------------------------------
-- Profession Crafting (hardware-click safe C_TradeSkillUI.CraftRecipe / DoTradeSkill)
-- ---------------------------------------------------------------------------
function CQ:GetSelectedTradeSkillRecipe()
	-- Modern WoW Forever ProfessionsFrame
	local pf = rawget(_G, "ProfessionsFrame")
	if pf and pf.CraftingPage and pf.CraftingPage.SchematicForm and type(pf.CraftingPage.SchematicForm.GetRecipeInfo) == "function" then
		local ok, info = pcall(pf.CraftingPage.SchematicForm.GetRecipeInfo, pf.CraftingPage.SchematicForm)
		if ok and type(info) == "table" and info.recipeID then
			local outID = tonumber(info.outputItemID)
			if not outID and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
				local okS, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, info.recipeID, false)
				if okS and type(sch) == "table" then outID = tonumber(sch.outputItemID) end
			end
			if outID then
				local profName
				if C_TradeSkillUI and type(C_TradeSkillUI.GetBaseProfessionInfo) == "function" then
					local okP, pinfo = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
					if okP and type(pinfo) == "table" then profName = pinfo.professionName end
				end
				return {
					id = outID,
					recipeId = info.recipeID,
					name = info.name,
					prof = profName or "Craft",
					icon = info.icon,
					numAvailable = tonumber(info.numAvailable) or 0,
				}
			end
		end
	end
	-- Classic TradeSkillFrame fallback
	if type(GetTradeSkillSelectionIndex) == "function" and type(GetTradeSkillInfo) == "function" then
		local okI, idx = pcall(GetTradeSkillSelectionIndex)
		if okI and type(idx) == "number" and idx > 0 then
			local ok, name, skillType, numAvail = pcall(GetTradeSkillInfo, idx)
			if ok and name and skillType ~= "header" then
				local link = type(GetTradeSkillItemLink) == "function" and select(2, pcall(GetTradeSkillItemLink, idx)) or nil
				local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
				local prof = type(GetTradeSkillLine) == "function" and select(2, pcall(GetTradeSkillLine)) or "Craft"
				if id then
					return { id = id, name = name, prof = prof, numAvailable = tonumber(numAvail) or 0, skillIndex = idx }
				end
			end
		end
	end
	return nil
end

function CQ:FindReadyRecipe(profFilter)
	local sum = self:GetReagentSummary()
	for _, r in ipairs(sum.recipes) do
		if (not profFilter or r.prof == profFilter) and (r.craftable or 0) > 0 and (r.count or 0) > 0 then
			return r
		end
	end
	return nil
end

function CQ:CraftRecipeEntry(entry, numToCraft)
	if not entry then return false end
	numToCraft = max(1, floor(tonumber(numToCraft) or 1))
	-- Craft the exact queued recipe: Blizzard's recipeID is the WoW spell id on WoW Forever.
	local resolved = self:ResolveRecipe(entry)
	if resolved then
		entry = {
			id = entry.id or resolved.id,
			recipeId = resolved.recipeId or entry.recipeId,
			spell = resolved.spell or entry.spell,
			name = resolved.name or entry.name,
			prof = resolved.prof or entry.prof,
		}
	end
	-- Blizzard's recipeID is the WoW spell id. Prefer the live id (validated against
	-- C_TradeSkillUI.GetRecipeInfo / GetAllRecipeIDs) so a stored UmbralData row id never
	-- gets passed to CraftRecipe.
	local craftID, liveInfo = self:ResolveLiveRecipeID(entry)
	craftID = craftID or entry.spell or entry.recipeId
	-- Modern C_TradeSkillUI.CraftRecipe (same call Blizzard's Create / Create All use:
	-- C_TradeSkillUI.CraftRecipe(recipeID, count, craftingReagentInfos, ...))
	if craftID and C_TradeSkillUI and type(C_TradeSkillUI.CraftRecipe) == "function" then
		self.pendingCraft = {
			id = entry.id,
			recipeId = entry.recipeId,
			spell = craftID,
			startedAt = Clock(),
			lastDecAt = 0,
		}
		local ok, err = pcall(C_TradeSkillUI.CraftRecipe, craftID, numToCraft)
		if ok then
			self.lastCraftError = nil
			return true
		end
		self.pendingCraft = nil
		self.lastCraftError = tostring(err)
	end
	-- Classic DoTradeSkill fallback
	if type(GetNumTradeSkills) == "function" and type(DoTradeSkill) == "function" then
		local okN, n = pcall(GetNumTradeSkills)
		if okN and type(n) == "number" then
			for i = 1, n do
				local ok, sname, stype = pcall(GetTradeSkillInfo, i)
				if ok and stype ~= "header" then
					local link = type(GetTradeSkillItemLink) == "function" and select(2, pcall(GetTradeSkillItemLink, i)) or nil
					local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
					-- Prefer the recipe name: several recipes can share an output item
					-- (Smelt Gold vs Transmute: Iron to Gold both make Gold Bar).
					local nameMatch = sname and entry.name and sname == entry.name
					local idMatch = id == entry.id and not (sname and entry.name and sname ~= entry.name and entry.spell)
					if nameMatch or idMatch then
						self.pendingCraft = {
							id = entry.id,
							recipeId = entry.recipeId,
							spell = entry.spell,
							startedAt = Clock(),
							lastDecAt = 0,
						}
						local okD = pcall(DoTradeSkill, i, numToCraft)
						if okD then return true end
						self.pendingCraft = nil
						break
					end
				end
			end
		end
	end
	return false
end

-- Live Blizzard recipeID (WoW spell id) for a queued entry.
-- Checks the resolved spell first, then the stored ids, accepting an id only when
-- C_TradeSkillUI.GetRecipeInfo knows it and its name matches the queued recipe (UmbralData row
-- ids share numbers with spell ids). Falls back to scanning C_TradeSkillUI.GetAllRecipeIDs by name.
local function LiveRecipeInfo(rid)
	if not rid or not (C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeInfo) == "function") then return nil end
	local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
	if ok and type(info) == "table" then return info end
	return nil
end

-- Cache of the open profession's live Blizzard recipes (name -> recipeID), built once from
-- C_TradeSkillUI.GetAllRecipeIDs and reused. Invalidated on TRADE_SKILL_SHOW /
-- TRADE_SKILL_DATA_SOURCE_CHANGED, or on TRADE_SKILL_LIST_UPDATE when the recipe count changes.
function CQ:InvalidateLiveRecipes()
	self:InvalidateSummaryCache()
	self.liveRecipeByName = nil
	self.liveRecipeCount = nil
end

function CQ:CheckLiveRecipeCount()
	if not self.liveRecipeByName then return end
	if not (C_TradeSkillUI and type(C_TradeSkillUI.GetAllRecipeIDs) == "function") then return end
	local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
	if not ok or type(ids) ~= "table" or #ids ~= self.liveRecipeCount then
		self:InvalidateLiveRecipes()
	end
end

local function LiveRecipeMap()
	if CQ.liveRecipeByName then return CQ.liveRecipeByName end
	if not (C_TradeSkillUI and type(C_TradeSkillUI.GetAllRecipeIDs) == "function") then return nil end
	local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
	if not ok or type(ids) ~= "table" then return nil end
	local map = {}
	for _, rid in ipairs(ids) do
		local info = LiveRecipeInfo(rid)
		local nm = info and NormName(info.name)
		if nm and not map[nm] then
			map[nm] = { id = tonumber(info.recipeID) or tonumber(rid), info = info }
		end
	end
	CQ.liveRecipeByName = map
	CQ.liveRecipeCount = #ids
	return map
end
CQ.LiveRecipeMap = LiveRecipeMap

function CQ:ResolveLiveRecipeID(entry)
	if type(entry) ~= "table" then return nil end
	local resolved = self:ResolveRecipe(entry)
	local wantName = NormName((resolved and resolved.name) or entry.name)
	local hasAPI = C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeInfo) == "function"
	local cands, seen = {}, {}
	local function add(v)
		v = tonumber(v)
		if v and v > 0 and not seen[v] then seen[v] = true; cands[#cands + 1] = v end
	end
	add(resolved and resolved.spell)
	add(entry.spell)
	add(entry.recipeID) -- Blizzard recipeID field, when a caller stored it
	add(resolved and resolved.recipeId)
	add(entry.recipeId)
	if hasAPI then
		for _, rid in ipairs(cands) do
			local info = LiveRecipeInfo(rid)
			if info then
				local nm = NormName(info.name)
				if not wantName or not nm or nm == wantName then
					return tonumber(info.recipeID) or rid, info
				end
			end
		end
		if wantName then
			local map = LiveRecipeMap()
			local hit = map and map[wantName]
			if hit then return hit.id, hit.info end
		end
		-- Nothing live matched: still hand back the resolved spell (never a bare row id when a spell exists).
	end
	return (resolved and resolved.spell) or entry.spell or cands[1], nil
end

local function CraftMsg(msg)
	if NS.Print then NS.Print(msg) end
end

-- Profession currently open in the profession window (nil when unknown).
local function OpenProfessionName()
	if C_TradeSkillUI and type(C_TradeSkillUI.GetBaseProfessionInfo) == "function" then
		local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
		if ok and type(info) == "table" and type(info.professionName) == "string" and info.professionName ~= "" then
			return info.professionName
		end
	end
	return nil
end

-- First queued recipe that is craftable now, preferring recipes of the open profession.
function CQ:FindReadyRecipeForOpenProfession()
	local openProf = OpenProfessionName()
	local sum = self:GetReagentSummary()
	local firstReady, firstAny, otherProf
	for _, r in ipairs(sum.recipes) do
		if (r.count or 0) > 0 then
			firstAny = firstAny or r
			if (r.craftable or 0) > 0 then
				firstReady = firstReady or r
				if not openProf or not r.prof or r.prof == "Craft" or r.prof == openProf then
					return r
				end
				otherProf = otherProf or r
			end
		end
	end
	return nil, firstReady or firstAny, otherProf
end

local function PlayerIsCasting()
	if type(UnitCastingInfo) == "function" then
		local ok, name = pcall(UnitCastingInfo, "player")
		if ok and name then return true end
	end
	if type(UnitChannelInfo) == "function" then
		local ok, name = pcall(UnitChannelInfo, "player")
		if ok and name then return true end
	end
	return false
end

local function CraftFromQueue(self, all)
	if not ProfessionWindowOpen() then
		CraftMsg("Open your profession window to craft from the queue.")
		return false
	end
	local r, any, other = self:FindReadyRecipeForOpenProfession()
	if not r then
		if other then
			CraftMsg("Open " .. tostring(other.prof) .. " to craft " .. tostring(other.name) .. ".")
		elseif any then
			CraftMsg("Nothing in the queue is craftable right now (materials missing).")
		else
			CraftMsg("The craft queue is empty.")
		end
		return false
	end
	local n = 1
	if all then
		local craftable = r.craftable or 0
		local _, info = self:ResolveLiveRecipeID(r)
		if info and type(info.numAvailable) == "number" then craftable = max(0, floor(info.numAvailable)) end
		n = min(r.count or 1, craftable)
		if n <= 0 then
			CraftMsg("Nothing in the queue is craftable right now (materials missing).")
			return false
		end
	end
	-- Clicking again while a craft is still casting would interrupt / fail it: ignore cleanly.
	if PlayerIsCasting() then
		return false
	end
	-- One hardware click = one CraftRecipe call with the full count (WoW blocks extra casts per click).
	local ok = self:CraftRecipeEntry(r, n)
	if not ok then
		CraftMsg("Could not craft " .. tostring(r.name) .. (self.lastCraftError and (" (" .. self.lastCraftError .. ")") or "") .. ".")
	end
	return ok
end

function CQ:CraftNext()
	return CraftFromQueue(self, false)
end

function CQ:CraftAll()
	return CraftFromQueue(self, true)
end

-- Auto-decrement queued count when a craft finishes (deduped so multiple events never double-decrement)
--
-- One finished craft can raise both TRADE_SKILL_ITEM_CRAFTED_RESULT (itemID, no spell) and
-- UNIT_SPELLCAST_SUCCEEDED (spell, no item). Those used to produce different dedupe keys
-- ("item:" vs "item:spell"), so a single craft could decrement the queue twice. A completion that
-- arrives within 0.25s of the previous decrement and does not name a different spell is now
-- treated as the same craft. Two different recipes crafted back to back (Smelt Gold, then
-- Transmute: Iron to Gold) still both count.
local function EntryMatchesSpell(self, entry, wantSpell)
	if entry.spell == wantSpell or entry.recipeId == wantSpell then return true end
	if entry.spell ~= nil then return false end
	local r = self:ResolveRecipe(entry)
	return (r and r.spell == wantSpell) and true or false
end

function CQ:OnCraftCompleted(itemID, spellID, spellName)
	local q = EnsureQueueDB()
	if #q == 0 then return false end
	local now = Clock()
	local pc = self.pendingCraft
	spellID = tonumber(spellID)
	if not spellID and type(spellName) == "string" then
		local map = LiveRecipeMap()
		local hit = map and map[NormName(spellName)]
		if hit then spellID = hit.id end
	end
	if self.lastAutoDecAt and (now - self.lastAutoDecAt) < 0.25 then
		local prevSpell = self.lastAutoDecSpell
		if not spellID or not prevSpell or spellID == prevSpell then
			return false
		end
	end
	-- Prefer the exact recipe (spell) over the output item, which can be shared by
	-- several queued recipes (e.g. Smelt Gold + Transmute: Iron to Gold).
	local target, matchedBySpell
	local wantSpell = spellID or (pc and pc.spell)
	if wantSpell then
		for _, entry in ipairs(q) do
			if EntryMatchesSpell(self, entry, wantSpell) then
				target = entry
				matchedBySpell = true
				break
			end
		end
	end
	if not target and pc and pc.spell and pc.spell ~= wantSpell then
		for _, entry in ipairs(q) do
			if EntryMatchesSpell(self, entry, pc.spell) then target = entry; break end
		end
	end
	-- Output-item fallback only for the craft we started, or for a crafted-result event that
		-- carries the item. An unrelated player spell must never decrement the queue by item.
	if not target and (itemID or (pc and not spellID)) then
		for _, entry in ipairs(q) do
			if (itemID and entry.id == itemID) or (pc and not spellID and entry.id == pc.id) then
				target = entry
				break
			end
		end
	end
	if not target then return false end
	-- A spell that is not the queued craft we started, and that we cannot tie to the queue by
		-- spell, is ignored (e.g. a non-craft spell cast while a queue craft is pending).
	if pc and spellID and pc.spell and spellID ~= pc.spell and not matchedBySpell then
		local r = self:ResolveRecipe(target)
		if not (r and r.spell == pc.spell) then return false end
	end
	self.lastAutoDecAt = now
	self.lastAutoDecId = target.id
	self.lastAutoDecSpell = spellID or (pc and pc.spell) or (self:ResolveRecipe(target) or {}).spell
	self.lastAutoDecKey = tostring(itemID or (pc and pc.id)) .. ":" .. tostring(spellID or "")
	local remaining = (tonumber(target.count) or 1) - 1
	-- Update the queue data now, but redraw visible panels once through the coalesced refresh
	-- instead of synchronously rebuilding every panel inside the craft event.
	self.deferNotify = true
	if remaining <= 0 then
		self:Remove(target)
		if pc and pc.id == target.id then self.pendingCraft = nil end
	else
		self:SetQty(target, remaining)
	end
	self.deferNotify = nil
	return true
end

-- ---------------------------------------------------------------------------
-- Styled UI Helpers (BetterBags gold-beveled dark buttons)
-- ---------------------------------------------------------------------------
local function StyleGoldButton(btn, label, w, h, onClick)
	btn:SetSize(w, h)
	if btn.SetBackdrop then
		btn:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false,
			edgeSize = 10,
			insets = { left = 2, right = 2, top = 2, bottom = 2 },
		})
		btn:SetBackdropColor(0.11, 0.09, 0.07, 0.96)
		btn:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.85)
	end
	local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs:SetPoint("CENTER", 0, 0)
	fs:SetTextColor(0.95, 0.79, 0.37)
	fs:SetText(label)
	btn.text = fs
	function btn:SetText(t) if self.text then self.text:SetText(t) end end
	function btn:SetAccent(enabled, emerald)
		self._umEnabled = enabled and true or false
		if self.SetEnabled then pcall(self.SetEnabled, self, self._umEnabled) end
		if self.SetBackdropColor then
			if not self._umEnabled then
				self:SetBackdropColor(0.08, 0.07, 0.06, 0.75)
				self:SetBackdropBorderColor(0.45, 0.40, 0.33, 0.45)
			elseif emerald then
				self:SetBackdropColor(0.08, 0.24, 0.15, 0.96)
				self:SetBackdropBorderColor(0.31, 0.82, 0.55, 0.92)
			else
				self:SetBackdropColor(0.14, 0.11, 0.08, 0.96)
				self:SetBackdropBorderColor(0.95, 0.79, 0.37, 0.90)
			end
		end
		if self.text then
			if not self._umEnabled then
				self.text:SetTextColor(0.50, 0.46, 0.40)
			elseif emerald then
				self.text:SetTextColor(0.40, 0.92, 0.64)
			else
				self.text:SetTextColor(0.95, 0.79, 0.37)
			end
		end
	end
	btn:SetScript("OnClick", function(self)
		if self._umEnabled == false then return end
		if onClick then onClick(self) end
	end)
	btn:SetScript("OnEnter", function(self)
		if self._umEnabled == false then return end
		if self.SetBackdropColor then self:SetBackdropColor(0.22, 0.17, 0.11, 0.98) end
	end)
	btn:SetScript("OnLeave", function(self)
		self:SetAccent(self._umEnabled ~= false, self._umEmerald)
	end)
	btn._umEnabled = true
	return btn
end

local function CreateSmallCloseButton(parent, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelCloseButton")
	b:SetSize(24, 24)
	b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 2)
	b:SetScript("OnClick", onClick)
	return b
end

-- ---------------------------------------------------------------------------
-- 1) Docked Auction House Shopping List Panel
-- ---------------------------------------------------------------------------
local AH_W = 336
local AH_RECIPE_MAX = 5    -- visible Craft Queue recipe rows before the list scrolls
local AH_RECIPE_H = 21
local AH_ROW_MAX = 40   -- pool; visible count follows the panel height
local AH_ROW_H = 21
local AH_LIST_TOP = -120
local AH_FOOTER_H = 80

-- Reagent table columns (x offset + width inside a row of width AH_W - 24 = 312).
-- Need ends at 218 and Cost starts at 224, so a 3-digit Need never touches the cost text.
local AH_COL_HAVE_X, AH_COL_HAVE_W = 148, 34
local AH_COL_NEED_X, AH_COL_NEED_W = 184, 34
local AH_COL_COST_X, AH_COL_COST_W = 224, 72   -- right edge 296, clear of the row's x button (298+)
local AH_GREY = "|cff777777"

-- Slim scrollbar: subtle dark track + proportional warm gold thumb. Hidden when everything fits.
local function CreateSlimScrollBar(parent)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetWidth(5)
	if bar.SetFrameLevel and parent.GetFrameLevel then bar:SetFrameLevel((parent:GetFrameLevel() or 1) + 8) end
	local track = bar:CreateTexture(nil, "BACKGROUND")
	track:SetAllPoints()
	track:SetColorTexture(0.03, 0.025, 0.02, 0.85)
	bar.track = track
	local edge = bar:CreateTexture(nil, "BORDER")
	edge:SetAllPoints()
	edge:SetColorTexture(0.79, 0.64, 0.42, 0.18)
	local thumb = bar:CreateTexture(nil, "ARTWORK")
	thumb:SetWidth(5)
	thumb:SetColorTexture(0.86, 0.70, 0.40, 0.95)
	bar.thumb = thumb
	bar:Hide()
	return bar
end

-- total rows, visible rows, current offset. Thumb height = visible/total of the track,
-- thumb position = offset / (total - visible) of the remaining track.
local function UpdateSlimScrollBar(bar, total, visible, offset, trackH)
	if not bar then return end
	total = total or 0
	visible = visible or 0
	if visible <= 0 or total <= visible then
		bar.thumbFrac, bar.thumbPos = nil, nil
		bar:Hide()
		return
	end
	if trackH and trackH > 0 then bar:SetHeight(trackH) end
	local h = trackH or (bar.GetHeight and bar:GetHeight()) or 0
	if not h or h <= 0 then h = visible * 20 end
	local thumbH = max(12, floor(h * visible / total + 0.5))
	if thumbH > h then thumbH = h end
	local maxOff = total - visible
	local frac = maxOff > 0 and min(1, max(0, (offset or 0) / maxOff)) or 0
	local y = -floor((h - thumbH) * frac + 0.5)
	bar.thumb:ClearAllPoints()
	bar.thumb:SetHeight(thumbH)
	bar.thumb:SetPoint("TOP", bar, "TOP", 0, y)
	bar.thumbH, bar.thumbY = thumbH, y
	bar.thumbFrac = visible / total
	bar.thumbPos = frac
	bar:Show()
end

function CQ:PlaceAHToggle()
	local b = self.ahToggleBtn
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not (b and house) then return end
	b:ClearAllPoints()
	local scanBtn = NS.UmbralScan and NS.UmbralScan.button
	if scanBtn and scanBtn.IsShown and scanBtn:IsShown() then
		b:SetPoint("LEFT", scanBtn, "RIGHT", 6, 0)
	elseif house.MoneyFrameBorder then
		b:SetPoint("LEFT", house.MoneyFrameBorder, "RIGHT", 8, 0)
	else
		b:SetPoint("BOTTOMLEFT", house, "BOTTOMLEFT", 312, 6)
	end
end

function CQ:CreateAHToggle()
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if self.ahToggleBtn or not house or type(CreateFrame) ~= "function" then return self.ahToggleBtn end
	local b = T and T.CreateFrame and T.CreateFrame("Button", "UmbralMarketShopToggle", house)
		or CreateFrame("Button", "UmbralMarketShopToggle", house)
	StyleGoldButton(b, "Shop", 58, 22, function()
		if CQ:IsAHCollapsed() or CQ.ahHidden then
			-- collapsed / hidden: pop the shopping list right back open
			CQ.ahHidden = false
			CQ:SetAHCollapsed(false)
		else
			CQ.ahHidden = not CQ.ahHidden
		end
		CQ:RefreshAHPanel()
	end)
	self.ahToggleBtn = b
	self:PlaceAHToggle()
	return b
end

function CQ:CreateAHPanel()
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if self.ahFrame or not house or type(CreateFrame) ~= "function" then return self.ahFrame end

	local f = T and T.CreateFrame and T.CreateFrame("Frame", "UmbralMarketAHQueueFrame", house)
		or CreateFrame("Frame", "UmbralMarketAHQueueFrame", house)
	f:SetWidth(AH_W)
	-- Full height of the Auction House window: top and bottom edges line up with it.
	f:SetPoint("TOPLEFT", house, "TOPRIGHT", 6, 0)
	f:SetPoint("BOTTOMLEFT", house, "BOTTOMRIGHT", 6, 0)
	if not (house.GetHeight and (house:GetHeight() or 0) > 0) then f:SetHeight(430) end
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(_, delta) CQ:OnAHPanelWheel(delta) end)
	f:SetScript("OnSizeChanged", function() CQ:LayoutAHReagents() end)
	f:EnableMouse(true)
	if f.SetToplevel then pcall(f.SetToplevel, f, true) end
	local closeBtn = CreateSmallCloseButton(f, function()
		CQ.ahHidden = true
		f:Hide()
	end)
	if T and T.SkinBetterBags then
		T.SkinBetterBags(f, { title = "Tradewind · Craft Queue", close = closeBtn })
	elseif f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(0.05, 0.04, 0.03, 0.96)
		f:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.92)
	end

	-- Top queued recipes list
	f.recipeRows = {}
	for i = 1, AH_RECIPE_MAX do
		local r = CreateFrame("Frame", nil, f)
		r:SetSize(AH_W - 24, 20)
		r:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -30 - (i - 1) * 21)
		if r.EnableMouseWheel then r:EnableMouseWheel(true) end
		r:SetScript("OnMouseWheel", function(_, delta) CQ:ScrollAHRecipes(-delta) end)
		local nameFs = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		nameFs:SetPoint("LEFT", r, "LEFT", 0, 0)
		nameFs:SetWidth(164)
		nameFs:SetJustifyH("LEFT")
		if nameFs.SetWordWrap then nameFs:SetWordWrap(false) end
		r.nameFs = nameFs

		local profFs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		profFs:SetPoint("RIGHT", r, "RIGHT", -48, 0)
		profFs:SetJustifyH("RIGHT")
		r.profitFs = profFs

		local btnMinus = CreateFrame("Button", nil, r)
		btnMinus:SetSize(14, 16)
		btnMinus:SetPoint("RIGHT", r, "RIGHT", -32, 0)
		local mf = btnMinus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		mf:SetPoint("CENTER"); mf:SetText(MUTED .. "-|r")
		btnMinus:SetScript("OnClick", function()
			if r.entry then CQ:SetQty(r.entry, (r.entry.count or 1) - 1) end
		end)
		r.btnMinus = btnMinus

		local btnPlus = CreateFrame("Button", nil, r)
		btnPlus:SetSize(14, 16)
		btnPlus:SetPoint("RIGHT", r, "RIGHT", -17, 0)
		local pf = btnPlus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		pf:SetPoint("CENTER"); pf:SetText(GOLD .. "+|r")
		btnPlus:SetScript("OnClick", function()
			if r.entry then CQ:SetQty(r.entry, (r.entry.count or 1) + 1) end
		end)
		r.btnPlus = btnPlus

		local btnX = CreateFrame("Button", nil, r)
		btnX:SetSize(14, 16)
		btnX:SetPoint("RIGHT", r, "RIGHT", -1, 0)
		local xf = btnX:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		xf:SetPoint("CENTER"); xf:SetText(CORAL .. "x|r")
		btnX:SetScript("OnClick", function()
			if r.entry then CQ:Remove(r.entry) end
		end)
		r.btnX = btnX
		for _, b in ipairs({ btnMinus, btnPlus, btnX }) do
			if b.EnableMouseWheel then b:EnableMouseWheel(true) end
			b:SetScript("OnMouseWheel", function(_, delta) CQ:ScrollAHRecipes(-delta) end)
		end
		r:Hide()
		f.recipeRows[i] = r
	end

	f.recipeScrollBar = CreateSlimScrollBar(f)
	f.recipeScrollBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -68)
	f.recipeScrollBar:SetHeight(AH_RECIPE_MAX * AH_RECIPE_H)

	-- Table header bar (Item | Have | Need | Cost)
	local listTop = -120
	local hdr = CreateFrame("Frame", nil, f)
	hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 12, listTop)
	hdr:SetSize(AH_W - 24, 20)
	local hbg = hdr:CreateTexture(nil, "BACKGROUND")
	hbg:SetAllPoints()
	hbg:SetColorTexture(0.12, 0.10, 0.08, 0.92)
	local hline = hdr:CreateTexture(nil, "BORDER")
	hline:SetHeight(1)
	hline:SetPoint("BOTTOMLEFT"); hline:SetPoint("BOTTOMRIGHT")
	hline:SetColorTexture(0.79, 0.64, 0.42, 0.45)

	local function HdrCol(txt, x, w, align)
		local fs = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		fs:SetPoint("LEFT", hdr, "LEFT", x, 0)
		fs:SetWidth(w)
		fs:SetJustifyH(align)
		fs:SetTextColor(0.95, 0.79, 0.37)
		fs:SetText(txt)
		return fs
	end
	HdrCol("Item",  6,   140, "LEFT")
	HdrCol("Have",  AH_COL_HAVE_X, AH_COL_HAVE_W, "RIGHT")
	HdrCol("Need",  AH_COL_NEED_X, AH_COL_NEED_W, "RIGHT")
	HdrCol("Cost",  AH_COL_COST_X, AH_COL_COST_W, "RIGHT")
	f.headerBar = hdr

	-- Reagent rows
	f.reagentRows = {}
	for i = 1, AH_ROW_MAX do
		local row = CreateFrame("Button", nil, f)
		row:SetSize(AH_W - 24, 21)
		row:SetPoint("TOPLEFT", f, "TOPLEFT", 12, listTop - 22 - (i - 1) * AH_ROW_H)
		row:EnableMouse(true)
		local bg = row:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(i % 2 == 0 and 0.09 or 0.06, i % 2 == 0 and 0.08 or 0.05, 0.06, 0.65)
		row.bg = bg
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(0.95, 0.79, 0.37, 0.12)

		local ic = row:CreateTexture(nil, "ARTWORK")
		ic:SetSize(16, 16)
		ic:SetPoint("LEFT", row, "LEFT", 4, 0)
		row.icon = ic

		local nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		nameFs:SetPoint("LEFT", ic, "RIGHT", 5, 0)
		nameFs:SetWidth(118)
		nameFs:SetJustifyH("LEFT")
		if nameFs.SetWordWrap then nameFs:SetWordWrap(false) end
		row.nameFs = nameFs

		local haveFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		haveFs:SetPoint("LEFT", row, "LEFT", AH_COL_HAVE_X, 0)
		haveFs:SetWidth(AH_COL_HAVE_W); haveFs:SetJustifyH("RIGHT")
		row.haveFs = haveFs

		local needFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		needFs:SetPoint("LEFT", row, "LEFT", AH_COL_NEED_X, 0)
		needFs:SetWidth(AH_COL_NEED_W); needFs:SetJustifyH("RIGHT")
		row.needFs = needFs

		local costFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		costFs:SetPoint("LEFT", row, "LEFT", AH_COL_COST_X, 0)
		costFs:SetWidth(AH_COL_COST_W); costFs:SetJustifyH("RIGHT")
		if costFs.SetWordWrap then costFs:SetWordWrap(false) end
		if costFs.SetMaxLines then costFs:SetMaxLines(1) end
		row.costFs = costFs

		if row.EnableMouseWheel then row:EnableMouseWheel(true) end
		row:SetScript("OnMouseWheel", function(_, delta) CQ:ScrollAHReagents(-delta) end)

		row:SetScript("OnClick", function(self)
			if self.reagent and not self.reagent.isVendor then
				CQ:SearchReagent(self.reagent.itemID, self.reagent.name, self.reagent.toBuy)
			end
		end)
		-- remove the direct shopping portion of this row
		local bx = CreateFrame("Button", nil, row)
		bx:SetSize(14, 18)
		bx:SetPoint("RIGHT", row, "RIGHT", 0, 0)
		bx:SetFrameLevel(row:GetFrameLevel() + 3)
		local bxf = bx:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		bxf:SetPoint("CENTER"); bxf:SetText(CORAL .. "x|r")
		bx:SetScript("OnClick", function()
			if row.reagent then CQ:RemoveDirectShopping(row.reagent.itemID) end
		end)
		bx:SetScript("OnEnter", function(self)
			if GameTooltip then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText("Remove from Shopping List", 0.95, 0.79, 0.37)
				GameTooltip:AddLine("Removes the shopping-list quantity. Craft reagents stay.", 0.8, 0.75, 0.65, true)
				GameTooltip:Show()
			end
		end)
		bx:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		bx:Hide()
		row.btnX = bx
		row:Hide()
		f.reagentRows[i] = row
	end

	f.reagentScrollBar = CreateSlimScrollBar(f)

	-- Footer: Still to buy + Total profit + Search all / Clear list
	local fdiv = f:CreateTexture(nil, "BORDER")
	fdiv:SetHeight(1)
	fdiv:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 74)
	fdiv:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 74)
	fdiv:SetColorTexture(0.79, 0.64, 0.42, 0.45)

	f.stillToBuyFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.stillToBuyFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 54)
	f.stillToBuyFs:SetJustifyH("LEFT")

	f.totalProfitFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.totalProfitFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 38)
	f.totalProfitFs:SetJustifyH("LEFT")

	local btnSearch = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnSearch, "Search all", 118, 22, function() CQ:SearchAllReagents() end)
	btnSearch:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
	f.btnSearchAll = btnSearch

	local btnClear = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnClear, "Clear list", 92, 22, function() CQ:Clear() end)
	btnClear:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
	f.btnClear = btnClear

	f.moreFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.moreFs:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 76)
	f.moreFs:SetJustifyH("RIGHT")
	f.moreFs:Hide()

	self.ahFrame = f
	self:LayoutAHReagents()
	return f
end

function CQ:FillAHReagentRow(row, m)
	row.reagent = m
	SetIconTexture(row.icon, m.icon)
	local done = (m.have or 0) >= (m.need or 0) or m.toBuy == 0
	row.fulfilled = done and true or false
	-- Fulfilled rows: grey text, desaturated icon, dimmed row so they read as done but stay visible.
	if row.SetAlpha then row:SetAlpha(done and 0.6 or 1) end
	if row.icon and row.icon.SetDesaturated then row.icon:SetDesaturated(done and true or false) end
	if row.icon and row.icon.SetAlpha then row.icon:SetAlpha(done and 0.55 or 1) end
	local col = done and AH_GREY or (m.itemID == self.lastSearched and GOLD or WHITE)
	local tag = ""
	if (m.directQty or 0) > 0 then tag = (done and AH_GREY or MUTED) .. ((m.need or 0) > m.directQty and " +shop" or " shop") .. "|r" end
	row.nameFs:SetText(col .. m.name .. "|r" .. tag)
	row.haveFs:SetText((done and AH_GREY or EMERALD) .. tostring(m.have) .. "|r")
	if row.btnX then row.btnX:SetShown((m.directQty or 0) > 0) end
	row.needFs:SetText((done and AH_GREY or WHITE) .. tostring(m.need) .. "|r")
	if done then
		row.costFs:SetText(AH_GREY .. "done|r")
	elseif m.isVendor then
		-- Compact "v" tag: the old "vendor " prefix overflowed the Cost column and wrapped the coin.
		row.costFs:SetText(MUTED .. "v |r" .. Money(m.totalCost))
	elseif (m.unitCost or 0) > 0 then
		row.costFs:SetText(Money(m.totalCost))
	else
		row.costFs:SetText(MUTED .. "--|r")
	end
end

-- How many reagent rows fit between the table header and the footer at the current panel height.
function CQ:AHVisibleReagentRows()
	local f = self.ahFrame
	local h = f and f.GetHeight and f:GetHeight() or 0
	if not h or h <= 0 then h = 430 end
	local avail = h + ((f.listTop or AH_LIST_TOP) - 22) - AH_FOOTER_H
	return math.max(1, math.min(AH_ROW_MAX, math.floor(avail / AH_ROW_H)))
end

function CQ:ScrollAHReagents(step)
	local n = #(self.ahReagents or {})
	local maxOff = math.max(0, n - self:AHVisibleReagentRows())
	self.ahScroll = math.max(0, math.min(maxOff, (self.ahScroll or 0) + (step or 0)))
	self:LayoutAHReagents()
end

-- Lay out reagent rows for the current height and scroll offset, stretching the list to fill the panel.
function CQ:LayoutAHReagents()
	local f = self.ahFrame
	if not f or not f.reagentRows then return end
	local list = self.ahReagents or {}
	local vis = self:AHVisibleReagentRows()
	local maxOff = math.max(0, #list - vis)
	local off = math.max(0, math.min(maxOff, self.ahScroll or 0))
	self.ahScroll = off
	for i = 1, AH_ROW_MAX do
		local row = f.reagentRows[i]
		local m = (i <= vis) and list[i + off] or nil
		if m then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f, "TOPLEFT", 12, (f.listTop or AH_LIST_TOP) - 22 - (i - 1) * AH_ROW_H)
			if row.bg and row.bg.SetColorTexture then
				row.bg:SetColorTexture(i % 2 == 0 and 0.09 or 0.06, i % 2 == 0 and 0.08 or 0.05, 0.06, 0.65)
			end
			self:FillAHReagentRow(row, m)
			row:Show()
		else
			row.reagent = nil
			row:Hide()
		end
	end
	if f.moreFs then
		if maxOff > 0 then
			f.moreFs:SetText(MUTED .. string.format("%d-%d of %d", off + 1, math.min(#list, off + vis), #list) .. "  (scroll)|r")
			f.moreFs:Show()
		else
			f.moreFs:Hide()
		end
	end
	if f.reagentScrollBar then
		local top = (f.listTop or AH_LIST_TOP) - 22
		f.reagentScrollBar:ClearAllPoints()
		f.reagentScrollBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, top)
		UpdateSlimScrollBar(f.reagentScrollBar, #list, vis, off, vis * AH_ROW_H)
	end
end

-- Mouse wheel over the Craft Queue recipe rows scrolls that list; anywhere else scrolls reagents.
function CQ:OnAHPanelWheel(delta)
	local f = self.ahFrame
	if f and (self.ahRecipeOverflow or 0) > 0 then
		local over = false
		local function hit(fr) return fr and fr.IsShown and fr:IsShown() and fr.IsMouseOver and fr:IsMouseOver() end
		if hit(f.craftHdr) or hit(f.recipeScrollBar) then over = true end
		for i = 1, AH_RECIPE_MAX do
			if hit(f.recipeRows and f.recipeRows[i]) then over = true end
		end
		if over then
			self:ScrollAHRecipes(-(delta or 0))
			return
		end
	end
	self:ScrollAHReagents(-(delta or 0))
end

function CQ:ScrollAHRecipes(step)
	local maxOff = self.ahRecipeOverflow or 0
	self.ahRecipeScroll = max(0, min(maxOff, (self.ahRecipeScroll or 0) + (step or 0)))
	if self.ahFrame then self:LayoutAHSections() end
end

-- The Auction House can extend below the bottom of the screen. The Shopping List is
-- anchored to the AH bottom, so its footer ("Still to buy", profit, buttons) goes off-screen
-- and gets clipped. Lift the panel bottom to just above the screen edge when that happens.
function CQ:KeepAHFooterOnScreen()
	local f = self.ahFrame
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not f or not house or not house.GetBottom or not f.SetPoint then return end
	local ok, hb = pcall(house.GetBottom, house)
	if not ok or type(hb) ~= "number" then return end
	local pad = 8
	local lift = 0
	if hb < 0 then lift = pad - hb end
	if self.ahFooterLift == lift and f._footerLifted == (lift > 0) then return end
	self.ahFooterLift = lift
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", house, "TOPRIGHT", 6, 0)
	f:SetPoint("BOTTOMLEFT", house, "BOTTOMRIGHT", 6, lift)
	f._footerLifted = lift > 0
end

function CQ:RefreshAHPanel()
	local f = self.ahFrame
	local enabled = Setting("showAHQueuePanel") ~= false
	if self.ahToggleBtn then
		self.ahToggleBtn:SetShown(enabled)
		local n = #EnsureQueueDB() + (CQ.DirectShoppingCount and CQ.DirectShoppingCount() or 0)
		self.ahToggleBtn:SetText(n > 0 and ("Shop (" .. n .. ")") or "Shop")
		self:PlaceAHToggle()
	end
	if not f then return end
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	local sum = self:GetReagentSummary()
	local houseShown = not (house and house.IsShown and not house:IsShown())
	local hasContent = #sum.recipes > 0 or #(sum.direct or {}) > 0
	if not enabled or self.ahHidden or not hasContent or not houseShown then
		f:Hide()
		if self.ahCollapsedTab then self.ahCollapsedTab:Hide() end
		return
	end
	if self:IsAHCollapsed() then
		f:Hide()
		self:ShowAHCollapsedTab(sum)
		return
	end
	if self.ahCollapsedTab then self.ahCollapsedTab:Hide() end
	f:Show()
	self:KeepAHFooterOnScreen()
	self:LayoutAHSections(sum)

	-- recipe / direct rows are placed by LayoutAHSections

	local todoCount = 0
	for _, m in ipairs(sum.reagents) do
		if m.toBuy ~= 0 and not m.isVendor then todoCount = todoCount + 1 end
	end
	self.ahReagents = sum.reagents
	self:LayoutAHReagents()

	f.stillToBuyFs:SetText(WHITE .. "Still to buy  |r" .. FooterMoney(sum.stillToBuyCopper))
	f.totalProfitFs:SetText(WHITE .. "Total profit  |r" .. SignedProfit(sum.totalProfitCopper))
	f.btnSearchAll:SetAccent(todoCount > 0, false)
end

-- ---------------------------------------------------------------------------
-- 2) Docked Profession Queue Panel (BetterBags style)
--    Header: "Queue (N)"
--    Grouped by profession: "▾ Alchemy (CharName)"
--    Rows: [Icon] Recipe Name  |  craftable / queued (red 0/1, emerald 20/20) + hover x / right-click
--    Footer: Craft Next | Craft All | Clear All
--    Bottom quick-add bar: [-] [1] [+] [Max] [Queue]
-- ---------------------------------------------------------------------------
local MakeQtyBox, CommitQtyBox -- defined with the main side Queue panel below

local PROF_W = 286
local PROF_H = 420
local PROF_LINE_MAX = 13
local PROF_ROW_H = 48       -- two-line rows, same as the main UmbralMarket side Queue panel
local PROF_LIST_TOP = 30
-- Footer (bottom -> top): quick-add bar [-][1][+][Max][Queue] (y 10..32), Craft Next/All/Clear All
-- (y 42..64), Total profit / Still to buy / Total spend (y 70..116), divider at 122.
local PROF_FOOTER_H = 126

-- Horizontal offset from the profession window's right edge that clears the vertical
-- profession side tabs (Mining / Alchemy / Herbalism / First Aid / Fishing / Cooking), which stick
-- out ~44-50px past ProfessionsFrame on WoW Forever. Measures any visible child that pokes past the
-- right edge; never less than 56px on ProfessionsFrame (8px gap on the Classic TradeSkillFrame).
CQ.PROF_SIDE_MIN = 56
function CQ:ProfessionSideOffset(host)
	host = host or rawget(_G, "ProfessionsFrame") or rawget(_G, "TradeSkillFrame")
	if not host then return self.PROF_SIDE_MIN end
	local isModern = host == rawget(_G, "ProfessionsFrame")
	local best = isModern and self.PROF_SIDE_MIN or 8
	local okR, hostRight = pcall(host.GetRight, host)
	if okR and type(hostRight) == "number" then
		local okC, children = pcall(function() return { host:GetChildren() } end)
		if okC and type(children) == "table" then
			for _, child in ipairs(children) do
				if child ~= self.profFrame and not (child.IsForbidden and child:IsForbidden()) then
					local shown = not child.IsShown or child:IsShown()
					local okc, cr = pcall(child.GetRight, child)
					local okl, cl = pcall(child.GetLeft, child)
					if shown and okc and type(cr) == "number" and cr > hostRight + 1 then
						if not okl or type(cl) ~= "number" or cl >= hostRight - 14 then
							local want = (cr - hostRight) + 8
							if want > best then best = want end
						end
					end
				end
			end
		end
	end
	return math.ceil(best)
end

function CQ:PlaceProfPanel()
	local f = self.profFrame
	local host = rawget(_G, "ProfessionsFrame") or rawget(_G, "TradeSkillFrame")
	if not (f and host) then return end
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", host, "TOPRIGHT", self:ProfessionSideOffset(host), 0)
end

local function ProfScroll(delta)
	CQ.profScroll = max(0, (CQ.profScroll or 0) - (delta or 0) * 2)
	CQ:RefreshProfPanel()
end

-- Keep clickable controls above the BetterBags chrome (its NineSlice sits at window level + 1,
-- TitleContainer at + 3) and make sure they receive left clicks.
local function LiftControl(btn, owner, extra)
	if not btn then return end
	if btn.SetFrameLevel then
		local base = (owner and owner.GetFrameLevel and owner:GetFrameLevel()) or 1
		btn:SetFrameLevel(base + (extra or 10))
	end
	if btn.EnableMouse then btn:EnableMouse(true) end
	if btn.RegisterForClicks and btn.GetObjectType and btn:GetObjectType() == "Button" then
		btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	end
end

local function DisableChromeMouse(f)
	local c = f and rawget(f, "bbChrome")
	if type(c) ~= "table" then return end
	if c.EnableMouse then pcall(c.EnableMouse, c, false) end
	for _, key in ipairs({ "NineSlice", "TitleContainer", "FrameGlow" }) do
		local ch = c[key]
		if type(ch) == "table" and ch.EnableMouse then pcall(ch.EnableMouse, ch, false) end
	end
end
CQ.LiftControl = LiftControl

function CQ:CreateProfPanel()
	local host = rawget(_G, "ProfessionsFrame") or rawget(_G, "TradeSkillFrame")
	if self.profFrame or not host or type(CreateFrame) ~= "function" then return self.profFrame end

	local f = T and T.CreateFrame and T.CreateFrame("Frame", "UmbralMarketProfQueueFrame", host)
		or CreateFrame("Frame", "UmbralMarketProfQueueFrame", host)
	f:SetSize(PROF_W, PROF_H)
	f:SetPoint("TOPLEFT", host, "TOPRIGHT", CQ:ProfessionSideOffset(host), 0)
	f:EnableMouse(true)
	if f.SetToplevel then pcall(f.SetToplevel, f, true) end
	local closeBtn = CreateSmallCloseButton(f, function()
		CQ.profHidden = true
		f:Hide()
	end)
	if T and T.SkinBetterBags then
		T.SkinBetterBags(f, { title = "Queue (0)", close = closeBtn })
	elseif f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(0.05, 0.04, 0.03, 0.96)
		f:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.92)
	end
	f.SetPanelTitle = function(_, txt)
		local c = rawget(f, "bbChrome")
		if c and c.TitleContainer and c.TitleContainer.TitleText then
			c.TitleContainer.TitleText:SetText(txt)
		end
		f.titleText = txt
	end

	local emptyFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	emptyFs:SetPoint("TOP", f, "TOP", 0, -60)
	emptyFs:SetWidth(PROF_W - 40)
	emptyFs:SetJustifyH("CENTER")
	emptyFs:SetText(MUTED .. "No recipes queued yet.\nSelect a recipe and use Add to Queue, or add from Tradewind's Crafts tab.|r")
	f.emptyFs = emptyFs

	-- Scrollable list area (clips rows; mouse wheel scrolls)
	local list = CreateFrame("Frame", nil, f)
	list:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -PROF_LIST_TOP)
	list:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, PROF_FOOTER_H)
	if list.SetClipsChildren then list:SetClipsChildren(true) end
	if list.EnableMouseWheel then list:EnableMouseWheel(true) end
	list:SetScript("OnMouseWheel", function(_, delta) ProfScroll(delta) end)
	f.list = list
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta) ProfScroll(delta) end)
	f.scrollBar = CreateSlimScrollBar(f)
	f.scrollBar:SetPoint("TOPRIGHT", list, "TOPRIGHT", 8, 0)
	f.scrollBar:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", 8, 0)
	if f.scrollBar.EnableMouse then f.scrollBar:EnableMouse(false) end
	DisableChromeMouse(f)

	-- Rows: same rich layout as the main side Queue panel
	--   line 1: icon + recipe name ... craftable / queued   - [qty] + x
	--   line 2: Spend <coins>                     Profit <+/- coins>
	f.lines = {}
	for i = 1, PROF_LINE_MAX do
		local row = CreateFrame("Button", nil, list)
		row:SetHeight(PROF_ROW_H - 4)
		row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(i - 1) * PROF_ROW_H)
		row:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -(i - 1) * PROF_ROW_H)
		row:EnableMouse(true)
		if row.RegisterForClicks then row:RegisterForClicks("LeftButtonUp", "RightButtonUp") end

		local bg = row:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		row.bg = bg

		local bar = row:CreateTexture(nil, "ARTWORK")
		bar:SetWidth(3)
		bar:SetPoint("TOPLEFT", 0, -3)
		bar:SetPoint("BOTTOMLEFT", 0, 3)
		bar:SetColorTexture(0.95, 0.79, 0.37, 0.8)
		bar:Hide()
		row.bar = bar

		local ic = row:CreateTexture(nil, "ARTWORK")
		ic:SetSize(20, 20)
		ic:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
		row.icon = ic

		local sep = row:CreateTexture(nil, "BORDER")
		sep:SetHeight(1)
		sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 4, -2)
		sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -4, -2)
		sep:SetColorTexture(0.79, 0.64, 0.42, 0.22)
		row.sep = sep

		local btnX = CreateFrame("Button", nil, row)
		btnX:SetSize(14, 18)
		btnX:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -4)
		local xf = btnX:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		xf:SetPoint("CENTER"); xf:SetText(CORAL .. "x|r")
		btnX:SetScript("OnClick", function()
			if row.recipe then CQ:Remove(row.recipe) end
		end)
		row.btnX = btnX
		LiftControl(btnX, row, 6)

		local plus = CreateFrame("Button", nil, row)
		plus:SetSize(16, 18)
		plus:SetPoint("RIGHT", btnX, "LEFT", -2, 0)
		local pf = plus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		pf:SetPoint("CENTER"); pf:SetText(GOLD .. "+|r")
		plus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe, (row.recipe.count or 1) + 1) end end)
		row.plus = plus
		LiftControl(plus, row, 6)

		local box = MakeQtyBox(row, 28, 18)
		box:SetPoint("RIGHT", plus, "LEFT", -2, 0)
		row.qtyBox = box
		LiftControl(box, row, 6)

		local minus = CreateFrame("Button", nil, row)
		minus:SetSize(16, 18)
		minus:SetPoint("RIGHT", box, "LEFT", -2, 0)
		local mf = minus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		mf:SetPoint("CENTER"); mf:SetText(MUTED .. "-|r")
		minus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe, (row.recipe.count or 1) - 1) end end)
		row.minus = minus
		LiftControl(minus, row, 6)

		local cntFs = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		cntFs:SetPoint("RIGHT", minus, "LEFT", -5, 0)
		cntFs:SetJustifyH("RIGHT")
		row.cntFs = cntFs

		local nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		nameFs:SetPoint("TOPLEFT", ic, "TOPRIGHT", 5, -1)
		nameFs:SetPoint("RIGHT", cntFs, "LEFT", -4, 0)
		nameFs:SetJustifyH("LEFT")
		if nameFs.SetWordWrap then nameFs:SetWordWrap(false) end
		row.nameFs = nameFs

		local hdrFs = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		hdrFs:SetPoint("LEFT", row, "LEFT", 8, 0)
		hdrFs:SetWidth(PROF_W - 40)
		hdrFs:SetJustifyH("LEFT")
		hdrFs:Hide()
		row.hdrFs = hdrFs

		local spend = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		spend:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 5)
		spend:SetJustifyH("LEFT")
		row.spendFs = spend

		local profit = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		profit:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -8, 5)
		profit:SetJustifyH("RIGHT")
		row.profitFs = profit

		row:SetScript("OnEnter", function(self)
			if self.recipe then CQ:ShowRecipeTooltip(self, self.recipe) end
		end)
		row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		row:SetScript("OnClick", function(self, button)
			if self.isHeader and self.profKey then
				CQ.collapsedProfs[self.profKey] = not CQ.collapsedProfs[self.profKey]
				CQ:RefreshProfPanel()
			elseif self.recipe and button == "RightButton" then
				CQ:Remove(self.recipe)
			end
		end)
		if row.EnableMouseWheel then row:EnableMouseWheel(true) end
		row:SetScript("OnMouseWheel", function(_, delta) ProfScroll(delta) end)
		row:Hide()
		f.lines[i] = row
	end

	-- Footer divider
	local fdiv = f:CreateTexture(nil, "BORDER")
	fdiv:SetHeight(1)
	fdiv:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 11, PROF_FOOTER_H - 4)
	fdiv:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -11, PROF_FOOTER_H - 4)
	fdiv:SetColorTexture(0.79, 0.64, 0.42, 0.45)

	-- Footer totals: Total spend / Still to buy / Total profit
	f.spendFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.spendFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 104)
	f.spendFs:SetJustifyH("LEFT")
	f.stillFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.stillFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 88)
	f.stillFs:SetJustifyH("LEFT")
	f.profitFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.profitFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 72)
	f.profitFs:SetJustifyH("LEFT")

	-- Action buttons: Craft Next | Craft All | Clear All
	local btnNext = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnNext, "Craft Next", 88, 22, function() CQ:CraftNext() end)
	btnNext:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 11, 42)
	btnNext._umEmerald = true
	f.btnCraftNext = btnNext
	LiftControl(btnNext, f, 10)

	local btnAll = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnAll, "Craft All", 84, 22, function() CQ:CraftAll() end)
	btnAll:SetPoint("LEFT", btnNext, "RIGHT", 6, 0)
	f.btnCraftAll = btnAll
	LiftControl(btnAll, f, 10)

	local btnClear = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnClear, "Clear All", 78, 22, function() CQ:Clear() end)
	btnClear:SetPoint("LEFT", btnAll, "RIGHT", 6, 0)
	f.btnClearAll = btnClear
	LiftControl(btnClear, f, 10)

	-- Quick-add bar at the very bottom: [-] [1] [+] [Max] [Queue]
	local qdiv = f:CreateTexture(nil, "BORDER")
	qdiv:SetHeight(1)
	qdiv:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 11, 36)
	qdiv:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -11, 36)
	qdiv:SetColorTexture(0.79, 0.64, 0.42, 0.25)

	local btnDec = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnDec, "-", 26, 22, function()
		CQ.quickQty = max(1, (CQ.quickQty or 1) - 1)
		CQ:RefreshProfPanel()
	end)
	btnDec:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 11, 10)
	f.btnQuickMinus = btnDec
	LiftControl(btnDec, f, 10)

	-- Quick quantity is a real EditBox so a number can be typed (Enter / clicking away commits it).
	local qtyBox = CreateFrame("EditBox", nil, f, T and T.BackdropTemplate and T.BackdropTemplate() or nil)
	qtyBox:SetSize(38, 22)
	qtyBox:SetPoint("LEFT", btnDec, "RIGHT", 4, 0)
	if qtyBox.SetAutoFocus then qtyBox:SetAutoFocus(false) end
	if qtyBox.SetNumeric then qtyBox:SetNumeric(true) end
	if qtyBox.SetMaxLetters then qtyBox:SetMaxLetters(3) end
	if qtyBox.SetJustifyH then qtyBox:SetJustifyH("CENTER") end
	if qtyBox.SetFontObject and GameFontHighlightSmall then qtyBox:SetFontObject(GameFontHighlightSmall) end
	if qtyBox.SetTextInsets then qtyBox:SetTextInsets(2, 2, 0, 0) end
	if qtyBox.SetBackdrop then
		qtyBox:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 8,
			insets = { left = 2, right = 2, top = 2, bottom = 2 },
		})
		qtyBox:SetBackdropColor(0.06, 0.05, 0.04, 0.95)
		qtyBox:SetBackdropBorderColor(0.65, 0.54, 0.36, 0.7)
	end
	qtyBox:SetText("1")
	local function CommitQuickQty(self)
		local n = tonumber(self:GetText())
		if n then CQ.quickQty = max(1, min(999, floor(n))) end
		self:SetText(tostring(CQ.quickQty or 1))
	end
	qtyBox:SetScript("OnEnterPressed", function(self) CommitQuickQty(self); if self.ClearFocus then self:ClearFocus() end end)
	qtyBox:SetScript("OnEditFocusLost", CommitQuickQty)
	qtyBox:SetScript("OnEscapePressed", function(self) self:SetText(tostring(CQ.quickQty or 1)); if self.ClearFocus then self:ClearFocus() end end)
	qtyBox:SetScript("OnEditFocusGained", function(self) if self.HighlightText then self:HighlightText() end end)
	f.quickQtyBox = qtyBox
	f.quickQtyFs = qtyBox -- refresh writes the quantity through SetText
	LiftControl(qtyBox, f, 10)

	local btnInc = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnInc, "+", 26, 22, function()
		CQ.quickQty = min(999, (CQ.quickQty or 1) + 1)
		CQ:RefreshProfPanel()
	end)
	btnInc:SetPoint("LEFT", qtyBox, "RIGHT", 4, 0)
	f.btnQuickPlus = btnInc
	LiftControl(btnInc, f, 10)

	local btnMax = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnMax, "Max", 44, 22, function()
		local sel = CQ:GetSelectedTradeSkillRecipe()
		if not sel then
			if NS.Print then NS.Print("Select a recipe in the profession window first.") end
			return
		end
		local n = (sel.numAvailable and sel.numAvailable > 0) and sel.numAvailable or 1
		CQ.quickQty = n
		if f.quickQtyBox and f.quickQtyBox.ClearFocus then f.quickQtyBox:ClearFocus() end
		CQ:RefreshProfPanel()
	end)
	btnMax:SetPoint("LEFT", btnInc, "RIGHT", 4, 0)
	f.btnQuickMax = btnMax
	LiftControl(btnMax, f, 10)

	local btnQueue = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnQueue, "Queue", 110, 22, function()
		if f.quickQtyBox and f.quickQtyBox.GetText then
			local n = tonumber(f.quickQtyBox:GetText())
			if n then CQ.quickQty = max(1, min(999, floor(n))) end
			if f.quickQtyBox.ClearFocus then f.quickQtyBox:ClearFocus() end
		end
		local sel = CQ:GetSelectedTradeSkillRecipe()
		if sel then
			CQ:Add(sel, CQ.quickQty or 1)
		elseif NS.Print then
			NS.Print("Select a recipe in the profession window first.")
		end
	end)
	btnQueue:SetPoint("LEFT", btnMax, "RIGHT", 6, 0)
	f.btnQuickAdd = btnQueue
	LiftControl(btnQueue, f, 10)

	self.profFrame = f
	return f
end

function CQ:RefreshProfPanel()
	local f = self.profFrame
	if not f then return end
	local enabled = Setting("showProfessionQueuePanel") ~= false
	local host = rawget(_G, "ProfessionsFrame") or rawget(_G, "TradeSkillFrame")
	if not enabled or self.profHidden or (host and host.IsShown and not host:IsShown()) then
		f:Hide()
		return
	end
	f:Show()
	self:PlaceProfPanel()

	local sum = self:GetReagentSummary()
	local totalCount = self:TotalQueuedCount()
	f:SetPanelTitle(string.format("Queue (%d)", totalCount))
	if f.quickQtyFs and not (f.quickQtyBox and f.quickQtyBox.HasFocus and f.quickQtyBox:HasFocus()) then
		f.quickQtyFs:SetText(tostring(self.quickQty or 1))
	end
	DisableChromeMouse(f)

	local flat = {}
	for _, r in ipairs(sum.recipes) do
		flat[#flat + 1] = { isHeader = false, recipe = r }
	end

	f.emptyFs:SetShown(#sum.recipes == 0)

	local listH = (f.list and f.list.GetHeight and f.list:GetHeight()) or 0
	if not listH or listH < PROF_ROW_H then listH = PROF_H - PROF_LIST_TOP - PROF_FOOTER_H end
	local visRows = min(PROF_LINE_MAX, max(1, floor(listH / PROF_ROW_H)))
	local maxScroll = max(0, #flat - visRows)
	self.profScroll = min(max(0, self.profScroll or 0), maxScroll)
	local off = self.profScroll

	for i = 1, PROF_LINE_MAX do
		local row = f.lines[i]
		local item = (i <= visRows) and flat[i + off] or nil
		if not item then
			row.isHeader = nil
			row.profKey = nil
			row.recipe = nil
			row:Hide()
		else
			local r = item.recipe
			row.isHeader = false
			row.profKey = nil
			row.recipe = r
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f.list, "TOPLEFT", 0, -(i - 1) * PROF_ROW_H)
			row:SetPoint("TOPRIGHT", f.list, "TOPRIGHT", 0, -(i - 1) * PROF_ROW_H)
			row.bg:SetColorTexture(0.08, 0.07, 0.05, 0.6)
			row.bar:Hide()
			row.hdrFs:Hide()
			SetIconTexture(row.icon, r.icon)
			row.icon:Show()
			row.nameFs:SetText(WHITE .. r.name .. "|r")
			row.nameFs:Show()
			local craftable = r.craftable or 0
			local queued = r.count or 1
			local col = (craftable <= 0) and CORAL or (craftable >= queued and EMERALD or GOLD)
			row.cntFs:SetText(col .. tostring(craftable) .. " / " .. tostring(queued) .. "|r")
			row.cntFs:Show()
			row.spendFs:SetText(MUTED .. "Spend |r" .. Money(r.spendTotal or 0))
			row.spendFs:Show()
			row.profitFs:SetText(MUTED .. "Profit |r" .. SignedProfit(r.profitTotal))
			row.profitFs:Show()
			row.qtyBox.entry = r
			if not (row.qtyBox.HasFocus and row.qtyBox:HasFocus()) then row.qtyBox:SetText(tostring(queued)) end
			row.qtyBox:Show()
			row.btnX:Show(); row.minus:Show(); row.plus:Show()
			row:Show()
		end
	end

	f.spendFs:SetText(WHITE .. "Total spend  |r" .. Money(sum.totalSpendCopper or 0))
	f.stillFs:SetText(WHITE .. "Still to buy  |r" .. Money(sum.stillToBuyCopper or 0))
	f.profitFs:SetText(WHITE .. "Total profit  |r" .. SignedProfit(sum.totalProfitCopper))

	local ready = self:FindReadyRecipe() ~= nil
	f.btnCraftNext:SetAccent(ready, true)
	f.btnCraftAll:SetAccent(ready, false)
	f.btnClearAll:SetAccent(#sum.recipes > 0, false)

	if f.scrollBar then
		UpdateSlimScrollBar(f.scrollBar, #flat, visRows, off, visRows * PROF_ROW_H)
	end
end

-- ---------------------------------------------------------------------------
-- Visibility & Event Hooks
-- ---------------------------------------------------------------------------
function CQ:ApplyVisibility()
	self:RefreshAHPanel()
	self:RefreshProfPanel()
end

function CQ:RefreshAll()
	self:InvalidateSummaryCache()
	self:RefreshAHPanel()
	self:RefreshProfPanel()
	if self.RefreshMainQueue then self:RefreshMainQueue() end
end

-- True when the AH Shopping List (panel or its collapsed side tab) is actually on screen.
local function AHListVisible()
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if house and house.IsShown and not house:IsShown() then return false end
	if CQ.ahFrame and CQ.ahFrame.IsShown and CQ.ahFrame:IsShown() then return true end
	if CQ.ahCollapsedTab and CQ.ahCollapsedTab.IsShown and CQ.ahCollapsedTab:IsShown() then return true end
	return false
end

-- Cheap "Shop (N)" toggle label update (no reagent summary).
local function UpdateAHToggleCount()
	local btn = CQ.ahToggleBtn
	if not btn or not btn.SetText then return end
	local n = #EnsureQueueDB() + (CQ.DirectShoppingCount and CQ.DirectShoppingCount() or 0)
	btn:SetText(n > 0 and ("Shop (" .. n .. ")") or "Shop")
end

-- Redraw only the queue panels that are visible. Hidden panels (e.g. the AH Shopping List while
-- crafting at a profession trainer) are never rebuilt here; they refresh when they are shown.
function CQ:RefreshVisiblePanels()
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if house and house.IsShown and house:IsShown() then UpdateAHToggleCount() end
	if AHListVisible() then CQ:RefreshAHPanel() end
	if CQ.profFrame and CQ.profFrame.IsShown and CQ.profFrame:IsShown() then CQ:RefreshProfPanel() end
	if CQ.mainFrame and CQ.mainFrame.IsShown and CQ.mainFrame:IsShown() and CQ.RefreshMainQueue then CQ:RefreshMainQueue() end
	if NS.CraftsTab and NS.CraftsTab.UpdateQueueBadge then
		local main = NS.UI and NS.UI.frame
		if main and main.IsShown and main:IsShown() then pcall(NS.CraftsTab.UpdateQueueBadge, NS.CraftsTab) end
	end
end

CQ.REFRESH_COALESCE_SEC = 0.25

-- Coalesces every craft-time event burst (UNIT_SPELLCAST_SUCCEEDED + BAG_UPDATE xN +
-- BAG_UPDATE_DELAYED + TRADE_SKILL_LIST_UPDATE) into ONE redraw of the visible queue panels.
function CQ:ScheduleQueueRefresh()
	if C_Timer and type(C_Timer.After) == "function" then
		if CQ.queueRefreshPending then return end
		CQ.queueRefreshPending = true
		C_Timer.After(CQ.REFRESH_COALESCE_SEC, function()
			CQ.queueRefreshPending = false
			CQ:RefreshVisiblePanels()
		end)
	else
		CQ:RefreshVisiblePanels()
	end
end

function CQ:ScheduleBagRefresh()
	CQ:ScheduleQueueRefresh()
end

if type(CreateFrame) == "function" then
	local ev = CreateFrame("Frame")
	for _, e in ipairs({
		"AUCTION_HOUSE_SHOW",
		"AUCTION_HOUSE_CLOSED",
		"AUCTION_HOUSE_PURCHASE_COMPLETED",
		"COMMODITY_SEARCH_RESULTS_UPDATED",
		"COMMODITY_SEARCH_RESULTS_RECEIVED",
		"COMMODITY_PRICE_UPDATED",
		"ITEM_SEARCH_RESULTS_UPDATED",
		"AUCTION_ITEM_LIST_UPDATE",
		"TRADE_SKILL_SHOW",
		"TRADE_SKILL_CLOSE",
		"TRADE_SKILL_ITEM_CRAFTED_RESULT",
		"UNIT_SPELLCAST_SUCCEEDED",
		"BAG_UPDATE",
		"BAG_UPDATE_DELAYED",
		"BANKFRAME_OPENED",
		"PLAYERBANKSLOTS_CHANGED",
		"MAIL_INBOX_UPDATE",
		"TRADE_SKILL_LIST_UPDATE",
		"TRADE_SKILL_DATA_SOURCE_CHANGED",
		"COMMODITY_PURCHASE_SUCCEEDED",
		"COMMODITY_PURCHASE_FAILED",
		"ADDON_LOADED",
	}) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
		if event == "AUCTION_HOUSE_SHOW" then
			CQ:InvalidateSummaryCache()
			CQ:InstallPurchaseHooks()
			CQ.ahHidden = false
			CQ:CreateAHToggle()
			CQ:CreateAHPanel()
			CQ:RefreshAHPanel()
			if CQ.UpdateBuyWarning then CQ:UpdateBuyWarning() end
			if C_Timer and C_Timer.After then
				C_Timer.After(0, function() CQ:PlaceAHToggle() end)
			end
		elseif event == "AUCTION_HOUSE_CLOSED" then
			if CQ.ahFrame then CQ.ahFrame:Hide() end
			if CQ.StopBuyWarningTicker then CQ:StopBuyWarningTicker() end
		elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_UPDATED"
			or event == "COMMODITY_SEARCH_RESULTS_RECEIVED" or event == "COMMODITY_PRICE_UPDATED" then
			CQ:TryApplyPrefill(arg1)
			-- Quantity was auto-filled before results loaded: reprice the CURRENT box value.
			if CQ.priceRefreshPending then
				local lp = CQ.lastPrefill
				if lp and Clock() - (lp.at or 0) < 10 then
					if CQ:RefreshCommodityBuyPrice() then CQ.priceRefreshPending = nil end
				else
					CQ.priceRefreshPending = nil
				end
			end
			if CQ.UpdateBuyWarning then CQ:UpdateBuyWarning() end
		elseif event == "AUCTION_ITEM_LIST_UPDATE" then
			local pb = CQ.pendingBuy
			if pb and pb.qty > 0 and not (C_AuctionHouse and C_AuctionHouse.SearchForItemKeys) then
				CQ:SelectCheapestClassicAuction(pb.itemID, pb.qty)
			end
		elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
			CQ:CommitPendingPurchase()
		elseif event == "COMMODITY_PURCHASE_FAILED" then
			CQ.pendingPurchase = nil
		elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
			local pb = CQ.pendingBid
			if pb and (arg1 == nil or pb.auctionID == arg1) then
				CQ.pendingBid = nil
				CQ:CommitPendingPurchase(pb)
			end
			CQ:ScheduleBagRefresh()
		elseif event == "BAG_UPDATE" or event == "BAG_UPDATE_DELAYED"
			or event == "BANKFRAME_OPENED" or event == "PLAYERBANKSLOTS_CHANGED"
			or event == "MAIL_INBOX_UPDATE" then
			CQ:InvalidateSummaryCache()
			CQ:ScheduleBagRefresh()
		elseif event == "TRADE_SKILL_SHOW" then
			CQ:InvalidateLiveRecipes()
			CQ.profHidden = false
			CQ:CreateProfPanel()
			CQ:RefreshProfPanel()
		elseif event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
			CQ:InvalidateLiveRecipes()
			CQ:ScheduleQueueRefresh()
		elseif event == "TRADE_SKILL_LIST_UPDATE" then
			-- Fires after every craft. Only drop the live recipe cache when the recipe set changed.
			CQ:CheckLiveRecipeCount()
			CQ:ScheduleQueueRefresh()
		elseif event == "TRADE_SKILL_CLOSE" then
			if CQ.profFrame then CQ.profFrame:Hide() end
		elseif event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
			local itemID = type(arg1) == "table" and tonumber(arg1.itemID) or tonumber(arg1)
			CQ:OnCraftCompleted(itemID, nil)
		elseif event == "UNIT_SPELLCAST_SUCCEEDED" and arg1 == "player" then
			-- Modern clients: unit, castGUID, spellID. Classic-style clients: unit, spellName, rank, castGUID, spellID.
			local spellID = tonumber(arg3)
			local spellName
			if not spellID then
				if type(arg2) == "string" then spellName = arg2 else spellID = tonumber(arg2) end
			end
			if CQ.pendingCraft or spellID or spellName then
				CQ:OnCraftCompleted(nil, spellID, spellName)
			end
		elseif event == "ADDON_LOADED" then
			if arg1 == "Blizzard_AuctionHouseUI" or arg1 == "Blizzard_AuctionUI" then
				CQ:CreateAHToggle()
				CQ:CreateAHPanel()
			elseif arg1 == "Blizzard_Professions" or arg1 == "Blizzard_TradeSkillUI" then
				CQ:CreateProfPanel()
			end
		end
	end)
	CQ.watcher = ev
	CQ:InstallPurchaseHooks()
end

-- ---------------------------------------------------------------------------
-- Shared queued-recipe hover tooltip (spend / reagents / profit breakdown)
-- ---------------------------------------------------------------------------
-- Where the owned copies of a reagent are: current character bags / bank / mail / AH, and alts.
-- Session AH purchases (delivered by mail, not yet in TSM's mail count) are credited to your mail.
-- Returns a short muted-ready string, or nil when nothing is owned.
local LOC_MUTED = "|cff8f8472"
local function LocBits(c)
	local bits = {}
	if (c.bags or 0) > 0 then bits[#bits + 1] = c.bags .. " bags" end
	if (c.bank or 0) > 0 then bits[#bits + 1] = c.bank .. " bank" end
	if (c.mail or 0) > 0 then bits[#bits + 1] = c.mail .. " mail" end
	if (c.ah or 0) > 0 then bits[#bits + 1] = c.ah .. " AH" end
	return bits
end

function CQ:GetMatLocations(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil end
	local TT = NS.ItemTooltip
	local info
	if TT and TT.GetOnHandLocations then
		local ok, v = pcall(TT.GetOnHandLocations, TT, itemID)
		if ok and type(v) == "table" then info = v end
	end
	if not info then
		local bags = BagCount(itemID)
		info = { total = bags, chars = { { name = PlayerCharName(), isMe = true, bags = bags, bank = 0, mail = 0, ah = 0 } } }
	end
	local chars = {}
	for _, c in ipairs(info.chars or {}) do
		chars[#chars + 1] = { name = c.name, isMe = c.isMe, bags = c.bags or 0, bank = c.bank or 0, mail = c.mail or 0, ah = c.ah or 0 }
	end
	local bought = (self.sessionBought and self.sessionBought[itemID]) and self:ReconcileSessionBought(itemID) or 0
	if bought and bought > 0 then
		local mine
		for _, c in ipairs(chars) do if c.isMe then mine = c end end
		if not mine then
			mine = { name = PlayerCharName(), isMe = true, bags = 0, bank = 0, mail = 0, ah = 0 }
			table.insert(chars, 1, mine)
		end
		mine.mail = mine.mail + bought
	end
	return chars
end

function CQ:FormatMatLocations(itemID, have)
	if not have or have <= 0 then return nil end
	local chars = self:GetMatLocations(itemID)
	if not chars then return nil end
	local shown = {}
	for _, c in ipairs(chars) do
		if (c.bags + c.bank + c.mail + c.ah) > 0 then shown[#shown + 1] = c end
	end
	if #shown == 0 then return nil end
	-- Everything is in your own bags: keep it to one short phrase.
	if #shown == 1 and shown[1].isMe and shown[1].bags > 0
		and shown[1].bank == 0 and shown[1].mail == 0 and shown[1].ah == 0 then
		return "in bags"
	end
	local onlyMe = (#shown == 1 and shown[1].isMe)
	local parts = {}
	for _, c in ipairs(shown) do
		local bits = LocBits(c)
		if onlyMe then
			parts[#parts + 1] = table.concat(bits, ", ")
		else
			local who = tostring(c.name or (c.isMe and "You" or "Alt"))
			parts[#parts + 1] = who .. ": " .. table.concat(bits, ", ")
		end
	end
	return table.concat(parts, "  |  ")
end

-- Current character's bags only (what you can craft with right now).
local function MyBagCount(itemID)
	itemID = tonumber(itemID)
	if not itemID then return 0 end
	local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
	if type(fn) == "function" then
		local ok, n = pcall(fn, itemID, false)
		if ok and type(n) == "number" then return n end
	end
	return 0
end

-- Status text for the queued recipe hover tooltip.
function CQ:QueueStatusText(rec)
	local craftable = rec.craftable or 0
	local count = rec.count or 1
	if craftable >= count or not rec.mats or #rec.mats == 0 then return "Craftable now" end
	local allOwned, missingInBags, elsewhere = true, false, {}
	for _, m in ipairs(rec.mats) do
		local needed = m.needed or 0
		if (m.have or 0) < needed then allOwned = false end
		if MyBagCount(m.itemID) < needed then
			missingInBags = true
			for _, c in ipairs(self:GetMatLocations(m.itemID) or {}) do
				if c.isMe then
					if c.bank > 0 then elsewhere.bank = true end
					if c.mail > 0 then elsewhere.mail = true end
					if c.ah > 0 then elsewhere.ah = true end
				else
					if (c.bags + c.bank + c.mail + c.ah) > 0 then elsewhere.alts = true end
				end
			end
		end
	end
	if allOwned and missingInBags then
		local where = {}
		if elsewhere.bank then where[#where + 1] = "bank" end
		if elsewhere.mail then where[#where + 1] = "mail" end
		if elsewhere.alts then where[#where + 1] = "alts" end
		if elsewhere.ah then where[#where + 1] = "AH" end
		if #where == 0 then return "Have all mats (not all in bags)" end
		return "Have all mats (grab from " .. table.concat(where, "/") .. ")"
	end
	if craftable <= 0 then return "Not craftable yet" end
	return "Craftable now"
end

function CQ:ShowRecipeTooltip(owner, rec)
	if not (owner and rec and GameTooltip) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip:SetText(tostring(rec.count or 1) .. "x " .. tostring(rec.name or ""), 0.95, 0.79, 0.37)
	local status = self:QueueStatusText(rec)
	local sr, sg, sb = 0.8, 0.75, 0.65
	if status ~= "Craftable now" and status ~= "Not craftable yet" then sr, sg, sb = 0.95, 0.79, 0.37 end
	if status == "Not craftable yet" then sr, sg, sb = 0.94, 0.48, 0.38 end
	GameTooltip:AddDoubleLine(status, tostring(rec.craftable or 0) .. " / " .. tostring(rec.count or 1), sr, sg, sb, 1, 1, 1)
	if rec.mats and #rec.mats > 0 then
		GameTooltip:AddLine(" ")
		for _, m in ipairs(rec.mats) do
			local left = string.format("%s: %d needed |cff8f8472(have %d, buy %d)|r", m.name or "?", m.needed or 0, m.have or 0, m.buy or 0)
			local right = Money(m.unitCost or 0) .. " ea = " .. Money(m.totalCost or 0)
			if m.isVendor then right = right .. " |cff8fd494(vendor)|r" end
			GameTooltip:AddDoubleLine(left, right, 0.92, 0.89, 0.82, 1, 1, 1)
			local loc = self:FormatMatLocations(m.itemID, m.have or 0)
			if loc then
				GameTooltip:AddLine("    " .. LOC_MUTED .. loc .. "|r", 0.56, 0.52, 0.45, true)
			end
		end
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddDoubleLine("Total spend (mats)", Money(rec.spendTotal or 0), 0.8, 0.75, 0.65, 1, 1, 1)
	local stillBuy = 0
	for _, m in ipairs(rec.mats or {}) do stillBuy = stillBuy + (m.buy or 0) * (m.unitCost or 0) end
	GameTooltip:AddDoubleLine("Still to buy", Money(stillBuy), 0.8, 0.75, 0.65, 1, 1, 1)
	GameTooltip:AddDoubleLine("Expected net sell", Money(rec.netSellTotal or 0), 0.8, 0.75, 0.65, 1, 1, 1)
	GameTooltip:AddDoubleLine("Total profit", SignedProfit(rec.profitTotal), 0.8, 0.75, 0.65, 1, 1, 1)
	GameTooltip:AddLine("|cff978a73- / + or type a number to change the quantity. x removes it.|r", 1, 1, 1, true)
	GameTooltip:Show()
end

function CommitQtyBox(box, entry)
	if not entry then return end
	local n = tonumber(box:GetText())
	if not n then box:SetText(tostring(entry.count or 1)); return end
	n = floor(n)
	if n ~= (entry.count or 1) then CQ:SetQty(entry, n) else box:SetText(tostring(entry.count or 1)) end
end

function MakeQtyBox(parent, w, h)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetSize(w or 30, h or 18)
	box:SetAutoFocus(false)
	if box.SetNumeric then box:SetNumeric(true) end
	if box.SetMaxLetters then box:SetMaxLetters(4) end
	box:SetJustifyH("CENTER")
	if box.SetFontObject and GameFontHighlightSmall then box:SetFontObject(GameFontHighlightSmall) end
	local bg = box:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(box)
	bg:SetColorTexture(0.05, 0.04, 0.03, 0.9)
	box.bg = bg
	box:SetScript("OnEnterPressed", function(self) CommitQtyBox(self, self.entry); self:ClearFocus() end)
	box:SetScript("OnEditFocusLost", function(self) CommitQtyBox(self, self.entry) end)
	box:SetScript("OnEscapePressed", function(self)
		if self.entry then self:SetText(tostring(self.entry.count or 1)) end
		self:ClearFocus()
	end)
	return box
end

-- ---------------------------------------------------------------------------
-- 3) Docked Craft Queue panel on the right side of UmbralMarket (Cooldowns & Crafts tab)
-- ---------------------------------------------------------------------------
local MAIN_W = 300
local MAIN_ROW_H = 54
local MAIN_FOOTER_H = 92

function CQ:CreateMainQueuePanel()
	local main = NS.UI and NS.UI.frame
	if self.mainFrame or not main or type(CreateFrame) ~= "function" then return self.mainFrame end
	local f = T and T.CreateFrame and T.CreateFrame("Frame", "UmbralMarketSideQueueFrame", main)
		or CreateFrame("Frame", "UmbralMarketSideQueueFrame", main)
	f:SetWidth(MAIN_W)
	f:SetPoint("TOPLEFT", main, "TOPRIGHT", 6, 0)
	f:SetPoint("BOTTOMLEFT", main, "BOTTOMRIGHT", 6, 0)
	f:EnableMouse(true)
	if f.SetFrameStrata and main.GetFrameStrata then f:SetFrameStrata(main:GetFrameStrata()) end
	local closeBtn = CreateSmallCloseButton(f, function()
		CQ.mainHidden = true
		f:Hide()
		if NS.CraftsTab and NS.CraftsTab.UpdateQueueToggle then NS.CraftsTab:UpdateQueueToggle() end
	end)
	if T and T.SkinBetterBags then
		T.SkinBetterBags(f, { title = "Queue (0)", close = closeBtn })
	elseif f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(0.05, 0.04, 0.03, 0.96)
		f:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.92)
	end
	f.SetPanelTitle = function(_, txt)
		local c = rawget(f, "bbChrome")
		if c and c.TitleContainer and c.TitleContainer.TitleText then c.TitleContainer.TitleText:SetText(txt) end
		f.titleText = txt
	end

	local emptyFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	emptyFs:SetPoint("TOP", f, "TOP", 0, -60)
	emptyFs:SetWidth(MAIN_W - 44)
	emptyFs:SetJustifyH("CENTER")
	emptyFs:SetText(MUTED .. "No recipes queued yet.\nPick a recipe in Cooldowns & Crafts and click Queue.|r")
	f.emptyFs = emptyFs

	local list = CreateFrame("Frame", nil, f)
	list:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -30)
	list:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, MAIN_FOOTER_H)
	if list.SetClipsChildren then list:SetClipsChildren(true) end
	if list.EnableMouseWheel then list:EnableMouseWheel(true) end
	list:SetScript("OnMouseWheel", function(_, delta)
		CQ.mainScroll = max(0, (CQ.mainScroll or 0) - (delta or 0) * 2)
		CQ:RefreshMainQueue()
	end)
	f.list = list

	f.rows = {}
	f.rowPool = 0

	-- Footer summary
	local div = f:CreateTexture(nil, "BORDER")
	div:SetHeight(1)
	div:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, MAIN_FOOTER_H - 4)
	div:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, MAIN_FOOTER_H - 4)
	div:SetColorTexture(0.79, 0.64, 0.42, 0.45)

	f.spendFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.spendFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 66)
	f.spendFs:SetJustifyH("LEFT")
	f.stillFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.stillFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 50)
	f.stillFs:SetJustifyH("LEFT")
	f.profitFs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.profitFs:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 34)
	f.profitFs:SetJustifyH("LEFT")

	-- Three buttons across the bottom: Craft Next | Craft All | Clear All (276px usable, 6px gaps -> 88 each)
	local BTN_W = 88
	local nextB = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(nextB, "Craft Next", BTN_W, 22, function() CQ:CraftNext() end)
	nextB:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 8)
	f.btnNext = nextB

	local allB = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(allB, "Craft All", BTN_W, 22, function() CQ:CraftAll() end)
	allB:SetPoint("LEFT", nextB, "RIGHT", 6, 0)
	f.btnAll = allB

	local clear = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(clear, "Clear All", BTN_W, 22, function() CQ:Clear() end)
	clear:SetPoint("LEFT", allB, "RIGHT", 6, 0)
	f.btnClear = clear

	local function CraftTip(btn, title, extra)
		btn:HookScript("OnEnter", function(self)
			if not GameTooltip then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(title, 0.95, 0.79, 0.37)
			local ready = CQ:FindReadyRecipe()
			if not ProfessionWindowOpen() then
				GameTooltip:AddLine("Open the profession window to craft from the queue.", 1, 0.55, 0.45, true)
			elseif ready then
				GameTooltip:AddLine(extra(ready), 0.8, 0.75, 0.65, true)
			else
				GameTooltip:AddLine("No queued recipe is craftable right now (materials missing).", 1, 0.55, 0.45, true)
			end
			GameTooltip:Show()
		end)
		btn:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	end
	CraftTip(nextB, "Craft Next", function(r) return "Crafts 1x " .. tostring(r.name) .. "." end)
	CraftTip(allB, "Craft All", function(r)
		return "Crafts " .. tostring(min(r.count or 1, r.craftable or 0)) .. "x " .. tostring(r.name)
			.. ". WoW requires one click per distinct recipe, so click again for the next recipe."
	end)

	self.mainFrame = f
	f:Hide()
	return f
end

function CQ:AcquireMainRow(i)
	local f = self.mainFrame
	if f.rows[i] then return f.rows[i] end
	local row = CreateFrame("Button", nil, f.list)
	row:SetHeight(MAIN_ROW_H - 4)
	row:SetPoint("TOPLEFT", f.list, "TOPLEFT", 0, -(i - 1) * MAIN_ROW_H)
	row:SetPoint("TOPRIGHT", f.list, "TOPRIGHT", 0, -(i - 1) * MAIN_ROW_H)
	if row.RegisterForClicks then row:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(row)
	row.bg = bg
	local bar = row:CreateTexture(nil, "ARTWORK")
	bar:SetWidth(3)
	bar:SetPoint("TOPLEFT", 0, -3)
	bar:SetPoint("BOTTOMLEFT", 0, 3)
	bar:SetColorTexture(0.95, 0.79, 0.37, 0.85)
	row.bar = bar
	local hdr = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	hdr:SetPoint("LEFT", row, "LEFT", 8, 0)
	row.hdrFs = hdr
	local ic = row:CreateTexture(nil, "ARTWORK")
	ic:SetSize(20, 20)
	ic:SetPoint("TOPLEFT", row, "TOPLEFT", 6, -4)
	row.icon = ic
	local sep = row:CreateTexture(nil, "BORDER")
	sep:SetHeight(1)
	sep:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 4, -2)
	sep:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -4, -2)
	sep:SetColorTexture(0.79, 0.64, 0.42, 0.22)
	row.sep = sep
	local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	name:SetPoint("TOPLEFT", ic, "TOPRIGHT", 5, -1)
	name:SetPoint("RIGHT", row, "RIGHT", -92, 0)
	name:SetJustifyH("LEFT")
	if name.SetWordWrap then name:SetWordWrap(false) end
	row.nameFs = name
	local spend = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	-- bottom sub-row: Spend on the left, Profit spread to the right edge
	spend:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 8, 5)
	spend:SetJustifyH("LEFT")
	row.spendFs = spend
	local profit = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	profit:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -8, 5)
	profit:SetJustifyH("RIGHT")
	row.profitFs = profit

	local btnX = CreateFrame("Button", nil, row)
	btnX:SetSize(14, 18)
	btnX:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -4)
	local xf = btnX:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	xf:SetPoint("CENTER"); xf:SetText(CORAL .. "x|r")
	btnX:SetScript("OnClick", function() if row.recipe then CQ:Remove(row.recipe) end end)
	row.btnX = btnX
	local plus = CreateFrame("Button", nil, row)
	plus:SetSize(16, 18)
	plus:SetPoint("RIGHT", btnX, "LEFT", -2, 0)
	local pf = plus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	pf:SetPoint("CENTER"); pf:SetText(GOLD .. "+|r")
	plus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe, (row.recipe.count or 1) + 1) end end)
	local box = MakeQtyBox(row, 28, 18)
	box:SetPoint("RIGHT", plus, "LEFT", -2, 0)
	row.qtyBox = box
	row.plus = plus
	local minus = CreateFrame("Button", nil, row)
	minus:SetSize(16, 18)
	minus:SetPoint("RIGHT", box, "LEFT", -2, 0)
	local mf = minus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	mf:SetPoint("CENTER"); mf:SetText(MUTED .. "-|r")
	minus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe, (row.recipe.count or 1) - 1) end end)
	row.minus = minus

	row:SetScript("OnEnter", function(self)
		if self.recipe then CQ:ShowRecipeTooltip(self, self.recipe) end
	end)
	row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	row:SetScript("OnClick", function(self, button)
		if self.isHeader and self.profKey then
			CQ.collapsedProfs[self.profKey] = not CQ.collapsedProfs[self.profKey]
			CQ:RefreshMainQueue()
		elseif self.recipe and button == "RightButton" then
			CQ:Remove(self.recipe)
		end
	end)
	if row.EnableMouseWheel then row:EnableMouseWheel(true) end
	row:SetScript("OnMouseWheel", function(_, delta)
		CQ.mainScroll = max(0, (CQ.mainScroll or 0) - (delta or 0) * 2)
		CQ:RefreshMainQueue()
	end)
	f.rows[i] = row
	return row
end

function CQ:RefreshMainQueue()
	local main = NS.UI and NS.UI.frame
	if not main then return end
	local f = self.mainFrame or self:CreateMainQueuePanel()
	if not f then return end
	local onCrafts = NS.db and NS.db.activeTab == "crafts"
	local shown = main.IsShown and main:IsShown()
	if not onCrafts or not shown or self.mainHidden then
		f:Hide()
		if NS.CraftsTab and NS.CraftsTab.UpdateQueueToggle then NS.CraftsTab:UpdateQueueToggle() end
		return
	end
	f:Show()
	local sum = self:GetReagentSummary()
	f:SetPanelTitle(string.format("Queue (%d)", self:TotalQueuedCount()))
	f.emptyFs:SetShown(#sum.recipes == 0)

	local flat = {}
	for _, r in ipairs(sum.recipes) do
		flat[#flat + 1] = { recipe = r }
	end

	local listH = (f.list.GetHeight and f.list:GetHeight()) or 380
	if not listH or listH < 40 then listH = ((main.GetHeight and main:GetHeight()) or 560) - 30 - MAIN_FOOTER_H end
	local visRows = max(1, floor(listH / MAIN_ROW_H))
	local maxScroll = max(0, #flat - visRows)
	self.mainScroll = min(self.mainScroll or 0, maxScroll)
	local off = self.mainScroll

	local used = 0
	for slot = 1, visRows do
		local item = flat[slot + off]
		if item then
			used = slot
			local row = self:AcquireMainRow(slot)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f.list, "TOPLEFT", 0, -(slot - 1) * MAIN_ROW_H)
			row:SetPoint("TOPRIGHT", f.list, "TOPRIGHT", 0, -(slot - 1) * MAIN_ROW_H)
			if item.isHeader then
				row.isHeader, row.profKey, row.recipe = true, item.profKey, nil
				row.bg:SetColorTexture(0.14, 0.11, 0.08, 0.92)
				row.bar:Show(); row.icon:Hide(); row.nameFs:Hide(); row.spendFs:Hide(); row.profitFs:Hide()
				row.qtyBox:Hide(); row.btnX:Hide(); row.minus:Hide(); row.plus:Hide()
				row.hdrFs:SetText(GOLD .. item.label .. "|r")
				row.hdrFs:Show()
			else
				local r = item.recipe
				row.isHeader, row.profKey, row.recipe = false, nil, r
				row.bg:SetColorTexture(0.08, 0.07, 0.05, 0.6)
				row.bar:Hide(); row.hdrFs:Hide()
				SetIconTexture(row.icon, r.icon)
				row.icon:Show()
				row.nameFs:SetText(WHITE .. r.name .. "|r")
				row.nameFs:Show()
				row.spendFs:SetText(MUTED .. "Spend |r" .. Money(r.spendTotal or 0))
				row.spendFs:Show()
				row.profitFs:SetText(MUTED .. "Profit |r" .. SignedProfit(r.profitTotal))
				row.profitFs:Show()
				row.qtyBox.entry = r
				if not (row.qtyBox.HasFocus and row.qtyBox:HasFocus()) then row.qtyBox:SetText(tostring(r.count or 1)) end
				row.qtyBox:Show()
				row.btnX:Show(); row.minus:Show(); row.plus:Show()
			end
			row:Show()
		end
	end
	for i = used + 1, #f.rows do f.rows[i]:Hide() end

	f.spendFs:SetText(WHITE .. "Total spend  |r" .. Money(sum.totalSpendCopper or 0))
	f.stillFs:SetText(WHITE .. "Still to buy  |r" .. Money(sum.stillToBuyCopper or 0))
	f.profitFs:SetText(WHITE .. "Total profit  |r" .. SignedProfit(sum.totalProfitCopper))
	f.btnClear:SetAccent(#sum.recipes > 0, false)
	local canCraft = ProfessionWindowOpen() and self:FindReadyRecipe() ~= nil
	if f.btnNext then f.btnNext:SetAccent(canCraft, canCraft) end
	if f.btnAll then f.btnAll:SetAccent(canCraft, canCraft) end
	if NS.CraftsTab and NS.CraftsTab.UpdateQueueToggle then NS.CraftsTab:UpdateQueueToggle() end
end

function CQ:ToggleMainQueue()
	self.mainHidden = not self.mainHidden
	self:RefreshMainQueue()
end

function CQ:IsMainQueueShown()
	return self.mainFrame ~= nil and self.mainFrame:IsShown()
end

-- ---------------------------------------------------------------------------
-- Craft from UmbralMarket's Crafts detail action bar
-- ---------------------------------------------------------------------------
function ProfessionWindowOpen()
	local pf = rawget(_G, "ProfessionsFrame")
	local ts = rawget(_G, "TradeSkillFrame")
	return (pf and pf.IsShown and pf:IsShown()) or (ts and ts.IsShown and ts:IsShown()) or false
end

-- Returns ok, craftableCount or reason
function CQ:CanCraftSelected(recipe)
	if not recipe then return false, "Select a recipe first." end
	local prof = recipe.prof or "the profession"
	if not ProfessionWindowOpen() then
		return false, "Open " .. prof .. " to craft this recipe."
	end
	local open = self:GetSelectedTradeSkillRecipe()
	local rid = recipe.spell or recipe.recipeId
	if open and open.prof and recipe.prof and open.prof ~= recipe.prof and open.prof ~= "Craft" then
		-- a different profession window is open
		local sameRecipe = (rid and open.recipeId == rid) or (open.id and recipe.id and open.id == recipe.id)
		if not sameRecipe then return false, "Open " .. prof .. " to craft this recipe." end
	end
	local n = self:GetCraftableCount({ id = recipe.id, recipeId = recipe.recipeId, spell = recipe.spell, name = recipe.name, prof = recipe.prof })
	if (n or 0) <= 0 then return false, "Not enough materials (0 craftable right now)." end
	return true, n
end

function CQ:CraftSelected(recipe, qty)
	local ok, why = self:CanCraftSelected(recipe)
	if not ok then
		if NS.Print then NS.Print(tostring(why)) end
		return false
	end
	qty = math.max(1, math.min(floor(tonumber(qty) or 1), why or 1))
	return self:CraftRecipeEntry({ id = recipe.id, recipeId = recipe.recipeId, spell = recipe.spell, name = recipe.name, prof = recipe.prof }, qty)
end

-- ---------------------------------------------------------------------------
-- Vendor Buy prompt (MERCHANT_SHOW): offers to buy queued reagents this vendor sells. Never buys without a click.
-- ---------------------------------------------------------------------------
-- WoW Forever 1.60.1 (modern client): the global GetMerchantItemInfo is gone; merchant item data comes
-- from C_MerchantFrame.GetItemInfo(index), which returns a table
-- { name, texture, price, stackCount, numAvailable, isPurchasable, isUsable, hasExtendedCost, ... }.
-- Legacy clients return those fields as separate values from GetMerchantItemInfo, where the 8th value
-- (not the 7th, which is isUsable) is the extended-cost flag.
local function MerchantFns()
	local cm = rawget(_G, "C_MerchantFrame")
	if type(cm) ~= "table" then cm = nil end
	return {
		num = rawget(_G, "GetMerchantNumItems"),
		info = rawget(_G, "GetMerchantItemInfo"),
		cinfo = cm and cm.GetItemInfo or nil,
		link = rawget(_G, "GetMerchantItemLink"),
		maxStack = rawget(_G, "GetMerchantItemMaxStack"),
		buy = rawget(_G, "BuyMerchantItem"),
		id = rawget(_G, "GetMerchantItemID"),
		costInfo = rawget(_G, "GetMerchantItemCostInfo"),
	}
end

-- Returns name, texture, price, stackCount, numAvailable, isPurchasable, hasExtendedCost (or nil).
local function ReadMerchantItem(fns, i)
	if type(fns.cinfo) == "function" then
		local ok, info = pcall(fns.cinfo, i)
		if ok and type(info) == "table" then
			return info.name, info.texture, info.price, info.stackCount, info.numAvailable,
				info.isPurchasable, info.hasExtendedCost and true or false
		end
	end
	if type(fns.info) == "function" then
		local ok, a, b, c, d, e, f, g, h = pcall(fns.info, i)
		if not ok then return nil end
		if type(a) == "table" then
			return a.name, a.texture, a.price, a.stackCount, a.numAvailable,
				a.isPurchasable, a.hasExtendedCost and true or false
		end
		return a, b, c, d, e, f, (h and h ~= 0) and true or false
	end
	return nil
end

local function MerchantItemID(fns, i)
	local id
	if type(fns.id) == "function" then
		local okI, mid = pcall(fns.id, i)
		if okI then id = tonumber(mid) end
	end
	if not id and type(fns.link) == "function" then
		local okL, link = pcall(fns.link, i)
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

-- Purchases needed to get at least 'need' units from a vendor that sells in stacks of 'stackCount'.
-- Returns list of BuyMerchantItem quantities (BuyMerchantItem's quantity is a number of items;
-- Blizzard rounds up to whole vendor stacks), chunked to the max per purchase.
function CQ:PlanVendorPurchase(merchantIndex, need, stackCount)
	need = math.max(0, floor(tonumber(need) or 0))
	stackCount = math.max(1, floor(tonumber(stackCount) or 1))
	local fns = MerchantFns()
	local maxPer = 0
	if type(fns.maxStack) == "function" then
		local ok, m = pcall(fns.maxStack, merchantIndex)
		if ok and type(m) == "number" and m > 0 then maxPer = floor(m) end
	end
	if maxPer <= 0 then maxPer = 20 * stackCount end
	-- buy whole vendor stacks
	local units = math.ceil(need / stackCount) * stackCount
	maxPer = math.max(stackCount, floor(maxPer / stackCount) * stackCount)
	local chunks = {}
	local left = units
	while left > 0 do
		local n = math.min(left, maxPer)
		chunks[#chunks + 1] = n
		left = left - n
	end
	return chunks, units
end

-- Returns matches, pending. pending = true when the merchant list is not readable yet
-- (no items yet, or item ids / info still loading), so a retry is worthwhile.
function CQ:GetVendorMatches()
	self:InvalidateSummaryCache()
	local fns = MerchantFns()
	local hasInfo = type(fns.cinfo) == "function" or type(fns.info) == "function"
	if not (type(fns.num) == "function" and hasInfo) then return {}, false end
	if type(fns.link) ~= "function" and type(fns.id) ~= "function" then return {}, false end
	local okN, n = pcall(fns.num)
	if not okN or type(n) ~= "number" then return {}, true end
	if n <= 0 then return {}, true end
	local need = {}
	local anyNeed = false
	local summary = self:GetReagentSummary()
	for _, m in ipairs(summary.reagents or {}) do
		local mid = tonumber(m.itemID)
		if mid and (m.toBuy or 0) > 0 then need[mid] = m; anyNeed = true end
	end
	if not anyNeed then return {}, false end
	local out = {}
	local pending = false
	for i = 1, n do
		local name, texture, price, stackCount, numAvailable, isPurchasable, extendedCost = ReadMerchantItem(fns, i)
		local id = MerchantItemID(fns, i)
		if not id or name == nil then pending = true end
		if not extendedCost and type(fns.costInfo) == "function" then
			local okC, costCount = pcall(fns.costInfo, i)
			if okC and type(costCount) == "number" and costCount > 0 then extendedCost = true end
		end
		if id and need[id] and not extendedCost and numAvailable ~= 0 and isPurchasable ~= false then
			stackCount = (type(stackCount) == "number" and stackCount >= 1) and floor(stackCount) or 1
			local m = need[id]
			local buy = m.toBuy
			local limited = type(numAvailable) == "number" and numAvailable > 0
			if limited then buy = math.min(buy, numAvailable) end
			local _, units = self:PlanVendorPurchase(i, buy, stackCount)
			if limited and units > numAvailable then
				-- never round up past limited stock
				units = floor(numAvailable / stackCount) * stackCount
			end
			if units > 0 then
				local unitPrice = (tonumber(price) or 0) / stackCount
				out[#out + 1] = {
					index = i, itemID = id, name = name or m.name, icon = texture or m.icon,
					qty = units, stackCount = stackCount, unitPrice = unitPrice,
					cost = floor(unitPrice * units + 0.5), numAvailable = numAvailable,
				}
			end
		end
	end
	return out, pending
end

local function VendorMoneyText(copper)
	copper = floor((tonumber(copper) or 0) + 0.5)
	local g = floor(copper / 10000)
	local sv = floor((copper % 10000) / 100)
	local c = copper % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = g .. "g" end
	if sv > 0 then parts[#parts + 1] = sv .. "s" end
	if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
	return table.concat(parts, " ")
end

function CQ:VendorPromptText(matches)
	matches = matches or self.vendorMatches or {}
	local total = 0
	for _, m in ipairs(matches) do total = total + (m.cost or 0) end
	if #matches == 1 then
		local m = matches[1]
		return string.format("Buy %dx %s for %s?", m.qty or 0, tostring(m.name or "item"), VendorMoneyText(m.cost))
	end
	local lines = { "Buy needed Shopping List mats from this vendor?" }
	for _, m in ipairs(matches) do
		lines[#lines + 1] = string.format("• %dx %s (%s)", m.qty or 0, tostring(m.name or "item"), VendorMoneyText(m.cost))
	end
	lines[#lines + 1] = "Total: " .. VendorMoneyText(total)
	return table.concat(lines, "\n"), total
end

function CQ:BuyVendorMatches()
	local fns = MerchantFns()
	if type(fns.buy) ~= "function" then return 0 end
	-- Merchant already closed: never buy from a stale list.
	if self.merchantOpen == false then self:HideVendorPrompt(); return 0 end
	-- Re-read the merchant so indices/prices are current at click time.
	local fresh, pending = self:GetVendorMatches()
	local matches
	if #fresh > 0 then
		matches = fresh
	elseif pending then
		-- Merchant list not readable yet: the list shown in the prompt is still the best info.
		matches = self.vendorMatches or {}
	else
		-- Nothing matches any more (bought manually, sold out, queue cleared): do not buy stale items.
		self.vendorMatches = {}
		self:HideVendorPrompt()
		return 0
	end
	if #matches == 0 then self:HideVendorPrompt(); return 0 end
	self.vendorMatches = matches
	local total = 0
	for _, m in ipairs(matches) do total = total + (m.cost or 0) end
	if type(GetMoney) == "function" then
		local okM, money = pcall(GetMoney)
		if okM and type(money) == "number" and money < total then
			if NS.Print then
				NS.Print(string.format("Not enough gold to buy these vendor mats (need %s, have %s).", VendorMoneyText(total), VendorMoneyText(money)))
			end
			return 0
		end
	end
	self.vendorDismissed = true
	local bought = 0
	for _, m in ipairs(matches) do
		local chunks = self:PlanVendorPurchase(m.index, m.qty, m.stackCount)
		local got = 0
		for _, n in ipairs(chunks) do
			local ok = pcall(fns.buy, m.index, n)
			if ok then got = got + n end
		end
		if got > 0 then
			bought = bought + 1
			if NS.Print then
				NS.Print(string.format("Bought %dx %s from vendor (%s).", got, m.name or "item", PlainMoney(floor(m.unitPrice * got + 0.5))))
			end
		end
	end
	self:HideVendorPrompt()
	self:RefreshAll()
	return bought
end

function CQ:HideVendorPrompt()
	if self.vendorFrame then self.vendorFrame:Hide() end
	if type(StaticPopup_Hide) == "function" then pcall(StaticPopup_Hide, "UMBRALMARKET_VENDOR_BUY") end
	self.vendorPopupShown = false
end

local function EnsureVendorPopup()
	if type(StaticPopupDialogs) ~= "table" then return false end
	if not StaticPopupDialogs["UMBRALMARKET_VENDOR_BUY"] then
		StaticPopupDialogs["UMBRALMARKET_VENDOR_BUY"] = {
			text = "%s",
			button1 = "Buy",
			button2 = "Cancel",
			OnAccept = function() CQ:BuyVendorMatches() end,
			OnCancel = function() CQ.vendorDismissed = true end,
			timeout = 0,
			whileDead = true,
			hideOnEscape = true,
			preferredIndex = 3,
		}
	end
	return true
end

local VENDOR_W = 260
function CQ:CreateVendorPrompt()
	local merchant = rawget(_G, "MerchantFrame")
	local parent = rawget(_G, "UIParent") or merchant
	if self.vendorFrame or not parent or type(CreateFrame) ~= "function" then return self.vendorFrame end
	local f = T and T.CreateFrame and T.CreateFrame("Frame", "UmbralMarketVendorBuyFrame", parent)
		or CreateFrame("Frame", "UmbralMarketVendorBuyFrame", parent)
	f:SetSize(VENDOR_W, 150)
	if merchant then
		f:SetPoint("TOPLEFT", merchant, "TOPRIGHT", 6, 0)
	else
		f:SetPoint("CENTER", parent, "CENTER", 0, 120)
	end
	if f.SetFrameStrata then f:SetFrameStrata("DIALOG") end
	if f.SetToplevel then f:SetToplevel(true) end
	f:EnableMouse(true)
	local close = CreateSmallCloseButton(f, function() CQ.vendorDismissed = true; f:Hide() end)
	if T and T.SkinBetterBags then
		T.SkinBetterBags(f, { title = "Craft Queue · Vendor Buy", close = close })
	elseif f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(0.05, 0.04, 0.03, 0.96)
		f:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.92)
	end
	f.rows = {}
	for i = 1, 6 do
		local row = CreateFrame("Frame", nil, f)
		row:SetSize(VENDOR_W - 24, 20)
		row:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -32 - (i - 1) * 21)
		local ic = row:CreateTexture(nil, "ARTWORK")
		ic:SetSize(16, 16)
		ic:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.icon = ic
		local nm = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		nm:SetPoint("LEFT", ic, "RIGHT", 6, 0)
		nm:SetWidth(140)
		nm:SetJustifyH("LEFT")
		if nm.SetWordWrap then nm:SetWordWrap(false) end
		row.nameFs = nm
		local cost = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		cost:SetPoint("RIGHT", row, "RIGHT", 0, 0)
		cost:SetJustifyH("RIGHT")
		row.costFs = cost
		row:Hide()
		f.rows[i] = row
	end
	-- "+N more" note for matches beyond the 6 visible rows (they are still included in Buy All).
	local more = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	more:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -32 - 6 * 21 - 1)
	more:SetJustifyH("LEFT")
	more:Hide()
	f.moreFs = more
	local buy = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(buy, "Buy All", 130, 22, function() CQ:BuyVendorMatches() end)
	buy:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
	f.btnBuy = buy
	local no = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(no, "No Thanks", 90, 22, function() CQ.vendorDismissed = true; f:Hide() end)
	no:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
	f.btnNo = no
	f:Hide()
	self.vendorFrame = f
	return f
end

local function PlaceVendorFrame(f)
	local merchant = rawget(_G, "MerchantFrame")
	if f.SetFrameStrata then f:SetFrameStrata("DIALOG") end
	if merchant and f.ClearAllPoints then
		f:ClearAllPoints()
		local right = merchant.GetRight and merchant:GetRight()
		local screenW = UIParent and UIParent.GetWidth and UIParent:GetWidth()
		if type(right) == "number" and type(screenW) == "number" and right + 6 + VENDOR_W > screenW then
			-- no room on the right: sit over the merchant window's top instead of off screen
			f:SetPoint("TOP", merchant, "TOP", 0, -30)
		else
			f:SetPoint("TOPLEFT", merchant, "TOPRIGHT", 6, 0)
		end
	end
	if f.Raise then f:Raise() end
end

-- Returns shown(boolean), pending(boolean)
function CQ:ShowVendorPrompt()
	if Setting("promptVendorBuy") == false then self:HideVendorPrompt(); return false, false end
	if self.vendorDismissed then return false, false end
	-- Needed Shopping List mats (craft reagents and direct shopping items), even when the craft queue is empty.
	local matches, pending = self:GetVendorMatches()
	self.vendorMatches = matches
	if #matches == 0 then self:HideVendorPrompt(); return false, pending end
	-- Own panel first: always on top (DIALOG strata), clearly lists every matched item with Buy All / No Thanks.
	local f = self:CreateVendorPrompt()
	if f then
		local total = 0
		for i = 1, 6 do
			local row = f.rows[i]
			local m = matches[i]
			if m then
				SetIconTexture(row.icon, m.icon)
				row.nameFs:SetText(WHITE .. tostring(m.qty) .. "x|r " .. GOLD .. tostring(m.name) .. "|r")
				row.costFs:SetText(Money(m.cost))
				row:Show()
			else
				row:Hide()
			end
		end
		for _, m in ipairs(matches) do total = total + (m.cost or 0) end
		local extra = 0
		if f.moreFs then
			if #matches > 6 then
				f.moreFs:SetText(MUTED .. "+" .. (#matches - 6) .. " more (included in Buy All)|r")
				f.moreFs:Show()
				extra = 16
			else
				f.moreFs:Hide()
			end
		end
		f:SetHeight(32 + math.min(6, #matches) * 21 + extra + 44)
		f.btnBuy:SetText((#matches == 1 and "Buy (" or "Buy All (") .. PlainMoney(total) .. ")")
		f.btnBuy:SetAccent(true, false)
		PlaceVendorFrame(f)
		f:Show()
		self.vendorPopupShown = true
		if type(StaticPopup_Hide) == "function" then pcall(StaticPopup_Hide, "UMBRALMARKET_VENDOR_BUY") end
		return true, false
	end
	if type(StaticPopup_Show) == "function" and EnsureVendorPopup() then
		local text = self:VendorPromptText(matches)
		self.vendorPopupText = text
		local okD, dlg = pcall(StaticPopup_Show, "UMBRALMARKET_VENDOR_BUY", text)
		if okD and dlg then
			self.vendorPopupShown = true
			if type(dlg) == "table" then
				if dlg.SetFrameStrata then pcall(dlg.SetFrameStrata, dlg, "DIALOG") end
				if dlg.Raise then pcall(dlg.Raise, dlg) end
			end
			return true, false
		end
	end
	return false, false
end

-- Merchant data can arrive a few frames after MERCHANT_SHOW without a MERCHANT_UPDATE; retry briefly.
local VENDOR_RETRY_DELAYS = { 0.1, 0.25, 0.5, 1.0, 2.0 }
local function ScheduleVendorRetries()
	local timer = rawget(_G, "C_Timer")
	if not (type(timer) == "table" and type(timer.After) == "function") then return end
	CQ.vendorRetryGen = (CQ.vendorRetryGen or 0) + 1
	local gen = CQ.vendorRetryGen
	for _, delay in ipairs(VENDOR_RETRY_DELAYS) do
		timer.After(delay, function()
			if gen ~= CQ.vendorRetryGen or not CQ.merchantOpen or CQ.vendorDismissed then return end
			if CQ.vendorPopupShown and CQ.vendorFrame and CQ.vendorFrame:IsShown() then return end
			CQ:ShowVendorPrompt()
		end)
	end
end

if type(CreateFrame) == "function" then
	local mv = CreateFrame("Frame")
	pcall(mv.RegisterEvent, mv, "MERCHANT_SHOW")
	pcall(mv.RegisterEvent, mv, "MERCHANT_CLOSED")
	pcall(mv.RegisterEvent, mv, "MERCHANT_UPDATE")
	mv:SetScript("OnEvent", function(_, event)
		if event == "MERCHANT_SHOW" then
			CQ.vendorDismissed = false
			CQ.vendorPopupShown = false
			CQ.merchantOpen = true
			local shown, pending = CQ:ShowVendorPrompt()
			-- Retry briefly unless the player turned the prompt off or there is nothing left to buy.
			if not shown and pending and not CQ.vendorDismissed then ScheduleVendorRetries() end
		elseif event == "MERCHANT_UPDATE" then
			-- Merchant items can arrive after MERCHANT_SHOW: offer then, unless the player already answered.
			if CQ.merchantOpen ~= false and not CQ.vendorDismissed then CQ:ShowVendorPrompt() end
		elseif event == "MERCHANT_CLOSED" then
			CQ.merchantOpen = false
			CQ.vendorRetryGen = (CQ.vendorRetryGen or 0) + 1
			CQ.vendorDismissed = false
			CQ.vendorPopupShown = false
			CQ:HideVendorPrompt()
		end
	end)
	CQ.vendorWatcher = mv
end

-- ---------------------------------------------------------------------------
-- v1.1.0: Custom Shopping Lists (Favorites tab) + Direct AH Shopping items
--   UmbralMarketDB.shoppingLists = { { id, name, items = { [itemID] = qty } }, ... }
--   UmbralMarketDB.directShopping = { [itemID] = qty }   (merged into GetReagentSummary)
-- ---------------------------------------------------------------------------
local function RootDB()
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	if type(db) ~= "table" then
		db = {}
		NS.db = db
	end
	return db
end

local function ShoppingListsDB()
	local db = RootDB()
	if type(db.shoppingLists) ~= "table" then db.shoppingLists = {} end
	local lists = db.shoppingLists
	-- normalize (SavedVariables can turn numeric item keys into strings)
	for i = #lists, 1, -1 do
		local l = lists[i]
		if type(l) ~= "table" then
			table.remove(lists, i)
		else
			l.id = tonumber(l.id) or i
			l.name = tostring(l.name or ("List " .. i))
			local items = {}
			if type(l.items) == "table" then
				for k, v in pairs(l.items) do
					local id, q = tonumber(k), floor(tonumber(v) or 0)
					if id and q > 0 then items[id] = q end
				end
			end
			l.items = items
		end
	end
	return lists
end
CQ.ShoppingListsDB = ShoppingListsDB

local function DirectDB()
	local db = RootDB()
	if type(db.directShopping) ~= "table" then db.directShopping = {} end
	local d = db.directShopping
	for k, v in pairs(d) do
		local id, q = tonumber(k), floor(tonumber(v) or 0)
		if type(k) ~= "number" or not id or q <= 0 then
			d[k] = nil
			if id and q > 0 then d[id] = q end
		end
	end
	return d
end
CQ.DirectDB = DirectDB

local function CleanName(name, fallback)
	name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then name = fallback end
	if #name > 40 then name = name:sub(1, 40) end
	return name
end

function CQ:GetShoppingLists()
	return ShoppingListsDB()
end

function CQ:GetShoppingListCount()
	return #ShoppingListsDB()
end

function CQ:GetShoppingList(id)
	id = tonumber(id)
	if not id then return nil end
	for _, l in ipairs(ShoppingListsDB()) do
		if l.id == id then return l end
	end
	return nil
end

function CQ:GetActiveShoppingList()
	local lists = ShoppingListsDB()
	local db = RootDB()
	local l = self:GetShoppingList(db.activeShoppingList)
	if not l then l = lists[1] end
	if l then db.activeShoppingList = l.id end
	return l
end

function CQ:SetActiveShoppingList(id)
	if self:GetShoppingList(id) then
		RootDB().activeShoppingList = tonumber(id)
		self:NotifyChanged()
		return true
	end
	return false
end

function CQ:CreateShoppingList(name)
	local lists = ShoppingListsDB()
	local db = RootDB()
	local nextId = tonumber(db.shoppingListNextId) or 1
	for _, l in ipairs(lists) do if l.id >= nextId then nextId = l.id + 1 end end
	db.shoppingListNextId = nextId + 1
	local fallback = "Shopping List"
	if name == nil or tostring(name):match("^%s*$") then
		fallback = (#lists == 0) and "Shopping List" or ("Shopping List " .. (#lists + 1))
	end
	local l = { id = nextId, name = CleanName(name, fallback), items = {} }
	lists[#lists + 1] = l
	db.activeShoppingList = l.id
	self:NotifyChanged()
	return l
end

function CQ:RenameShoppingList(id, name)
	local l = self:GetShoppingList(id)
	if not l then return false end
	name = CleanName(name, nil)
	if not name then return false end
	l.name = name
	self:NotifyChanged()
	return true
end

function CQ:DeleteShoppingList(id)
	local lists = ShoppingListsDB()
	id = tonumber(id)
	for i = #lists, 1, -1 do
		if lists[i].id == id then
			table.remove(lists, i)
			local db = RootDB()
			if db.activeShoppingList == id then db.activeShoppingList = lists[1] and lists[1].id or nil end
			self:NotifyChanged()
			return true
		end
	end
	return false
end

-- Adds qty (default 1) of an item to a list; creates the default "Shopping List" when none exists.
function CQ:AddToShoppingList(id, itemID, qty)
	itemID = tonumber(itemID)
	qty = floor(tonumber(qty) or 1)
	if not itemID or qty <= 0 then return nil end
	local l = self:GetShoppingList(id)
	if not l then
		l = self:GetActiveShoppingList()
		if not l then l = self:CreateShoppingList("Shopping List") end
	end
	l.items[itemID] = (l.items[itemID] or 0) + qty
	RootDB().activeShoppingList = l.id
	self:NotifyChanged()
	return l
end

function CQ:SetShoppingListItemQty(id, itemID, qty)
	local l = self:GetShoppingList(id)
	itemID = tonumber(itemID)
	qty = floor(tonumber(qty) or 0)
	if not l or not itemID then return false end
	if qty <= 0 then l.items[itemID] = nil else l.items[itemID] = qty end
	self:NotifyChanged()
	return true
end

function CQ:RemoveFromShoppingList(id, itemID)
	return self:SetShoppingListItemQty(id, itemID, 0)
end

function CQ:GetShoppingUnitPrice(itemID)
	local unit, isVendor = BestReagentCost(tonumber(itemID))
	return unit or 0, isVendor
end

function CQ:GetOnHand(itemID)
	return OnHandCount(tonumber(itemID))
end

function CQ:GetShoppingListSummary(id)
	local l = self:GetShoppingList(id)
	local out = { list = l, items = {}, totalItems = 0, totalUnits = 0, totalCost = 0, stillToBuy = 0 }
	if not l then return out end
	for itemID, qty in pairs(l.items) do
		local unit, isVendor = BestReagentCost(itemID)
		local have = OnHandCount(itemID)
		local name, icon = ItemNameAndIcon(itemID)
		local toBuy = max(0, qty - have)
		out.items[#out.items + 1] = {
			itemID = itemID, name = name, icon = icon, qty = qty, unitCost = unit or 0, isVendor = isVendor,
			have = have, totalCost = (unit or 0) * qty, toBuy = toBuy, buyCost = (unit or 0) * toBuy,
		}
		out.totalItems = out.totalItems + 1
		out.totalUnits = out.totalUnits + qty
		out.totalCost = out.totalCost + (unit or 0) * qty
		out.stillToBuy = out.stillToBuy + (unit or 0) * toBuy
	end
	table.sort(out.items, function(a, b) return (a.name or "") < (b.name or "") end)
	return out
end

-- ---- Direct shopping items (AH Shopping List entries that are not craft reagents) ----
function CQ:GetDirectShopping()
	return DirectDB()
end

function CQ:DirectShoppingCount()
	local n = 0
	for _ in pairs(DirectDB()) do n = n + 1 end
	return n
end

function CQ:AddDirectShopping(itemID, qty)
	itemID = tonumber(itemID)
	qty = floor(tonumber(qty) or 1)
	if not itemID or qty <= 0 then return false end
	local d = DirectDB()
	d[itemID] = (d[itemID] or 0) + qty
	self:NotifyChanged()
	return true
end

function CQ:SetDirectShopping(itemID, qty)
	itemID = tonumber(itemID)
	qty = floor(tonumber(qty) or 0)
	if not itemID then return false end
	local d = DirectDB()
	if qty <= 0 then d[itemID] = nil else d[itemID] = qty end
	self:NotifyChanged()
	return true
end

function CQ:RemoveDirectShopping(itemID)
	return self:SetDirectShopping(itemID, 0)
end

function CQ:ClearDirectShopping()
	local d = DirectDB()
	for k in pairs(d) do d[k] = nil end
	self:NotifyChanged()
end

-- Merge a { [itemID] = qty } map into directShopping.
function CQ:AddDirectItems(items)
	local n = 0
	if type(items) ~= "table" then return 0 end
	local d = DirectDB()
	for k, v in pairs(items) do
		local id, q = tonumber(k), floor(tonumber(v) or 0)
		if id and q > 0 then
			d[id] = (d[id] or 0) + q
			n = n + 1
		end
	end
	if n > 0 then
		self:ExpandAHList()
		self:NotifyChanged()
	end
	return n
end

-- Send a whole saved Shopping List to the docked AH Shopping List.
function CQ:SendShoppingListToAH(id, silent)
	local l = self:GetShoppingList(id) or (id == nil and self:GetActiveShoppingList() or nil)
	if not l then return 0 end
	local n = self:AddDirectItems(l.items)
	if n > 0 and not silent and NS.Print then
		NS.Print(string.format('Sent "%s" (%d item%s) to the AH Shopping List.', l.name, n, n == 1 and "" or "s"))
	end
	return n
end

-- Search NS.Engine items by name substring or item id (autocomplete).
function CQ:SearchItems(query, limit)
	query = tostring(query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	limit = limit or 8
	local out = {}
	if query == "" then return out end
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	local asId = tonumber(query)
	local starts, contains = {}, {}
	for _, it in ipairs((E and E.allItems) or {}) do
		local nm = (it.name or ""):lower()
		if asId and it.id == asId then
			out[#out + 1] = it
		elseif nm:sub(1, #query) == query then
			starts[#starts + 1] = it
		elseif nm:find(query, 1, true) then
			contains[#contains + 1] = it
		end
	end
	local function byName(a, b) return (a.name or "") < (b.name or "") end
	table.sort(starts, byName)
	table.sort(contains, byName)
	for _, it in ipairs(starts) do if #out < limit then out[#out + 1] = it end end
	for _, it in ipairs(contains) do if #out < limit then out[#out + 1] = it end end
	return out
end

-- ---- Raid Guide -> Craft Queue / AH Shopping List ----
function CQ:FindCraftForItem(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil end
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	if not E then return nil end
	for _, list in ipairs({ E.crafts or {}, E.cooldowns or {} }) do
		for i = 1, #list do
			local r = list[i]
			if r.id == itemID and (r.matsDetail or r.mats) then return r end
		end
	end
	return nil
end

-- Adds one consumable: craftable -> Craft Queue (qty crafts), otherwise -> direct AH shopping.
-- Returns "queue" or "ah".
function CQ:AddConsumable(itemID, qty)
	itemID = tonumber(itemID)
	qty = max(1, floor(tonumber(qty) or 1))
	if not itemID then return nil end
	local craft = self:FindCraftForItem(itemID)
	if craft then
		local yield = tonumber(craft.yield) or 1
		if yield < 1 then yield = 1 end
		self:Add(craft, math.ceil(qty / yield))
		return "queue"
	end
	self:AddDirectShopping(itemID, qty)
	self:ExpandAHList()
	return "ah"
end

-- lines: ComputeRaidRole(...).lines. Only enabled lines with qty > 0 are sent.
function CQ:SendRaidLines(lines, roleLabel)
	local queued, direct = 0, 0
	for _, ld in ipairs(lines or {}) do
		if ld.enabled and ld.chosen and ld.chosen.id and (ld.qty or 0) > 0 then
			local how = self:AddConsumable(ld.chosen.id, ld.qty)
			if how == "queue" then queued = queued + 1 elseif how == "ah" then direct = direct + 1 end
		end
	end
	if NS.Print and (queued + direct) > 0 then
		NS.Print(string.format("Sent %s raid consumables: %d to Craft Queue, %d to AH Shopping List.",
			roleLabel or "selected role", queued, direct))
	end
	return queued, direct
end

-- ---------------------------------------------------------------------------
-- v1.1.0: Collapsible AH Shopping List (Auctionator-style), collapsible sections, Lists dropdown
-- ---------------------------------------------------------------------------
local AH_DIRECT_MAX = 6

-- Items sent to the AH Shopping List pop it open if the user had collapsed it.
function CQ:ExpandAHList()
	RootDB().ahQueueCollapsed = false
	self.ahHidden = false
end

function CQ:IsAHCollapsed()
	return RootDB().ahQueueCollapsed == true
end

function CQ:SetAHCollapsed(v)
	RootDB().ahQueueCollapsed = v and true or false
	if self.ahListsMenu then self.ahListsMenu:Hide() end
end

function CQ:ShowAHCollapsedTab(sum)
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not house then return end
	local t = self.ahCollapsedTab
	if not t then
		t = T and T.CreateFrame and T.CreateFrame("Button", "UmbralMarketAHQueueTab", house) or CreateFrame("Button", "UmbralMarketAHQueueTab", house)
		t:SetWidth(24)
		t:SetPoint("TOPLEFT", house, "TOPRIGHT", 6, 0)
		t:SetPoint("BOTTOMLEFT", house, "BOTTOMRIGHT", 6, 0)
		if t.SetBackdrop then
			t:SetBackdrop({
				bgFile = "Interface\\Buttons\\WHITE8X8",
				edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				tile = false, edgeSize = 10,
				insets = { left = 2, right = 2, top = 2, bottom = 2 },
			})
			t:SetBackdropColor(0.08, 0.06, 0.05, 0.96)
			t:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.9)
		end
		local fs = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		fs:SetPoint("CENTER", 0, 0)
		fs:SetText(GOLD .. "<|r")
		t.label = fs
		local cnt = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		cnt:SetPoint("TOP", 0, -8)
		cnt:SetTextColor(0.95, 0.79, 0.37)
		t.count = cnt
		t:SetScript("OnClick", function()
			CQ:SetAHCollapsed(false)
			CQ:RefreshAHPanel()
		end)
		t:SetScript("OnEnter", function(self)
			if GameTooltip then
				GameTooltip:SetOwner(self, "ANCHOR_LEFT")
				GameTooltip:SetText("Shopping List", 0.95, 0.79, 0.37)
				GameTooltip:AddLine("Click to expand the AH Shopping List.", 0.8, 0.75, 0.65)
				GameTooltip:Show()
			end
		end)
		t:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		self.ahCollapsedTab = t
	end
	local n = (sum and #sum.recipes or 0) + (sum and #(sum.direct or {}) or 0)
	t.count:SetText(n > 0 and tostring(n) or "")
	t:Show()
end

local function SectionHeader(parent, label)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(AH_W - 24, 18)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.14, 0.11, 0.08, 0.9)
	local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs:SetPoint("LEFT", 6, 0)
	fs:SetTextColor(0.95, 0.79, 0.37)
	fs:SetText(label)
	b.text = fs
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(0.95, 0.79, 0.37, 0.10)
	return b
end

function CQ:BuildAHExtras()
	local f = self.ahFrame
	if not f or f.listsBtn then return end

	-- collapse button on the header band, left of the close button
	local col = CreateFrame("Button", nil, f)
	col:SetSize(20, 20)
	col:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -2)
	col:SetFrameLevel(f:GetFrameLevel() + 6)
	local cfs = col:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	cfs:SetPoint("CENTER"); cfs:SetText(GOLD .. ">|r")
	col:SetScript("OnClick", function()
		CQ:SetAHCollapsed(true)
		CQ:RefreshAHPanel()
	end)
	col:SetScript("OnEnter", function(self)
		if GameTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:SetText("Collapse", 0.95, 0.79, 0.37)
			GameTooltip:AddLine("Tuck the shopping list away. Click Shop or the side tab to open it again.", 0.8, 0.75, 0.65, true)
			GameTooltip:Show()
		end
	end)
	col:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.collapseBtn = col

	-- top row: title + Lists dropdown
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -27)
	title:SetTextColor(0.80, 0.75, 0.65)
	title:SetText("Shopping List")
	f.shopTitle = title

	local lb = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(lb, "Lists v", 64, 18, function() CQ:ToggleAHListsMenu() end)
	lb:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -25)
	f.listsBtn = lb

	f.craftHdr = SectionHeader(f, "v Craft Queue (0)")
	f.craftHdr:SetScript("OnClick", function()
		local db = RootDB()
		db.ahCraftSectionCollapsed = not db.ahCraftSectionCollapsed
		CQ:RefreshAHPanel()
	end)
	f.shopHdr = SectionHeader(f, "v Shopping List (0)")
	f.shopHdr:SetScript("OnClick", function()
		local db = RootDB()
		db.ahShopSectionCollapsed = not db.ahShopSectionCollapsed
		CQ:RefreshAHPanel()
	end)

	-- direct shopping rows (Shopping List section)
	f.directRows = {}
	for i = 1, AH_DIRECT_MAX do
		local r = CreateFrame("Button", nil, f)
		r:SetSize(AH_W - 24, 20)
		r:EnableMouse(true)
		local ic = r:CreateTexture(nil, "ARTWORK")
		ic:SetSize(16, 16)
		ic:SetPoint("LEFT", 4, 0)
		r.icon = ic
		local nm = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		nm:SetPoint("LEFT", ic, "RIGHT", 5, 0)
		nm:SetPoint("RIGHT", r, "RIGHT", -110, 0)
		nm:SetJustifyH("LEFT")
		if nm.SetWordWrap then nm:SetWordWrap(false) end
		r.nameFs = nm
		local qf = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		qf:SetPoint("RIGHT", r, "RIGHT", -20, 0)
		qf:SetJustifyH("RIGHT")
		r.qtyFs = qf
		local bx = CreateFrame("Button", nil, r)
		bx:SetSize(14, 18)
		bx:SetPoint("RIGHT", r, "RIGHT", 0, 0)
		local bxf = bx:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		bxf:SetPoint("CENTER"); bxf:SetText(CORAL .. "x|r")
		bx:SetScript("OnClick", function()
			if r.itemID then CQ:RemoveDirectShopping(r.itemID) end
		end)
		r:RegisterForClicks("LeftButtonUp")
		r:SetScript("OnClick", function()
			if r.itemID then CQ:SearchReagent(r.itemID, r.itemName, r.toBuy) end
		end)
		r:Hide()
		f.directRows[i] = r
	end
	f.directMoreFs = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.directMoreFs:Hide()

	-- Lists dropdown menu
	local menu = T and T.CreateFrame and T.CreateFrame("Frame", nil, f) or CreateFrame("Frame", nil, f)
	menu:SetPoint("TOPRIGHT", lb, "BOTTOMRIGHT", 0, -2)
	menu:SetWidth(190)
	menu:SetFrameLevel(f:GetFrameLevel() + 20)
	if menu.SetFrameStrata then menu:SetFrameStrata("DIALOG") end
	if menu.SetBackdrop then
		menu:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 },
		})
		menu:SetBackdropColor(0.06, 0.05, 0.04, 0.98)
		menu:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.95)
	end
	menu:EnableMouse(true)
	menu.rows = {}
	menu:Hide()
	f.listsMenu = menu
	self.ahListsMenu = menu
end

function CQ:ToggleAHListsMenu()
	local f = self.ahFrame
	if not f or not f.listsMenu then return end
	local menu = f.listsMenu
	if menu:IsShown() then menu:Hide(); return end
	local lists = self:GetShoppingLists()
	local n = math.max(1, #lists)
	for i = 1, n do
		local row = menu.rows[i]
		if not row then
			row = CreateFrame("Button", nil, menu)
			row:SetSize(182, 20)
			row:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -4 - (i - 1) * 20)
			local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", 6, 0)
			fs:SetPoint("RIGHT", -6, 0)
			fs:SetJustifyH("LEFT")
			if fs.SetWordWrap then fs:SetWordWrap(false) end
			row.text = fs
			local hl = row:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetColorTexture(0.95, 0.79, 0.37, 0.14)
			row:SetScript("OnClick", function(self)
				if self.listId then CQ:SendShoppingListToAH(self.listId) end
				menu:Hide()
			end)
			menu.rows[i] = row
		end
		local l = lists[i]
		if l then
			local cnt = 0
			for _ in pairs(l.items) do cnt = cnt + 1 end
			row.listId = l.id
			row.text:SetText(WHITE .. l.name .. "|r  " .. MUTED .. "(" .. cnt .. ")|r")
		else
			row.listId = nil
			row.text:SetText(MUTED .. "No saved Shopping Lists|r")
		end
		row:Show()
	end
	for i = n + 1, #menu.rows do menu.rows[i]:Hide() end
	menu:SetHeight(8 + n * 20)
	menu:Show()
end

-- Places the Lists row, both collapsible sections, and computes where the reagent table starts.
function CQ:LayoutAHSections(sum)
	local f = self.ahFrame
	if not f then return end
	self:BuildAHExtras()
	sum = sum or self:GetReagentSummary()
	local db = RootDB()
	local y = -48

	-- Craft Queue section
	local nRec = #sum.recipes
	f.craftHdr:ClearAllPoints()
	f.craftHdr:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
	f.craftHdr.text:SetText(GOLD .. (db.ahCraftSectionCollapsed and "> " or "v ") .. "Craft Queue (" .. nRec .. ")|r")
	f.craftHdr:SetShown(nRec > 0)
	if nRec > 0 then y = y - 20 end
	local shownRec = (nRec > 0 and not db.ahCraftSectionCollapsed) and math.min(nRec, AH_RECIPE_MAX) or 0
	local recOverflow = math.max(0, nRec - shownRec)
	if shownRec == 0 then recOverflow = 0 end
	self.ahRecipeOverflow = recOverflow
	local recOff = math.max(0, math.min(recOverflow, self.ahRecipeScroll or 0))
	self.ahRecipeScroll = recOff
	self.ahRecipeVisible = shownRec
	local recTop = y
	for i = 1, AH_RECIPE_MAX do
		local row = f.recipeRows[i]
		local rec = (i <= shownRec) and sum.recipes[i + recOff] or nil
		if rec then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y - (i - 1) * AH_RECIPE_H)
			row.entry = rec
			row.queueIndex = i + recOff
			row.nameFs:SetText(WHITE .. tostring(rec.count) .. "x|r " .. GOLD .. rec.name .. "|r")
			row.profitFs:SetText(SignedProfit(rec.profitTotal))
			row:Show()
		else
			row.entry = nil
			row.queueIndex = nil
			row:Hide()
		end
	end
	if f.recipeScrollBar then
		f.recipeScrollBar:ClearAllPoints()
		f.recipeScrollBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, recTop)
		if shownRec > 0 then
			UpdateSlimScrollBar(f.recipeScrollBar, nRec, shownRec, recOff, shownRec * AH_RECIPE_H)
		else
			f.recipeScrollBar:Hide()
		end
	end
	y = y - shownRec * AH_RECIPE_H - ((nRec > 0) and 4 or 0)

	-- Shopping List (direct items) section
	local direct = sum.direct or {}
	local nDir = #direct
	f.shopHdr:ClearAllPoints()
	f.shopHdr:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
	f.shopHdr.text:SetText(GOLD .. (db.ahShopSectionCollapsed and "> " or "v ") .. "Shopping List (" .. nDir .. ")|r")
	f.shopHdr:SetShown(nDir > 0)
	if nDir > 0 then y = y - 20 end
	local shownDir = (nDir > 0 and not db.ahShopSectionCollapsed) and math.min(nDir, AH_DIRECT_MAX) or 0
	local byId = {}
	for _, m in ipairs(sum.reagents) do byId[m.itemID] = m end
	for i = 1, AH_DIRECT_MAX do
		local row = f.directRows[i]
		local d = (i <= shownDir) and direct[i] or nil
		if d then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y - (i - 1) * 21)
			local name, icon = ItemNameAndIcon(d.itemID)
			SetIconTexture(row.icon, icon)
			row.itemID = d.itemID
			row.itemName = name
			local m = byId[d.itemID]
			row.toBuy = m and m.toBuy or d.qty
			row.nameFs:SetText(WHITE .. name .. "|r")
			row.qtyFs:SetText(GOLD .. "x" .. tostring(d.qty) .. "|r")
			row:Show()
		else
			row.itemID = nil
			row:Hide()
		end
	end
	y = y - shownDir * 21
	if shownDir > 0 and nDir > shownDir then
		f.directMoreFs:ClearAllPoints()
		f.directMoreFs:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, y)
		f.directMoreFs:SetText("+" .. (nDir - shownDir) .. " more in the table below")
		f.directMoreFs:Show()
		y = y - 14
	else
		f.directMoreFs:Hide()
	end
	if nDir > 0 then y = y - 4 end

	y = y - 4
	f.listTop = y
	if f.headerBar then
		f.headerBar:ClearAllPoints()
		f.headerBar:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
	end
end

-- ---------------------------------------------------------------------------
-- Commodities Buy warning: live Total Price above the Shopping List estimate, or
-- quantity above what the list still needs. Display-only: never hooks, wraps or
-- replaces Blizzard's Buy button / purchase calls, so the secure buy flow is untouched.
-- ---------------------------------------------------------------------------
local BUY_WARN_AMBER = "|cffffb347"
local BUY_WARN_SUB = "|cffb8a888"
local BUY_WARN_MIN_OVER_PCT = 0.01
local BUY_WARN_MIN_OVER_COPPER = 1000 -- 10s
local BUY_WARN_ABS_COPPER = 5000 -- 50s, even when the percent is small
local BUY_WARN_NOISE_COPPER = 100 -- under 1s is rounding noise

-- Short plain money for the compact warning callout: "1g 40s", "1s 91c".
local function ShortMoney(copper)
	local v = floor(math.abs(tonumber(copper) or 0) + 0.5)
	local g = floor(v / 10000)
	local si = floor((v % 10000) / 100)
	local c = v % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = g .. "g" end
	if si > 0 then parts[#parts + 1] = si .. "s" end
	if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
	return table.concat(parts, " ")
end
local BUY_WARN_RED = "|cfff06458"

-- Pure calculation (unit tested). Returns nil when nothing to warn about.
function CQ:ComputeBuyWarning(liveTotal, qty, estUnit, stillToBuy)
	liveTotal = tonumber(liveTotal) or 0
	qty = floor(tonumber(qty) or 0)
	estUnit = tonumber(estUnit) or 0
	stillToBuy = floor(tonumber(stillToBuy) or 0)
	if qty <= 0 then return nil end
	local lines = {}
	local expected = estUnit * qty
	local over = false
	-- Warn when live total is meaningfully over the list estimate:
	--   >= 1% AND >= 10s, or >= 50s absolute, or the average unit price is >= 1% over
	--   (pulling across higher price tiers). Never on +0 or under 1s of rounding noise.
	if estUnit > 0 and liveTotal > 0 and expected > 0 then
		local diff = liveTotal - expected
		if diff >= BUY_WARN_NOISE_COPPER then
			local pctRaw = diff / expected
			local liveUnit = liveTotal / qty
			local unitOver = estUnit > 0 and (liveUnit - estUnit) / estUnit >= BUY_WARN_MIN_OVER_PCT
			if (pctRaw >= BUY_WARN_MIN_OVER_PCT and diff >= BUY_WARN_MIN_OVER_COPPER)
				or diff >= BUY_WARN_ABS_COPPER
				or unitOver then
				local pct = floor(pctRaw * 100 + 0.5)
				local pctTxt = tostring(pct)
				over = true
				lines[#lines + 1] = {
					kind = "price",
					diff = diff, pct = pct, expected = expected, live = liveTotal,
					text = string.format("Over list by +%s (+%s%%)", ShortMoney(diff), pctTxt),
					sub = "List est: " .. ShortMoney(expected),
					confirm = string.format("Over Shopping List by +%s (+%s%%) \226\128\148 are you sure?", ShortMoney(diff), pctTxt),
				}
			end
		end
	end
	local overQty = false
	if qty > stillToBuy then
		overQty = true
		lines[#lines + 1] = {
			kind = "qty",
			text = string.format("Buying %d (list needs %d)", qty, max(0, stillToBuy)),
			confirm = string.format("Buying %d (list needs %d) \226\128\148 are you sure?", qty, max(0, stillToBuy)),
		}
	end
	if #lines == 0 then return nil end
	return { overPrice = over, overQty = overQty, lines = lines, expected = expected, live = liveTotal }
end

-- Shopping List entry for an item (craft reagents + direct shopping), or nil.
function CQ:GetShoppingListEntry(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil end
	local q = EnsureQueueDB()
	local directMap = CQ.DirectDB and CQ.DirectDB() or nil
	if #q == 0 and (not directMap or next(directMap) == nil) then return nil end
	local sum = self:GetReagentSummary()
	if sum._byItem then return sum._byItem[itemID] end
	for _, m in ipairs(sum.reagents) do
		if m.itemID == itemID then return m end
	end
	return nil
end

local function FrameIsVisible(f)
	if not f then return false end
	if type(f.IsVisible) == "function" then
		local ok, v = pcall(f.IsVisible, f)
		if ok then return v and true or false end
	end
	if type(f.IsShown) == "function" then
		local ok, v = pcall(f.IsShown, f)
		if ok then return v and true or false end
	end
	return false
end

local function IsCommodityBuyVisible()
	local ah = rawget(_G, "AuctionHouseFrame")
	if not FrameIsVisible(ah) then return false, ah, nil, nil end
	local cbf = ah.CommoditiesBuyFrame
	if not FrameIsVisible(cbf) then return false, ah, cbf, nil end
	local bd = cbf.BuyDisplay
	if not FrameIsVisible(bd) then return false, ah, cbf, bd end
	return true, ah, cbf, bd
end

local function ReadMoneyAmount(frame)
	if not frame then return nil end
	if type(frame.GetAmount) == "function" then
		local ok, v = pcall(frame.GetAmount, frame)
		if ok and type(v) == "number" then return v end
	end
	local md = frame.MoneyDisplayFrame
	if md and type(md.GetAmount) == "function" then
		local ok, v = pcall(md.GetAmount, md)
		if ok and type(v) == "number" then return v end
	end
	return nil
end

local function MakeWarnText(parent, width)
	-- Host on our own frame so this works even if the Blizzard parent lacks CreateFontString helpers,
	-- and so the text draws above the buy panel.
	local host = CreateFrame("Frame", nil, parent)
	host:SetSize(width, 32)
	-- Compact dark-tinted callout box with a thin muted border.
	if host.SetBackdrop then
		host:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Buttons\\WHITE8X8",
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
		host:SetBackdropColor(0.18, 0.07, 0.07, 0.85)
		host:SetBackdropBorderColor(0.75, 0.30, 0.24, 0.85)
	end
	if host.SetFrameLevel and parent.GetFrameLevel then host:SetFrameLevel((parent:GetFrameLevel() or 1) + 10) end
	local fs = host:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs.host = host
	fs:SetWidth(width)
	fs:SetJustifyH("CENTER")
	if fs.SetWordWrap then fs:SetWordWrap(true) end
	fs:SetPoint("TOP", host, "TOP", 0, -5)
	fs:SetWidth(width - 12)
	fs:Hide()
	host:Hide()
	return fs
end

local function SetWarnShown(fs, shown)
	if not fs then return end
	if shown then fs:Show() else fs:Hide() end
	if fs.host then if shown then fs.host:Show() else fs.host:Hide() end end
end

function CQ:EnsureBuyWarningUI()
	local ah = rawget(_G, "AuctionHouseFrame")
	local cbf = ah and ah.CommoditiesBuyFrame
	local bd = cbf and cbf.BuyDisplay
	if not bd or type(CreateFrame) ~= "function" then return nil end
	if not self.buyWarnFs then
		-- Never wider than the Buy button (+24) and never over 240, centered under it,
		-- so the callout stays inside BuyDisplay and never bleeds into the listings pane.
		local bw = (bd.BuyButton and bd.BuyButton.GetWidth and bd.BuyButton:GetWidth()) or 196
		if not bw or bw <= 0 then bw = 196 end
		local w = math.min(bw + 24, 240)
		local fs = MakeWarnText(bd, w)
		fs.host.boxWidth = w
		if bd.BuyButton then
			fs.host:SetPoint("TOP", bd.BuyButton, "BOTTOM", 0, -6)
		else
			fs.host:SetPoint("BOTTOM", bd, "BOTTOM", 0, 60)
		end
		self.buyWarnFs = fs
	end
	local dlg = ah.BuyDialog
	if dlg and not self.buyDlgWarnFs then
		local dw = (dlg.GetWidth and dlg:GetWidth()) or 0
		local w = (dw and dw > 40) and math.min(dw - 16, 240) or 240
		local fs = MakeWarnText(dlg, w)
		fs.host.boxWidth = w
		fs.host:SetPoint("TOP", dlg, "BOTTOM", 0, -6)
		self.buyDlgWarnFs = fs
		if dlg.HookScript then
			pcall(dlg.HookScript, dlg, "OnShow", function() CQ:UpdateBuyWarning() end)
			pcall(dlg.HookScript, dlg, "OnHide", function() SetWarnShown(CQ.buyDlgWarnFs, false) end)
		end
	end
	if not self.buyWarnAHHooked then
		self.buyWarnAHHooked = true
		if ah.HookScript then
			pcall(ah.HookScript, ah, "OnHide", function() CQ:StopBuyWarningTicker() end)
		end
		if cbf.HookScript then
			pcall(cbf.HookScript, cbf, "OnHide", function() CQ:StopBuyWarningTicker() end)
			pcall(cbf.HookScript, cbf, "OnShow", function() CQ:UpdateBuyWarning() end)
		end
		if bd.HookScript then
			pcall(bd.HookScript, bd, "OnHide", function() CQ:StopBuyWarningTicker() end)
			pcall(bd.HookScript, bd, "OnShow", function() CQ:UpdateBuyWarning() end)
		end
	end
	if not self.buyWarnTicker then
		-- Poll ONLY while AuctionHouseFrame and the commodity buy display are actually visible,
		-- so manual quantity edits update the warning with 0 per-frame work away from the AH.
		local ticker = CreateFrame("Frame")
		ticker:Hide()
		local acc = 0
		ticker:SetScript("OnUpdate", function(_, elapsed)
			acc = acc + (elapsed or 0)
			if acc < 0.15 then return end
			acc = 0
			if not IsCommodityBuyVisible() then
				CQ:StopBuyWarningTicker()
				return
			end
			CQ:UpdateBuyWarning()
		end)
		self.buyWarnTicker = ticker
	end
	return self.buyWarnFs
end

function CQ:StopBuyWarningTicker()
	if self.buyWarnTicker and self.buyWarnTicker.Hide then
		self.buyWarnTicker:Hide()
	end
	SetWarnShown(self.buyWarnFs, false)
	SetWarnShown(self.buyDlgWarnFs, false)
	self.lastBuyWarning = nil
end

function CQ:UpdateBuyWarning()
	local vis, ah, cbf, bd = IsCommodityBuyVisible()
	if not vis then
		self:StopBuyWarningTicker()
		return nil
	end
	self:EnsureBuyWarningUI()
	if self.buyWarnTicker and self.buyWarnTicker.Show then
		self.buyWarnTicker:Show()
	end
	local fs = self.buyWarnFs
	local dfs = self.buyDlgWarnFs

	local function hideAll()
		SetWarnShown(fs, false)
		SetWarnShown(dfs, false)
		self.lastBuyWarning = nil
	end
	local itemID = nil
	if type(bd.GetItemID) == "function" then
		local ok, id = pcall(bd.GetItemID, bd)
		if ok then itemID = tonumber(id) end
	end
	local entry = itemID and self:GetShoppingListEntry(itemID) or nil
	if not entry then hideAll(); return nil end

	local qi = bd.QuantityInput
	local box = qi and (qi.InputBox or qi.EditBox)
	local qty = 0
	if qi and type(qi.GetQuantity) == "function" then
		local ok, q = pcall(qi.GetQuantity, qi)
		if ok then qty = tonumber(q) or 0 end
	elseif box and box.GetNumber then
		qty = tonumber(box:GetNumber()) or 0
	end
	local liveTotal = ReadMoneyAmount(bd.TotalPrice) or 0
	local estUnit = entry.unitCost or 0
	local still = entry.toBuy or max(0, (entry.need or 0) - (entry.have or 0))
	local warn = self:ComputeBuyWarning(liveTotal, qty, estUnit, still)
	self.lastBuyWarning = warn
	if not warn then hideAll(); return nil end

	if fs then
		local parts, nLines = {}, 0
		for _, l in ipairs(warn.lines) do
			parts[#parts + 1] = (l.kind == "price" and BUY_WARN_RED or BUY_WARN_AMBER) .. l.text .. "|r"
			nLines = nLines + 1
			if l.sub then
				parts[#parts + 1] = BUY_WARN_SUB .. l.sub .. "|r"
				nLines = nLines + 1
			end
		end
		fs:SetText(table.concat(parts, "\n"))
		if fs.host then fs.host:SetHeight(10 + nLines * 13) end
		SetWarnShown(fs, true)
	end
	local dlg = ah.BuyDialog
	if dfs then
		if dlg and dlg.IsShown and dlg:IsShown() then
			local parts = {}
			for _, l in ipairs(warn.lines) do
				parts[#parts + 1] = BUY_WARN_RED .. l.confirm .. "|r"
			end
			dfs:SetText(table.concat(parts, "\n"))
			if dfs.host then dfs.host:SetHeight(10 + #parts * 13) end
			SetWarnShown(dfs, true)
		else
			SetWarnShown(dfs, false)
		end
	end
	return warn
end
