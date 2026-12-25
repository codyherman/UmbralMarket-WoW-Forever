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
	for _, fn in ipairs(self.listeners) do pcall(fn) end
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

local function OnHandCount(itemID)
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
function CQ:ResolveRecipe(recipeOrId)
	local id, recipeId, spell, name, prof, icon, mats, yield
	if type(recipeOrId) == "table" then
		id = tonumber(recipeOrId.id or recipeOrId.itemID or recipeOrId.outputItemID)
		recipeId = tonumber(recipeOrId.recipeId or recipeOrId.recipeID)
		spell = tonumber(recipeOrId.spell)
		name = recipeOrId.name
		prof = recipeOrId.prof or recipeOrId.profession
		icon = recipeOrId.icon
		mats = recipeOrId.mats or recipeOrId.matsDetail
		yield = tonumber(recipeOrId.yield) or 1
	else
		id = tonumber(recipeOrId)
	end

	-- Enrich from Engine / CraftsTab if available
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	local found
	if E then
		-- Match in priority order so an internal UmbralData row id (r.recipeId) can never shadow
		-- another recipe: output item id, explicit spell, name, then internal row id, and only
		-- last the WoW spell id passed in Blizzard's recipeID field (profession window selection).
		local lists = { E.crafts or {}, E.cooldowns or {} }
		local function scan(pred)
			for _, list in ipairs(lists) do
				for i = 1, #list do
					if pred(list[i]) then return list[i] end
				end
			end
			return nil
		end
		if id then found = scan(function(r) return r.id == id end) end
		if not found and spell then found = scan(function(r) return r.spell == spell end) end
		if not found and name then found = scan(function(r) return r.name == name or r.prodName == name end) end
		if not found and recipeId then found = scan(function(r) return r.recipeId == recipeId end) end
		if not found and recipeId and not id then found = scan(function(r) return r.spell == recipeId end) end
	end
	if found then
		id = id or found.id
		recipeId = recipeId or found.recipeId
		spell = spell or found.spell
		name = name or found.name
		prof = prof or found.prof
		icon = icon or found.icon
		mats = mats or found.mats or found.matsDetail
		yield = yield or found.yield or 1
	end

	-- Enrich from C_TradeSkillUI schematic if reagents still missing
	if (not mats or #mats == 0) and recipeId and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
		local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeId, false)
		if ok and type(sch) == "table" then
			id = id or tonumber(sch.outputItemID)
			name = name or sch.name
			icon = icon or sch.icon
			yield = yield or tonumber(sch.quantityMin) or 1
			if type(sch.reagentSlotSchematics) == "table" then
				local list = {}
				for _, slot in ipairs(sch.reagentSlotSchematics) do
					if slot.required ~= false and type(slot.reagents) == "table" and slot.reagents[1] and slot.reagents[1].itemID then
						list[#list + 1] = {
							id = slot.reagents[1].itemID,
							qty = tonumber(slot.quantityRequired) or 1,
						}
					end
				end
				if #list > 0 then mats = list end
			end
		end
	end

	if not id then return nil end
	name, icon = ItemNameAndIcon(id, name, icon)
	return {
		id = id,
		recipeId = recipeId,
		spell = spell,
		name = name,
		prof = prof or "Craft",
		icon = icon,
		mats = mats or {},
		yield = (yield and yield > 0) and yield or 1,
	}
end

-- ---------------------------------------------------------------------------
-- Queue CRUD API
-- ---------------------------------------------------------------------------
function CQ:GetQueued()
	return EnsureQueueDB()
end

function CQ:GetCount(itemID)
	itemID = tonumber(itemID)
	if not itemID then return 0 end
	for _, entry in ipairs(EnsureQueueDB()) do
		if entry.id == itemID then return tonumber(entry.count) or 0 end
	end
	return 0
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
	local q = EnsureQueueDB()
	for _, entry in ipairs(q) do
		if entry.id == r.id then
			entry.count = (tonumber(entry.count) or 0) + qty
			if r.recipeId then entry.recipeId = r.recipeId end
			if r.spell then entry.spell = r.spell end
			if r.prof and r.prof ~= "Craft" then entry.prof = r.prof end
			if r.icon then entry.icon = r.icon end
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
	self:NotifyChanged()
	return true
end

function CQ:SetQty(itemID, qty)
	itemID = tonumber(itemID)
	qty = floor(tonumber(qty) or 0)
	if not itemID then return false end
	if qty <= 0 then return self:Remove(itemID) end
	local q = EnsureQueueDB()
	for _, entry in ipairs(q) do
		if entry.id == itemID then
			entry.count = qty
			self:NotifyChanged()
			return true
		end
	end
	return self:Add(itemID, qty)
end

function CQ:Remove(itemID)
	itemID = tonumber(itemID)
	if not itemID then return false end
	local q = EnsureQueueDB()
	for i = #q, 1, -1 do
		if q[i].id == itemID then
			table.remove(q, i)
			self:NotifyChanged()
			return true
		end
	end
	return false
end

function CQ:Clear()
	local q = EnsureQueueDB()
	local d = CQ.DirectDB and CQ.DirectDB() or {}
	if #q == 0 and next(d) == nil then return false end
	for i = #q, 1, -1 do q[i] = nil end
	for k in pairs(d) do d[k] = nil end
	self.lastSearched = nil
	self.searchCycleIdx = 0
	self:NotifyChanged()
	return true
end

-- ---------------------------------------------------------------------------
-- Reagent Summary & Profit Calculation
-- ---------------------------------------------------------------------------
function CQ:GetCraftableCount(entry)
	-- First try live C_TradeSkillUI when profession window is open
	local rid = entry.recipeId
	if rid and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeInfo) == "function" then
		local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
		if ok and type(info) == "table" and type(info.numAvailable) == "number" then
			return max(0, floor(info.numAvailable))
		end
	end
	-- Fallback: compute from reagents in bags
	local r = self:ResolveRecipe(entry)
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

function CQ:GetReagentSummary()
	local q = EnsureQueueDB()
	local recipes = {}
	local byMat = {}
	local totalProfit = 0

	for _, entry in ipairs(q) do
		local count = max(1, floor(tonumber(entry.count) or 1))
		local r = self:ResolveRecipe(entry)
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
			craftable = self:GetCraftableCount(entry),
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
		if a.isVendor ~= b.isVendor then return not a.isVendor end
		if (a.toBuy > 0) ~= (b.toBuy > 0) then return a.toBuy > 0 end
		if a.totalCost ~= b.totalCost then return a.totalCost > b.totalCost end
		return (a.name or "") < (b.name or "")
	end)

	local totalSpend = 0
	for _, r in ipairs(recipes) do totalSpend = totalSpend + (r.spendTotal or 0) end
	return {
		recipes = recipes,
		reagents = reagents,
		stillToBuyCopper = stillToBuy,
		totalProfitCopper = totalProfit,
		totalSpendCopper = totalSpend,
		direct = direct,
	}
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
function CQ:PrefillBuyQuantity(qty)
	qty = floor(tonumber(qty) or 0)
	if qty <= 0 then return false end
	local filled = false
	-- 1) Blizzard modern AuctionHouseFrame CommoditiesBuyFrame (WoW Forever 1.60.1)
	local ah = rawget(_G, "AuctionHouseFrame")
	local cbf = ah and ah.CommoditiesBuyFrame
	local bd = cbf and cbf.BuyDisplay
	local qi = bd and bd.QuantityInput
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
	if Clock() > (pp.expires or 0) then self.pendingPrefill = nil; return false end
	eventItemID = tonumber(eventItemID)
	if eventItemID and eventItemID ~= pp.itemID then return false end
	local shownID, shown = DisplayedCommodityItemID()
	if not shown or shownID ~= pp.itemID then return false end
	local ok = self:PrefillBuyQuantity(pp.qty)
	if ok then self.pendingPrefill = nil end
	return ok
end

function CQ:SearchReagent(itemID, itemName, needQty)
	itemID = tonumber(itemID)
	local ah = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not (ah and ah.IsShown and ah:IsShown()) then return false end
	if NS.UmbralScan and NS.UmbralScan.running then
		if NS.Print then NS.Print("Wait for UmbralScan to finish before searching.") end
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
	-- Modern C_TradeSkillUI.CraftRecipe
	if entry.recipeId and C_TradeSkillUI and type(C_TradeSkillUI.CraftRecipe) == "function" then
		self.pendingCraft = {
			id = entry.id,
			recipeId = entry.recipeId,
			spell = entry.spell or entry.recipeId,
			startedAt = Clock(),
			lastDecAt = 0,
		}
		local ok = pcall(C_TradeSkillUI.CraftRecipe, entry.recipeId, numToCraft)
		if ok then return true end
		self.pendingCraft = nil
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
					if id == entry.id or (sname and entry.name and sname == entry.name) then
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

function CQ:CraftNext()
	local r = self:FindReadyRecipe()
	if not r then return false end
	return self:CraftRecipeEntry(r, 1)
end

function CQ:CraftAll()
	local r = self:FindReadyRecipe()
	if not r then return false end
	local n = min(r.count or 1, r.craftable or 0)
	if n <= 0 then return false end
	return self:CraftRecipeEntry(r, n)
end

-- Auto-decrement queued count when a craft finishes (deduped so multiple events never double-decrement)
function CQ:OnCraftCompleted(itemID, spellID)
	local now = Clock()
	local pc = self.pendingCraft
	-- Guard against duplicate firing within 0.25s from both TRADE_SKILL_ITEM_CRAFTED_RESULT and UNIT_SPELLCAST_SUCCEEDED
	if self.lastAutoDecAt and (now - self.lastAutoDecAt) < 0.25 and self.lastAutoDecId == (itemID or (pc and pc.id)) then
		return false
	end
	local q = EnsureQueueDB()
	local target
	for _, entry in ipairs(q) do
		if (itemID and entry.id == itemID)
			or (spellID and (entry.spell == spellID or entry.recipeId == spellID))
			or (pc and entry.id == pc.id) then
			target = entry
			break
		end
	end
	if not target then return false end
	self.lastAutoDecAt = now
	self.lastAutoDecId = target.id
	local remaining = (tonumber(target.count) or 1) - 1
	if remaining <= 0 then
		self:Remove(target.id)
		if pc and pc.id == target.id then self.pendingCraft = nil end
	else
		self:SetQty(target.id, remaining)
	end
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
local AH_RECIPE_MAX = 4
local AH_ROW_MAX = 40   -- pool; visible count follows the panel height
local AH_ROW_H = 21
local AH_LIST_TOP = -120
local AH_FOOTER_H = 80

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
	f:SetScript("OnMouseWheel", function(_, delta) CQ:ScrollAHReagents(-delta) end)
	f:SetScript("OnSizeChanged", function() CQ:LayoutAHReagents() end)
	f:EnableMouse(true)
	if f.SetToplevel then pcall(f.SetToplevel, f, true) end
	local closeBtn = CreateSmallCloseButton(f, function()
		CQ.ahHidden = true
		f:Hide()
	end)
	if T and T.SkinBetterBags then
		T.SkinBetterBags(f, { title = "UmbralMarket · Craft Queue", close = closeBtn })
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
			if r.entry then CQ:SetQty(r.entry.id, (r.entry.count or 1) - 1) end
		end)
		r.btnMinus = btnMinus

		local btnPlus = CreateFrame("Button", nil, r)
		btnPlus:SetSize(14, 16)
		btnPlus:SetPoint("RIGHT", r, "RIGHT", -17, 0)
		local pf = btnPlus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		pf:SetPoint("CENTER"); pf:SetText(GOLD .. "+|r")
		btnPlus:SetScript("OnClick", function()
			if r.entry then CQ:SetQty(r.entry.id, (r.entry.count or 1) + 1) end
		end)
		r.btnPlus = btnPlus

		local btnX = CreateFrame("Button", nil, r)
		btnX:SetSize(14, 16)
		btnX:SetPoint("RIGHT", r, "RIGHT", -1, 0)
		local xf = btnX:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		xf:SetPoint("CENTER"); xf:SetText(CORAL .. "x|r")
		btnX:SetScript("OnClick", function()
			if r.entry then CQ:Remove(r.entry.id) end
		end)
		r.btnX = btnX
		r:Hide()
		f.recipeRows[i] = r
	end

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
	HdrCol("Item",  6,   146, "LEFT")
	HdrCol("Have",  154, 38,  "RIGHT")
	HdrCol("Need",  194, 38,  "RIGHT")
	HdrCol("Cost",  222, 72,  "RIGHT")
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
		nameFs:SetWidth(126)
		nameFs:SetJustifyH("LEFT")
		if nameFs.SetWordWrap then nameFs:SetWordWrap(false) end
		row.nameFs = nameFs

		local haveFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		haveFs:SetPoint("LEFT", row, "LEFT", 154, 0)
		haveFs:SetWidth(38); haveFs:SetJustifyH("RIGHT")
		row.haveFs = haveFs

		local needFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		needFs:SetPoint("LEFT", row, "LEFT", 194, 0)
		needFs:SetWidth(38); needFs:SetJustifyH("RIGHT")
		row.needFs = needFs

		local costFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		costFs:SetPoint("LEFT", row, "LEFT", 222, 0)
		costFs:SetWidth(72); costFs:SetJustifyH("RIGHT")
		row.costFs = costFs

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
	local done = m.toBuy == 0
	local col = done and MUTED or (m.itemID == self.lastSearched and GOLD or WHITE)
	local tag = ""
	if (m.directQty or 0) > 0 then tag = MUTED .. ((m.need or 0) > m.directQty and " +shop" or " shop") .. "|r" end
	row.nameFs:SetText(col .. m.name .. "|r" .. tag)
	row.haveFs:SetText((done and EMERALD or WHITE) .. tostring(m.have) .. "|r")
	if row.btnX then row.btnX:SetShown((m.directQty or 0) > 0) end
	row.needFs:SetText(WHITE .. tostring(m.need) .. "|r")
	if done then
		row.costFs:SetText(EMERALD .. "done|r")
	elseif m.isVendor then
		row.costFs:SetText(MUTED .. "vendor |r" .. Money(m.totalCost))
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
	self:LayoutAHSections(sum)

	-- recipe / direct rows are placed by LayoutAHSections

	local todoCount = 0
	for _, m in ipairs(sum.reagents) do
		if m.toBuy ~= 0 and not m.isVendor then todoCount = todoCount + 1 end
	end
	self.ahReagents = sum.reagents
	self:LayoutAHReagents()

	f.stillToBuyFs:SetText(WHITE .. "Still to buy  |r" .. Money(sum.stillToBuyCopper))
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
	emptyFs:SetText(MUTED .. "No recipes queued yet.\nSelect a recipe and use Add to Queue, or add from UmbralMarket's Crafts tab.|r")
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
			if row.recipe then CQ:Remove(row.recipe.id) end
		end)
		row.btnX = btnX

		local plus = CreateFrame("Button", nil, row)
		plus:SetSize(16, 18)
		plus:SetPoint("RIGHT", btnX, "LEFT", -2, 0)
		local pf = plus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		pf:SetPoint("CENTER"); pf:SetText(GOLD .. "+|r")
		plus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe.id, (row.recipe.count or 1) + 1) end end)
		row.plus = plus

		local box = MakeQtyBox(row, 28, 18)
		box:SetPoint("RIGHT", plus, "LEFT", -2, 0)
		row.qtyBox = box

		local minus = CreateFrame("Button", nil, row)
		minus:SetSize(16, 18)
		minus:SetPoint("RIGHT", box, "LEFT", -2, 0)
		local mf = minus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		mf:SetPoint("CENTER"); mf:SetText(MUTED .. "-|r")
		minus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe.id, (row.recipe.count or 1) - 1) end end)
		row.minus = minus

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
				CQ:Remove(self.recipe.id)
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

	local btnAll = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnAll, "Craft All", 84, 22, function() CQ:CraftAll() end)
	btnAll:SetPoint("LEFT", btnNext, "RIGHT", 6, 0)
	f.btnCraftAll = btnAll

	local btnClear = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnClear, "Clear All", 78, 22, function() CQ:Clear() end)
	btnClear:SetPoint("LEFT", btnAll, "RIGHT", 6, 0)
	f.btnClearAll = btnClear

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

	local qtyBox = T and T.CreateFrame and T.CreateFrame("Frame", nil, f) or CreateFrame("Frame", nil, f)
	qtyBox:SetSize(38, 22)
	qtyBox:SetPoint("LEFT", btnDec, "RIGHT", 4, 0)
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
	local qtyFs = qtyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	qtyFs:SetPoint("CENTER")
	qtyFs:SetText("1")
	f.quickQtyFs = qtyFs

	local btnInc = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnInc, "+", 26, 22, function()
		CQ.quickQty = min(999, (CQ.quickQty or 1) + 1)
		CQ:RefreshProfPanel()
	end)
	btnInc:SetPoint("LEFT", qtyBox, "RIGHT", 4, 0)
	f.btnQuickPlus = btnInc

	local btnMax = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnMax, "Max", 44, 22, function()
		local sel = CQ:GetSelectedTradeSkillRecipe()
		local n = (sel and sel.numAvailable and sel.numAvailable > 0) and sel.numAvailable or 1
		CQ.quickQty = n
		CQ:RefreshProfPanel()
	end)
	btnMax:SetPoint("LEFT", btnInc, "RIGHT", 4, 0)
	f.btnQuickMax = btnMax

	local btnQueue = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(btnQueue, "Queue", 110, 22, function()
		local sel = CQ:GetSelectedTradeSkillRecipe()
		if sel then
			CQ:Add(sel, CQ.quickQty or 1)
		elseif NS.Print then
			NS.Print("Select a recipe in the profession window first.")
		end
	end)
	btnQueue:SetPoint("LEFT", btnMax, "RIGHT", 6, 0)
	f.btnQuickAdd = btnQueue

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
	if f.quickQtyFs then f.quickQtyFs:SetText(tostring(self.quickQty or 1)) end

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
end

-- ---------------------------------------------------------------------------
-- Visibility & Event Hooks
-- ---------------------------------------------------------------------------
function CQ:ApplyVisibility()
	self:RefreshAHPanel()
	self:RefreshProfPanel()
end

function CQ:RefreshAll()
	self:RefreshAHPanel()
	self:RefreshProfPanel()
	if self.RefreshMainQueue then self:RefreshMainQueue() end
end

if type(CreateFrame) == "function" then
	local ev = CreateFrame("Frame")
	for _, e in ipairs({
		"AUCTION_HOUSE_SHOW",
		"AUCTION_HOUSE_CLOSED",
		"AUCTION_HOUSE_PURCHASE_COMPLETED",
		"COMMODITY_SEARCH_RESULTS_UPDATED",
		"COMMODITY_SEARCH_RESULTS_RECEIVED",
		"ITEM_SEARCH_RESULTS_UPDATED",
		"AUCTION_ITEM_LIST_UPDATE",
		"TRADE_SKILL_SHOW",
		"TRADE_SKILL_CLOSE",
		"TRADE_SKILL_ITEM_CRAFTED_RESULT",
		"UNIT_SPELLCAST_SUCCEEDED",
		"BAG_UPDATE",
		"ADDON_LOADED",
	}) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
		if event == "AUCTION_HOUSE_SHOW" then
			CQ.ahHidden = false
			CQ:CreateAHToggle()
			CQ:CreateAHPanel()
			CQ:RefreshAHPanel()
			if C_Timer and C_Timer.After then
				C_Timer.After(0, function() CQ:PlaceAHToggle() end)
			end
		elseif event == "AUCTION_HOUSE_CLOSED" then
			if CQ.ahFrame then CQ.ahFrame:Hide() end
		elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_UPDATED"
			or event == "COMMODITY_SEARCH_RESULTS_RECEIVED" then
			CQ:TryApplyPrefill(arg1)
		elseif event == "AUCTION_ITEM_LIST_UPDATE" then
			local pb = CQ.pendingBuy
			if pb and pb.qty > 0 and not (C_AuctionHouse and C_AuctionHouse.SearchForItemKeys) then
				CQ:SelectCheapestClassicAuction(pb.itemID, pb.qty)
			end
		elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" or event == "BAG_UPDATE" then
			local function doRefresh()
				CQ.bagRefreshPending = false
				if CQ.ahFrame and CQ.ahFrame.IsShown and CQ.ahFrame:IsShown() then CQ:RefreshAHPanel() end
				if CQ.profFrame and CQ.profFrame.IsShown and CQ.profFrame:IsShown() then CQ:RefreshProfPanel() end
			end
			if C_Timer and type(C_Timer.After) == "function" then
				if not CQ.bagRefreshPending then
					CQ.bagRefreshPending = true
					C_Timer.After(0, doRefresh)
				end
			else
				doRefresh()
			end
		elseif event == "TRADE_SKILL_SHOW" then
			CQ.profHidden = false
			CQ:CreateProfPanel()
			CQ:RefreshProfPanel()
		elseif event == "TRADE_SKILL_CLOSE" then
			if CQ.profFrame then CQ.profFrame:Hide() end
		elseif event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
			local itemID = type(arg1) == "table" and tonumber(arg1.itemID) or tonumber(arg1)
			CQ:OnCraftCompleted(itemID, nil)
		elseif event == "UNIT_SPELLCAST_SUCCEEDED" and arg1 == "player" then
			local spellID = tonumber(arg3) or tonumber(arg2)
			if spellID and CQ.pendingCraft then
				CQ:OnCraftCompleted(nil, spellID)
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
end

-- ---------------------------------------------------------------------------
-- Shared queued-recipe hover tooltip (spend / reagents / profit breakdown)
-- ---------------------------------------------------------------------------
function CQ:ShowRecipeTooltip(owner, rec)
	if not (owner and rec and GameTooltip) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip:SetText(tostring(rec.count or 1) .. "x " .. tostring(rec.name or ""), 0.95, 0.79, 0.37)
	GameTooltip:AddDoubleLine("Craftable now", tostring(rec.craftable or 0) .. " / " .. tostring(rec.count or 1), 0.8, 0.75, 0.65, 1, 1, 1)
	if rec.mats and #rec.mats > 0 then
		GameTooltip:AddLine(" ")
		for _, m in ipairs(rec.mats) do
			local left = string.format("%s: %d needed |cff8f8472(have %d, buy %d)|r", m.name or "?", m.needed or 0, m.have or 0, m.buy or 0)
			local right = Money(m.unitCost or 0) .. " ea = " .. Money(m.totalCost or 0)
			if m.isVendor then right = right .. " |cff8fd494(vendor)|r" end
			GameTooltip:AddDoubleLine(left, right, 0.92, 0.89, 0.82, 1, 1, 1)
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
	if n ~= (entry.count or 1) then CQ:SetQty(entry.id, n) else box:SetText(tostring(entry.count or 1)) end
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
	btnX:SetScript("OnClick", function() if row.recipe then CQ:Remove(row.recipe.id) end end)
	row.btnX = btnX
	local plus = CreateFrame("Button", nil, row)
	plus:SetSize(16, 18)
	plus:SetPoint("RIGHT", btnX, "LEFT", -2, 0)
	local pf = plus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	pf:SetPoint("CENTER"); pf:SetText(GOLD .. "+|r")
	plus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe.id, (row.recipe.count or 1) + 1) end end)
	local box = MakeQtyBox(row, 28, 18)
	box:SetPoint("RIGHT", plus, "LEFT", -2, 0)
	row.qtyBox = box
	row.plus = plus
	local minus = CreateFrame("Button", nil, row)
	minus:SetSize(16, 18)
	minus:SetPoint("RIGHT", box, "LEFT", -2, 0)
	local mf = minus:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	mf:SetPoint("CENTER"); mf:SetText(MUTED .. "-|r")
	minus:SetScript("OnClick", function() if row.recipe then CQ:SetQty(row.recipe.id, (row.recipe.count or 1) - 1) end end)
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
			CQ:Remove(self.recipe.id)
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
	local rid = recipe.recipeId
	if open and open.prof and recipe.prof and open.prof ~= recipe.prof and open.prof ~= "Craft" then
		-- a different profession window is open
		local sameRecipe = (rid and open.recipeId == rid) or (open.id and recipe.id and open.id == recipe.id)
		if not sameRecipe then return false, "Open " .. prof .. " to craft this recipe." end
	end
	local n = self:GetCraftableCount({ id = recipe.id, recipeId = rid, name = recipe.name })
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
	return self:CraftRecipeEntry({ id = recipe.id, recipeId = recipe.recipeId, spell = recipe.spell, name = recipe.name }, qty)
end

-- ---------------------------------------------------------------------------
-- Vendor Buy prompt (MERCHANT_SHOW): offers to buy queued reagents this vendor sells. Never buys without a click.
-- ---------------------------------------------------------------------------
local function MerchantFns()
	return {
		num = rawget(_G, "GetMerchantNumItems"),
		info = rawget(_G, "GetMerchantItemInfo"),
		link = rawget(_G, "GetMerchantItemLink"),
		maxStack = rawget(_G, "GetMerchantItemMaxStack"),
		buy = rawget(_G, "BuyMerchantItem"),
	}
end

-- Purchases needed to get at least 'need' units from a vendor that sells in stacks of 'stackCount'.
-- Returns list of BuyMerchantItem quantities (in stacks when stackCount > 1? BuyMerchantItem quantity is
-- the number of items; Blizzard rounds to whole stacks), chunked to the max per purchase.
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

function CQ:GetVendorMatches()
	local fns = MerchantFns()
	if not (type(fns.num) == "function" and type(fns.info) == "function" and type(fns.link) == "function") then return {} end
	local okN, n = pcall(fns.num)
	if not okN or type(n) ~= "number" then return {} end
	local need = {}
	for _, m in ipairs(self:GetReagentSummary().reagents) do
		if (m.toBuy or 0) > 0 then need[m.itemID] = m end
	end
	local out = {}
	for i = 1, n do
		local ok, name, texture, price, stackCount, numAvailable, _, extendedCost = pcall(fns.info, i)
		local okL, link = pcall(fns.link, i)
		local id = okL and type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
		if ok and id and need[id] and not (extendedCost and extendedCost ~= false and extendedCost ~= 0) and numAvailable ~= 0 then
			stackCount = (type(stackCount) == "number" and stackCount >= 1) and stackCount or 1
			local m = need[id]
			local buy = m.toBuy
			if type(numAvailable) == "number" and numAvailable > 0 then buy = math.min(buy, numAvailable) end
			local _, units = self:PlanVendorPurchase(i, buy, stackCount)
			local unitPrice = (tonumber(price) or 0) / stackCount
			out[#out + 1] = {
				index = i, itemID = id, name = name or m.name, icon = texture or m.icon,
				qty = units, stackCount = stackCount, unitPrice = unitPrice,
				cost = floor(unitPrice * units + 0.5), numAvailable = numAvailable,
			}
		end
	end
	return out
end

function CQ:BuyVendorMatches()
	local fns = MerchantFns()
	if type(fns.buy) ~= "function" then return 0 end
	local bought = 0
	for _, m in ipairs(self.vendorMatches or self:GetVendorMatches()) do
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
end

local VENDOR_W = 260
function CQ:CreateVendorPrompt()
	local merchant = rawget(_G, "MerchantFrame")
	if self.vendorFrame or not merchant or type(CreateFrame) ~= "function" then return self.vendorFrame end
	local f = T and T.CreateFrame and T.CreateFrame("Frame", "UmbralMarketVendorBuyFrame", merchant)
		or CreateFrame("Frame", "UmbralMarketVendorBuyFrame", merchant)
	f:SetSize(VENDOR_W, 150)
	f:SetPoint("TOPLEFT", merchant, "TOPRIGHT", 6, 0)
	f:EnableMouse(true)
	local close = CreateSmallCloseButton(f, function() f:Hide() end)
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
	local buy = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(buy, "Buy All", 130, 22, function() CQ:BuyVendorMatches() end)
	buy:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
	f.btnBuy = buy
	local no = T and T.CreateFrame and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
	StyleGoldButton(no, "No Thanks", 90, 22, function() f:Hide() end)
	no:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
	f.btnNo = no
	f:Hide()
	self.vendorFrame = f
	return f
end

function CQ:ShowVendorPrompt()
	if Setting("promptVendorBuy") == false then self:HideVendorPrompt(); return false end
	if #EnsureQueueDB() == 0 then self:HideVendorPrompt(); return false end
	local matches = self:GetVendorMatches()
	self.vendorMatches = matches
	if #matches == 0 then self:HideVendorPrompt(); return false end
	local f = self:CreateVendorPrompt()
	if not f then return false end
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
	f:SetHeight(32 + math.min(6, #matches) * 21 + 44)
	f.btnBuy:SetText("Buy All (" .. PlainMoney(total) .. ")")
	f.btnBuy:SetAccent(true, false)
	f:Show()
	return true
end

if type(CreateFrame) == "function" then
	local mv = CreateFrame("Frame")
	pcall(mv.RegisterEvent, mv, "MERCHANT_SHOW")
	pcall(mv.RegisterEvent, mv, "MERCHANT_CLOSED")
	pcall(mv.RegisterEvent, mv, "MERCHANT_UPDATE")
	mv:SetScript("OnEvent", function(_, event)
		if event == "MERCHANT_SHOW" then
			CQ:ShowVendorPrompt()
		elseif event == "MERCHANT_UPDATE" then
			if CQ.vendorFrame and CQ.vendorFrame.IsShown and CQ.vendorFrame:IsShown() then CQ:ShowVendorPrompt() end
		elseif event == "MERCHANT_CLOSED" then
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
	for i = 1, AH_RECIPE_MAX do
		local row = f.recipeRows[i]
		local rec = (i <= shownRec) and sum.recipes[i] or nil
		if rec then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y - (i - 1) * 21)
			row.entry = rec
			row.nameFs:SetText(WHITE .. tostring(rec.count) .. "x|r " .. GOLD .. rec.name .. "|r")
			row.profitFs:SetText(SignedProfit(rec.profitTotal))
			row:Show()
		else
			row.entry = nil
			row:Hide()
		end
	end
	y = y - shownRec * 21 - ((nRec > 0) and 4 or 0)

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
