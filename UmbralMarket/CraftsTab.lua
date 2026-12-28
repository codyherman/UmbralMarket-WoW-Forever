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
-- v1.1.0: extra scroll room past the last row so it never touches the bottom edge at max scroll
local BOTTOM_SCROLL_PAD = 6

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

-- Column layout: movable (drag header) & resizable (drag divider), persisted in NS.db.craftsColOrder / craftsColWidths.
local COLS = {
	{ key = "recipe", label = "Recipe",        align = "LEFT",   w = 210, minW = 120, maxW = 420, sort = "name" },
	{ key = "prof",   label = "Profession",    align = "LEFT",   w = 104, minW = 68,  maxW = 180, sort = "prof" },
	{ key = "cd",     label = "Cooldown",      align = "CENTER", w = 156, minW = 74,  maxW = 220, sort = "cdDays" },
	{ key = "mats",   label = "Mats (AH)",     align = "RIGHT",  w = 90,  minW = 62,  maxW = 160, sort = "matsCost" },
	{ key = "sell",   label = "Sell Price",    align = "RIGHT",  w = 90,  minW = 62,  maxW = 160, sort = "sellTotal" },
	{ key = "profit", label = "Profit",        align = "RIGHT",  w = 92,  minW = 64,  maxW = 160, sort = "profit" },
	{ key = "margin", label = "Margin",        align = "RIGHT",  w = 60,  minW = 48,  maxW = 120, sort = "margin" },
	{ key = "ppd",    label = "Profit / Day",  align = "RIGHT",  w = 88,  minW = 62,  maxW = 160, sort = "profitPerDay" },
	{ key = "spd",    label = "Sold / Day",    align = "RIGHT",  w = 66,  minW = 50,  maxW = 120, sort = "spd" },
}
local COL_BY_KEY = {}
for _, c in ipairs(COLS) do COL_BY_KEY[c.key] = c end
CT.COLS = COLS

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
	local cg = (NS.COIN_ICON and NS.COIN_ICON.g) or "g"
	local cs = (NS.COIN_ICON and NS.COIN_ICON.s) or "s"
	local cc = (NS.COIN_ICON and NS.COIN_ICON.c) or "c"
	if not copper or copper == 0 then return "0" .. cc end
	local neg = copper < 0
	local v = floor(abs(copper) + 0.5)
	local g = floor(v / 10000)
	local sv = floor((v % 10000) / 100)
	local c = v % 100
	local out
	if g >= 1000 then out = string.format("%.1fk", g / 1000) .. cg
	elseif g >= 100 then out = string.format("%d", g) .. cg
	elseif g >= 1 then out = sv > 0 and (string.format("%d", g) .. cg .. " " .. string.format("%02d", sv) .. cs) or (string.format("%d", g) .. cg)
	elseif sv >= 1 then out = c > 0 and (string.format("%d", sv) .. cs .. " " .. string.format("%02d", c) .. cc) or (string.format("%d", sv) .. cs)
	else out = string.format("%d", c) .. cc end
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
	local raw = NS.GetMarketData()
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
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:SetText(tip[1], 0.953, 0.788, 0.373)
	GameTooltip:AddLine(tip[2], 0.92, 0.89, 0.82, true)
	if self.col.sort then
		GameTooltip:AddLine("Click to sort.", 0.6, 0.55, 0.45)
	end
	GameTooltip:AddLine("Drag to move. Right-click for columns.", 0.6, 0.55, 0.45)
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
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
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

	-- v1.1.0: compact "Filters v" dropdown (Sort by profit / Profitable only / Vendor net / Hide < 1 sold/day)
	local filtersBtn = T.CreatePill(bar2, "Filters v", 20, function()
		CT:ToggleFiltersMenu()
	end)
	filtersBtn:SetPoint("RIGHT", knownBtn, "LEFT", -8, 0)
	filtersBtn:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Filters", 0.953, 0.788, 0.373)
		GameTooltip:AddLine("Sort by profit, show profitable recipes only, price reagents at the vendor when cheaper, or hide recipes that sell less than once a day.", 0.92, 0.89, 0.82, true)
		GameTooltip:Show()
	end)
	filtersBtn:SetScript("OnLeave", function(self)
		self:SetActive(self.active)
		if GameTooltip then GameTooltip:Hide() end
	end)
	self.filtersBtn = filtersBtn

	-- v1.1.0: toggle for the Craft Queue panel docked on the right side of UmbralMarket
	local qToggle = T.CreatePill(bar2, "Queue", 20, function()
		if NS.CraftQueue and NS.CraftQueue.ToggleMainQueue then NS.CraftQueue:ToggleMainQueue() end
		CT:UpdateQueueToggle()
	end)
	qToggle:SetWidth(78)
	qToggle:SetPoint("RIGHT", filtersBtn, "LEFT", -8, 0)
	qToggle:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Craft Queue", 0.95, 0.79, 0.37)
		GameTooltip:AddLine("Show or hide the Craft Queue panel on the right side of Tradewind.", 0.8, 0.75, 0.65, true)
		GameTooltip:Show()
	end)
	qToggle:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end; CT:UpdateQueueToggle() end)
	self.queueToggleBtn = qToggle

	-- Columns button: show / hide / reorder the Crafts table columns (also opened by right-clicking any column header)
	local colBtn = T.CreatePill(bar2, "Columns", 20, function(self)
		CT:ToggleColumnsMenu(self)
	end)
	colBtn:SetWidth(max(64, colBtn:GetWidth() - 6))
	colBtn:SetPoint("RIGHT", qToggle, "LEFT", -8, 0)
	colBtn:SetScript("OnEnter", function(self)
		if not self.active then
			self:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.65)
			self.text:SetTextColor(unpack(C.text))
		end
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Columns", 0.953, 0.788, 0.373)
		GameTooltip:AddLine("Show, hide, or reorder the table columns.", 0.92, 0.89, 0.82, true)
		GameTooltip:AddLine("You can also drag a column header to move it, or right-click it.", 0.6, 0.55, 0.45, true)
		GameTooltip:Show()
	end)
	colBtn:SetScript("OnLeave", function(self)
		self:SetActive(self.active)
		if GameTooltip then GameTooltip:Hide() end
	end)
	self.colBtn = colBtn

	local countLbl = bar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	countLbl:SetPoint("RIGHT", knownBtn, "LEFT", -12, 0)
	countLbl:SetTextColor(unpack(C.textMuted))
	self.countLbl = countLbl

	-- v1.0.4: the crafts Favorites filter was removed; Favorites is its own top-level tab (FavoritesTab.lua).

	summary:ClearAllPoints()
	summary:SetPoint("LEFT", kx + 10, 0)
	countLbl:ClearAllPoints()
	countLbl:SetPoint("RIGHT", self.colBtn or self.queueToggleBtn or filtersBtn, "LEFT", -12, 0)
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

	self.detIcon = T.CreateItemIcon(detail, 36)
	-- v1.1.0: ~12px breathing room inside the panel's rounded border (edge art is ~10px)
	-- 3-row grid: Row 1 header y -12..-48, Row 2 action bar y -62 (26px), divider y -98, Row 3 KPIs y -108
	self.detIcon:SetPoint("TOPLEFT", 14, -12)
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
	self.detTitle:SetPoint("TOPLEFT", self.detIcon, "TOPRIGHT", 10, -2)
	self.detTitle:SetWidth(186)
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

	-- v1.1.0: compact "View Chart" button pinned to the right edge of the left detail column
	-- (the reagents box starts at x = 452), so long recipe names never run into it.
	local vc = T.CreatePill(detail, "", 22, function()
		local it = CT.selected
		if it and it.id and NS.UI and NS.UI.OpenItemInMarket then NS.UI:OpenItemInMarket(it.id) end
	end)
	-- 3-row grid: mini-graph icon button (32 x 26) sits on the right end of the unified action bar,
	-- right edge flush with the profit pill above it (x = 440).
	vc:SetWidth(32)
	vc:SetHeight(26)
	vc:SetPoint("TOPRIGHT", detail, "TOPLEFT", 440, -62)
	if vc.text then vc.text:SetText(""); vc.text:Hide() end
	if vc.SetBackdropBorderColor and C.gold then vc:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.9) end
	if vc.SetFrameLevel then vc:SetFrameLevel(detail:GetFrameLevel() + 5) end
	-- Draw a crisp mini bar-chart glyph inside the button (baseline + 4 ascending/wavy bars)
	vc.bars = {}
	if vc.CreateTexture then
		local base = vc:CreateTexture(nil, "ARTWORK")
		base:SetSize(24, 1)
		base:SetPoint("BOTTOM", vc, "BOTTOM", 0, 4)
		base:SetColorTexture(0.85, 0.72, 0.40, 0.55)
		vc.barBase = base
		local barSpecs = {
			{ x = -9, h = 5,  r = 0.36, g = 0.76, b = 0.68 },
			{ x = -3, h = 9,  r = 0.42, g = 0.84, b = 0.64 },
			{ x =  3, h = 7,  r = 0.88, g = 0.74, b = 0.36 },
			{ x =  9, h = 12, r = 0.98, g = 0.84, b = 0.42 },
		}
		for i, sp in ipairs(barSpecs) do
			local bar = vc:CreateTexture(nil, "ARTWORK")
			bar:SetSize(4, sp.h)
			bar:SetPoint("BOTTOM", vc, "BOTTOM", sp.x, 5)
			bar:SetColorTexture(sp.r, sp.g, sp.b, 0.88)
			bar._col = sp
			vc.bars[i] = bar
		end
	end
	vc:SetScript("OnEnter", function(self)
		if self.SetBackdropColor and C.gold then self:SetBackdropColor(C.gold[1] * 0.35, C.gold[2] * 0.35, C.gold[3] * 0.30, 0.96) end
		if self.SetBackdropBorderColor then self:SetBackdropBorderColor(1, 0.9, 0.52, 1) end
		for _, bar in ipairs(self.bars or {}) do
			local sp = bar._col
			bar:SetColorTexture(min(1, sp.r + 0.12), min(1, sp.g + 0.12), min(1, sp.b + 0.12), 1)
		end
		if GameTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("View Chart", 0.95, 0.79, 0.37)
			GameTooltip:AddLine("Open this item's price chart in Auction House.", 0.8, 0.75, 0.65, true)
			GameTooltip:Show()
		end
	end)
	vc:SetScript("OnLeave", function(self)
		self:SetActive(self.active)
		if self.SetBackdropBorderColor and C.gold then self:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.9) end
		for _, bar in ipairs(self.bars or {}) do
			local sp = bar._col
			bar:SetColorTexture(sp.r, sp.g, sp.b, 0.88)
		end
		if GameTooltip then GameTooltip:Hide() end
	end)
	vc:SetActive(true)
	if vc.SetBackdropBorderColor and C.gold then vc:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.9) end
	vc:Hide()
	self.viewChartBtn = vc
	-- v1.1.0: the compact profit box sits top-right (widest 165px, left edge 440 - 165 = 275);
	-- keep the title and its star left of x ~265 so long recipe names never run into it.
	self.detTitle:SetWidth(186)

	self.detSub = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detSub:SetPoint("BOTTOMLEFT", self.detIcon, "BOTTOMRIGHT", 10, 2)
	self.detSub:SetWidth(204) -- stays left of the top-right profit box
	self.detSub:SetJustifyH("LEFT")
	if self.detSub.SetWordWrap then self.detSub:SetWordWrap(false) end
	self.detSub:SetTextColor(unpack(C.textMuted))

	-- v1.1.0 polish: one clean action row [-] [qty] [+] [Queue] [Craft] between the profit banner and KPI strip
	local qBar = CreateFrame("Frame", nil, detail)
	qBar:SetPoint("TOPLEFT", detail, "TOPLEFT", 14, -62)
	qBar:SetSize(426, 26)
	if qBar.SetFrameLevel then qBar:SetFrameLevel(detail:GetFrameLevel() + 5) end
	self.queueBar = qBar

	local function SmallBtn(label, w, onClick)
		local b = T.CreatePill(qBar, label, 26, onClick)
		b:SetWidth(w)
		return b
	end
	local qMinus = SmallBtn("-", 22, function()
		CT:SetQueueQtyInput((CT:GetQueueQtyInput() or 1) - 1)
	end)
	qMinus:SetPoint("LEFT", qBar, "LEFT", 0, 0)
	self.queueMinus = qMinus

	local qBox = CreateFrame("EditBox", nil, qBar)
	qBox:SetSize(40, 24)
	qBox:SetPoint("LEFT", qMinus, "RIGHT", 3, 0)
	qBox:SetAutoFocus(false)
	if qBox.SetNumeric then qBox:SetNumeric(true) end
	if qBox.SetMaxLetters then qBox:SetMaxLetters(4) end
	qBox:SetJustifyH("CENTER")
	if qBox.SetFontObject and GameFontHighlightSmall then qBox:SetFontObject(GameFontHighlightSmall) end
	local qbg = qBox:CreateTexture(nil, "BACKGROUND")
	qbg:SetAllPoints(qBox)
	qbg:SetColorTexture(0.05, 0.04, 0.03, 0.92)
	local qline = qBox:CreateTexture(nil, "BORDER")
	qline:SetHeight(1)
	qline:SetPoint("BOTTOMLEFT", qBox, "BOTTOMLEFT", 2, 0)
	qline:SetPoint("BOTTOMRIGHT", qBox, "BOTTOMRIGHT", -2, 0)
	qline:SetColorTexture(0.79, 0.64, 0.42, 0.7)
	qBox:SetText("1")
	qBox:SetScript("OnEnterPressed", function(self) CT:SetQueueQtyInput(tonumber(self:GetText()) or 1); self:ClearFocus() end)
	qBox:SetScript("OnEditFocusLost", function(self) CT:SetQueueQtyInput(tonumber(self:GetText()) or 1) end)
	qBox:SetScript("OnEscapePressed", function(self) self:SetText(tostring(CT.queueQty or 1)); self:ClearFocus() end)
	self.queueQtyBox = qBox
	self.queueQty = 1

	local qPlus = SmallBtn("+", 22, function()
		CT:SetQueueQtyInput((CT:GetQueueQtyInput() or 1) + 1)
	end)
	qPlus:SetPoint("LEFT", qBox, "RIGHT", 3, 0)
	self.queuePlus = qPlus

	local qAdd = SmallBtn("Queue", 64, function()
		local it = CT.selected
		if it and NS.CraftQueue and NS.CraftQueue.Add then
			NS.CraftQueue:Add(it, CT:GetQueueQtyInput() or 1)
			CT:UpdateQueueBadge()
		end
	end)
	qAdd:SetPoint("LEFT", qPlus, "RIGHT", 4, 0)
	if qAdd.SetBackdropBorderColor and C.gold then qAdd:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.95) end
	qAdd:SetActive(true)
	qAdd:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Queue", 0.95, 0.79, 0.37)
		GameTooltip:AddLine("Add this many crafts of the selected recipe to your Craft Queue.", 0.8, 0.75, 0.65, true)
		GameTooltip:Show()
	end)
	qAdd:SetScript("OnLeave", function(self) self:SetActive(true); if GameTooltip then GameTooltip:Hide() end end)
	self.queueAddBtn = qAdd

	-- v1.1.0 polish: Quick Add instantly queues +1 regardless of the qty box
	local qQuick = SmallBtn("Quick Add", 76, function()
		local it = CT.selected
		if it and NS.CraftQueue and NS.CraftQueue.Add then
			NS.CraftQueue:Add(it, 1)
			CT:UpdateQueueBadge()
		end
	end)
	qQuick:SetPoint("LEFT", qAdd, "RIGHT", 3, 0)
	qQuick:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Quick Add", 0.95, 0.79, 0.37)
		GameTooltip:AddLine("Add 1 craft of the selected recipe to your Craft Queue.", 0.8, 0.75, 0.65, true)
		GameTooltip:Show()
	end)
	qQuick:SetScript("OnLeave", function(self) self:SetActive(self.active); if GameTooltip then GameTooltip:Hide() end end)
	self.queueQuickBtn = qQuick

	local qCraft = SmallBtn("Craft", 64, function()
		local it = CT.selected
		if it and NS.CraftQueue and NS.CraftQueue.CraftSelected then
			NS.CraftQueue:CraftSelected(it, CT:GetQueueQtyInput() or 1)
		end
	end)
	qCraft:SetPoint("LEFT", qQuick, "RIGHT", 3, 0)
	qCraft:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		local it = CT.selected
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Craft", 0.95, 0.79, 0.37)
		local ok, why = false, nil
		if it and NS.CraftQueue and NS.CraftQueue.CanCraftSelected then ok, why = NS.CraftQueue:CanCraftSelected(it) end
		if ok then
			GameTooltip:AddLine("Craft this many of the selected recipe now (" .. tostring(why) .. " craftable with mats on hand).", 0.8, 0.75, 0.65, true)
		else
			GameTooltip:AddLine(why or "Open the profession window to craft this recipe.", 1, 0.55, 0.45, true)
		end
		GameTooltip:Show()
	end)
	qCraft:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	self.queueCraftBtn = qCraft

	-- "N craftable" sits just left of the mini-chart button, vertically centered on the same 26px row
	local qInfo = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	qInfo:SetPoint("RIGHT", vc, "LEFT", -8, 0)
	qInfo:SetJustifyH("RIGHT")
	if qInfo.SetWordWrap then qInfo:SetWordWrap(false) end
	qInfo:SetText("")
	self.queueInfo = qInfo
	qBar:Hide()

	-- v1.1.0 revamp: hero Profit banner + KPI strip (Market Grid KPI look) in the left detail column
	-- (x 14 .. 440; the reagents box starts at 452). Detail panel is 150px tall.
	local LEFT_X, LEFT_R = 14, 440
	local PROFIT_BOX_W = 160 -- v1.1.0: compact box (amount + % pill); 105 when the % pill is off
	local banner = CreateFrame("Button", nil, detail)
	-- v1.1.0: compact profit box in the top-right corner of the left detail column (where View Chart was)
	banner:SetPoint("TOPRIGHT", detail, "TOPLEFT", LEFT_R, -12)
	banner:SetSize(PROFIT_BOX_W, 36) -- matches the 36px item icon (top and bottom edges aligned)
	banner:EnableMouse(true)
	local bbg = banner:CreateTexture(nil, "BACKGROUND")
	bbg:SetAllPoints(banner)
	bbg:SetColorTexture(0.10, 0.09, 0.07, 0.55)
	banner.bg = bbg
	banner.edges = {}
	for i, e in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local t = banner:CreateTexture(nil, "BORDER")
		if e == "TOP" or e == "BOTTOM" then
			t:SetHeight(1)
			t:SetPoint(e .. "LEFT", banner, e .. "LEFT", 0, 0)
			t:SetPoint(e .. "RIGHT", banner, e .. "RIGHT", 0, 0)
		else
			t:SetWidth(1)
			t:SetPoint("TOP" .. e, banner, "TOP" .. e, 0, 0)
			t:SetPoint("BOTTOM" .. e, banner, "BOTTOM" .. e, 0, 0)
		end
		t:SetColorTexture(0.79, 0.64, 0.42, 0.35)
		banner.edges[i] = t
	end
	local accent = banner:CreateTexture(nil, "ARTWORK")
	accent:SetWidth(3)
	accent:SetPoint("TOPLEFT", banner, "TOPLEFT", 0, 0)
	accent:SetPoint("BOTTOMLEFT", banner, "BOTTOMLEFT", 0, 0)
	accent:SetColorTexture(0.79, 0.64, 0.42, 0.8)
	banner.accent = accent

	local plbl = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	plbl:SetPoint("LEFT", banner, "LEFT", 9, 0)
	plbl:SetTextColor(unpack(C.textMuted or C.bronze))
	plbl:SetText("")
	plbl:Hide()
	banner.label = plbl
	local pval = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	pval:SetPoint("LEFT", plbl, "RIGHT", 8, 0)
	pval:SetJustifyH("RIGHT")
	banner.value = pval

	local perDay = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	perDay:SetPoint("RIGHT", banner, "RIGHT", -12, 0)
	perDay:SetJustifyH("RIGHT")
	banner.perDay = perDay

	local pill = CreateFrame("Frame", nil, banner)
	pill:SetHeight(20)
	pill:SetWidth(58)
	local pillBg = pill:CreateTexture(nil, "BACKGROUND")
	pillBg:SetAllPoints(pill)
	pillBg:SetColorTexture(0.31, 0.82, 0.55, 0.14)
	pill.bg = pillBg
	local pillTxt = pill:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	pillTxt:SetPoint("CENTER", pill, "CENTER", 0, 0)
	pill.text = pillTxt
	banner.pill = pill
	pval:SetPoint("RIGHT", pill, "LEFT", -8, 0)

	banner:SetScript("OnEnter", function(self)
		local it = CT.selected
		if not it or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Profit", 0.953, 0.788, 0.373)
		if it.vendorNet then
			GameTooltip:AddLine("Vendor net: reagents at the cheaper of AH or vendor" .. (it.soldToVendor and "; sold to vendor (beats AH after the 5% cut)" or "") .. ".", 0.92, 0.89, 0.82, true)
			GameTooltip:AddLine("Profit = sell price" .. (it.soldToVendor and "" or " x 0.95") .. " - reagents", 0.6, 0.55, 0.45, true)
		else
			GameTooltip:AddLine("Profit = sell price x 0.95 (after the 5% AH cut) - AH cost of reagents.", 0.92, 0.89, 0.82, true)
		end
		GameTooltip:AddLine("Margin = profit / mats cost.", 0.6, 0.55, 0.45, true)
		if CT.profitBanner and CT.profitBanner.cooldownPerDay then
			GameTooltip:AddDoubleLine("Profit / day:", NS.FormatMoney(CT.profitBanner.cooldownPerDay), 0.8, 0.75, 0.65, 1, 1, 1)
		end
		GameTooltip:Show()
	end)
	banner:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	banner:SetScript("OnClick", function() CT:ClearSelection() end)
	self.profitBanner = banner

	-- KPI strip: MATS COST | SELL (NET) | SOLD / DAY | LISTED
	local strip = CreateFrame("Frame", nil, detail)
	strip:SetPoint("TOPLEFT", detail, "TOPLEFT", LEFT_X, -108)

	-- subtle 1px warm bronze hairline between the action bar and the KPI strip
	local hdiv = detail:CreateTexture(nil, "ARTWORK")
	hdiv:SetHeight(1)
	hdiv:SetPoint("TOPLEFT", detail, "TOPLEFT", LEFT_X, -98)
	hdiv:SetPoint("TOPRIGHT", detail, "TOPLEFT", LEFT_R, -98)
	hdiv:SetColorTexture(0.79, 0.64, 0.42, 0.18)
	hdiv:Hide()
	self.detailDivider = hdiv
	strip:SetSize(LEFT_R - LEFT_X, 34)
	self.kpiStrip = strip
	self.kpiCells = {}
	local gap = 4
	local usable = (LEFT_R - LEFT_X) - gap * 3
	local KPI_FRAC = { 0.24, 0.24, 0.34, 0.18 }
	local KPI_LABELS = { "MATS COST", "SELL (NET)", "SOLD / DAY", "LISTED" }
	for i = 1, 4 do
		local cell = CreateFrame("Frame", nil, strip)
		local cellW = usable * KPI_FRAC[i]
		local cellX = 0
		for j = 1, i - 1 do cellX = cellX + usable * KPI_FRAC[j] + gap end
		cell:SetSize(cellW, 34)
		cell:SetPoint("TOPLEFT", strip, "TOPLEFT", cellX, 0)
		cell:EnableMouse(true)
		local bg = cell:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(cell)
		if C.panel2 then bg:SetColorTexture(C.panel2[1], C.panel2[2], C.panel2[3], 0.85)
		else bg:SetColorTexture(0.10, 0.09, 0.07, 0.85) end
		local bar = cell:CreateTexture(nil, "BORDER")
		bar:SetWidth(2)
		bar:SetPoint("TOPLEFT", 0, 0)
		bar:SetPoint("BOTTOMLEFT", 0, 0)
		bar:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.35)
		local lbl = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("TOPLEFT", 8, -3)
		lbl:SetPoint("RIGHT", -4, 0)
		lbl:SetJustifyH("LEFT")
		lbl:SetWordWrap(false)
		lbl:SetTextColor(unpack(C.textMuted or C.bronze))
		lbl:SetText(KPI_LABELS[i])
		cell.label = lbl
		local val = cell:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		val:SetPoint("BOTTOMLEFT", 8, 4)
		val:SetPoint("RIGHT", -4, 0)
		val:SetJustifyH("LEFT")
		val:SetWordWrap(false)
		val:SetTextColor(unpack(C.text))
		cell.value = val
		cell:SetScript("OnEnter", function(self)
			if not (self.tipLines and GameTooltip) then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(self.tipTitle or "", 0.95, 0.79, 0.37)
			for _, line in ipairs(self.tipLines) do GameTooltip:AddLine(line, 0.92, 0.89, 0.82) end
			GameTooltip:Show()
		end)
		cell:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		self.kpiCells[i] = cell
	end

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
		mb.hl = mb:CreateTexture(nil, "HIGHLIGHT")
		mb.hl:SetAllPoints(mb)
		mb.hl:SetColorTexture(0.95, 0.79, 0.37, 0.10)
		mb:SetScript("OnEnter", function(self)
			if self.mat then
				ShowItemTooltip(self, self.mat.id)
				if GameTooltip and GameTooltip.AddLine then
					GameTooltip:AddLine("|cff978a73Click to view price chart|r", 1, 1, 1, true)
					GameTooltip:Show()
				end
			end
		end)
		mb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		mb:SetScript("OnClick", function(self, button)
			if not self.mat then return end
			if NS.HandleShiftClick(self.mat.id, self.mat.name, button) then return end
			-- v1.1.0: plain click jumps to this reagent's price chart in Market Grid
			if button == "RightButton" then return end
			if NS.UI and NS.UI.OpenItemInMarket then NS.UI:OpenItemInMarket(self.mat.id) end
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

	-- Gold vertical insertion indicator shown while dragging a column header
	local colBar = hdr:CreateTexture(nil, "OVERLAY")
	colBar:SetWidth(2)
	colBar:SetPoint("TOP", hdr, "TOP", 0, -2)
	colBar:SetPoint("BOTTOM", hdr, "BOTTOM", 0, 2)
	colBar:SetColorTexture(0.95, 0.79, 0.37, 0.95)
	colBar:Hide()
	self.colInsertBar = colBar

	local function CursorX()
		if type(GetCursorPosition) ~= "function" then return nil end
		local ok, x = pcall(GetCursorPosition)
		if not ok or type(x) ~= "number" then return nil end
		local s = (hdr.GetEffectiveScale and hdr:GetEffectiveScale()) or 1
		if not s or s == 0 then s = 1 end
		return x / s
	end

	local colDriver = CreateFrame("Frame", nil, hdr)
	colDriver:Hide()
	colDriver:SetScript("OnUpdate", function()
		local d = CT.colDrag
		if not d then colDriver:Hide(); return end
		if type(IsMouseButtonDown) == "function" then
			local ok, down = pcall(IsMouseButtonDown, "LeftButton")
			if ok and down == false then CT:EndColumnDrag(); return end
		end
		local cx = CursorX()
		if not cx then return end
		if not d.active and d.startX and abs(cx - d.startX) >= 6 then
			d.active = true
			if d.hb and d.hb.SetAlpha then d.hb:SetAlpha(0.65) end
		end
		if d.active then
			local slot, barX = CT:ColumnSlotAtCursor(cx)
			d.slot = slot
			if barX and CT.colInsertBar then
				CT.colInsertBar:ClearAllPoints()
				CT.colInsertBar:SetPoint("TOPLEFT", hdr, "TOPLEFT", barX, -2)
				CT.colInsertBar:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", barX, 2)
				CT.colInsertBar:Show()
			end
		end
	end)
	self.colDragDriver = colDriver

	self.colHeaders = {}
	self.colHeadersByKey = {}
	for i, col in ipairs(COLS) do
		local hb = CreateFrame("Button", nil, hdr)
		hb:SetHeight(26)
		hb.col = col
		local fs = hb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", col.key == "recipe" and 26 or 6, 0)
		fs:SetPoint("RIGHT", -8, 0)
		fs:SetJustifyH(col.align)
		fs:SetTextColor(unpack(C.bronze))
		fs:SetText(col.label)
		hb.text = fs

		-- Right-edge divider + drag grip to resize this column
		local grip = CreateFrame("Button", nil, hb)
		grip:SetWidth(7)
		grip:SetPoint("TOPRIGHT", hb, "TOPRIGHT", 3, 0)
		grip:SetPoint("BOTTOMRIGHT", hb, "BOTTOMRIGHT", 3, 0)
		if grip.SetFrameLevel then grip:SetFrameLevel((hb:GetFrameLevel() or 1) + 4) end
		local divTex = grip:CreateTexture(nil, "ARTWORK")
		divTex:SetWidth(1)
		divTex:SetPoint("TOP", grip, "TOP", 0, -5)
		divTex:SetPoint("BOTTOM", grip, "BOTTOM", 0, 5)
		divTex:SetColorTexture(0.79, 0.64, 0.42, 0.28)
		grip.divTex = divTex
		grip:SetScript("OnEnter", function() divTex:SetColorTexture(0.95, 0.79, 0.37, 0.90) end)
		grip:SetScript("OnLeave", function() divTex:SetColorTexture(0.79, 0.64, 0.42, 0.28) end)
		grip:SetScript("OnMouseDown", function(self, btn)
			if btn and btn ~= "LeftButton" then return end
			self.resizing = true
			self.startX = CursorX() or 0
			self.startW = CT:GetColumnWidth(col.key)
			self:SetScript("OnUpdate", function(g)
				if not g.resizing then g:SetScript("OnUpdate", nil); return end
				local cx = CursorX()
				if cx then
					CT:SetColumnWidth(col.key, g.startW + (cx - g.startX))
				end
			end)
		end)
		grip:SetScript("OnMouseUp", function(self)
			self.resizing = false
			self:SetScript("OnUpdate", nil)
		end)
		hb.resizeGrip = grip

		hb:SetScript("OnEnter", function(self)
			if CT.colDrag and CT.colDrag.active then return end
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
		if hb.RegisterForClicks then hb:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
		hb:SetScript("OnMouseDown", function(self, btn)
			if btn and btn ~= "LeftButton" then return end
			CT.colDrag = { hb = self, key = col.key, startX = CursorX(), active = false }
			if CT.colDragDriver then CT.colDragDriver:Show() end
		end)
		hb:SetScript("OnMouseUp", function()
			if CT.colDrag then CT:EndColumnDrag() end
		end)

		if col.sort then
			hb:SetScript("OnClick", function(self, button)
				if button == "RightButton" then
					CT:ToggleColumnsMenu(self)
					return
				end
				if CT.suppressNextHeaderClick then
					CT.suppressNextHeaderClick = false
					return
				end
				local sk = col.sort
				if NS.db.craftSortKey == sk then
					NS.db.craftSortAsc = not NS.db.craftSortAsc
				else
					NS.db.craftSortKey = sk
					NS.db.craftSortAsc = (sk == "name" or sk == "prof" or sk == "cdDays")
				end
				-- v1.1.0: "Sort by profit" stays checked only while sorting by profit, highest first
				CT:GetCraftFilters().sortByProfit = (NS.db.craftSortKey == "profit" and not NS.db.craftSortAsc) or false
				CT:Refresh()
			end)
		end
		self.colHeaders[i] = hb
		self.colHeadersByKey[col.key] = hb
	end

	local listArea = CreateFrame("Frame", nil, gridBox)
	-- v1.1.0: inner padding so rows/stars never sit tight against the list box border
	listArea:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 3, -2)
	listArea:SetPoint("BOTTOMRIGHT", gridBox, "BOTTOMRIGHT", -18, 6)
	listArea:EnableMouseWheel(true)
	listArea:EnableMouse(true)
	listArea:SetScript("OnMouseUp", function() CT:ClearSelection() end)
	self.listArea = listArea
	if listArea.SetClipsChildren then listArea:SetClipsChildren(true) end -- keep rows from drawing past the list edge
	if gridBox.SetClipsChildren then gridBox:SetClipsChildren(true) end -- keep rows from drawing past the list edge

	local slider = CreateFrame("Slider", "UmbralMarketCraftsSlider", gridBox, "UIPanelScrollBarTemplate")
	slider:SetPoint("TOPRIGHT", -2, -44)
	slider:SetPoint("BOTTOMRIGHT", -2, 18)
	slider:SetMinMaxValues(0, 0)
	-- pixel-based list: arrow buttons move one row (was 1px, which felt stuck)
	slider:SetValueStep(ARROW_STEP)
	if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(false) end
	slider:SetScript("OnValueChanged", function(_, value)
		local v = floor((value or 0) + 0.5)
		if v ~= CT.scrollOffset then
			CT.scrollOffset = v
			CT:RenderVisibleRows()
		end
	end)
	slider:SetValue(0)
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

function CT:GetColumnOrder()
	local raw = NS.db and NS.db.craftsColOrder
	local order = NS.NormalizeCraftsColOrder and NS.NormalizeCraftsColOrder(raw) or nil
	if not order then
		order = {}
		for i, c in ipairs(COLS) do order[i] = c.key end
	end
	if NS.db then NS.db.craftsColOrder = order end
	return order
end

function CT:GetColumnWidth(key)
	local def = COL_BY_KEY[key]
	local fallback = (def and def.w) or 90
	local saved = NS.db and NS.db.craftsColWidths and tonumber(NS.db.craftsColWidths[key])
	local w = saved or fallback
	if def then w = max(def.minW or 48, min(def.maxW or 420, w)) end
	return floor(w + 0.5)
end

function CT:SetColumnWidth(key, width)
	local def = COL_BY_KEY[key]
	if not def then return false end
	local w = floor(max(def.minW or 48, min(def.maxW or 420, tonumber(width) or def.w)) + 0.5)
	if NS.db then
		if type(NS.db.craftsColWidths) ~= "table" then NS.db.craftsColWidths = {} end
		NS.db.craftsColWidths[key] = w
	end
	self:LayoutColumns()
	if self.RenderVisibleRows then self:RenderVisibleRows() end
	return true
end

-- `slot` is an insertion slot among the VISIBLE columns (1 = before the first visible column,
-- #visible + 1 = after the last). Hidden columns keep their saved positions.
function CT:MoveColumnToSlot(key, slot)
	local order = self:GetColumnOrder()
	local from
	for i, k in ipairs(order) do if k == key then from = i; break end end
	if not from or not slot then return false end
	local visIdx = {}
	for i, k in ipairs(order) do
		if self:IsColumnVisible(k) then visIdx[#visIdx + 1] = i end
	end
	if #visIdx < #order then
		if slot <= #visIdx then slot = visIdx[slot] else slot = #order + 1 end
	end
	local to = slot
	if from < slot then to = slot - 1 end
	to = max(1, min(#order, to))
	if to == from then return false end
	table.remove(order, from)
	table.insert(order, to, key)
	if NS.db then NS.db.craftsColOrder = order end
	self:LayoutColumns()
	if self.RenderVisibleRows then self:RenderVisibleRows() end
	return true
end

function CT:ColumnSlotAtCursor(cx)
	local left = self.hdr and self.hdr.GetLeft and self.hdr:GetLeft()
	if not (cx and left and self.orderedColX) then return nil, nil end
	local relX = cx - left
	for i, info in ipairs(self.orderedColX) do
		if relX < info.x + info.w * 0.5 then
			return i, info.x
		end
	end
	local last = self.orderedColX[#self.orderedColX]
	return #self.orderedColX + 1, last and (last.x + last.w - 2) or 0
end

function CT:EndColumnDrag()
	local d = self.colDrag
	self.colDrag = nil
	if self.colDragDriver then self.colDragDriver:Hide() end
	if self.colInsertBar then self.colInsertBar:Hide() end
	if not d then return end
	if d.hb and d.hb.SetAlpha then d.hb:SetAlpha(1) end
	if d.active and d.slot then
		self.suppressNextHeaderClick = true
		self:MoveColumnToSlot(d.key, d.slot)
	end
end

-- Column visibility, saved in NS.db.craftsHiddenCols = { [key] = true }. Any column (Recipe included)
-- can be hidden as long as at least one column stays visible.
function CT:GetHiddenColumns()
	local db = NS.db
	if type(db) ~= "table" then return {} end
	local h = db.craftsHiddenCols
	if type(h) ~= "table" then h = {}; db.craftsHiddenCols = h end
	for k in pairs(h) do
		if not COL_BY_KEY[k] or not h[k] then h[k] = nil end
	end
	local vis = 0
	for _, c in ipairs(COLS) do if not h[c.key] then vis = vis + 1 end end
	if vis == 0 then for k in pairs(h) do h[k] = nil end end -- never leave the table with no columns
	return h
end

function CT:IsColumnVisible(key)
	return not self:GetHiddenColumns()[key]
end

function CT:CountVisibleColumns()
	local h, n = self:GetHiddenColumns(), 0
	for _, c in ipairs(COLS) do if not h[c.key] then n = n + 1 end end
	return n
end

function CT:GetVisibleColumnOrder()
	local out = {}
	for _, k in ipairs(self:GetColumnOrder()) do
		if self:IsColumnVisible(k) then out[#out + 1] = k end
	end
	return out
end

-- Returns false (and changes nothing) when hiding would leave zero visible columns.
function CT:SetColumnVisible(key, visible)
	if not COL_BY_KEY[key] then return false end
	local h = self:GetHiddenColumns()
	if not visible then
		if not h[key] and self:CountVisibleColumns() <= 1 then return false end
		h[key] = true
	else
		h[key] = nil
	end
	self:ApplyColumnLayout()
	return true
end

function CT:ApplyColumnLayout()
	self:LayoutColumns()
	if self.RenderVisibleRows then self:RenderVisibleRows() end
	self:RefreshColumnsMenu()
end

function CT:LayoutColumns()
	if not self.hdr or not self.colHeaders then return end
	local totalW = self.hdr:GetWidth()
	if not totalW or totalW < 300 then return end
	local order = self:GetVisibleColumnOrder()
	local hidden = self:GetHiddenColumns()
	local anyHidden = next(hidden) ~= nil
	local recipeVis = not hidden.recipe
	local hasCustomW = NS.db and type(NS.db.craftsColWidths) == "table" and next(NS.db.craftsColWidths) ~= nil
	local fixed = 0
	for _, key in ipairs(order) do
		if key ~= "recipe" then fixed = fixed + self:GetColumnWidth(key) end
	end
	local scale = 1
	local RECIPE_MIN = 170
	if not hasCustomW and recipeVis and totalW - fixed < RECIPE_MIN then
		scale = max(0.82, (totalW - RECIPE_MIN) / max(1, fixed))
	end
	local widthsByKey = {}
	for _, key in ipairs(order) do
		if key == "recipe" then
			if hasCustomW and NS.db.craftsColWidths.recipe then
				widthsByKey[key] = self:GetColumnWidth(key)
			else
				widthsByKey[key] = max(120, floor(totalW - fixed * scale + 0.5))
			end
		else
			widthsByKey[key] = floor(self:GetColumnWidth(key) * scale + 0.5)
		end
	end
	-- Some columns hidden: fit the remaining visible columns exactly to the table width so there is
	-- no empty strip on the right and nothing runs past the edge.
	if anyHidden and #order > 0 then
		local sum, minSum = 0, 0
		for _, key in ipairs(order) do
			sum = sum + widthsByKey[key]
			minSum = minSum + (COL_BY_KEY[key].minW or 48)
		end
		if sum < totalW then
			if recipeVis and not (hasCustomW and NS.db.craftsColWidths.recipe) then
				widthsByKey.recipe = widthsByKey.recipe + (totalW - sum)
			else
				for _, key in ipairs(order) do
					widthsByKey[key] = widthsByKey[key] * totalW / sum
				end
			end
		elseif sum > totalW then
			if minSum < totalW then
				local excess, slack = sum - totalW, sum - minSum
				for _, key in ipairs(order) do
					local m = COL_BY_KEY[key].minW or 48
					widthsByKey[key] = widthsByKey[key] - excess * max(0, widthsByKey[key] - m) / slack
				end
			else
				for _, key in ipairs(order) do
					widthsByKey[key] = (COL_BY_KEY[key].minW or 48) * totalW / minSum
				end
			end
		end
		local rsum, widest = 0, order[1]
		for _, key in ipairs(order) do
			widthsByKey[key] = floor(widthsByKey[key] + 0.5)
			rsum = rsum + widthsByKey[key]
			if widthsByKey[key] > widthsByKey[widest] then widest = key end
		end
		if minSum <= totalW then widthsByKey[widest] = widthsByKey[widest] + (totalW - rsum) end
	end
	local x = 0
	self.colX = {}
	self.colXByKey = {}
	self.orderedColX = {}
	local widths = {}
	for oi, key in ipairs(order) do
		local w = widthsByKey[key] or 80
		local hb = self.colHeadersByKey and self.colHeadersByKey[key]
		if hb then
			hb:ClearAllPoints()
			hb:SetPoint("TOPLEFT", x, 0)
			hb:SetWidth(w)
			hb:Show()
			if hb.resizeGrip then hb.resizeGrip:Show() end
		end
		local info = { x = x, w = w, key = key }
		self.colXByKey[key] = info
		self.orderedColX[oi] = info
		x = x + w
	end
	for _, col in ipairs(COLS) do
		if hidden[col.key] then
			local hb = self.colHeadersByKey and self.colHeadersByKey[col.key]
			if hb then
				hb:Hide()
				if hb.resizeGrip then hb.resizeGrip:Hide() end
			end
		end
	end
	for i, col in ipairs(COLS) do
		self.colX[i] = self.colXByKey[col.key]
		widths[i] = self.colX[i] and self.colX[i].w or col.w
	end
	self.colWidths = widths
	self.hiddenCols = hidden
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
	if not E.ready then
		-- No snapshot for the selected house: clear recipe rows, section headers, counts, and detail
		self.display = {}
		self.selected = nil
		self.cdCount, self.craftCount = 0, 0
		for _, row in ipairs(self.rows or {}) do if row then row.data = nil; row:Hide() end end
		for _, hdr in ipairs(self.headers or {}) do if hdr then hdr:Hide() end end
		if self.countLbl then self.countLbl:SetText("0 recipes") end
		if self.emptyLbl then
			self.emptyLbl:SetText("No price data for the selected auction house yet.")
			self.emptyLbl:Show()
		end
		if self.summary then self.summary:SetText("") end
		if self.slider then
			self.scrollOffset = 0
			self.slider:SetMinMaxValues(0, 0)
			self.slider:SetValue(0)
		end
		if self.UpdateDetail then pcall(self.UpdateDetail, self) end
		return
	end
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
	-- v1.1.0: Filters dropdown (Vendor net re-prices rows, Profitable only / Hide < 1 sold/day filter them)
	local cf = self:GetCraftFilters()
	self:ApplyVendorNet(all, cf.vendorNet == true)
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
		local okFilter = true
		if cf.profitableOnly and not (type(r.profit) == "number" and r.profit > 0) then okFilter = false end
		if cf.hideLowSold and (r.spd or 0) < 1 then okFilter = false end
		if okProf and okQ and okKnown and okFilter then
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
	self:UpdateFiltersButton()

	if #cds + #crafts == 0 then
		if knownMode and showKnown and prof ~= "all" and NS.ProfHasKnownRecipes and not NS.ProfHasKnownRecipes(prof)
			and not (NS.PlayerHasProfession and NS.PlayerHasProfession(prof) == false) then
			-- v1.0.4: this profession has not been scanned on this character yet
			self.emptyLbl:SetText("Open your " .. prof .. " window once so Tradewind can scan your known recipes.")
		elseif knownMode and showKnown and prof == "all" and NS.ProfHasKnownRecipes and (function()
				for _, p in ipairs(self.profOrder or {}) do
					if not NS.ProfHasKnownRecipes(p) and not (NS.PlayerHasProfession and NS.PlayerHasProfession(p) == false) then return true end
				end
				return false
			end)() and not (function()
				for _, p in ipairs(self.profOrder or {}) do if NS.ProfHasKnownRecipes(p) then return true end end
				return false
			end)() then
			self.emptyLbl:SetText("Open a profession window once so Tradewind can scan your known recipes.")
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
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	-- v1.1.0 revamp: double-click no longer jumps to the chart; use the View Chart button.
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
	local byKey = self.colXByKey
	if not byKey then return end
	local hidden = self.hiddenCols or (self.GetHiddenColumns and self:GetHiddenColumns()) or {}
	local rc = byKey.recipe
	local recipeShown = rc ~= nil and not hidden.recipe
	if row.star then row.star:SetShown(recipeShown) end
	if row.icon then row.icon:SetShown(recipeShown) end
	if row.nameTxt then row.nameTxt:SetShown(recipeShown) end
	if recipeShown then
		if row.star then
			row.star:ClearAllPoints()
			row.star:SetPoint("LEFT", row, "LEFT", rc.x + 4, 0)
		end
		if row.icon then
			row.icon:ClearAllPoints()
			row.icon:SetPoint("LEFT", row, "LEFT", rc.x + 26, 0)
		end
		if row.nameTxt then
			row.nameTxt:ClearAllPoints()
			row.nameTxt:SetPoint("LEFT", row, "LEFT", rc.x + 55, 0)
			row.nameTxt:SetWidth(max(40, rc.w - 61))
		end
	end
	local map = {
		prof = row.profTxt, cd = row.cdTxt, mats = row.matsTxt, sell = row.sellTxt,
		profit = row.profitTxt, margin = row.marginTxt, ppd = row.ppdTxt, spd = row.spdTxt,
	}
	for _, col in ipairs(COLS) do
		local fs = map[col.key]
		local c = byKey[col.key]
		if fs then fs:SetShown(c ~= nil and not hidden[col.key]) end
		if fs and c and not hidden[col.key] then
			fs:ClearAllPoints()
			if col.align == "RIGHT" then
				fs:SetPoint("RIGHT", row, "LEFT", c.x + c.w - 6, 0)
			elseif col.align == "CENTER" then
				fs:SetPoint("CENTER", row, "LEFT", c.x + c.w / 2, 0)
			else
				fs:SetPoint("LEFT", row, "LEFT", c.x + 6, 0)
			end
			fs:SetWidth(max(20, c.w - 12))
		end
	end
end

function CT:RenderVisibleRows()
	if not self.frame or not self.colX then return end
	local listH = self.listArea:GetHeight() or 300
	local disp = self.display or {}

	-- total content height -> scroll range in pixels
	local totalH = 0
	for _, d in ipairs(disp) do totalH = totalH + EntryHeight(d) end
	local maxOff = max(0, totalH + BOTTOM_SCROLL_PAD - listH)
	if totalH <= listH then maxOff = 0 end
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
	while idx <= #disp and cursor < listH - 0.5 do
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
			-- star:Update() may re-show the star; keep it hidden while the Recipe column is hidden
			if self.hiddenCols and self.hiddenCols.recipe and row.star then row.star:Hide() end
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
	local hi = max(0, totalH + BOTTOM_SCROLL_PAD - listH)
	if totalH <= listH then hi = 0 end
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
			-- v1.1.0: filters must not hide the recipe we are jumping to
			if NS.db then NS.db.craftsKnownMode = false end
			local cf = self.GetCraftFilters and self:GetCraftFilters()
			if cf then cf.profitableOnly = false; cf.hideLowSold = false end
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

function CT:GetQueueQtyInput()
	local n = self.queueQtyBox and tonumber(self.queueQtyBox:GetText()) or self.queueQty
	n = floor(tonumber(n) or 1)
	if n < 1 then n = 1 end
	if n > 9999 then n = 9999 end
	return n
end

function CT:SetQueueQtyInput(n)
	n = floor(tonumber(n) or 1)
	if n < 1 then n = 1 end
	if n > 9999 then n = 9999 end
	self.queueQty = n
	if self.queueQtyBox then self.queueQtyBox:SetText(tostring(n)) end
end

function CT:UpdateQueueBadge()
	local it = self.selected
	local n = 0
	if it and it.id and NS.CraftQueue and NS.CraftQueue.GetCount then n = NS.CraftQueue:GetCount(it) or 0 end
	if self.detSub and self.detSubBase and it then
		self.detSub:SetText(self.detSubBase .. (n > 0 and ("  |cff33cccc· Queued: " .. tostring(n) .. "|r") or ""))
	end
	if self.queueCraftBtn and self.queueCraftBtn.SetAlpha then
		local ok = false
		if it and NS.CraftQueue and NS.CraftQueue.CanCraftSelected then ok = select(1, NS.CraftQueue:CanCraftSelected(it)) and true or false end
		self.queueCraftBtn:SetAlpha(ok and 1 or 0.55)
	end
	if self.queueInfo then
		local cq = it and NS.CraftQueue and NS.CraftQueue.GetCraftableCount and NS.CraftQueue:GetCraftableCount(it) or nil
		if cq then
			local col = (tonumber(cq) or 0) > 0 and "|cff8fd494" or "|cff8f8472"
			self.queueInfo:SetText(col .. tostring(cq) .. " craftable|r")
		else
			self.queueInfo:SetText("")
		end
	end
end

function CT:UpdateQueueToggle()
	local b = self.queueToggleBtn
	if not b then return end
	local n = NS.CraftQueue and NS.CraftQueue.TotalQueuedCount and NS.CraftQueue:TotalQueuedCount() or 0
	b:SetText(n > 0 and ("Queue (" .. tostring(n) .. ")") or "Queue")
	local shown = NS.CraftQueue and NS.CraftQueue.IsMainQueueShown and NS.CraftQueue:IsMainQueueShown()
	if b.SetActive then b:SetActive(shown and true or false) end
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
	if self.viewChartBtn then self.viewChartBtn:SetShown(it ~= nil and it.id ~= nil) end
	if self.queueBar then self.queueBar:SetShown(it ~= nil and it.id ~= nil) end
	if self.queueInfo then self.queueInfo:SetShown(it ~= nil and it.id ~= nil) end
	if self.detailDivider then self.detailDivider:SetShown(it ~= nil) end
	if self.queueQtyBox and it ~= self.qtyInputFor then
		self.qtyInputFor = it
		self:SetQueueQtyInput(1)
	end
	self:UpdateQueueBadge()
	if not it then
		self.matsShown = 0
		self:LayoutMats()
		self:UpdateSourcePanel()
		self.detIcon:SetItem(nil, 1)
		self.detTitle:SetText("|cff978a73Select a recipe to see its breakdown|r")
		self.detSub:SetText("")
		if self.profitBanner then self.profitBanner:Hide() end
		if self.kpiStrip then self.kpiStrip:Hide() end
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
	self.detSubBase = (it.prof or "") .. "  |  " .. CDLong(it.cdDays) .. prodLine
	self.detSub:SetText(self.detSubBase)
	self:UpdateQueueBadge()
	self:UpdateProfitPanel(it)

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
		local vtag = m.vendor and " |cff8fd494(vendor)|r" or ""
		mb.sub:SetText(NS.FormatMoney(m.unit, true) .. vtag .. " |cff6e6354ea|r  =  " .. NS.FormatMoney(m.total, true))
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
function CT:InvalidateCache()
	recipeItemByName = nil
	self.selected = nil
end

local function FindRecipeItem(row)
	local raw = NS.GetMarketData()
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
			if NS.GetPreferredPrice and ((NS.UsesCustomOrStalePriceSource and NS.UsesCustomOrStalePriceSource()) or (NS.IsDefaultPriceSources and not NS.IsDefaultPriceSources())) then
				local ok, p = pcall(NS.GetPreferredPrice, rit.id, rit.mkt)
				price = (ok and type(p) == "number" and p > 0) and p or nil
			end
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
local TOON_MENU_W = 300 -- fits "First Surname" RP names plus professions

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
	-- sizes to fit multi-word RP names ("Toons: Character Name  v") without clipping
	local w = max(96, (b.text:GetStringWidth() or 70) + 22)
	b:SetWidth(min(w, 280))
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
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Toons", 0.953, 0.788, 0.373)
		GameTooltip:AddLine("Choose which of your characters' known recipes count in Known / Not Known.", 0.92, 0.89, 0.82, true)
		GameTooltip:AddLine("Each alt is added the first time you log into it with Tradewind.", 0.6, 0.55, 0.45, true)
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

-- v1.1.0: recipe row that produces itemID (prefers one the selected characters know).
function CT:FindRecipeForItem(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil end
	local best
	for _, r in ipairs(self:GetAllRows() or {}) do
		if r.id == itemID then
			if NS.IsCraftKnown and NS.IsCraftKnown(r) == true then return r end
			best = best or r
		end
	end
	return best
end

-- True when some recipe producing itemID is known (same lookup as the Crafts Known filter).
function CT:HasKnownRecipeForItem(itemID)
	itemID = tonumber(itemID)
	if not itemID or not NS.IsCraftKnown then return false end
	for _, r in ipairs(self:GetAllRows() or {}) do
		if r.id == itemID and NS.IsCraftKnown(r) == true then return true end
	end
	return false
end

-- ---------------------------------------------------------------------------
-- v1.1.0: Filters dropdown (UmbralMarketDB.craftFilters)
-- ---------------------------------------------------------------------------
local FILTER_DEFAULTS = { sortByProfit = false, profitableOnly = false, vendorNet = false, hideLowSold = false }
local FILTER_KEYS = { "sortByProfit", "profitableOnly", "vendorNet", "hideLowSold" }

function CT:GetCraftFilters()
	if type(NS.db) ~= "table" then NS.db = {} end
	local cf = NS.db.craftFilters
	if type(cf) ~= "table" then cf = {}; NS.db.craftFilters = cf end
	for k, v in pairs(FILTER_DEFAULTS) do
		if type(cf[k]) ~= "boolean" then cf[k] = v end
	end
	return cf
end

function CT:CountActiveFilters()
	local cf = self:GetCraftFilters()
	local n = 0
	for _, k in ipairs(FILTER_KEYS) do if cf[k] then n = n + 1 end end
	return n
end

function CT:UpdateFiltersButton()
	local b = self.filtersBtn
	if not b then return end
	local n = self:CountActiveFilters()
	b.text:SetText(n > 0 and ("Filters (" .. n .. ") v") or "Filters v")
	b:SetWidth(max(52, (b.text:GetStringWidth() or 40) + 20))
	local open = self.filtersMenu and self.filtersMenu:IsShown()
	b:SetActive(n > 0 or open)
end

-- Vendor sell price per unit from the item data (nil while unknown / not loaded).
local vendorSellCache, vendorSellAsked = {}, {}
function CT:GetVendorSellPrice(id)
	id = tonumber(id)
	if not id then return nil end
	local c = vendorSellCache[id]
	if c ~= nil then return c > 0 and c or nil end
	local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if type(fn) ~= "function" then return nil end
	local ok, name, _, _, _, _, _, _, _, _, _, sell = pcall(fn, id)
	if ok and name then
		vendorSellCache[id] = (type(sell) == "number" and sell > 0) and sell or 0
		return vendorSellCache[id] > 0 and vendorSellCache[id] or nil
	end
	if not vendorSellAsked[id] and C_Item and C_Item.RequestLoadItemDataByID then
		vendorSellAsked[id] = true
		pcall(C_Item.RequestLoadItemDataByID, id)
	end
	return nil
end

local VENDOR_FIELDS = { "matsCost", "sellTotal", "profit", "profitPerDay", "margin", "priceMissing" }

-- Vendor net ON: reagents priced at min(AH, vendor buy), crafted item sold to the vendor when that
-- beats AH after the 5% cut. Base (AH) values are kept on the row and restored when turned OFF.
function CT:ApplyVendorNet(rows, on)
	local hasLive = NS.GetLivePrice and (NS.UmbralScan and NS.UmbralScan:GetLastScan() or 0) > 0
	-- v1.1.0: Price Sources priority. With the default order this is exactly the old live/snapshot logic.
	local pref = NS.GetPreferredPrice
	local custom = pref ~= nil and ((NS.UsesCustomOrStalePriceSource ~= nil and NS.UsesCustomOrStalePriceSource()) or (NS.IsDefaultPriceSources ~= nil and not NS.IsDefaultPriceSources()))
	local function PrefAH(id, base)
		if not pref or not id then return nil end
		local ok, p = pcall(pref, id, base)
		if ok and type(p) == "number" and p > 0 then return p end
		return nil
	end
	for _, r in ipairs(rows or {}) do
		if on or hasLive or custom then
			if not r._ahBase then
				local base = { mats = {} }
				for _, k in ipairs(VENDOR_FIELDS) do base[k] = r[k] end
				for i, m in ipairs(r.matsDetail or {}) do base.mats[i] = { unit = m.unit, total = m.total } end
				r._ahBase = base
			end
			local base = r._ahBase
			local matsCost, matsOk = 0, true
			for i, m in ipairs(r.matsDetail or {}) do
				local bm = base.mats[i] or { unit = m.unit, total = m.total }
				local lp = hasLive and NS.GetLivePrice(m.id) or nil
				local ah = (lp and lp > 0) and lp or (bm.unit or 0)
				if custom then ah = PrefAH(m.id, bm.unit) or 0 end
				local unit, fromVendor = ah, false
				if on then
					local vb = NS.GetVendorBuyPrice and NS.GetVendorBuyPrice(m.id) or nil
					vb = tonumber(vb)
					if vb and vb > 0 and (ah <= 0 or vb < ah) then unit, fromVendor = vb, true end
				end
				if unit <= 0 then matsOk = false end
				m.unit, m.total, m.vendor = unit, unit * (m.qty or 1), fromVendor or nil
				matsCost = matsCost + m.total
			end
			local qty = r.craftQty or 1
			local liveSell = (hasLive and r.id) and NS.GetLivePrice(r.id) or nil
			local ahSellTotal = (liveSell and liveSell > 0) and (liveSell * qty) or base.sellTotal
			if custom and r.id then
				local ps = PrefAH(r.id, (base.sellTotal and base.sellTotal > 0) and (base.sellTotal / qty) or nil)
				ahSellTotal = ps and (ps * qty) or nil
			end
			local ahNet = ahSellTotal and ahSellTotal * 0.95 or nil
			local revenue, soldToVendor = ahNet, false
			if on then
				local vs = r.id and self:GetVendorSellPrice(r.id) or nil
				local vendorSale = vs and vs * qty or nil
				if vendorSale and (not ahNet or vendorSale > ahNet) then
					revenue, soldToVendor = vendorSale, true
				end
			end
			r.matsCost = matsOk and matsCost or nil
			r.sellTotal = soldToVendor and revenue or ahSellTotal
			if revenue and matsOk then
				r.profit = floor(revenue - matsCost + 0.5)
			else
				r.profit = nil
			end
			local cd = r.cdDays or 0
			r.profitPerDay = r.profit and (cd > 0 and floor(r.profit / cd + 0.5) or r.profit) or nil
			r.margin = (r.profit and r.matsCost and r.matsCost > 0) and (r.profit / r.matsCost) or nil
			r.priceMissing = not (revenue and matsOk) or nil
			r.vendorNet = on and true or nil
			r.soldToVendor = soldToVendor or nil
		elseif r._ahBase then
			local base = r._ahBase
			for _, k in ipairs(VENDOR_FIELDS) do r[k] = base[k] end
			for i, m in ipairs(r.matsDetail or {}) do
				local bm = base.mats[i]
				if bm then m.unit, m.total = bm.unit, bm.total end
				m.vendor = nil
			end
			r._ahBase = nil
			r.vendorNet, r.soldToVendor = nil, nil
		end
	end
end

function CT:SetCraftFilter(key, value)
	local cf = self:GetCraftFilters()
	if FILTER_DEFAULTS[key] == nil then return end
	value = value and true or false
	cf[key] = value
	if key == "sortByProfit" then
		if value then
			if NS.db.craftSortKey ~= "profit" or NS.db.craftSortAsc then
				cf.prevSortKey, cf.prevSortAsc = NS.db.craftSortKey, NS.db.craftSortAsc and true or false
			end
			NS.db.craftSortKey, NS.db.craftSortAsc = "profit", false
		elseif NS.db.craftSortKey == "profit" and not NS.db.craftSortAsc then
			if cf.prevSortKey then
				NS.db.craftSortKey = cf.prevSortKey
				NS.db.craftSortAsc = cf.prevSortAsc and true or false
			end
		end
	end
	self:Refresh()
	self:UpdateFiltersMenu()
end

local FILTER_MENU_ROWS = {
	{ key = "sortByProfit", label = "Sort by profit", tip = "Sort the list by profit, highest first. Clicking a column header sorts by that column instead." },
	{ key = "profitableOnly", label = "Profitable only", tip = "Hide recipes whose net profit is zero or less (or unknown)." },
	{ key = "vendorNet", label = "Vendor net", tip = "Price reagents at the vendor when the vendor is cheaper than the AH, and count selling the crafted item to a vendor when that beats the AH after the 5% cut." },
	{ key = "hideLowSold", label = "Hide < 1 sold/day", tip = "Hide recipes whose crafted item sells less than once a day." },
}

function CT:CreateFiltersMenu()
	if self.filtersMenu then return self.filtersMenu end
	local m = T.CreateFrame("Frame", "UmbralMarketCraftFiltersMenu", UIParent)
	m:SetSize(210, 4 * 24 + 34)
	m:SetFrameStrata("DIALOG")
	m:SetClampedToScreen(true)
	m:EnableMouse(true)
	T.SkinPanel(m, true)
	if m.SetBackdropColor then m:SetBackdropColor(0.06, 0.05, 0.04, 0.98) end
	local title = m:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	title:SetPoint("TOPLEFT", 12, -9)
	title:SetText("|cfff3c95fFilters|r")
	m.title = title
	m.rows = {}
	for i, def in ipairs(FILTER_MENU_ROWS) do
		local cb = CreateFrame("CheckButton", nil, m, "UICheckButtonTemplate")
		cb:SetSize(22, 22)
		cb:SetPoint("TOPLEFT", m, "TOPLEFT", 8, -(26 + (i - 1) * 24))
		local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", cb, "RIGHT", 3, 0)
		fs:SetText(def.label)
		fs:SetTextColor(unpack(C.text))
		cb.label = fs
		cb.filterKey = def.key
		cb:SetScript("OnClick", function(self)
			CT:SetCraftFilter(def.key, self:GetChecked() and true or false)
		end)
		cb:SetScript("OnEnter", function()
			fs:SetTextColor(unpack(C.gold))
			if GameTooltip then
				GameTooltip:SetOwner(cb, "ANCHOR_RIGHT")
				GameTooltip:SetText(def.label, 0.953, 0.788, 0.373)
				GameTooltip:AddLine(def.tip, 0.92, 0.89, 0.82, true)
				GameTooltip:Show()
			end
		end)
		cb:SetScript("OnLeave", function()
			fs:SetTextColor(unpack(C.text))
			if GameTooltip then GameTooltip:Hide() end
		end)
		m.rows[def.key] = cb
	end
	-- close on an outside click
	m:SetScript("OnUpdate", function(self)
		if type(IsMouseButtonDown) ~= "function" then return end
		local down = (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) and true or false
		if down and not self._wasDown then
			local overMenu = self.IsMouseOver and self:IsMouseOver()
			local overBtn = CT.filtersBtn and CT.filtersBtn.IsMouseOver and CT.filtersBtn:IsMouseOver()
			if not overMenu and not overBtn then self:Hide() end
		end
		self._wasDown = down
	end)
	m:SetScript("OnHide", function(self)
		self._wasDown = nil
		CT:UpdateFiltersButton()
	end)
	m:SetScript("OnShow", function() CT:UpdateFiltersButton() end)
	local function closeMenu() if m:IsShown() then m:Hide() end end
	if NS.UI and NS.UI.frame then NS.UI.frame:HookScript("OnHide", closeMenu) end
	if self.frame then self.frame:HookScript("OnHide", closeMenu) end
	m:Hide()
	self.filtersMenu = m
	if UISpecialFrames then tinsert(UISpecialFrames, "UmbralMarketCraftFiltersMenu") end
	return m
end

function CT:UpdateFiltersMenu()
	local m = self.filtersMenu
	if not m then return end
	local cf = self:GetCraftFilters()
	for key, cb in pairs(m.rows) do cb:SetChecked(cf[key] and true or false) end
end

function CT:ToggleFiltersMenu()
	local m = self:CreateFiltersMenu()
	if m:IsShown() then m:Hide(); return end
	m:ClearAllPoints()
	m:SetPoint("TOPRIGHT", self.filtersBtn, "BOTTOMRIGHT", 0, -3)
	self:UpdateFiltersMenu()
	m:Show()
end

-- Vendor sell prices that arrive later, or new recorded vendor prices: re-price while Vendor net is on.
if type(CreateFrame) == "function" then
	local ev = CreateFrame("Frame")
	pcall(ev.RegisterEvent, ev, "GET_ITEM_INFO_RECEIVED")
	pcall(ev.RegisterEvent, ev, "MERCHANT_SHOW")
	ev:SetScript("OnEvent", function(_, event, _, success)
		if event == "GET_ITEM_INFO_RECEIVED" then
			vendorSellCache = {}
			if success == false then return end
		end
		if CT.frame and CT.frame.IsShown and CT.frame:IsShown() and CT:GetCraftFilters().vendorNet then
			CT:Refresh(true)
		end
	end)
end

-- ---------------------------------------------------------------------------
-- v1.1.0 revamp: hero Profit banner + KPI strip
-- ---------------------------------------------------------------------------
local EMERALD = { 0.31, 0.82, 0.545 }
local CORAL = { 0.94, 0.48, 0.38 }

local function SignedProfit(v)
	if type(v) ~= "number" then return "|cff6e6354--|r" end
	if v > 0 then return "|cff4fd18b+" .. PlainMoney(v) .. "|r" end
	if v < 0 then return "|cfff07a62" .. PlainMoney(v) .. "|r" end
	return "|cffcdbfa7" .. PlainMoney(0) .. "|r"
end

local function AnyVendorMat(it)
	for _, m in ipairs(it.matsDetail or {}) do if m.vendor then return true end end
	return false
end

function CT:UpdateProfitPanel(it)
	local b = self.profitBanner
	if not b or not it then return end
	b:Show()
	if self.kpiStrip then self.kpiStrip:Show() end
	local p = it.profit
	local bg, edge, acc
	if type(p) == "number" and p > 0 then
		bg, edge, acc = { 0.06, 0.22, 0.14, 0.55 }, { EMERALD[1], EMERALD[2], EMERALD[3], 0.45 }, EMERALD
	elseif type(p) == "number" and p < 0 then
		bg, edge, acc = { 0.25, 0.08, 0.08, 0.55 }, { CORAL[1], CORAL[2], CORAL[3], 0.45 }, CORAL
	else
		bg, edge, acc = { 0.10, 0.09, 0.07, 0.55 }, { 0.79, 0.64, 0.42, 0.35 }, { 0.79, 0.64, 0.42 }
	end
	b.bg:SetColorTexture(bg[1], bg[2], bg[3], bg[4])
	for _, t in ipairs(b.edges) do t:SetColorTexture(edge[1], edge[2], edge[3], edge[4]) end
	b.accent:SetColorTexture(acc[1], acc[2], acc[3], 0.9)
	self.profitTone = (type(p) == "number" and p > 0 and "profit") or (type(p) == "number" and p < 0 and "loss") or "neutral"

	local isCD = it.isCD and it.cdDays and it.cdDays > 0
	-- v1.1.0: no "PROFIT / CRAFT" label inside the box (the hover tooltip still explains it)
	b.label:SetText("")
	b.label:Hide()
	b.isCooldownProfit = isCD and true or false
	b.value:SetText(SignedProfit(p))

	-- compact box: label, amount, margin pill. Cooldown profit/day moves into the hover tooltip.
	local pill = b.pill
	b.perDay:SetText("")
	b.perDay:Hide()
	pill:ClearAllPoints()
	pill:SetPoint("RIGHT", b, "RIGHT", -6, 0)
	b.cooldownPerDay = (isCD and type(it.profitPerDay) == "number") and it.profitPerDay or nil
	local m = it.margin
	if type(m) == "number" then
		local pct = m * 100
		if pct > 0 then
			pill.text:SetText(string.format("|cff4fd18b+%.0f%%|r", pct))
			pill.bg:SetColorTexture(EMERALD[1], EMERALD[2], EMERALD[3], 0.16)
		elseif pct < 0 then
			pill.text:SetText(string.format("|cfff07a62%.0f%%|r", pct))
			pill.bg:SetColorTexture(CORAL[1], CORAL[2], CORAL[3], 0.16)
		else
			pill.text:SetText("|cffcdbfa70%|r")
			pill.bg:SetColorTexture(0.6, 0.55, 0.45, 0.14)
		end
	else
		pill.text:SetText("|cff6e6354--|r")
		pill.bg:SetColorTexture(0.6, 0.55, 0.45, 0.10)
	end
	local showPct = (not NS.GetSetting) or (NS.GetSetting("showProfitMarginPct") ~= false)
	b.value:ClearAllPoints()
	b.value:SetJustifyH("CENTER")
	if showPct then
		b:SetWidth(160)
		pill:SetWidth(max(44, (pill.text:GetStringWidth() or 30) + 16))
		pill:Show()
		b.value:SetPoint("LEFT", b, "LEFT", 8, 0)
		b.value:SetPoint("RIGHT", pill, "LEFT", -6, 0)
	else
		pill:Hide()
		b:SetWidth(105)
		b.value:SetPoint("LEFT", b, "LEFT", 8, 0)
		b.value:SetPoint("RIGHT", b, "RIGHT", -8, 0)
	end

	-- KPI strip
	local K = self.kpiCells
	if not K then return end
	local matsTxt = NS.FormatMoney(it.matsCost, true)
	if it.vendorNet and AnyVendorMat(it) then matsTxt = matsTxt .. " |cff8fd494(vendor)|r" end
	K[1].label:SetText("MATS COST")
	K[1].value:SetText(matsTxt)

	if it.soldToVendor then
		K[2].label:SetText("SELL (VENDOR)")
		K[2].value:SetText(NS.FormatMoney(it.sellTotal, true) .. " |cff8fd494(vendor)|r")
	else
		K[2].label:SetText("SELL (NET)")
		if it.sellTotal then
			K[2].value:SetText(NS.FormatMoney(floor(it.sellTotal * 0.95 + 0.5), true))
		else
			K[2].value:SetText("|cff6e6354--|r")
		end
	end

	local spd = it.spd or 0
	K[3].value:SetText((spd >= 100 and NS.FormatInt(spd) or string.format("%.1f", spd))
		.. string.format(" |cff8f8472(%d%%)|r", floor((it.sr or 0) * 100 + 0.5)))
	K[4].value:SetText(NS.FormatInt(it.qty or 0))

	local sell = K[2]
	sell.tipTitle = it.soldToVendor and "Sell (vendor)" or "Sell (net)"
	if it.soldToVendor then
		sell.tipLines = { "Sold to vendor: " .. PlainMoney(it.sellTotal or 0) }
	elseif it.sellTotal then
		local net = floor(it.sellTotal * 0.95 + 0.5)
		sell.tipLines = {
			"Gross: " .. PlainMoney(it.sellTotal),
			"5% AH cut: -" .. PlainMoney(it.sellTotal - net),
			"Net: " .. PlainMoney(net),
		}
	else
		sell.tipLines = { "No sale price known." }
	end
	K[3].tipTitle = "Sold / day"
	K[3].tipLines = { string.format("%.1f sold per day, %d%% sell rate", spd, floor((it.sr or 0) * 100 + 0.5)) }
end

-- ---------------------------------------------------------------------------
-- Columns menu (same look as the Auction House Columns menu): checkbox to show/hide,
-- < > to move, Reset Columns. Opened by the Columns button or right-clicking a header.
-- ---------------------------------------------------------------------------
local COLMENU_ROW_H = 24

function CT:CreateColumnsMenu()
	if self.colMenu then return self.colMenu end
	local m = T.CreateFrame("Frame", "UmbralMarketCraftColumnsMenu", UIParent)
	m:SetFrameStrata("DIALOG")
	m:SetClampedToScreen(true)
	m:EnableMouse(true)
	T.SkinPanel(m, true)
	if m.SetBackdropColor then m:SetBackdropColor(0.067, 0.055, 0.043, 0.99) end
	if m.SetBackdropBorderColor then m:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.6) end
	m:SetWidth(236)

	local title = m:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 12, -10)
	title:SetText("Columns")
	title:SetTextColor(unpack(C.gold))

	local hint = m:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", 12, -28)
	hint:SetText("Check to show. Use < > or drag headers.")
	hint:SetTextColor(unpack(C.textMuted))

	local close = CreateFrame("Button", nil, m)
	close:SetSize(18, 18)
	close:SetPoint("TOPRIGHT", -6, -6)
	local cx = close:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cx:SetPoint("CENTER")
	cx:SetText("x")
	cx:SetTextColor(unpack(C.textMuted))
	close:SetScript("OnClick", function() m:Hide() end)
	close:SetScript("OnEnter", function() cx:SetTextColor(unpack(C.gold)) end)
	close:SetScript("OnLeave", function() cx:SetTextColor(unpack(C.textMuted)) end)

	local top = 48
	m.rows = {}
	for i = 1, #COLS do
		local r = CreateFrame("Frame", nil, m)
		r:SetHeight(COLMENU_ROW_H)
		r:SetPoint("TOPLEFT", 8, -(top + (i - 1) * COLMENU_ROW_H))
		r:SetPoint("TOPRIGHT", -8, -(top + (i - 1) * COLMENU_ROW_H))
		local hl = r:CreateTexture(nil, "BACKGROUND")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.025 or 0)

		local cb = CreateFrame("Button", nil, r)
		cb:SetSize(16, 16)
		cb:SetPoint("LEFT", 4, 0)
		local box = cb:CreateTexture(nil, "ARTWORK")
		box:SetAllPoints()
		box:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.55)
		local inner = cb:CreateTexture(nil, "BORDER")
		inner:SetPoint("TOPLEFT", 1, -1)
		inner:SetPoint("BOTTOMRIGHT", -1, 1)
		inner:SetColorTexture(0.05, 0.04, 0.03, 1)
		local mark = cb:CreateTexture(nil, "OVERLAY")
		mark:SetPoint("TOPLEFT", 4, -4)
		mark:SetPoint("BOTTOMRIGHT", -4, 4)
		mark:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 1)
		cb.mark = mark

		local lbl = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("LEFT", cb, "RIGHT", 8, 0)
		lbl:SetTextColor(unpack(C.text))
		r.label = lbl

		local right = T.CreatePill(r, ">", 18, nil)
		right:SetWidth(22)
		right:SetPoint("RIGHT", -4, 0)
		local left = T.CreatePill(r, "<", 18, nil)
		left:SetWidth(22)
		left:SetPoint("RIGHT", right, "LEFT", -4, 0)
		r.check, r.left, r.right = cb, left, right

		cb:SetScript("OnClick", function()
			local key = r.key
			if not key then return end
			CT:SetColumnVisible(key, not CT:IsColumnVisible(key))
			CT:RefreshColumnsMenu()
		end)
		cb:SetScript("OnEnter", function(self)
			if not GameTooltip then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			local key = r.key
			if key and CT:IsColumnVisible(key) and CT:CountVisibleColumns() <= 1 then
				GameTooltip:SetText("At least one column must stay shown", 0.953, 0.788, 0.373)
			else
				GameTooltip:SetText(key and CT:IsColumnVisible(key) and "Hide this column" or "Show this column", 0.953, 0.788, 0.373)
			end
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		left:SetScript("OnClick", function()
			if r.key and CT:MoveColumnBy(r.key, -1) then CT:ApplyColumnLayout() end
		end)
		right:SetScript("OnClick", function()
			if r.key and CT:MoveColumnBy(r.key, 1) then CT:ApplyColumnLayout() end
		end)
		m.rows[i] = r
	end

	local resetY = top + #COLS * COLMENU_ROW_H + 8
	local reset = T.CreatePill(m, "Reset Columns", 22, function()
		NS.ResetCraftsColumns()
		CT:ApplyColumnLayout()
	end)
	reset:SetPoint("BOTTOMLEFT", 10, 10)
	reset:SetPoint("BOTTOMRIGHT", -10, 10)
	m.resetBtn = reset
	m:SetHeight(resetY + 22 + 10)

	-- close on an outside click (same behavior as the Filters dropdown)
	m:SetScript("OnUpdate", function(self)
		if type(IsMouseButtonDown) ~= "function" then return end
		local down = (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) and true or false
		if down and not self._wasDown then
			local overMenu = self.IsMouseOver and self:IsMouseOver()
			local overBtn = CT.colBtn and CT.colBtn.IsMouseOver and CT.colBtn:IsMouseOver()
			local overHdr = false
			for _, hb in ipairs(CT.colHeaders or {}) do
				if hb.IsMouseOver and hb:IsShown() and hb:IsMouseOver() then overHdr = true; break end
			end
			if not overMenu and not overBtn and not overHdr then self:Hide() end
		end
		self._wasDown = down
	end)

	local function closeMenu()
		if m:IsShown() then m:Hide() end
		if CT.colBtn then CT.colBtn:SetActive(false) end
	end
	if NS.UI and NS.UI.frame then NS.UI.frame:HookScript("OnHide", closeMenu) end
	if self.frame then self.frame:HookScript("OnHide", closeMenu) end
	m:HookScript("OnHide", function(self)
		self._wasDown = nil
		if CT.colBtn then CT.colBtn:SetActive(false) end
	end)
	m:Hide()
	self.colMenu = m
	if UISpecialFrames then tinsert(UISpecialFrames, "UmbralMarketCraftColumnsMenu") end
	return m
end

-- Moves a column one slot left (-1) or right (+1) in the saved order.
function CT:MoveColumnBy(key, dir)
	local order = self:GetColumnOrder()
	local i
	for j, k in ipairs(order) do if k == key then i = j; break end end
	local j = i and (i + (dir < 0 and -1 or 1))
	if not i or not j or j < 1 or j > #order then return false end
	order[i], order[j] = order[j], order[i]
	if NS.db then NS.db.craftsColOrder = order end
	return true
end

function CT:RefreshColumnsMenu()
	local m = self.colMenu
	if not m then return end
	local order = self:GetColumnOrder()
	local nVis = self:CountVisibleColumns()
	for i, r in ipairs(m.rows) do
		local key = order[i]
		r.key = key
		local col = key and COL_BY_KEY[key]
		r.label:SetText(col and col.label or "")
		local vis = key and self:IsColumnVisible(key)
		r.check.mark:SetShown(vis and true or false)
		r.check:SetAlpha((vis and nVis <= 1) and 0.45 or 1)
		if not vis then r.label:SetTextColor(unpack(C.textMuted)) else r.label:SetTextColor(unpack(C.text)) end
		r.left:SetAlpha(i > 1 and 1 or 0.35)
		r.right:SetAlpha(i < #order and 1 or 0.35)
	end
end

function CT:ToggleColumnsMenu(anchor)
	local m = self:CreateColumnsMenu()
	if m:IsShown() then
		m:Hide()
		return
	end
	if self.filtersMenu and self.filtersMenu:IsShown() then self.filtersMenu:Hide() end
	m:ClearAllPoints()
	if anchor and anchor ~= self.colBtn and anchor.GetBottom then
		m:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
	else
		m:SetPoint("TOPRIGHT", self.colBtn or self.hdr, "BOTTOMRIGHT", 0, -4)
	end
	self:RefreshColumnsMenu()
	m:Show()
	if self.colBtn then self.colBtn:SetActive(true) end
end
