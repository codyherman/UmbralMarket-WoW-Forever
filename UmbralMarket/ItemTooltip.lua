-- ItemTooltip: Umbral Market item hover lines (ported from the Alchemy Stocks tooltip), for every
-- item in the Umbral Market data, every profession's crafts, and anything you sold, bought or own.
-- Each line can be turned on or off in the Settings tab.
local _, NS = ...
local TT = {}
NS.ItemTooltip = TT

local floor = math.floor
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

local function CurrentCharKey()
	local name = UnitName and UnitName("player")
	local realm = GetRealmName and GetRealmName()
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	if not (name and realm and faction) then return nil end
	return name, faction, realm
end

local function TSMInventory(id)
	local db = rawget(_G, "TradeSkillMasterDB")
	if type(db) ~= "table" then return nil end
	local me, faction, realm = CurrentCharKey()
	local parts = { bags = 0, bank = 0, mail = 0, ah = 0 }
	local foundMe, any = false, false
	local key = "i:" .. id
	for k, v in pairs(db) do
		if type(k) == "string" and type(v) == "table" then
			local who, fac, rl, field = k:match("^s@(.-) %- (.-) %- (.-)@internalData@(%a+)$")
			if who and rl and realm and rl:lower() == tostring(realm):lower()
				and (not faction or fac:lower() == tostring(faction):lower()) then
				local n = tonumber(v[key]) or 0
				local isMe = me and who:lower() == tostring(me):lower()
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
local function CraftProfit(id)
	local E = NS.Engine
	if not E then return nil end
	local best
	for _, list in ipairs({ E.crafts or {}, E.cooldowns or {} }) do
		for i = 1, #list do
			local row = list[i]
			if row.id == id and type(row.profit) == "number" then
				if not best or row.profit > best then best = row.profit end
			end
		end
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
		for k, t in pairs(tsm) do
			if type(k) == "string" and type(t) == "table" and k:find("@internalData@vendorItems", 1, true) then
				local v = Positive(t["i:" .. id])
				if v then return v, "tsm" end
			end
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
function TT:ScanMerchant()
	local numFn = rawget(_G, "GetMerchantNumItems")
	local infoFn = rawget(_G, "GetMerchantItemInfo")
	local linkFn = rawget(_G, "GetMerchantItemLink")
	if not (numFn and infoFn and linkFn) then return 0 end
	local db = rawget(_G, "UmbralMarketDB")
	if type(db) ~= "table" then return 0 end
	if type(db.vendorPrices) ~= "table" then db.vendorPrices = {} end
	local okN, n = pcall(numFn)
	if not okN or type(n) ~= "number" then return 0 end
	local stored = 0
	for i = 1, n do
		local ok, _, _, price, quantity, _, _, _, extendedCost = pcall(infoFn, i)
		if ok and type(price) == "number" and price > 0 and not (extendedCost and extendedCost ~= 0) then
			local okL, link = pcall(linkFn, i)
			local id = okL and type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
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

-- Builds the lines without drawing; returns a list of { left, right } or nil when nothing to show.
function TT:BuildLines(id)
	id = tonumber(id)
	if not id then return nil end
	if Setting("tooltipEnabled") == false then return nil end
	if Setting("tooltipShiftOnly") == true and not ShiftDown() then return nil end
	local E = NS.Engine
	if E and not E.ready and E.Build then pcall(E.Build, E) end
	local item = E and E.byId and E.byId[id] or nil
	local livePrice, liveQty, liveAge, isLive
	if NS.GetLivePrice then livePrice, liveQty, liveAge, isLive = NS.GetLivePrice(id) end
	local st = MyStats(id)
	local profit = CraftProfit(id)
	local total, parts = self:GetOnHand(id)
	local vendorBuy = NS.GetVendorBuyPrice and NS.GetVendorBuyPrice(id) or self:GetVendorBuy(id)
	local known = item ~= nil or isLive or profit ~= nil or (st and (st.soldQty > 0 or st.boughtQty > 0)) or (total or 0) > 0
		or (vendorBuy ~= nil and Setting("tooltipShowVendorBuy") ~= false)
	if not known then return nil end

	local lines = {}
	local meta = (E and E.meta) or (UmbralMarketData and UmbralMarketData.meta) or {}
	local ts = meta.scanned or meta.ts or meta.generatedAt
	local age
	if isLive then
		local lbl = (NS.UmbralScan and NS.UmbralScan.FormatLiveAge) and NS.UmbralScan:FormatLiveAge(liveAge) or "Live"
		age = UP .. lbl .. "|r"
	else
		age = (ts and NS.FormatAgo) and (MUTED .. NS.FormatAgo(ts) .. "|r") or ""
	end
	lines[#lines + 1] = { "|cfff3c95fUmbral Market|r", age }

	-- v1.1.0: each enabled line is built by key, then drawn in the user's tooltipOrder.
	local built = {}
	local effPrice = (isLive and livePrice) or (item and item.mkt) or 0
	if Setting("tooltipShowPrice") ~= false and effPrice > 0 then
		-- v1.1.0 polish: the % vs 7d now sits on the 7-day average line
		built.price = { "AH Price", Money(effPrice) }
	end
	if item and Setting("tooltipShow7d") ~= false and (item.weekMed or 0) > 0 then
		local txt = Money(item.weekMed)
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
		built.myAvgSale = { "Your avg sale", Money(st.avgSaleCopper) }  -- counts live in the Ledger
	end
	if st and Setting("tooltipShowMyAvgBuy") ~= false and (st.boughtQty or 0) > 0 then
		built.myAvgBuy = { "Your avg buy", Money(st.avgBuyCopper) }  -- counts live in the Ledger
	end
	if Setting("tooltipShowOnHand") ~= false and (total or 0) > 0 then
		built.onHand = { "On hand", OnHandText(total, parts) }
	end
	if vendorBuy and Setting("tooltipShowVendorBuy") ~= false then
		built.vendorBuy = { "Vendor buy", Money(vendorBuy) }
	end
	if profit ~= nil and Setting("tooltipShowCraftProfit") ~= false then
		local col = profit < 0 and DOWN or UP
		built.craftProfit = { "Profit per craft", col .. Money(profit) .. "|r" }
	end
	local order = NS.GetTooltipOrder and NS.GetTooltipOrder() or TT.DEFAULT_ORDER
	for _, key in ipairs(order) do
		if built[key] then lines[#lines + 1] = built[key] end
	end
	if #lines <= 1 then return nil end
	return lines
end

-- Per-tooltip guard: one block per tooltip pass. Cleared when the tooltip is cleared or hidden.
function TT:Add(tooltip, id)
	if type(tooltip) ~= "table" or type(tooltip.AddDoubleLine) ~= "function" then return false end
	id = tonumber(id)
	if not id then return false end
	if rawget(tooltip, "_umbralTipItem") == id then return false end
	local ok, lines = pcall(TT.BuildLines, TT, id)
	if not ok or not lines then return false end
	tooltip._umbralTipItem = id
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
	if type(tooltip) == "table" then tooltip._umbralTipItem = nil end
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
			f:SetScript("OnEvent", function(_, event)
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
