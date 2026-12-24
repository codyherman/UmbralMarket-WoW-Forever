-- CraftsTab: dedicated "Cooldowns & Crafts" tab.
-- Profession filter pills (only professions that have recipes), Cooldowns vs Crafts split with section headers,
-- profession badges, AH mat cost, sell price, profit after 5% AH cut, margin %, profit per cooldown day,
-- and sold/day sell rate. Shares the favorite stars with the Market Grid.
local _, NS = ...
local CT = {}
NS.CraftsTab = CT

local C = NS.C
local T = NS.Theme
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local ROW_H = 32
local HDR_H = 24
-- v1.0.2 scroll tuning: the list scrolls in PIXELS (rows 32px + section headers 24px), so one wheel notch
-- moves about 3 rows, exactly like the Market Grid (which scrolls 3 rows per notch).
local WHEEL_STEP = ROW_H * 3
local ARROW_STEP = ROW_H

-- Scrolls the recipe list by `px` pixels (positive = down), clamped to the scroll range.
function CT:ScrollBy(px)
	local sl = self.slider
	if not sl then return end
	local _, hi = sl:GetMinMaxValues()
	hi = hi or 0
	local cur = sl:GetValue() or 0
	local nxt = max(0, min(hi, cur + px))
	if nxt ~= cur then sl:SetValue(nxt) end
end

local function OnChildMouseWheel(_, delta)
	CT:ScrollBy(-(delta or 0) * WHEEL_STEP)
end

-- Rows, stars and icons sit on top of the list area and are mouse-enabled, so they get the wheel first.
-- Give them the same wheel handler so scrolling works wherever the cursor is over the list.
local function ForwardWheel(f)
	if not f then return end
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", OnChildMouseWheel)
end
CT.ForwardWheel = ForwardWheel

-- Column layout: fixed widths on the right, the recipe column takes the rest.
local COLS = {
	{ key = "recipe", label = "Recipe",        align = "LEFT",   sort = "name" },
	{ key = "prof",   label = "Profession",    align = "LEFT",   w = 104, sort = "prof" },
	{ key = "cd",     label = "Cooldown",      align = "CENTER", w = 156, sort = "cdDays" },
	{ key = "mats",   label = "Mats (AH)",     align = "RIGHT",  w = 90,  sort = "matsCost" },
	{ key = "sell",   label = "Sell Price",    align = "RIGHT",  w = 90,  sort = "sellTotal" },
	{ key = "profit", label = "Profit",        align = "RIGHT",  w = 92,  sort = "profit" },
	{ key = "margin", label = "Margin",        align = "RIGHT",  w = 60,  sort = "margin" },
	{ key = "ppd",    label = "Profit / Day",  align = "RIGHT",  w = 88,  sort = "profitPerDay" },
	{ key = "spd",    label = "Sold / Day",    align = "RIGHT",  w = 66,  sort = "spd" },
}

local PROF_ORDER = { "Alchemy", "Blacksmithing", "Cooking", "Enchanting", "Engineering", "First Aid",
	"Leatherworking", "Tailoring", "Jewelcrafting", "Mining", "Fishing", "Herbalism", "Skinning" }
-- v1.0.6: gathering professions are shown in their own group on a second row
local GATHERING = { Mining = true, Fishing = true, Herbalism = true, Skinning = true }
local GATHER_ORDER = { "Mining", "Fishing", "Herbalism", "Skinning" }

local KIND_FILTERS = {
	{ id = "all",       label = "All" },
	{ id = "cooldowns", label = "Cooldowns" },
	{ id = "crafts",    label = "Crafts" },
}

local function CDLabel(days)
	days = days or 0
	if days <= 0 then return "|cff8fd494Craft|r" end
	if days == 1 then return "|cfff3c95fDaily|r" end
	if days == 2 then return "|cfff3c95f48h|r" end
	return "|cfff3c95f" .. days .. "d|r"
end

-- v1.0.6: remaining cooldown time, only when the game reports it.
-- Returns seconds remaining (0 = ready), or nil when unknown.
local function CooldownRemaining(r)
	local ids = { r.spell, r.recipeId }
	local T = C_TradeSkillUI
	if type(T) == "table" and type(T.GetRecipeCooldown) == "function" then
		for _, id in ipairs(ids) do
			if id and id > 0 then
				local ok, cd = pcall(T.GetRecipeCooldown, id)
				if ok and type(cd) == "number" then
					if NS.RecordCooldown then NS.RecordCooldown(r, max(0, cd)) end
					return max(0, cd)
				end
			end
		end
	end
	local function FromStart(start, duration)
		if type(start) ~= "number" or type(duration) ~= "number" then return nil end
		-- 0/0 from the spell APIs can also mean "unknown spell": treat it as unknown, never as Ready
		if start <= 0 or duration <= 0 then return nil end
		local now = (GetTime and GetTime()) or 0
		-- the global cooldown (<= 1.5s) is not a recipe cooldown
		if duration <= 1.5 then return nil end
		return max(0, start + duration - now)
	end
	if C_Spell and type(C_Spell.GetSpellCooldown) == "function" then
		for _, id in ipairs(ids) do
			if id and id > 0 then
				local ok, info = pcall(C_Spell.GetSpellCooldown, id)
				if ok and type(info) == "table" then
					local rem = FromStart(info.startTime, info.duration)
					if rem then return rem end
				end
			end
		end
	end
	if type(GetSpellCooldown) == "function" then
		for _, id in ipairs(ids) do
			if id and id > 0 then
				local ok, start, duration = pcall(GetSpellCooldown, id)
				if ok then
					local rem = FromStart(start, duration)
					if rem then return rem end
				end
			end
		end
	end
	return nil
end

local function FormatLeft(sec)
	sec = floor((sec or 0) + 0.5)
	local d = floor(sec / 86400)
	local h = floor((sec % 86400) / 3600)
	local m = floor((sec % 3600) / 60)
	if d > 0 then return d .. "d " .. h .. "h left" end
	if h > 0 then return h .. "h " .. m .. "m left" end
	if m > 0 then return m .. "m left" end
	return "<1m left"
end

-- "Daily", "Daily  |cff..|r 6h 12m left", or "Daily  |cff..|r Ready". Crafts keep "Craft".
local function CDCellText(r)
	local base = CDLabel(r.cdDays)
	if not (r.isCD and r.cdDays and r.cdDays > 0) then return base, nil end
	local live = CooldownRemaining(r)
	local rem = live
	if NS.GetCraftCooldownRemaining then rem = NS.GetCraftCooldownRemaining(r, live) end
	if rem == nil then return base, nil end
	if rem <= 0 then return base .. "   |cff8fd494Ready|r", 0 end
	return base .. "   |cffcdbfa7" .. FormatLeft(rem) .. "|r", rem
end

local function CDLong(days)
	days = days or 0
	if days <= 0 then return "Repeatable craft" end
	if days == 1 then return "Daily cooldown (24h)" end
	if days == 2 then return "48-hour cooldown" end
	return days .. "-day cooldown"
end

-- Plain money text without FormatMoney's own color codes (so it can be tinted green/red).
local function PlainMoney(copper)
	if not copper or copper == 0 then return "0c" end
	local neg = copper < 0
	local v = floor(abs(copper) + 0.5)
	local g = floor(v / 10000)
	local sv = floor((v % 10000) / 100)
	local c = v % 100
	local out
	if g >= 1000 then out = string.format("%.1fkg", g / 1000)
	elseif g >= 100 then out = string.format("%dg", g)
	elseif g >= 1 then out = sv > 0 and string.format("%dg %02ds", g, sv) or string.format("%dg", g)
	elseif sv >= 1 then out = c > 0 and string.format("%ds %02dc", sv, c) or string.format("%ds", sv)
	else out = string.format("%dc", c) end
	return (neg and "-" or "") .. out
end

-- Profit is a gain/loss, not a price movement: green = profit, red = loss.
local function ProfitColor(v)
	if not v then return "|cff6e6354--|r" end
	if v > 0 then return "|cff4fd18b" .. PlainMoney(v) .. "|r" end
	if v < 0 then return "|cfff07a62" .. PlainMoney(v) .. "|r" end
	return PlainMoney(v)
end

-- Margin = profit / AH mat cost
local function MarginText(m)
	if not m then return "|cff6e6354--|r" end
	local p = m * 100
	if p > 0 then return string.format("|cff4fd18b+%.0f%%|r", p) end
	if p < 0 then return string.format("|cfff07a62%.0f%%|r", p) end
	return "|cff978a730%|r"
end

local function ItemLink(id, link)
	if link then return link end
	if GetItemInfo and id then
		local ok, _, l = pcall(GetItemInfo, id)
		if ok and l then return l end
	end
	return "item:" .. tostring(id)
end

local function ShowItemTooltip(owner, id, link, anchor)
	if not GameTooltip or not id then return end
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	local ok = false
	if GameTooltip.SetItemByID then ok = pcall(GameTooltip.SetItemByID, GameTooltip, id) end
	if not ok and GameTooltip.SetHyperlink then ok = pcall(GameTooltip.SetHyperlink, GameTooltip, ItemLink(id, link)) end
	if ok then GameTooltip:Show() else GameTooltip:Hide() end
end

local function ShiftClickLink(id, link, button, name)
	NS.HandleShiftClick(id, name, button)
end

-- All recipe rows (cooldowns + crafts), with derived margin / craft quantity.
function CT:GetAllRows()
	local E = NS.Engine
	local out = {}
	local rawById = {}
	local raw = UmbralMarketData
	if raw and type(raw.recipes) == "table" then
		for _, rec in ipairs(raw.recipes) do rawById[rec.id] = rec end
	end
	local function add(list, isCD)
		for i = 1, #(list or {}) do
			local r = list[i]
			if r.margin == nil then
				r.margin = (r.profit and r.matsCost and r.matsCost > 0) and (r.profit / r.matsCost) or nil
			end
			if r.craftQty == nil then
				local rec = rawById[r.recipeId]
				r.craftQty = (rec and rec.qty) or 1
			end
			r.isCD = isCD
			out[#out + 1] = r
		end
	end
	add(E.cooldowns, true)
	add(E.crafts, false)
	return out
end

-- Column header hover help (short plain-English explanations).
local HEADER_TIPS = {
	recipe = { "Recipe", "Recipe name. Click the star to pin it to Favorites; click a row for details." },
	prof   = { "Profession", "Profession that makes this recipe." },
	cd     = { "Cooldown", "Daily, 48h, or multi-day cooldown; Craft = repeatable." },
	mats   = { "Mats (AH)", "Auction House cost of all reagents." },
	sell   = { "Sell Price", "Auction House price of what the recipe makes." },
	profit = { "Profit", "Sell price after the 5% AH cut, minus mat cost." },
	margin = { "Margin", "Profit as a percent of mat cost." },
	ppd    = { "Profit / Day", "Cooldown profit divided by its cooldown days." },
	spd    = { "Sold / Day", "Average units of the product sold per day." },
}
CT.HEADER_TIPS = HEADER_TIPS

local function ShowHeaderTip(self)
	local tip = HEADER_TIPS[self.col.key]
	if not tip or not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:SetText(tip[1], 0.953, 0.788, 0.373)
	GameTooltip:AddLine(tip[2], 0.92, 0.89, 0.82, true)
	if self.col.sort then
		GameTooltip:AddLine("Click to sort.", 0.6, 0.55, 0.45)
	end
	GameTooltip:Show()
end

local function HideHeaderTip()
	if GameTooltip then GameTooltip:Hide() end
end

function CT:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	self.frame = f
	self.searchText = ""
	self.selected = nil
	self.display = {}

	-- 1) Profession pills + kind filter + search
	local bar1 = CreateFrame("Frame", nil, f)
	bar1:SetPoint("TOPLEFT", 0, 0)
	bar1:SetPoint("TOPRIGHT", 0, 0)
	bar1:SetHeight(26)
	self.bar1 = bar1

	self.profButtons = {}
	self.profOrder = {}

	local searchBox = T.CreateSearchBox(bar1, 180, 24, function(txt)
		self.searchText = (txt or ""):lower()
		self:Refresh()
	end)
	self.searchBox = searchBox

	-- v1.0.6: gathering professions (Mining, Fishing, Herbalism, Skinning) get their own row under the
	-- crafting professions, with the recipe search on the right, so no profession button overlaps.
	local gatherBar = CreateFrame("Frame", nil, f)
	gatherBar:SetPoint("TOPLEFT", bar1, "BOTTOMLEFT", 0, -4)
	gatherBar:SetPoint("TOPRIGHT", bar1, "BOTTOMRIGHT", 0, -4)
	gatherBar:SetHeight(24)
	self.gatherBar = gatherBar
	local gatherLbl = gatherBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	gatherLbl:SetPoint("LEFT", 4, 0)
	gatherLbl:SetText("|cffc9a36bGathering:|r")
	self.gatherLbl = gatherLbl
	searchBox:SetParent(gatherBar)
	searchBox:ClearAllPoints()
	searchBox:SetPoint("RIGHT", gatherBar, "RIGHT", 0, 0)

	-- v1.0.3: recipe count lives on row 2 (right side) so row 1 is profession tabs + search only

	-- 2) Summary strip
	local bar2 = CreateFrame("Frame", nil, f)
	bar2:SetPoint("TOPLEFT", gatherBar, "BOTTOMLEFT", 0, -6)
	bar2:SetPoint("TOPRIGHT", gatherBar, "BOTTOMRIGHT", 0, -6)
	bar2:SetHeight(22)
	self.bar2 = bar2

	self.kindButtons = {}
	local kx = 0
	for _, kf in ipairs(KIND_FILTERS) do
		local b = T.CreatePill(bar2, kf.label, 20, function()
			NS.db.craftKind = kf.id
			CT:Refresh()
		end)
		b:SetPoint("LEFT", kx, 0)
		kx = kx + b:GetWidth() + 4
		self.kindButtons[kf.id] = b
	end

	local summary = bar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	summary:SetPoint("LEFT", kx + 10, 0)
	summary:SetPoint("RIGHT", 0, 0)
	summary:SetJustifyH("LEFT")
	summary:SetWordWrap(false)
	summary:SetTextColor(unpack(C.textDim))
	self.summary = summary

	-- v1.0.3 row 2 right side: recipe count, then exclusive Known | Not Known segmented control
	local notKnownBtn = T.CreatePill(bar2, "Not Known", 20, function()
		CT:SetKnownMode("not_known")
	end)
	notKnownBtn:SetPoint("RIGHT", bar2, "RIGHT", 0, 0)
	local knownBtn = T.CreatePill(bar2, "Known", 20, function()
		CT:SetKnownMode("known")
	end)
	knownBtn:SetPoint("RIGHT", notKnownBtn, "LEFT", -1, 0)
	local function KnownTip(self, which)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		if which == "known" then
			GameTooltip:SetText("Known", 0.953, 0.788, 0.373)
			GameTooltip:AddLine("Show only recipes this character has learned.", 0.92, 0.89, 0.82, true)
		else
			GameTooltip:SetText("Not Known", 0.953, 0.788, 0.373)
			GameTooltip:AddLine("Show only recipes this character has not learned.", 0.92, 0.89, 0.82, true)
		end
		GameTooltip:AddLine("Pick one or the other. Click the active one again to show all recipes.", 0.6, 0.55, 0.45, true)
		if NS.HasAnyScannedProf and not NS.HasAnyScannedProf() then
			GameTooltip:AddLine("Learned recipes are detected automatically; open a profession window once if none show up.", 0.6, 0.55, 0.45, true)
		end
		GameTooltip:Show()
	end
	for _, b in ipairs({ knownBtn, notKnownBtn }) do
		local which = (b == knownBtn) and "known" or "notknown"
		b:SetScript("OnEnter", function(self) KnownTip(self, which) end)
		b:SetScript("OnLeave", function(self)
			self:SetActive(self.active)
			if GameTooltip then GameTooltip:Hide() end
		end)
	end
	self.knownBtn, self.notKnownBtn = knownBtn, notKnownBtn

	local countLbl = bar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	countLbl:SetPoint("RIGHT", knownBtn, "LEFT", -12, 0)
	countLbl:SetTextColor(unpack(C.textMuted))
	self.countLbl = countLbl

	-- v1.0.4: the crafts Favorites filter was removed; Favorites is its own top-level tab (FavoritesTab.lua).

	summary:ClearAllPoints()
	summary:SetPoint("LEFT", kx + 10, 0)
	summary:SetPoint("RIGHT", countLbl, "LEFT", -12, 0)

	-- 3) Bottom detail pane
	local detail = T.CreateFrame("Frame", nil, f)
	detail:SetPoint("BOTTOMLEFT", 0, 0)
	detail:SetPoint("BOTTOMRIGHT", 0, 0)
	detail:SetHeight(150)
	T.SkinPanel(detail, true)
	detail:EnableMouse(true)
	detail:SetScript("OnMouseUp", function() CT:ClearSelection() end)
	self.detail = detail

	self.detIcon = T.CreateItemIcon(detail, 34)
	self.detIcon:SetPoint("TOPLEFT", 12, -12)
	local iconBtn = self.detIcon
	if iconBtn.EnableMouse then iconBtn:EnableMouse(true) end
	iconBtn:SetScript("OnEnter", function(self)
		local it = CT.selected
		if it then ShowItemTooltip(self, it.id) end
	end)
	iconBtn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	iconBtn:SetScript("OnMouseUp", function(_, button)
		local it = CT.selected
		if it then ShiftClickLink(it.id, nil, button, it.prodName or it.name) end
	end)


	self.detTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.detTitle:SetPoint("TOPLEFT", self.detIcon, "TOPRIGHT", 10, 2)
	self.detTitle:SetWidth(380)
	self.detTitle:SetJustifyH("LEFT")
	self.detTitle:SetWordWrap(false)

	-- v1.0.3: Shift-click the detail title links the crafted item (plain click still clears selection)
	local titleBtn = CreateFrame("Button", nil, detail)
	titleBtn:SetPoint("TOPLEFT", self.detTitle, "TOPLEFT", 0, 2)
	titleBtn:SetPoint("BOTTOMLEFT", self.detTitle, "BOTTOMLEFT", 0, -2)
	titleBtn:SetWidth(40)
	titleBtn:SetScript("OnClick", function(self, button)
		local it = CT.selected
		if it and NS.HandleShiftClick(it.id, it.prodName or it.name, button) then return end
		CT:ClearSelection()
	end)
	self.detTitleBtn = titleBtn

	self.detStar = NS.OverviewTab.CreateStarButton(detail, 18, function()
		local it = CT.selected
		return it and it.id or nil
	end)
	self.detStar:SetPoint("LEFT", self.detTitle, "LEFT", 0, 0)
	self.detStar:SetFrameLevel(detail:GetFrameLevel() + 5)

	self.detSub = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detSub:SetPoint("TOPLEFT", self.detTitle, "BOTTOMLEFT", 0, -3)
	self.detSub:SetTextColor(unpack(C.textMuted))

	self.detStats1 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats1:SetPoint("TOPLEFT", 12, -54)
	self.detStats1:SetWidth(430)
	self.detStats1:SetJustifyH("LEFT")

	self.detStats2 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats2:SetPoint("TOPLEFT", 12, -74)
	self.detStats2:SetWidth(430)
	self.detStats2:SetJustifyH("LEFT")

	self.detStats3 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats3:SetPoint("TOPLEFT", 12, -94)
	self.detStats3:SetWidth(430)
	self.detStats3:SetJustifyH("LEFT")

	self.detStats4 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats4:SetPoint("TOPLEFT", 12, -116)
	self.detStats4:SetWidth(430)
	self.detStats4:SetJustifyH("LEFT")
	self.detStats4:SetTextColor(unpack(C.textMuted))

	-- Reagents box (right side of the detail pane). Each reagent: hover = item tooltip, Shift-click = link.
	local matsBox = T.CreateFrame("Frame", nil, detail)
	matsBox:SetPoint("TOPLEFT", 452, -8)
	matsBox:SetPoint("BOTTOMRIGHT", -8, 8)
	T.SkinInset(matsBox)
	self.matsBox = matsBox

	local matsTitle = matsBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	matsTitle:SetPoint("TOPLEFT", 10, -7)
	matsTitle:SetText("|cffc9a36bReagents (Auction House prices)|r")

	self.matBtns = {}
	for i = 1, 8 do
		local mb = CreateFrame("Button", nil, matsBox)
		mb:SetHeight(26)
		local col = (i <= 4) and 0 or 1
		local rIdx = (i - 1) % 4
		mb:SetPoint("TOPLEFT", 8 + col * 10, -(24 + rIdx * 27))
		mb.col = col
		mb.icon = T.CreateItemIcon(mb, 22)
		mb.icon:SetPoint("LEFT", 2, 0)
		mb.txt = mb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		mb.txt:SetPoint("LEFT", mb.icon, "RIGHT", 6, 5)
		mb.txt:SetPoint("RIGHT", -4, 0)
		mb.txt:SetJustifyH("LEFT")
		mb.txt:SetWordWrap(false)
		mb.sub = mb:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		mb.sub:SetPoint("LEFT", mb.icon, "RIGHT", 6, -7)
		mb.sub:SetPoint("RIGHT", -4, 0)
		mb.sub:SetJustifyH("LEFT")
		mb.sub:SetWordWrap(false)
		mb:SetScript("OnEnter", function(self)
			if self.mat then ShowItemTooltip(self, self.mat.id) end
		end)
		mb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		mb:SetScript("OnClick", function(self, button)
			if self.mat then ShiftClickLink(self.mat.id, nil, button, self.mat.name) end
		end)
		if mb.RegisterForClicks then mb:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
		mb:Hide()
		self.matBtns[i] = mb
	end
	matsBox:SetScript("OnSizeChanged", function() CT:LayoutMats() end) -- v1.0.2: LayoutMats also lays out the How to Get Recipe half

	-- 4) Grid
	local gridBox = T.CreateFrame("Frame", nil, f)
	gridBox:SetPoint("TOPLEFT", bar2, "BOTTOMLEFT", 0, -6)
	gridBox:SetPoint("BOTTOMRIGHT", detail, "TOPRIGHT", 0, 8)
	T.SkinInset(gridBox)
	self.gridBox = gridBox

	local hdr = CreateFrame("Frame", nil, gridBox)
	hdr:SetPoint("TOPLEFT", 1, -1)
	hdr:SetPoint("TOPRIGHT", -18, -1)
	hdr:SetHeight(26)
	local hdrBg = hdr:CreateTexture(nil, "BACKGROUND")
	hdrBg:SetAllPoints()
	hdrBg:SetColorTexture(unpack(C.headerBg))
	local hdrLine = hdr:CreateTexture(nil, "BORDER")
	hdrLine:SetHeight(1)
	hdrLine:SetPoint("BOTTOMLEFT", 0, 0)
	hdrLine:SetPoint("BOTTOMRIGHT", 0, 0)
	hdrLine:SetColorTexture(unpack(C.lineMed))
	self.hdr = hdr

	self.colHeaders = {}
	for i, col in ipairs(COLS) do
		local hb = CreateFrame("Button", nil, hdr)
		hb:SetHeight(26)
		hb.col = col
		local fs = hb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", col.key == "recipe" and 26 or 6, 0)
		fs:SetPoint("RIGHT", -6, 0)
		fs:SetJustifyH(col.align)
		fs:SetTextColor(unpack(C.bronze))
		fs:SetText(col.label)
		hb.text = fs
		hb:SetScript("OnEnter", function(self)
			if self.col.sort then self.text:SetTextColor(unpack(C.gold)) end
			ShowHeaderTip(self)
		end)
		hb:SetScript("OnLeave", function(self)
			self.text:SetTextColor(unpack(C.bronze))
			HideHeaderTip()
		end)
		hb:SetScript("OnHide", function(self)
			if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		end)

		if col.sort then
			hb:SetScript("OnClick", function()
				local sk = col.sort
				if NS.db.craftSortKey == sk then
					NS.db.craftSortAsc = not NS.db.craftSortAsc
				else
					NS.db.craftSortKey = sk
					NS.db.craftSortAsc = (sk == "name" or sk == "prof" or sk == "cdDays")
				end
				CT:Refresh()
			end)
		end
		self.colHeaders[i] = hb
	end

	local listArea = CreateFrame("Frame", nil, gridBox)
	listArea:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, 0)
	listArea:SetPoint("BOTTOMRIGHT", gridBox, "BOTTOMRIGHT", -18, 1)
	listArea:EnableMouseWheel(true)
	listArea:EnableMouse(true)
	listArea:SetScript("OnMouseUp", function() CT:ClearSelection() end)
	self.listArea = listArea

	local slider = CreateFrame("Slider", "UmbralMarketCraftsSlider", gridBox, "UIPanelScrollBarTemplate")
	slider:SetPoint("TOPRIGHT", -2, -44)
	slider:SetPoint("BOTTOMRIGHT", -2, 18)
	slider:SetMinMaxValues(0, 0)
	-- pixel-based list: arrow buttons move one row (was 1px, which felt stuck)
	slider:SetValueStep(ARROW_STEP)
	if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(false) end
	slider:SetValue(0)
	slider:SetScript("OnValueChanged", function(_, value)
		local v = floor((value or 0) + 0.5)
		if v ~= CT.scrollOffset then
			CT.scrollOffset = v
			CT:RenderVisibleRows()
		end
	end)
	self.slider = slider
	self.scrollOffset = 0

	listArea:SetScript("OnMouseWheel", OnChildMouseWheel)

	local empty = listArea:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	empty:SetPoint("TOP", 0, -40)
	empty:SetWidth(520)
	empty:SetJustifyH("CENTER")
	empty:SetTextColor(unpack(C.textMuted))
	empty:Hide()
	self.emptyLbl = empty

	self.rows = {}
	self.headers = {}

	f:SetScript("OnSizeChanged", function()
		CT:LayoutColumns()
		CT.profSig = nil -- v1.0.6: re-fit profession buttons to the new width
		CT:Refresh(true)
	end)
	-- v1.0.6: keep cooldown "time left" current while the tab is open (repaint visible rows every 30s)
	local cdElapsed = 0
	f:SetScript("OnUpdate", function(_, elapsed)
		cdElapsed = cdElapsed + (elapsed or 0)
		if cdElapsed < 30 then return end
		cdElapsed = 0
		if (CT.cdCount or 0) > 0 then CT:RenderVisibleRows() end
	end)
	f:Hide()

	NS.RegisterFavoritesListener(function()
		if not CT.frame or not CT.frame:IsShown() then
			CT.favDirty = true
			return
		end
		-- v1.0.4: starring only repaints stars; profession, type, Known/Not Known and search stay as left.
		CT:RenderVisibleRows()
		CT:UpdateDetailStar()
	end)

	return f
end

-- Profession pills: "All" + only professions that actually have recipes in the data.
function CT:BuildProfPills()
	local rows = self:GetAllRows()
	local counts = {}
	for _, r in ipairs(rows) do
		local p = (r.prof and r.prof ~= "") and r.prof or "Other"
		counts[p] = (counts[p] or 0) + 1
	end
	local order = {}
	local seen = {}
	for _, p in ipairs(PROF_ORDER) do
		if counts[p] then order[#order + 1] = p; seen[p] = true end
	end
	local extra = {}
	for p in pairs(counts) do if not seen[p] then extra[#extra + 1] = p end end
	table.sort(extra)
	for _, p in ipairs(extra) do order[#order + 1] = p end

	local barW = self.bar1:GetWidth() or 0
	local sig = table.concat(order, "|") .. "@" .. floor(barW)
	if sig == self.profSig then return end
	self.profSig = sig
	self.profOrder = order

	local function Pill(p, parent, h)
		local b = self.profButtons[p]
		if not b then
			local prof = p
			b = T.CreatePill(parent, prof == "all" and "All Professions" or prof, h, function()
				if NS.db.craftProf == prof and prof ~= "all" then
					NS.db.craftProf = "all"
				else
					NS.db.craftProf = prof
				end
				CT:Refresh()
			end)
			self.profButtons[p] = b
		end
		if b.GetParent and b:GetParent() ~= parent and b.SetParent then b:SetParent(parent) end
		return b
	end

	-- Row 1: All + crafting professions. Row 2: gathering group.
	local craft, gather = { "all" }, {}
	for _, p in ipairs(order) do
		if GATHERING[p] then gather[#gather + 1] = p else craft[#craft + 1] = p end
	end
	-- Lay a list of pills left to right; shrink gaps (then widths) if the row is too narrow.
	local function Lay(list, parent, x0, avail, h)
		local btns, total = {}, 0
		for i, p in ipairs(list) do
			local b = Pill(p, parent, h)
			local w = b._baseW
			if not w then
				-- natural width from the label (GetWidth can read 0 before the pill is anchored)
				w = max(52, ((b.text and b.text:GetStringWidth()) or 40) + 20)
				local gw = b:GetWidth()
				if gw and gw > w then w = gw end
			end
			b._baseW = w
			b:SetWidth(w)
			btns[i] = b
			total = total + w
		end
		local n = #btns
		local gap = 5
		if n > 1 and avail > 0 and total + gap * (n - 1) > avail then
			gap = max(2, floor((avail - total) / (n - 1)))
			if total + gap * (n - 1) > avail then
				local scale = (avail - gap * (n - 1)) / total
				for _, b in ipairs(btns) do b:SetWidth(max(36, floor(b._baseW * scale))) end
			end
		end
		local px = x0
		for _, b in ipairs(btns) do
			b:ClearAllPoints()
			b:SetPoint("LEFT", parent, "LEFT", px, 0)
			px = px + b:GetWidth() + gap
			b:Show()
		end
	end
	Lay(craft, self.bar1, 0, barW, 24)
	if self.gatherBar then
		local lx = (self.gatherLbl and (self.gatherLbl:GetStringWidth() or 60) or 60) + 12
		local searchW = (self.searchBox and self.searchBox:GetWidth()) or 180
		-- v1.0.7: the Toons dropdown sits between the gathering pills and the search box
		local toonW = 0
		if not self.toonBtn and self.CreateToonButton then self:CreateToonButton() end
		if self.toonBtn then
			self:UpdateToonButton()
			toonW = (self.toonBtn:GetWidth() or 110) + 9 + 10
		end
		local gAvail = (self.gatherBar:GetWidth() or barW) - lx - searchW - 10 - toonW
		if #gather > 0 then
			self.gatherLbl:Show()
			Lay(gather, self.gatherBar, lx, gAvail, 22)
		else
			self.gatherLbl:Hide()
		end
	end
	for p, b in pairs(self.profButtons) do
		local keep = (p == "all")
		for _, q in ipairs(order) do if q == p then keep = true end end
		if not keep then b:Hide() end
	end
	if NS.db.craftProf ~= "all" and not counts[NS.db.craftProf] then NS.db.craftProf = "all" end
end

function CT:LayoutColumns()
	local totalW = self.hdr:GetWidth()
	if not totalW or totalW < 300 then return end
	local fixed = 0
	for i = 2, #COLS do fixed = fixed + COLS[i].w end
	-- Narrow windows: shrink the fixed columns proportionally (never below 82%) so the recipe column keeps room.
	local scale = 1
	local RECIPE_MIN = 170
	if totalW - fixed < RECIPE_MIN then
		scale = max(0.82, (totalW - RECIPE_MIN) / fixed)
	end
	local widths = { max(120, totalW - fixed * scale) }
	for i = 2, #COLS do widths[i] = floor(COLS[i].w * scale + 0.5) end
	local x = 0
	self.colX = {}
	for i, hb in ipairs(self.colHeaders) do
		hb:ClearAllPoints()
		hb:SetPoint("TOPLEFT", x, 0)
		hb:SetWidth(widths[i])
		self.colX[i] = { x = x, w = widths[i] }
		x = x + widths[i]
	end
	self.colWidths = widths
end

local function SortRows(list, sk, asc)
	table.sort(list, function(a, b)
		local va, vb
		if sk == "name" then
			va, vb = a.nameLower or "", b.nameLower or ""
		elseif sk == "prof" then
			va, vb = a.prof or "", b.prof or ""
		else
			va = a[sk]
			vb = b[sk]
			va = va or (asc and 1e15 or -1e15)
			vb = vb or (asc and 1e15 or -1e15)
		end
		if va == vb then
			if (a.profit or 0) ~= (b.profit or 0) then return (a.profit or 0) > (b.profit or 0) end
			return (a.recipeId or 0) < (b.recipeId or 0)
		end
		if asc then return va < vb else return va > vb end
	end)
end

-- Two columns of up to 4 reagents each, sized to the reagents box.
-- keepScroll = true: keep the current scroll position (data refresh, known-recipe rescan).
function CT:Refresh(keepScroll)
	if not self.frame then return end
	self:LayoutMats()
	local E = NS.Engine
	if not E.ready then return end
	-- v1.0.3: pick up learned recipes whenever the tab refreshes (cheap; only re-renders on change)
	if NS.ScanAllKnown and not self.knownScanning then
		self.knownScanning = true
		pcall(NS.ScanAllKnown)
		self.knownScanning = false
	end
	self:BuildProfPills()
	self:LayoutColumns()

	local prof = NS.db.craftProf or "all"
	local kind = NS.db.craftKind or "all"
	for p, b in pairs(self.profButtons) do b:SetActive(p == prof) end
	for k, b in pairs(self.kindButtons) do b:SetActive(k == kind) end

	for _, hb in ipairs(self.colHeaders) do
		local col = hb.col
		local lbl = col.label
		if col.sort and NS.db.craftSortKey == col.sort then
			lbl = lbl .. (NS.db.craftSortAsc and " ^" or " v")
		end
		hb.text:SetText(lbl)
	end

	local q = self.searchText or ""
	local cds, crafts = {}, {}
	local all = self:GetAllRows()
	local knownSel = self:GetKnownMode()
	local showKnown, showNotKnown = knownSel ~= "not_known", knownSel ~= "known"
	local knownMode = knownSel ~= nil
	for _, r in ipairs(all) do
		local rp = (r.prof and r.prof ~= "") and r.prof or "Other"
		local okProf = (prof == "all") or (rp == prof)
		local okQ = (q == "") or (r.nameLower and r.nameLower:find(q, 1, true) ~= nil)
			or (r.prodName and r.prodName:lower():find(q, 1, true) ~= nil)
		local okKnown = true
		if knownMode then
			-- only Known: learned recipes; only Not Known: recipes not learned in a scanned profession
			local k = NS.IsCraftKnown and NS.IsCraftKnown(r)
			if showKnown then okKnown = (k == true) else okKnown = (k == false) end
		end
		if okProf and okQ and okKnown then
			if r.isCD then
				if kind ~= "crafts" then cds[#cds + 1] = r end
			else
				if kind ~= "cooldowns" then crafts[#crafts + 1] = r end
			end
		end
	end
	local sk = NS.db.craftSortKey or "profit"
	local asc = NS.db.craftSortAsc and true or false
	SortRows(cds, sk, asc)
	SortRows(crafts, sk, asc)

	local groupByProf = (prof == "all")
	local display = {}
	local function pushSection(title, list, accent)
		if #list == 0 then return end
		display[#display + 1] = { header = true, text = title, count = #list, accent = accent, section = true }
		local lastProf = nil
		for _, r in ipairs(list) do
			local rp = (r.prof and r.prof ~= "") and r.prof or "Other"
			if groupByProf and rp ~= lastProf then
				local n = 0
				for _, o in ipairs(list) do
					local op = (o.prof and o.prof ~= "") and o.prof or "Other"
					if op == rp then n = n + 1 end
				end
				display[#display + 1] = { header = true, text = rp, count = n, prof = rp }
				lastProf = rp
			end
			display[#display + 1] = { row = r }
		end
	end
	-- Profession grouping keeps each profession's recipes together: order groups by profession order,
	-- and sort inside each group by the chosen column.
	if groupByProf then
		local function regroup(list)
			local out = {}
			for _, p in ipairs(self.profOrder or {}) do
				local sub = {}
				for _, r in ipairs(list) do
					local rp = (r.prof and r.prof ~= "") and r.prof or "Other"
					if rp == p then sub[#sub + 1] = r end
				end
				SortRows(sub, sk, asc)
				for _, r in ipairs(sub) do out[#out + 1] = r end
			end
			return out
		end
		cds = regroup(cds)
		crafts = regroup(crafts)
	end
	pushSection("COOLDOWNS", cds, C.gold)
	pushSection("CRAFTS (repeatable)", crafts, C.bronze)

	self.display = display
	self.cdCount, self.craftCount = #cds, #crafts
	self.countLbl:SetText(string.format("%d recipes", #cds + #crafts))
	self:UpdateKnownButtons()

	if #cds + #crafts == 0 then
		if knownMode and showKnown and prof ~= "all" and NS.ProfHasKnownRecipes and not NS.ProfHasKnownRecipes(prof)
			and not (NS.PlayerHasProfession and NS.PlayerHasProfession(prof) == false) then
			-- v1.0.4: this profession has not been scanned on this character yet
			self.emptyLbl:SetText("Open your " .. prof .. " window once so UmbralMarket can scan your known recipes.")
		elseif knownMode and showKnown and prof == "all" and NS.ProfHasKnownRecipes and (function()
				for _, p in ipairs(self.profOrder or {}) do
					if not NS.ProfHasKnownRecipes(p) and not (NS.PlayerHasProfession and NS.PlayerHasProfession(p) == false) then return true end
				end
				return false
			end)() and not (function()
				for _, p in ipairs(self.profOrder or {}) do if NS.ProfHasKnownRecipes(p) then return true end end
				return false
			end)() then
			self.emptyLbl:SetText("Open a profession window once so UmbralMarket can scan your known recipes.")
		elseif knownMode and NS.HasAnyScannedProf and not NS.HasAnyScannedProf() then
			self.emptyLbl:SetText("Open a profession window once to detect Known recipes.")
		elseif knownMode then
			self.emptyLbl:SetText(showKnown and "No known recipes match the current filters." or "No not-known recipes match the current filters.")
		else
			self.emptyLbl:SetText("No recipes match the current profession, type, or search.")
		end
		self.emptyLbl:Show()
	else
		self.emptyLbl:Hide()
	end

	-- Summary: best cooldown by profit per cooldown day, best craft by profit (with sold/day)
	local bestCD, bestCraft
	for _, r in ipairs(cds) do
		if not bestCD or (r.profitPerDay or -1e15) > (bestCD.profitPerDay or -1e15) then bestCD = r end
	end
	for _, r in ipairs(crafts) do
		if not bestCraft or (r.profit or -1e15) > (bestCraft.profit or -1e15) then bestCraft = r end
	end
	local parts = {}
	if bestCD then
		parts[#parts + 1] = "|cffc9a36bBest cooldown/day:|r " .. NS.QualityName(bestCD.name, bestCD.q) .. " "
			.. ProfitColor(bestCD.profit) .. " |cff978a73(" .. CDLong(bestCD.cdDays) .. ", " .. NS.FormatMoney(bestCD.profitPerDay, true) .. "/day, "
			.. string.format("%.1f", bestCD.spd or 0) .. " sold/day)|r"
	end
	if bestCraft then
		parts[#parts + 1] = "|cffc9a36bBest craft:|r " .. NS.QualityName(bestCraft.name, bestCraft.q) .. " "
			.. ProfitColor(bestCraft.profit) .. " |cff978a73(" .. string.format("%.1f", bestCraft.spd or 0) .. " sold/day)|r"
	end
	self.summary:SetText(table.concat(parts, "    "))

	-- keep selection valid; default to the first recipe
	if self.selected then
		local found = false
		for _, d in ipairs(display) do if d.row == self.selected then found = true end end
		if not found then self.selected = nil end
	end
	if not self.selected and not self.userCleared then
		for _, d in ipairs(display) do
			if d.row then self.selected = d.row; break end
		end
	end

	if keepScroll then
		-- keep position; RenderVisibleRows clamps it to the new scroll range
		local off = self.scrollOffset or 0
		self:RenderVisibleRows()
		off = min(off, select(2, self.slider:GetMinMaxValues()) or off)
		self.scrollOffset = off
		self.slider:SetValue(off)
	else
		self.scrollOffset = 0
		self.slider:SetValue(0)
	end
	self:RenderVisibleRows()
	self:UpdateDetail()
end

local function EntryHeight(d)
	return d.header and HDR_H or ROW_H
end

function CT:AcquireRow(i)
	local row = self.rows[i]
	if row then return row end
	row = CreateFrame("Button", nil, self.listArea)
	row:SetHeight(ROW_H)
	row:SetPoint("LEFT", 0, 0)
	row:SetPoint("RIGHT", 0, 0)
	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	row.bg = bg
	local hline = row:CreateTexture(nil, "BORDER")
	hline:SetHeight(1)
	hline:SetPoint("BOTTOMLEFT", 0, 0)
	hline:SetPoint("BOTTOMRIGHT", 0, 0)
	hline:SetColorTexture(unpack(C.gridLine))

	row.star = NS.OverviewTab.CreateStarButton(row, 16, function()
		return row.data and row.data.id or nil
	end)
	row.star.row = row
	row.star:SetPoint("LEFT", 5, 0)
	row.star:SetFrameLevel(row:GetFrameLevel() + 3)
	row.star.onLeaveRestore = function(self)
		local r = self.row
		if r and r:IsShown() and r:IsMouseOver() and r.data then
			local enter = r:GetScript("OnEnter")
			if enter then enter(r) end
		end
	end

	row.icon = T.CreateItemIcon(row, 22)
	row.icon:SetPoint("LEFT", 26, 0)
	if row.icon.EnableMouse then row.icon:EnableMouse(true) end
	row.icon:SetScript("OnEnter", function(self)
		if row.data then ShowItemTooltip(self, row.data.id) end
	end)
	row.icon:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
		if row:IsShown() and row:IsMouseOver() and row.data then
			local enter = row:GetScript("OnEnter")
			if enter then enter(row) end
		end
	end)
	row.icon:SetScript("OnMouseUp", function(_, button)
		if row.data then ShiftClickLink(row.data.id, nil, button, row.data.prodName or row.data.name) end
	end)

	row.nameTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.nameTxt:SetPoint("LEFT", row.icon, "RIGHT", 7, 0)
	row.nameTxt:SetJustifyH("LEFT")
	row.nameTxt:SetWordWrap(false)

	local function FS(justify)
		local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetJustifyH(justify)
		fs:SetWordWrap(false)
		return fs
	end
	row.profTxt = FS("LEFT")
	row.cdTxt = FS("CENTER")
	row.matsTxt = FS("RIGHT")
	row.sellTxt = FS("RIGHT")
	row.profitTxt = FS("RIGHT")
	row.marginTxt = FS("RIGHT")
	row.ppdTxt = FS("RIGHT")
	row.spdTxt = FS("RIGHT")

	row:SetScript("OnEnter", function(self)
		self.hovered = true
		self.bg:SetColorTexture(unpack(C.rowHover))
		local d = self.data
		if not d or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(NS.QualityName(d.name, d.q))
		GameTooltip:AddDoubleLine("Profession:", d.prof or "", 0.8, 0.75, 0.65, 1, 1, 1)
		GameTooltip:AddDoubleLine("Type:", CDLong(d.cdDays), 0.8, 0.75, 0.65, 1, 1, 1)
		if d.isCD and d.cdDays and d.cdDays > 0 then
			local live = CooldownRemaining(d)
			local rem = live
			if NS.GetCraftCooldownRemaining then rem = NS.GetCraftCooldownRemaining(d, live) end
			if rem ~= nil then
				if rem <= 0 then
					GameTooltip:AddDoubleLine("Cooldown:", "Ready", 0.8, 0.75, 0.65, 0.56, 0.83, 0.58)
				else
					GameTooltip:AddDoubleLine("Cooldown:", FormatLeft(rem), 0.8, 0.75, 0.65, 1, 1, 1)
				end
			end
			-- v1.0.7: per-character cooldown status when several selected characters know it
			if NS.GetCraftCooldownStatus then
				local st = NS.GetCraftCooldownStatus(d, live)
				if #st > 1 then
					for _, s in ipairs(st) do
						local txt = "|cff6e6354--|r"
						if s.rem ~= nil then txt = (s.rem <= 0) and "|cff8fd494Ready|r" or ("|cffcdbfa7" .. FormatLeft(s.rem) .. "|r") end
						GameTooltip:AddDoubleLine("  " .. CT.ClassColored(s.displayName, s.class), txt, 1, 1, 1, 1, 1, 1)
					end
				end
			end
		end
		local ks = NS.IsCraftKnown and NS.IsCraftKnown(d)
		local multi = NS.GetKnownCharacters and #NS.GetKnownCharacters() > 1
		if ks == true then
			GameTooltip:AddDoubleLine("Known:", multi and "Yes" or "Yes (learned by this character)", 0.8, 0.75, 0.65, 0.31, 0.82, 0.545)
			if NS.GetCraftKnownBy then
				local by = NS.GetCraftKnownBy(d, true)
				if #by > 0 and (multi or not by[1].isCurrent) then
					local names = {}
					for _, c in ipairs(by) do names[#names + 1] = CT.ClassColored(c.displayName, c.class) end
					GameTooltip:AddDoubleLine("Known by:", table.concat(names, "|cff978a73, |r"), 0.8, 0.75, 0.65, 1, 1, 1)
				end
			end
		elseif ks == false then
			GameTooltip:AddDoubleLine("Known:", multi and "No (not learned by the selected toons)" or "No (not learned by this character)", 0.8, 0.75, 0.65, 0.6, 0.55, 0.45)
		else
			GameTooltip:AddDoubleLine("Known:", "Unknown - open " .. ((d.prof and d.prof ~= "") and d.prof or "the profession") .. " once", 0.8, 0.75, 0.65, 0.6, 0.55, 0.45)
		end
		if d.prodName and d.prodName ~= d.name then
			GameTooltip:AddDoubleLine("Makes:", (d.craftQty or 1) .. "x " .. d.prodName, 0.8, 0.75, 0.65, 1, 1, 1)
		elseif (d.craftQty or 1) > 1 then
			GameTooltip:AddDoubleLine("Makes:", (d.craftQty or 1) .. "x", 0.8, 0.75, 0.65, 1, 1, 1)
		end
		GameTooltip:AddLine(" ")
		for _, m in ipairs(d.matsDetail or {}) do
			GameTooltip:AddDoubleLine(m.qty .. "x " .. m.name, NS.FormatMoney(m.total, true), 0.8, 0.75, 0.65, 1, 1, 1)
		end
		GameTooltip:AddDoubleLine("Mats (AH):", NS.FormatMoney(d.matsCost, true), 0.8, 0.75, 0.65, 1, 1, 1)
		GameTooltip:AddDoubleLine("Sell (after 5% cut):", NS.FormatMoney(floor((d.sellTotal or 0) * 0.95 + 0.5), true), 0.8, 0.75, 0.65, 1, 1, 1)
		GameTooltip:AddDoubleLine("Profit:", NS.FormatMoney(d.profit), 0.95, 0.79, 0.37, 1, 1, 1)
		if d.isCD and d.cdDays and d.cdDays > 0 then
			GameTooltip:AddDoubleLine("Profit / Day:", NS.FormatMoney(d.profitPerDay, true), 0.8, 0.75, 0.65, 1, 1, 1)
		end
		GameTooltip:AddDoubleLine("Sold / Day:", string.format("%.1f (%.0f%% sell)", d.spd or 0, (d.sr or 0) * 100), 0.8, 0.75, 0.65, 1, 1, 1)
		GameTooltip:AddLine("|cff978a73Click to inspect below (click again to deselect). Hover the icon for the item tooltip; Shift-click the icon to link.|r", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self)
		self.hovered = false
		if GameTooltip then GameTooltip:Hide() end
		CT:ApplyRowBg(self)
	end)
	row:SetScript("OnClick", function(self, button)
		if not self.data then return end
		if NS.HandleShiftClick(self.data.id, self.data.prodName or self.data.name, button) then return end
		if CT.selected == self.data then
			CT:ClearSelection()
		else
			CT.selected = self.data
			CT.userCleared = false
			CT:RenderVisibleRows()
			CT:UpdateDetail()
		end
	end)
	ForwardWheel(row)
	ForwardWheel(row.star)
	ForwardWheel(row.icon)
	row:Hide()
	self.rows[i] = row
	return row
end

function CT:AcquireHeader(i)
	local h = self.headers[i]
	if h then return h end
	h = CreateFrame("Frame", nil, self.listArea)
	h:SetHeight(HDR_H)
	h:SetPoint("LEFT", 0, 0)
	h:SetPoint("RIGHT", 0, 0)
	local bg = h:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	h.bg = bg
	local bar = h:CreateTexture(nil, "ARTWORK")
	bar:SetWidth(3)
	bar:SetPoint("TOPLEFT", 0, -3)
	bar:SetPoint("BOTTOMLEFT", 0, 3)
	h.bar = bar
	h.text = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	h.text:SetJustifyH("LEFT")
	local line = h:CreateTexture(nil, "BORDER")
	line:SetHeight(1)
	line:SetPoint("BOTTOMLEFT", 0, 0)
	line:SetPoint("BOTTOMRIGHT", 0, 0)
	line:SetColorTexture(unpack(C.lineMed))
	h:Hide()
	self.headers[i] = h
	return h
end

function CT:ApplyRowBg(row)
	if row.data and self.selected == row.data then
		row.bg:SetColorTexture(unpack(C.rowSelect))
	elseif (row.stripe or 0) % 2 == 0 then
		row.bg:SetColorTexture(unpack(C.rowAlt))
	else
		row.bg:SetColorTexture(0, 0, 0, 0)
	end
end

function CT:PlaceCells(row)
	local cx = self.colX
	if not cx then return end
	local map = { nil, row.profTxt, row.cdTxt, row.matsTxt, row.sellTxt, row.profitTxt, row.marginTxt, row.ppdTxt, row.spdTxt }
	for i = 2, #COLS do
		local fs = map[i]
		fs:ClearAllPoints()
		local c = cx[i]
		if COLS[i].align == "RIGHT" then
			fs:SetPoint("RIGHT", row, "LEFT", c.x + c.w - 6, 0)
		elseif COLS[i].align == "CENTER" then
			fs:SetPoint("CENTER", row, "LEFT", c.x + c.w / 2, 0)
		else
			fs:SetPoint("LEFT", row, "LEFT", c.x + 6, 0)
		end
		fs:SetWidth(c.w - 12)
	end
	row.nameTxt:SetWidth(max(40, cx[1].w - 26 - 22 - 7 - 6))
end

function CT:RenderVisibleRows()
	if not self.frame or not self.colX then return end
	local listH = self.listArea:GetHeight() or 300
	local disp = self.display or {}

	-- total content height -> scroll range in pixels
	local totalH = 0
	for _, d in ipairs(disp) do totalH = totalH + EntryHeight(d) end
	local maxOff = max(0, totalH - listH)
	self.slider:SetMinMaxValues(0, maxOff)
	if (self.scrollOffset or 0) > maxOff then self.scrollOffset = maxOff end
	local off = self.scrollOffset or 0

	-- find first visible entry
	local y = 0
	local idx = 1
	while idx <= #disp and y + EntryHeight(disp[idx]) <= off do
		y = y + EntryHeight(disp[idx])
		idx = idx + 1
	end
	local cursor = y - off -- top of first visible entry relative to list top (<= 0)

	local ri, hi = 0, 0
	local stripe = idx
	while idx <= #disp and cursor < listH do
		local d = disp[idx]
		local h = EntryHeight(d)
		if d.header then
			hi = hi + 1
			local hf = self:AcquireHeader(hi)
			hf:ClearAllPoints()
			hf:SetPoint("TOPLEFT", 0, -cursor)
			hf:SetPoint("TOPRIGHT", 0, -cursor)
			if d.section then
				hf.bg:SetColorTexture(0.137, 0.110, 0.086, 0.95)
				hf.bar:SetColorTexture(d.accent[1], d.accent[2], d.accent[3], 0.9)
				hf.text:ClearAllPoints()
				hf.text:SetPoint("LEFT", 12, 0)
				hf.text:SetText("|cfff3c95f" .. d.text .. "|r  |cff978a73(" .. d.count .. ")|r")
			else
				hf.bg:SetColorTexture(0.078, 0.063, 0.051, 0.9)
				hf.bar:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.45)
				hf.text:ClearAllPoints()
				hf.text:SetPoint("LEFT", 26, 0)
				hf.text:SetText("|cffc9a36b" .. d.text .. "|r  |cff6e6354(" .. d.count .. ")|r")
			end
			hf:Show()
		else
			ri = ri + 1
			local row = self:AcquireRow(ri)
			local r = d.row
			row.data = r
			row.stripe = stripe
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -cursor)
			row:SetPoint("TOPRIGHT", 0, -cursor)
			self:PlaceCells(row)
			self:ApplyRowBg(row)
			row.star:Update()
			row.icon:SetItem(r.icon, r.q)
			local kstat = NS.IsCraftKnown and NS.IsCraftKnown(r)
			local kmark = ""
			if kstat == true then kmark = " |cff4fd18b*|r"
			elseif kstat == false then kmark = " |cff6e6354[?]|r" end
			row:SetAlpha(kstat == false and 0.72 or 1)
			local qtyTag = (r.craftQty or 1) > 1 and (" |cff978a73x" .. r.craftQty .. "|r") or ""
			local altTag = (kstat == true and CT.AltOnlyTag) and CT:AltOnlyTag(r) or ""
			row.nameTxt:SetText(NS.QualityName(r.name, r.q) .. qtyTag .. altTag .. kmark)
			row.profTxt:SetText("|cffcdbfa7" .. ((r.prof and r.prof ~= "") and r.prof or "Other") .. "|r")
			row.cdTxt:SetText(CDCellText(r))
			row.matsTxt:SetText(NS.FormatMoney(r.matsCost, true))
			row.sellTxt:SetText(NS.FormatMoney(r.sellTotal, true))
			row.profitTxt:SetText(ProfitColor(r.profit))
			row.marginTxt:SetText(MarginText(r.margin))
			if r.isCD and r.cdDays and r.cdDays > 0 then
				row.ppdTxt:SetText(ProfitColor(r.profitPerDay) .. "|cff978a73/d|r")
			else
				row.ppdTxt:SetText("|cff6e6354--|r")
			end
			row.spdTxt:SetText((r.spd or 0) >= 100 and NS.FormatInt(r.spd) or string.format("%.1f", r.spd or 0))
			row:Show()
			stripe = stripe + 1
		end
		cursor = cursor + h
		idx = idx + 1
	end
	for i = ri + 1, #self.rows do self.rows[i].data = nil; self.rows[i]:Hide() end
	for i = hi + 1, #self.headers do self.headers[i]:Hide() end
end

function CT:ClearSelection()
	if not self.selected and self.userCleared then return end
	self.selected = nil
	self.userCleared = true
	self:RenderVisibleRows()
	self:UpdateDetail()
end

-- Scrolls the recipe list so the given recipe row is visible (a little below the top).
function CT:ScrollToRecipe(recipe)
	if not recipe or not self.slider then return false end
	local y, target = 0, nil
	for _, d in ipairs(self.display or {}) do
		if d.row and (d.row == recipe or (d.row.id == recipe.id and d.row.name == recipe.name)) then
			target = y
			self.selected = d.row
			break
		end
		y = y + EntryHeight(d)
	end
	if not target then return false end
	self:RenderVisibleRows() -- computes the scroll range for the current list
	local listH = self.listArea:GetHeight() or 300
	local totalH = 0
	for _, d in ipairs(self.display or {}) do totalH = totalH + EntryHeight(d) end
	local hi = max(0, totalH - listH)
	local off = max(0, min(hi, target - HDR_H * 2))
	self.scrollOffset = off
	self.slider:SetValue(off)
	self:RenderVisibleRows()
	self:UpdateDetail()
	return true
end

-- Open the tab focused on a recipe (used by the Overview "Best Cooldown" tile).
-- jump = true (tile click): All professions + All types, search cleared, list scrolled to the recipe.
function CT:OpenRecipe(recipe, jump)
	if recipe then
		NS.db.craftProf = "all"
		NS.db.craftKind = "all"
		if jump then
			self.searchText = ""
			if self.searchBox and (self.searchBox:GetText() or "") ~= "" then self.searchBox:SetText("") end
			self.searchText = ""
		end
		self.selected = recipe
		self.userCleared = false
		self.pendingSelect = recipe
	end
	if NS.UI then NS.UI:ShowTab("crafts") end
	if recipe and jump and self.frame then
		self:ScrollToRecipe(recipe)
	end
end

function CT:UpdateDetailStar()
	local star = self.detStar
	if not star then return end
	star:Update()
	if self.selected then
		local tw = self.detTitle:GetStringWidth() or 0
		tw = min(tw, (self.detTitle:GetWidth() or 380) - 2)
		star:ClearAllPoints()
		star:SetPoint("LEFT", self.detTitle, "LEFT", tw + 8, 0)
		if self.detTitleBtn then self.detTitleBtn:SetWidth(math.max(10, tw)) end
	end
end

function CT:UpdateDetail()
	local it = self.selected
	self:UpdateDetailStar()
	for _, mb in ipairs(self.matBtns) do mb.mat = nil; mb:Hide() end
	if not it then
		self.matsShown = 0
		self:LayoutMats()
		self:UpdateSourcePanel()
		self.detIcon:SetItem(nil, 1)
		self.detTitle:SetText("|cff978a73Select a recipe to see its reagents, profit and sell rate|r")
		self.detSub:SetText("")
		self.detStats1:SetText("")
		self.detStats2:SetText("")
		self.detStats3:SetText("")
		self.detStats4:SetText("")
		return
	end
	self.detIcon:SetItem(it.icon, it.q)
	self.detTitle:SetText(NS.QualityName(it.name, it.q))
	self:UpdateDetailStar()
	local prodLine = ""
	if it.prodName and it.prodName ~= it.name then
		prodLine = "  |  Makes " .. (it.craftQty or 1) .. "x " .. it.prodName
	elseif (it.craftQty or 1) > 1 then
		prodLine = "  |  Makes " .. it.craftQty
	end
	self.detSub:SetText((it.prof or "") .. "  |  " .. CDLong(it.cdDays) .. prodLine)
	self.detStats1:SetText("|cff978a73Mats (AH):|r " .. NS.FormatMoney(it.matsCost)
		.. "    |cff978a73Sell:|r " .. NS.FormatMoney(it.sellTotal)
		.. "    |cff978a73After 5% cut:|r " .. NS.FormatMoney(floor((it.sellTotal or 0) * 0.95 + 0.5), true))
	self.detStats2:SetText("|cff978a73Profit:|r " .. NS.FormatMoney(it.profit)
		.. "    |cff978a73Margin:|r " .. MarginText(it.margin)
		.. ((it.isCD and it.cdDays and it.cdDays > 0) and ("    |cff978a73Profit/Day:|r " .. ProfitColor(it.profitPerDay)) or ""))
	self.detStats3:SetText(string.format("|cff978a73Sold/Day:|r %.1f (%d%% sell)    |cff978a73Listed:|r %s",
		it.spd or 0, floor((it.sr or 0) * 100 + 0.5), NS.FormatInt(it.qty or 0)))
	self.detStats4:SetText("Profit = sell price x 0.95 - AH cost of reagents")

	local mats = it.matsDetail or {}
	self.matsShown = min(#mats, #self.matBtns)
	self:LayoutMats()
	for i = 1, min(#mats, #self.matBtns) do
		local mb = self.matBtns[i]
		local m = mats[i]
		mb.mat = m
		local base = NS.Engine.byId and NS.Engine.byId[m.id]
		mb.icon:SetItem(base and base.icon or nil, m.q)
		mb.txt:SetText(NS.QualityName(m.qty .. "x " .. m.name, m.q))
		mb.sub:SetText(NS.FormatMoney(m.unit, true) .. " |cff6e6354ea|r  =  " .. NS.FormatMoney(m.total, true))
		mb:Show()
	end
	self:UpdateSourcePanel()
end

-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- v1.0.3: exclusive Known | Not Known segmented control.
-- craftsKnownMode: nil/false = all recipes, "known" = learned only, "not_known" = not learned only.
-- ---------------------------------------------------------------------------
function CT:GetKnownMode()
	local db = NS.db or {}
	if db.craftsKnownMode == nil and (db.craftsShowKnown ~= nil or db.craftsShowNotKnown ~= nil) then
		-- migrate v1.0.2 independent toggles: exactly one on -> that mode
		local a = db.craftsShowKnown ~= false
		local b = db.craftsShowNotKnown ~= false
		if a and not b then db.craftsKnownMode = "known"
		elseif b and not a then db.craftsKnownMode = "not_known"
		else db.craftsKnownMode = false end
	end
	local m = db.craftsKnownMode
	if m == "known" or m == "not_known" then return m end
	return nil
end

function CT:SetKnownMode(mode)
	local db = NS.db
	if not db then return end
	local cur = self:GetKnownMode()
	if cur == mode then
		db.craftsKnownMode = false -- click the active one again = all
	else
		db.craftsKnownMode = mode
	end
	self:Refresh()
end

function CT:ToggleKnownFilter(which)
	self:SetKnownMode(which == "known" and "known" or "not_known")
end

function CT:UpdateKnownButtons()
	local m = self:GetKnownMode()
	local rows = self:GetAllRows() or {}
	local nk, nn = 0, 0
	-- v1.0.6: counts follow the selected profession, type filter (All / Cooldowns / Crafts) and search
	local prof = NS.db.craftProf or "all"
	local kind = NS.db.craftKind or "all"
	local q = self.searchText or ""
	for _, r in ipairs(rows) do
		local rp = (r.prof and r.prof ~= "") and r.prof or "Other"
		local okProf = (prof == "all") or (rp == prof)
		local okKind = (kind == "all") or (kind == "cooldowns" and r.isCD) or (kind == "crafts" and not r.isCD)
		local okQ = (q == "") or (r.nameLower and r.nameLower:find(q, 1, true) ~= nil)
			or (r.prodName and r.prodName:lower():find(q, 1, true) ~= nil)
		if okProf and okKind and okQ then
			local k = NS.IsCraftKnown and NS.IsCraftKnown(r)
			if k == true then nk = nk + 1 elseif k == false then nn = nn + 1 end
		end
	end
	if self.knownBtn then
		self.knownBtn.text:SetText("Known (" .. nk .. ")")
		self.knownBtn:SetWidth(math.max(52, (self.knownBtn.text:GetStringWidth() or 40) + 20))
		self.knownBtn:SetActive(m == "known")
	end
	if self.notKnownBtn then
		self.notKnownBtn.text:SetText("Not Known (" .. nn .. ")")
		self.notKnownBtn:SetWidth(math.max(52, (self.notKnownBtn.text:GetStringWidth() or 40) + 20))
		self.notKnownBtn:SetActive(m == "not_known")
	end
	if self.countLbl then
		local base = self.countLbl:GetText() or ""
		self.countLbl:SetText((base:gsub("  |cff6e6354.*$", "")))
	end
end


-- ---------------------------------------------------------------------------
-- v1.0.2: "How to Get Recipe" (right half of the bottom reagents box).
-- Sources verified against WoW Classic 1.12 data (Wowhead Classic / wow-guides Classic Era pages).
-- Keyed by recipe spell id (row.recipeId). WoW Forever custom recipes are marked forever = true and
-- never get an invented NPC/boss source.
-- ---------------------------------------------------------------------------
local RECIPE_SOURCES = {
	-- Alchemy transmutes
	[9943]  = { skill = 275, src = "Reputation: Argent Dawn (Honored) - Argent Dawn quartermasters" },
	[9840]  = { skill = 275, src = "Vendor: Alchemist Pestlezugg (Gadgetzan, Tanaris)" },
	[9945]  = { skill = 275, src = "World drop (e.g. Nefarian, Twilight Emissary, Nightmare Whelp)" },
	[9944]  = { skill = 275, src = "Reputation: Timbermaw Hold (Friendly) - Meilosh (Felwood)" },
	[13146] = { skill = 300, src = "Reputation: Thorium Brotherhood (Friendly) - Lokhtos Darkbargainer (Blackrock Depths)" },
	[9946]  = { skill = 275, src = "Vendor: Plugger Spazzring (Blackrock Depths, Grim Guzzler)" },
	[6020]  = { skill = 225, src = "Vendor: Alchemist Pestlezugg (Gadgetzan, Tanaris)" },
	[9950]  = { skill = 275, src = "World drop (e.g. Nefarian, Blackrock Warlock, Nightmare Scalebane)" },
	[6021]  = { skill = 225, src = "Vendor: Alchemist Pestlezugg (Gadgetzan, Tanaris)" },
	[9947]  = { skill = 275, src = "World drop (e.g. Nefarian, Nightmare Whelp, Silicate Feeder)" },
	[9948]  = { skill = 275, src = "Vendor: Magnus Frostwake (outside Scholomance)" },
	[9949]  = { skill = 275, src = "World drop (e.g. Nefarian, Azuregos, Twilight Emissary)" },
	-- Tailoring
	[10487] = { skill = 250, src = "Vendor: Qia (Everlook, Winterspring)" },
	[10428] = { skill = 290, src = "Trainer: Tailoring trainer" },
	[13814] = { skill = 275, src = "Vendor: Mishta (Cenarion Hold, Silithus) - Cenarion Circle" },
	[2398]  = { skill = 200, src = "Trainer: Tailoring trainer" },
	[6585]  = { skill = 215, src = "Trainer: Tailoring trainer" },
	[10420] = { skill = 280, src = "Trainer: Tailoring trainer" },
	[6601]  = { skill = 225, src = "Trainer: Tailoring trainer" },
	-- Leatherworking
	[12352] = { skill = 300, src = "Trainer: Leatherworking trainer" },
	[10769] = { skill = 270, src = "Vendor: Gigget Zipcoil (Everlook, Winterspring)" },
	[10786] = { skill = 285, src = "Trainer: Leatherworking trainer" },
	[10775] = { skill = 275, src = "World drop: Pattern: Warbear Harness" },
	[10798] = { skill = 300, src = "World drop: Pattern: Devilsaur Leggings (Un'Goro Crater)" },
	[5683]  = { skill = 225, src = "Trainer: Leatherworking trainer (Dragonscale)" },
	[10773] = { skill = 275, src = "Vendor: Qia (Everlook, Winterspring)" },
	[10789] = { skill = 290, src = "Vendor: Nergal (Un'Goro Crater)" },
	[10756] = { skill = 250, src = "Trainer: Leatherworking trainer" },
	-- Blacksmithing
	[11480] = { skill = 275, src = "Trainer: Blacksmithing trainer" },
	[9176]  = { skill = 295, src = "Quest reward: Imperial Plate Boots (Blacksmithing quest)" },
	[9168]  = { skill = 275, src = "World drop: Plans: Thorium Shield Spike" },
	[5334]  = { skill = 240, src = "Trainer: Blacksmithing trainer" },
	[5348]  = { skill = 245, src = "Trainer: Blacksmithing trainer" },
	[5344]  = { skill = 225, src = "World drop: Plans: Wicked Mithril Blade" },
	[12302] = { skill = 300, src = "World drop: Plans: Elemental Sharpening Stone (Molten Core)" },
	-- Engineering
	[12432] = { skill = 265, src = "Drop: Weapon Technician (Blackrock Depths)" },
	[4927]  = { skill = 225, src = "Trainer: Goblin Engineering trainers (specialization)" },
	[12425] = { skill = 260, src = "Trainer: Engineering trainer" },
	[11237] = { skill = 285, src = "Vendor: Engineering recipe vendor (Schematic: Delicate Arcanite Converter)" },
	[11235] = { skill = 275, src = "Vendor: Xizzer Fizzbolt (Everlook, Winterspring)" },
	[12296] = { skill = 300, src = "Trainer: Engineering trainer" },
}
-- WoW Forever custom recipes (spell id >= 50000 here): profession only, no invented sources.
local FOREVER_CUSTOM_FROM = 50000
CT.RECIPE_SOURCES = RECIPE_SOURCES

local RECIPE_PREFIXES = { "Recipe: ", "Pattern: ", "Plans: ", "Formula: ", "Schematic: ", "Manual: ", "Blueprint: " }
local recipeItemByName
local function FindRecipeItem(row)
	local raw = UmbralMarketData
	if not raw or type(raw.items) ~= "table" or not row or not row.name then return nil end
	if not recipeItemByName then
		recipeItemByName = {}
		for id, it in pairs(raw.items) do
			if type(it) == "table" and type(it.name) == "string" then recipeItemByName[it.name:lower()] = it end
		end
	end
	local base = row.name:lower()
	for _, p in ipairs(RECIPE_PREFIXES) do
		local it = recipeItemByName[(p .. row.name):lower()]
		if it then return it end
	end
	-- transmutes: "Transmute: Arcanite" -> "Recipe: Transmute Arcanite"
	local alt = base:gsub(": ", " ")
	if alt ~= base then
		local it = recipeItemByName["recipe: " .. alt]
		if it then return it end
	end
	return nil
end
CT.FindRecipeItem = FindRecipeItem

local function PlayerName()
	return (UnitName and UnitName("player")) or "you"
end

function CT:CreateSourcePanel()
	local box = self.matsBox
	if not box or self.srcTitle then return end
	local div = box:CreateTexture(nil, "ARTWORK")
	div:SetWidth(1)
	div:SetColorTexture(C.lineMed[1], C.lineMed[2], C.lineMed[3], 0.8)
	self.srcDivider = div

	local title = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title:SetJustifyH("LEFT")
	title:SetText("|cffc9a36bHow to Get Recipe|r")
	self.srcTitle = title

	local toggle = T.CreatePill(box, "Show source", 16, function()
		CT.sourceExpanded = not CT:IsSourceExpanded()
		CT:UpdateSourcePanel()
	end)
	toggle:SetWidth(74)
	self.srcToggle = toggle

	local function Line()
		local fs = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(true)
		return fs
	end
	self.srcStatus = Line()
	self.srcProf = Line()
	self.srcHow = Line()
	self.srcItem = Line()

	-- recipe item: hover tooltip + shift-click link
	local ib = CreateFrame("Button", nil, box)
	ib:SetHeight(16)
	ib:SetScript("OnEnter", function(self)
		if self.itemID and ShowItemTooltip then ShowItemTooltip(self, self.itemID) end
	end)
	ib:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	ib:SetScript("OnClick", function(self, button)
		if self.itemID and ShiftClickLink then ShiftClickLink(self.itemID, nil, button, self.itemName) end
	end)
	if ib.RegisterForClicks then ib:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	ib:Hide()
	self.srcItemBtn = ib

	box:SetScript("OnSizeChanged", function() CT:LayoutMats() end)
end

-- Mats layout inside the LEFT half of the box: <=4 mats in one column, 5+ mats in two compact mini-columns.
function CT:LayoutMats()
	local box = self.matsBox
	if not box then return end
	self:CreateSourcePanel()
	local bw = box:GetWidth() or 0
	if bw < 200 then bw = 520 end
	local half = floor(bw * 0.52)
	self.matsHalfW = half
	local n = self.matsShown or 0
	local twoCols = n > 4
	local innerW = half - 16
	local rows = twoCols and math.ceil(n / 2) or math.max(n, 1)
	local boxH = box:GetHeight() or 134
	local avail = boxH - 26 - 4
	local rowH = twoCols and 26 or 27
	if rows > 0 and rows * rowH > avail then rowH = max(18, floor(avail / rows)) end
	local colW = twoCols and floor(innerW / 2) or innerW
	for i, mb in ipairs(self.matBtns) do
		local col, rIdx
		if twoCols then
			local per = math.ceil(n / 2)
			col = (i > per) and 1 or 0
			rIdx = (i > per) and (i - per - 1) or (i - 1)
		else
			col, rIdx = 0, i - 1
		end
		mb:SetWidth(colW - (twoCols and 4 or 0))
		mb:SetHeight(rowH)
		mb:ClearAllPoints()
		mb:SetPoint("TOPLEFT", 8 + col * colW, -(24 + rIdx * rowH))
		local iconSz = math.min(22, rowH - 2)
		if mb.icon.SetSize then mb.icon:SetSize(iconSz, iconSz) end
	end
	-- divider + right half anchors
	local div = self.srcDivider
	div:ClearAllPoints()
	div:SetPoint("TOPLEFT", box, "TOPLEFT", half, -8)
	div:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", half, 8)
	local rx = half + 12
	self.srcTitle:ClearAllPoints()
	self.srcTitle:SetPoint("TOPLEFT", box, "TOPLEFT", rx, -7)
	self.srcToggle:ClearAllPoints()
	self.srcToggle:SetPoint("TOPRIGHT", box, "TOPRIGHT", -8, -4)
	local rw = bw - rx - 10
	local ys = { -26, -44, -62, -104 }
	local lines = { self.srcStatus, self.srcProf, self.srcHow, self.srcItem }
	for i, fs in ipairs(lines) do
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", box, "TOPLEFT", rx, ys[i])
		fs:SetWidth(rw)
	end
	self.srcHow:SetHeight(40)
	self.srcItemBtn:ClearAllPoints()
	self.srcItemBtn:SetPoint("TOPLEFT", box, "TOPLEFT", rx, -102)
	self.srcItemBtn:SetSize(max(20, rw), 18)
end

function CT:IsSourceExpanded()
	local it = self.selected
	local known = it and NS.IsCraftKnown and NS.IsCraftKnown(it)
	if self.sourceExpanded ~= nil and self.sourceExpandedFor == it then return self.sourceExpanded end
	-- default: collapsed for known recipes, expanded otherwise
	return known ~= true
end

function CT:UpdateSourcePanel()
	self:CreateSourcePanel()
	local it = self.selected
	if self.sourceExpandedFor ~= it then
		self.sourceExpandedFor = it
		self.sourceExpanded = nil -- auto-collapse back when selecting another recipe
	end
	local lines = { self.srcStatus, self.srcProf, self.srcHow, self.srcItem }
	if not it then
		for _, fs in ipairs(lines) do fs:SetText("") end
		self.srcToggle:Hide()
		self.srcItemBtn:Hide()
		self.srcItemBtn.itemID = nil
		return
	end
	local known = NS.IsCraftKnown and NS.IsCraftKnown(it)
	if known == true then
		local txt = "|cff4fd18bAlready known|r"
		if NS.GetCraftKnownBy and NS.GetKnownCharacters then
			local chars = NS.GetKnownCharacters()
			local sel, curSel = 0, false
			for _, c in ipairs(chars) do if c.selected then sel = sel + 1; if c.isCurrent then curSel = true end end end
			if #chars > 1 and (sel > 1 or not curSel) then
				local by = NS.GetCraftKnownBy(it, true)
				if #by > 0 then
					local names = {}
					for _, c in ipairs(by) do names[#names + 1] = CT.ClassColored(c.displayName, c.class) end
					txt = txt .. " |cff978a73(|r" .. table.concat(names, "|cff978a73, |r") .. "|cff978a73)|r"
				end
			end
		end
		self.srcStatus:SetText(txt)
	elseif known == false then
		local who = PlayerName()
		if NS.GetKnownCharacters then
			local chars = NS.GetKnownCharacters()
			local sel, curSel = 0, false
			for _, c in ipairs(chars) do if c.selected then sel = sel + 1; if c.isCurrent then curSel = true end end end
			if sel == 0 then who = "any selected toon" elseif #chars > 1 and (sel > 1 or not curSel) then who = "the selected toons" end
		end
		self.srcStatus:SetText("|cffdd8f5aNot known|r |cff978a73on " .. who .. "|r")
	else
		self.srcStatus:SetText("|cff978a73Open profession window to check|r")
	end
	local expanded = self:IsSourceExpanded()
	self.srcToggle:Show()
	self.srcToggle.text:SetText(expanded and "Hide" or "Show source")

	local prof = (it.prof and it.prof ~= "") and it.prof or "Other"
	local info = it.recipeId and RECIPE_SOURCES[it.recipeId]
	local custom = (not info) and ((it.recipeId or 0) >= FOREVER_CUSTOM_FROM or (it.id or 0) >= 200000)
	if expanded then
		local ptxt = "|cff978a73Profession:|r |cffcdbfa7" .. prof .. (info and info.skill and (" (" .. info.skill .. ")") or "") .. "|r"
		if it.cdDays and it.cdDays > 0 then ptxt = ptxt .. "  |cff978a73" .. CDLong(it.cdDays) .. "|r" end
		self.srcProf:SetText(ptxt)
		if info then
			self.srcHow:SetText("|cff978a73Source:|r |cffcdbfa7" .. info.src .. "|r")
		elseif custom then
			self.srcHow:SetText("|cff978a73Source:|r |cffcdbfa7WoW Forever recipe - check Trainer / AH|r")
		else
			self.srcHow:SetText("|cff978a73Source:|r |cffcdbfa7Trainer / Auction House|r")
		end
		local rit = FindRecipeItem(it)
		if rit then
			local price = rit.mkt or rit.minp
			self.srcItem:SetText("|cff978a73Recipe item:|r " .. NS.QualityName(rit.name, rit.q) .. "  |cff978a73AH:|r " .. ((price and price > 0) and NS.FormatMoney(price, true) or "|cff6e6354--|r"))
			self.srcItemBtn.itemID = rit.id; self.srcItemBtn.itemName = rit.name
			self.srcItemBtn:Show()
		else
			self.srcItem:SetText(info and "" or "|cff6e6354Recipe item not tracked on the AH|r")
			self.srcItemBtn.itemID = nil
			self.srcItemBtn:Hide()
		end
	else
		self.srcProf:SetText("")
		self.srcHow:SetText("")
		self.srcItem:SetText("")
		self.srcItemBtn.itemID = nil
		self.srcItemBtn:Hide()
	end
end

-- ---------------------------------------------------------------------------
-- v1.0.7: "Toons" dropdown on the Gathering row: choose which characters' known
-- recipes count in Cooldowns & Crafts (this character, any alts, or all).
-- ---------------------------------------------------------------------------
local CLASS_FALLBACK = {
	WARRIOR = "c79c6e", PALADIN = "f58cba", HUNTER = "abd473", ROGUE = "fff569", PRIEST = "ffffff",
	DEATHKNIGHT = "c41f3b", SHAMAN = "0070de", MAGE = "69ccf0", WARLOCK = "9482c9", DRUID = "ff7d0a",
	MONK = "00ff96", DEMONHUNTER = "a330c9", EVOKER = "33937f",
}
local function ClassColored(name, class)
	name = tostring(name or "")
	if not class then return "|cffcdbfa7" .. name .. "|r" end
	local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c and c.colorStr then return "|c" .. c.colorStr .. name .. "|r" end
	if c and c.r then return string.format("|cff%02x%02x%02x", floor(c.r * 255 + 0.5), floor(c.g * 255 + 0.5), floor(c.b * 255 + 0.5)) .. name .. "|r" end
	local hex = CLASS_FALLBACK[class]
	if hex then return "|cff" .. hex .. name .. "|r" end
	return "|cffcdbfa7" .. name .. "|r"
end
CT.ClassColored = ClassColored

local TOON_ROW_H = 22
local TOON_MAX_VISIBLE = 10
local TOON_MENU_W = 270

function CT:GetToonButtonLabel()
	if not NS.GetKnownCharacters then return "Toons: -  v" end
	local chars = NS.GetKnownCharacters()
	local total, sel, only = #chars, 0, nil
	local curName = ""
	for _, c in ipairs(chars) do
		if c.isCurrent then curName = c.displayName end
		if c.selected then sel = sel + 1; only = c end
	end
	if total <= 1 then return "Toon: " .. curName .. "  v" end
	if sel == 0 then return "Toons: None  v" end
	if sel == total then return "Toons: All (" .. total .. ")  v" end
	if sel == 1 then
		if only.isCurrent then return "Toons: " .. only.displayName .. "  v" end
		return "Toons: " .. only.displayName .. "  v"
	end
	return "Toons: " .. sel .. " of " .. total .. "  v"
end

function CT:UpdateToonButton()
	local b = self.toonBtn
	if not b then return end
	b.text:SetText(self:GetToonButtonLabel())
	local w = max(96, (b.text:GetStringWidth() or 70) + 22)
	b:SetWidth(min(w, 190))
	b:SetActive(self.toonMenu and self.toonMenu:IsShown() or false)
end

local function AfterToonChange()
	local CT2 = CT
	CT2.profSig = nil
	CT2:Refresh(true)
	CT2:UpdateToonButton()
	if CT2.toonMenu and CT2.toonMenu:IsShown() then CT2:RefreshToonMenu() end
end

function CT:CloseToonMenu()
	if self.toonMenu then self.toonMenu:Hide() end
	if self.toonCatcher then self.toonCatcher:Hide() end
	self:UpdateToonButton()
end

function CT:CreateToonMenu()
	if self.toonMenu then return self.toonMenu end
	-- full-screen click catcher closes the menu when clicking anywhere else
	local catcher = CreateFrame("Button", nil, UIParent)
	catcher:SetAllPoints(UIParent)
	catcher:SetFrameStrata("DIALOG")
	catcher:SetFrameLevel(100)
	catcher:RegisterForClicks("AnyUp")
	catcher:SetScript("OnClick", function() CT:CloseToonMenu() end)
	catcher:Hide()
	self.toonCatcher = catcher

	local m = T.CreateFrame("Frame", "UmbralMarketToonsMenu", UIParent)
	m:SetFrameStrata("FULLSCREEN_DIALOG")
	m:SetFrameLevel(120)
	m:SetWidth(TOON_MENU_W)
	m:SetClampedToScreen(true)
	m:EnableMouse(true)
	if m.SetBackdrop then
		m:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Buttons\\WHITE8X8",
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
		m:SetBackdropColor(0.067, 0.052, 0.039, 0.98)
		m:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.75)
	end
	m:Hide()
	self.toonMenu = m
	if UISpecialFrames then
		-- Escape closes the menu first (before the main window)
		tinsert(UISpecialFrames, 1, "UmbralMarketToonsMenu")
	end

	local title = m:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title:SetPoint("TOPLEFT", 10, -8)
	title:SetText("|cffc9a36bShow known recipes for|r")
	m.title = title

	local allBtn = T.CreatePill(m, "All Toons", 20, function()
		if NS.SelectAllCraftChars then NS.SelectAllCraftChars() end
		AfterToonChange()
	end)
	allBtn:SetPoint("TOPLEFT", 10, -26)
	local thisBtn = T.CreatePill(m, "This Toon", 20, function()
		if NS.SelectCurrentCraftCharOnly then NS.SelectCurrentCraftCharOnly() end
		AfterToonChange()
	end)
	thisBtn:SetPoint("LEFT", allBtn, "RIGHT", 6, 0)
	m.allBtn, m.thisBtn = allBtn, thisBtn

	local div = m:CreateTexture(nil, "ARTWORK")
	div:SetHeight(1)
	div:SetPoint("TOPLEFT", 8, -52)
	div:SetPoint("TOPRIGHT", -8, -52)
	div:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.35)

	m.rows = {}
	m.scroll = 0
	if m.EnableMouseWheel then m:EnableMouseWheel(true) end
	m:SetScript("OnMouseWheel", function(_, delta)
		local n = #(m.chars or {})
		local maxOff = max(0, n - TOON_MAX_VISIBLE)
		m.scroll = max(0, min(maxOff, (m.scroll or 0) - (delta or 0)))
		CT:RefreshToonMenu()
	end)
	m:SetScript("OnHide", function()
		if CT.toonCatcher then CT.toonCatcher:Hide() end
		CT:UpdateToonButton()
	end)

	local hint = m:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("BOTTOMLEFT", 10, 8)
	hint:SetText("|cff978a73Log into your alts to add their recipes.|r")
	hint:Hide()
	m.hint = hint
	local none = m:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	none:SetPoint("BOTTOMLEFT", 10, 8)
	none:SetText("|cffdd8f5aNo toons selected - Known shows nothing.|r")
	none:Hide()
	m.noneLbl = none
	return m
end

function CT:AcquireToonRow(i)
	local m = self.toonMenu
	local row = m.rows[i]
	if row then return row end
	row = CreateFrame("Button", nil, m)
	row:SetHeight(TOON_ROW_H)
	row:SetPoint("TOPLEFT", 6, -(58 + (i - 1) * TOON_ROW_H))
	row:SetPoint("TOPRIGHT", -6, -(58 + (i - 1) * TOON_ROW_H))
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	row.bg:SetColorTexture(0, 0, 0, 0)

	row.box = CreateFrame("Frame", nil, row)
	row.box:SetSize(14, 14)
	row.box:SetPoint("LEFT", 6, 0)
	if row.box.SetBackdrop then
		row.box:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Buttons\\WHITE8X8",
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
	end
	row.check = row.box:CreateTexture(nil, "OVERLAY")
	row.check:SetPoint("TOPLEFT", 3, -3)
	row.check:SetPoint("BOTTOMRIGHT", -3, 3)
	row.check:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 1)

	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.name:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)

	row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.info:SetPoint("RIGHT", -6, 0)
	row.info:SetJustifyH("RIGHT")
	row.info:SetWordWrap(false)

	row:SetScript("OnEnter", function(self)
		self.bg:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.10)
	end)
	row:SetScript("OnLeave", function(self)
		self.bg:SetColorTexture(0, 0, 0, 0)
	end)
	row:SetScript("OnClick", function(self)
		if not self.charKey or not NS.ToggleCharSelectedForCrafts then return end
		NS.ToggleCharSelectedForCrafts(self.charKey)
		AfterToonChange()
	end)
	if row.EnableMouseWheel then row:EnableMouseWheel(true) end
	row:SetScript("OnMouseWheel", function(_, delta)
		local h = m:GetScript("OnMouseWheel")
		if h then h(m, delta) end
	end)
	m.rows[i] = row
	return row
end

function CT:RefreshToonMenu()
	local m = self.toonMenu
	if not m or not NS.GetKnownCharacters then return end
	local chars = NS.GetKnownCharacters()
	m.chars = chars
	local n = #chars
	local maxOff = max(0, n - TOON_MAX_VISIBLE)
	m.scroll = max(0, min(maxOff, m.scroll or 0))
	local vis = min(n, TOON_MAX_VISIBLE)
	local sel = 0
	for _, c in ipairs(chars) do if c.selected then sel = sel + 1 end end
	for i = 1, vis do
		local c = chars[i + m.scroll]
		local row = self:AcquireToonRow(i)
		row.charKey = c.key
		if c.selected then
			row.check:Show()
			if row.box.SetBackdropColor then row.box:SetBackdropColor(0.16, 0.12, 0.07, 1) end
			if row.box.SetBackdropBorderColor then row.box:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.9) end
		else
			row.check:Hide()
			if row.box.SetBackdropColor then row.box:SetBackdropColor(0.04, 0.03, 0.025, 1) end
			if row.box.SetBackdropBorderColor then row.box:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.55) end
		end
		local nm = CT.ClassColored(c.displayName, c.class)
		if c.isCurrent then nm = nm .. " |cff978a73(you)|r" end
		row.name:SetText(nm)
		local info = tostring(c.knownCount or 0)
		if c.profsList and #c.profsList > 0 then
			local pl = {}
			for j = 1, min(2, #c.profsList) do pl[#pl + 1] = c.profsList[j] end
			info = table.concat(pl, ", ") .. (#c.profsList > 2 and " +" .. (#c.profsList - 2) or "") .. "  |cffc9a36b" .. info .. "|r"
		end
		row.info:SetText("|cff978a73" .. info .. "|r")
		row.name:ClearAllPoints()
		row.name:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
		row.name:SetPoint("RIGHT", row.info, "LEFT", -6, 0)
		row:Show()
	end
	for i = vis + 1, #m.rows do m.rows[i].charKey = nil; m.rows[i]:Hide() end
	local mode = NS.GetCraftCharMode and NS.GetCraftCharMode() or "current"
	m.allBtn:SetActive(mode == "all")
	local curOnly = (mode == "current")
	if mode == "custom" then
		curOnly = sel == 1
		for _, c in ipairs(chars) do if c.isCurrent and not c.selected then curOnly = false end end
	end
	m.thisBtn:SetActive(curOnly)
	local footer = 0
	if n <= 1 then
		m.hint:Show(); m.noneLbl:Hide(); footer = 20
	elseif sel == 0 then
		m.hint:Hide(); m.noneLbl:Show(); footer = 20
	else
		m.hint:Hide(); m.noneLbl:Hide()
	end
	m:SetHeight(58 + vis * TOON_ROW_H + 6 + footer)
end

function CT:ToggleToonMenu()
	local m = self:CreateToonMenu()
	if m:IsShown() then
		self:CloseToonMenu()
		return
	end
	m.scroll = 0
	m:ClearAllPoints()
	m:SetPoint("TOPRIGHT", self.toonBtn, "BOTTOMRIGHT", 0, -3)
	self:RefreshToonMenu()
	self.toonCatcher:Show()
	m:Show()
	self:UpdateToonButton()
end

function CT:CreateToonButton()
	if self.toonBtn or not self.gatherBar then return end
	local b = T.CreatePill(self.gatherBar, "Toons", 22, function()
		CT:ToggleToonMenu()
	end)
	b:SetPoint("RIGHT", self.searchBox, "LEFT", -9, 0)
	b:SetScript("OnEnter", function(self)
		if not self.active and self.SetBackdropBorderColor then
			self:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.65)
		end
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Toons", 0.953, 0.788, 0.373)
		GameTooltip:AddLine("Choose which of your characters' known recipes count in Known / Not Known.", 0.92, 0.89, 0.82, true)
		GameTooltip:AddLine("Each alt is added the first time you log into it with UmbralMarket.", 0.6, 0.55, 0.45, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function(self)
		self:SetActive(self.active)
		if GameTooltip then GameTooltip:Hide() end
	end)
	self.toonBtn = b
	-- close the menu when leaving the tab or closing the window
	if self.frame and self.frame.HookScript then
		self.frame:HookScript("OnHide", function() CT:CloseToonMenu() end)
	end
	self:UpdateToonButton()
end

-- Subtle tag for recipes known only by selected alts: "[AltName]" or "[AltName +1]".
function CT:AltOnlyTag(r)
	if not NS.GetCraftKnownBy then return "" end
	local by = NS.GetCraftKnownBy(r, true)
	if #by == 0 then return "" end
	local alts = {}
	for _, c in ipairs(by) do
		if c.isCurrent then return "" end
		alts[#alts + 1] = c.displayName
	end
	if #alts == 0 then return "" end
	local txt = alts[1]
	if #alts > 1 then txt = txt .. " +" .. (#alts - 1) end
	return " |cff978a73[" .. txt .. "]|r"
end
