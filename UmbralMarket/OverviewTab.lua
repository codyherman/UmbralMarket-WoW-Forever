-- OverviewTab: Highlight tiles, filter pills, category chips, Excel-like resizable/sortable grid
-- with inline 7-day sparklines + green/red bubble dots, and interactive bottom Item Detail Pane.
local _, NS = ...
local OV = {}
NS.OverviewTab = OV

local C = NS.C
local T = NS.Theme
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local COLS = {
	{ key = "rank",  label = "#",            minW = 28,  align = "CENTER", sort = false },
	{ key = "item",  label = "Item",         minW = 140, align = "LEFT",   sort = "name" },
	{ key = "price", label = "Price Now",    minW = 74,  align = "RIGHT",  sort = "mkt" },
	{ key = "week",  label = "vs Week Mark", minW = 82,  align = "CENTER", sort = "pct" },
	{ key = "spark", label = "7-Day Trend",  minW = 88,  align = "CENTER", sort = false },
	{ key = "gpd",   label = "Gold / Day",   minW = 100, align = "RIGHT",  sort = "gpd" },
	{ key = "spd",   label = "Sold / Day",   minW = 58,  align = "RIGHT",  sort = "spd" },
	{ key = "sr",    label = "Sale %",       minW = 48,  align = "RIGHT",  sort = "sr" },
	{ key = "stock", label = "Stock / Flag", minW = 92,  align = "RIGHT",  sort = "hoursLeft" },
}

local SUB_VIEWS = {
	{ id = "all",       label = "All Markets" },
	{ id = "cheap",     label = "Cheap Today" },
	{ id = "dear",      label = "Goin' Up" },
	{ id = "biggest",   label = "Top Earners" },
	{ id = "selling",   label = "Selling Out" },
}

local RANGE_SECS = { ["24h"] = true, ["3d"] = true, ["7d"] = true, ["30d"] = true, ["1y"] = true }
local RANGE_BUTTONS = {
	{ id = "24h", label = "24h" },
	{ id = "3d",  label = "3d" },
	{ id = "7d",  label = "7d" },
	{ id = "30d", label = "30d" },
	{ id = "1y",  label = "1y" },
}

-- Two rows describe the same selection when id + name + row kind match
-- (cooldown/craft rows share the product item id but are distinct rows).
local function SameItem(a, b)
	if not a or not b then return false end
	return a.id == b.id and a.name == b.name and (a.isCooldownRow and true or false) == (b.isCooldownRow and true or false)
end
OV.SameItem = SameItem

-- Clickable favorite star (gold raid-marker star texture, always present in Classic-era clients).
-- The star is its own Button, so clicking it never selects / deselects the row underneath.
local function CreateStarButton(parent, size, getItemID)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(size, size)
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp") end
	local tex = b:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints()
	tex:SetTexture(NS.STAR_TEXTURE)
	b.tex = tex
	b.getItemID = getItemID
	function b:Update()
		local id = self.getItemID()
		self.itemID = id
		if not id then
			self:Hide()
			return
		end
		self:Show()
		NS.PaintStar(self.tex, NS.IsFavorite(id), self.hover)
	end
	b:SetScript("OnEnter", function(self)
		self.hover = true
		self:Update()
		if not self.itemID or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if NS.IsFavorite(self.itemID) then
			GameTooltip:SetText("Remove from Favorites", 1, 0.82, 0.1)
		else
			GameTooltip:SetText("Add to Favorites", 1, 0.82, 0.1)
		end
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function(self)
		self.hover = false
		self:Update()
		if GameTooltip then GameTooltip:Hide() end
		if self.onLeaveRestore then self.onLeaveRestore(self) end
	end)
	b:SetScript("OnClick", function(self)
		if not self.itemID then return end
		NS.ToggleFavorite(self.itemID)
		self:Update()
		if self:IsMouseOver() and GameTooltip and GameTooltip:IsOwned(self) then
			local enter = self:GetScript("OnEnter")
			if enter then enter(self) end
		end
	end)
	b:Update()
	return b
end
OV.CreateStarButton = CreateStarButton

-- Shared item tooltip + Shift-click link helpers (detail icon)
local function ItemLink(it)
	if it.link then return it.link end
	if GetItemInfo then
		local ok, _, link = pcall(GetItemInfo, it.id)
		if ok and link then return link end
	end
	return "item:" .. tostring(it.id)
end

local ROW_H = 34

-- Detail pane KPI grid geometry (left side of the 160px pane; the chart starts 16px to its right)
local KPI_X, KPI_TOP = 12, -54
local KPI_W, KPI_H, KPI_GAP = 134, 46, 6
local DETAIL_H = 212
local KPI_RIGHT = KPI_X + 3 * KPI_W + 2 * KPI_GAP -- 426
local VISIBLE_ROWS = 14

-- Column header hover help: short plain-English explanations for first-time users.
local HEADER_TIPS = {
	rank  = { "#", "Rank in the current sort order." },
	item  = { "Item", "Item name. Click the star to pin it to Favorites; click a row for its price chart." },
	price = { "Price Now", "Current lowest buyout on the Auction House." },
	week  = { "vs Week Mark", "How far today's price is above (green) or below (red) its 7-day average." },
	spark = { "7-Day Trend", "7-day price sparkline: green = rising, red = falling." },
	gpd   = { "Gold / Day", "Estimated daily gold volume traded (price x sold/day)." },
	spd   = { "Sold / Day", "Average units sold per day on the Auction House." },
	sr    = { "Sale %", "Percent of listed auctions that sell instead of expiring." },
	stock = { "Stock / Flag", "Current AH listing count, or hours of supply left when selling out." },
}
OV.HEADER_TIPS = HEADER_TIPS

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

local function HideHeaderTip(self)
	if GameTooltip then GameTooltip:Hide() end
end

function OV:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	self.frame = f
	self.searchText = ""
	self.detailMode = (NS.db and NS.db.chartRange) or "7d"
	if not RANGE_SECS[self.detailMode] then self.detailMode = "7d" end
	self.selectedItem = nil
	self.userCleared = false
	self.filtered = {}

	-- 1) Top Highlight Tiles Strip (5 rounded cards)
	local tileStrip = CreateFrame("Frame", nil, f)
	tileStrip:SetPoint("TOPLEFT", 0, 0)
	tileStrip:SetPoint("TOPRIGHT", 0, 0)
	tileStrip:SetHeight(68)
	self.tileStrip = tileStrip

	local tileDefs = {
		{ id = "biggest",      kicker = "BIGGEST MARKET", view = "biggest",   accent = C.gold },
		{ id = "bestCooldown", kicker = "BEST COOLDOWN",  view = "crafts",    accent = C.gold2 },
		{ id = "cheapToday",   kicker = "CHEAP TODAY",    view = "cheap",     accent = C.cheap },
		{ id = "dearToday",    kicker = "GOIN' UP",     view = "dear",      accent = C.dear },
		{ id = "sellingOut",   kicker = "SELLING OUT",    view = "selling",   accent = C.urgent },
	}
	self.tileCards = {}
	for i, def in ipairs(tileDefs) do
		local card = T.CreateFrame("Button", nil, tileStrip)
		T.SkinPanel(card, true)
		card.def = def

		local topBar = card:CreateTexture(nil, "ARTWORK")
		topBar:SetHeight(2)
		topBar:SetPoint("TOPLEFT", 6, -3)
		topBar:SetPoint("TOPRIGHT", -6, -3)
		topBar:SetColorTexture(def.accent[1], def.accent[2], def.accent[3], 0.75)

		local kicker = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		kicker:SetPoint("TOPLEFT", 10, -8)
		kicker:SetText(def.kicker)
		kicker:SetTextColor(unpack(C.bronze))

		local val = card:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		val:SetPoint("TOPLEFT", 10, -23)
		val:SetPoint("RIGHT", -8, 0)
		val:SetJustifyH("LEFT")
		val:SetWordWrap(false)
		card.val = val

		local sub = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		sub:SetPoint("BOTTOMLEFT", 10, 7)
		sub:SetPoint("RIGHT", -8, 0)
		sub:SetJustifyH("LEFT")
		sub:SetWordWrap(false)
		sub:SetTextColor(unpack(C.textMuted))
		card.sub = sub

		card:SetScript("OnEnter", function(self)
			self:SetBackdropBorderColor(def.accent[1], def.accent[2], def.accent[3], 0.85)
		end)
		card:SetScript("OnLeave", function(self)
			OV:ApplyTileBorder(self)
		end)
		card:SetScript("OnClick", function(self, button)
			-- v1.0.3: Shift-click links the card's item to chat / AH / TSM instead of jumping
			local it = self.item
			if it and NS.HandleShiftClick(it.id, it.name, button) then return end
			-- Jump straight to the card's item, clearing any filters that would hide it.
			OV:JumpToTile(self.def, self.item)
		end)
		self.tileCards[i] = card
	end

	-- 2) Sub-view filter pills + Search Box
	local bar1 = CreateFrame("Frame", nil, f)
	bar1:SetPoint("TOPLEFT", tileStrip, "BOTTOMLEFT", 0, -8)
	bar1:SetPoint("TOPRIGHT", tileStrip, "BOTTOMRIGHT", 0, -8)
	bar1:SetHeight(26)
	self.bar1 = bar1

	self.subButtons = {}
	local px = 0
	for _, sv in ipairs(SUB_VIEWS) do
		local viewId = sv.id -- captured per tab; never reassign the loop variable (v1.0.3 Cheap Today fix)
		local b = T.CreatePill(bar1, sv.label, 24, function()
			local target = viewId
			if NS.db.subView == viewId and viewId ~= "all" then
				target = "all" -- clicking the active view tab again returns to All Markets
			end
			NS.db.subView = target
			if target == "cheap" or target == "dear" then
				NS.db.sortKey = "impact"
				NS.db.sortAsc = false
			elseif target == "selling" then
				NS.db.sortKey = "hoursLeft"
				NS.db.sortAsc = true
			elseif target == "cooldowns" then
				NS.db.sortKey = "profit"
				NS.db.sortAsc = false
			else
				NS.db.sortKey = "gpd"
				NS.db.sortAsc = false
			end
			OV:Refresh()
		end)
		b:SetPoint("LEFT", px, 0)
		px = px + b:GetWidth() + 5
		self.subButtons[sv.id] = b
	end

	-- v1.0.2 toolbar: left = connected view tab strip, right = flush-right utility cluster
	-- (Columns | "N items" | Search), with clean empty space in between.
	local barLine = bar1:CreateTexture(nil, "ARTWORK")
	barLine:SetHeight(1)
	barLine:SetPoint("BOTTOMLEFT", 0, 0)
	barLine:SetPoint("BOTTOMRIGHT", 0, 0)
	barLine:SetColorTexture(C.lineMed[1], C.lineMed[2], C.lineMed[3], 0.7)

	local searchBox = T.CreateSearchBox(bar1, 185, 22, function(txt)
		self.searchText = txt:lower()
		self:RefreshRows()
	end)
	searchBox:SetPoint("RIGHT", 0, 1)
	self.searchBox = searchBox

	local countLbl = bar1:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	countLbl:SetPoint("RIGHT", searchBox, "LEFT", -10, 0)
	countLbl:SetTextColor(unpack(C.textMuted))
	self.countLbl = countLbl

	-- 3) Category chips bar
	local bar2 = CreateFrame("Frame", nil, f)
	bar2:SetPoint("TOPLEFT", bar1, "BOTTOMLEFT", 0, -5)
	bar2:SetPoint("TOPRIGHT", bar1, "BOTTOMRIGHT", 0, -5)
	bar2:SetHeight(22)
	self.bar2 = bar2

	self.catButtons = {}
	local catLine = bar2:CreateTexture(nil, "ARTWORK")
	catLine:SetHeight(1)
	catLine:SetPoint("BOTTOMLEFT", 0, 0)
	catLine:SetPoint("BOTTOMRIGHT", 0, 0)
	catLine:SetColorTexture(C.line[1], C.line[2], C.line[3], 0.6)
	local cx = 0
	for _, cat in ipairs(NS.CATEGORIES) do
		local b = T.CreatePill(bar2, cat.label, 20, function()
			if NS.db.category == cat.id and cat.id ~= "all" then
				NS.db.category = "all" -- clicking the active category again clears it
			else
				NS.db.category = cat.id
			end
			OV:Refresh()
		end)
		b:SetPoint("LEFT", cx, 0)
		cx = cx + b:GetWidth() + 4
		self.catButtons[cat.id] = b
	end

	-- v1.0.4: the Market Grid Favorites filter was removed; Favorites is its own top-level tab (FavoritesTab.lua).

	-- Columns button: opens the show/hide + reorder menu (also opened by right-clicking any column header)
	local colBtn = T.CreatePill(bar1, "Columns", 24, function(self)
		OV:ToggleColumnsMenu(self)
	end)
	colBtn:SetWidth(max(64, colBtn:GetWidth() - 6))
	colBtn:SetPoint("RIGHT", countLbl, "LEFT", -10, 1)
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

	-- 4) Bottom Item Detail Pane (212px tall since v1.1.0: roomier stock-chart style price chart)
	local detail = T.CreateFrame("Frame", nil, f)
	detail:SetPoint("BOTTOMLEFT", 0, 0)
	detail:SetPoint("BOTTOMRIGHT", 0, 0)
	detail:SetHeight(212)
	T.SkinPanel(detail, true)
	detail:EnableMouse(true)
	detail:SetScript("OnMouseUp", function() OV:ClearSelection() end)
	self.detail = detail

	self.detIcon = T.CreateItemIcon(detail, 34)
	self.detIcon:SetPoint("TOPLEFT", 12, -12)

	-- Hover the selected item's icon for its normal item tooltip; Shift-click links it in chat.
	local iconBtn = self.detIcon
	if iconBtn.EnableMouse then iconBtn:EnableMouse(true) end
	local function DetailItem()
		local it = OV.selectedItem
		if not it or not it.id then return nil end
		return it
	end
	local function ItemLink(it)
		if it.link then return it.link end
		if GetItemInfo then
			local ok, _, link = pcall(GetItemInfo, it.id)
			if ok and link then return link end
		end
		return "item:" .. tostring(it.id)
	end
	iconBtn:SetScript("OnEnter", function(self)
		local it = DetailItem()
		if not it or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		local ok = false
		if GameTooltip.SetItemByID then ok = pcall(GameTooltip.SetItemByID, GameTooltip, it.id) end
		if not ok and GameTooltip.SetHyperlink then ok = pcall(GameTooltip.SetHyperlink, GameTooltip, ItemLink(it)) end
		if ok then GameTooltip:Show() else GameTooltip:Hide() end
	end)
	iconBtn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	iconBtn:SetScript("OnMouseUp", function(_, button)
		local it = DetailItem()
		if not it or button ~= "LeftButton" then return end
		NS.HandleShiftClick(it.id, it.name, button)
	end)


	self.detTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.detTitle:SetPoint("TOPLEFT", self.detIcon, "TOPRIGHT", 10, 2)
	self.detTitle:SetWidth(360)
	self.detTitle:SetJustifyH("LEFT")
	self.detTitle:SetWordWrap(false)

	-- v1.0.3: Shift-click the detail title links the item too (plain click still clears selection)
	local titleBtn = CreateFrame("Button", nil, detail)
	titleBtn:SetPoint("TOPLEFT", self.detTitle, "TOPLEFT", 0, 2)
	titleBtn:SetPoint("BOTTOMLEFT", self.detTitle, "BOTTOMLEFT", 0, -2)
	titleBtn:SetWidth(40)
	titleBtn:SetScript("OnClick", function(self, button)
		local it = DetailItem()
		if it and NS.HandleShiftClick(it.id, it.name, button) then return end
		OV:ClearSelection()
	end)
	self.detTitleBtn = titleBtn

	self.detStar = CreateStarButton(detail, 18, function()
		local it = OV.selectedItem
		return it and it.id or nil
	end)
	self.detStar:SetPoint("LEFT", self.detTitle, "LEFT", 0, 0)
	self.detStar:SetFrameLevel(detail:GetFrameLevel() + 5)

	self.detSub = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detSub:SetPoint("TOPLEFT", self.detTitle, "BOTTOMLEFT", 0, -3)
	self.detSub:SetTextColor(unpack(C.textMuted))

	-- 2 x 3 KPI stat grid (replaces the old 3 cramped text lines)
	self.kpiCells = {}
	for r = 1, 2 do
		for c = 1, 3 do
			local idx = (r - 1) * 3 + c
			local cell = CreateFrame("Frame", nil, detail)
			cell:SetHeight(KPI_H)
			local bg = cell:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			bg:SetColorTexture(C.panel2[1], C.panel2[2], C.panel2[3], 0.85)
			cell.bg = bg
			local accent = cell:CreateTexture(nil, "BORDER")
			accent:SetWidth(2)
			accent:SetPoint("TOPLEFT", 0, 0)
			accent:SetPoint("BOTTOMLEFT", 0, 0)
			accent:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.35)
			cell.accent = accent

			local lbl = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			lbl:SetPoint("TOPLEFT", 10, -6)
			lbl:SetPoint("RIGHT", -6, 0)
			lbl:SetJustifyH("LEFT")
			lbl:SetWordWrap(false)
			lbl:SetTextColor(unpack(C.textMuted))
			cell.label = lbl

			local val = cell:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			val:SetPoint("BOTTOMLEFT", 10, 7)
			val:SetPoint("RIGHT", -6, 0)
			val:SetJustifyH("LEFT")
			val:SetWordWrap(false)
			val:SetTextColor(unpack(C.text))
			cell.value = val

			cell:SetPoint("TOPLEFT", KPI_X + (c - 1) * (KPI_W + KPI_GAP), KPI_TOP - (r - 1) * (KPI_H + KPI_GAP))
			cell:SetWidth(KPI_W)
			self.kpiCells[idx] = cell
		end
	end
	-- v1.1.0: spread the 2 x 3 KPI grid down the taller detail pane (top row stays put)
	local kpiGapY = KPI_GAP + floor(((DETAIL_H - 10) - (54 + 2 * KPI_H + KPI_GAP)) * 0.5)
	for r = 1, 2 do
		for c = 1, 3 do
			local cell = self.kpiCells[(r - 1) * 3 + c]
			cell:SetHeight(KPI_H + 8)
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", KPI_X + (c - 1) * (KPI_W + KPI_GAP), KPI_TOP - (r - 1) * (KPI_H + 8 + kpiGapY))
		end
	end

	local kpiLabels = { "PRICE NOW", "7-DAY AVG", "SOLD / DAY", "GOLD / DAY", "AH STOCK", "7D RANGE" }
	for i, t in ipairs(kpiLabels) do self.kpiCells[i].label:SetText(t) end

	-- Chart range buttons: 24h | 3d | 7d | 30d | 1y (right aligned)
	self.rangeButtons = {}
	local rx = 10
	for i = #RANGE_BUTTONS, 1, -1 do
		local rb = RANGE_BUTTONS[i]
		local b = T.CreatePill(detail, rb.label, 20, function()
			OV:SetRange(rb.id)
		end)
		b:SetWidth(max(40, b:GetWidth() - 8))
		b:SetPoint("TOPRIGHT", -rx, -8)
		rx = rx + b:GetWidth() + 4
		self.rangeButtons[rb.id] = b
	end

	-- Clear-selection button (shown only while an item is selected)
	local clr = T.CreatePill(detail, "Clear", 20, function()
		OV:ClearSelection()
	end)
	clr:SetWidth(max(44, clr:GetWidth() - 8))
	clr:SetPoint("TOPRIGHT", -rx - 6, -8)
	self.btnClear = clr

	-- v1.1.0: "View Craft" (left of Clear) when the selected item has a recipe you know
	local vcb = T.CreatePill(detail, "View Craft", 20, function()
		local it = OV.selectedItem
		if it and it.id and NS.UI and NS.UI.OpenRecipeInCrafts then NS.UI:OpenRecipeInCrafts(it.id) end
	end)
	vcb:SetWidth(78)
	vcb:SetPoint("RIGHT", clr, "LEFT", -4, 0)
	vcb:SetScript("OnEnter", function(self)
		if GameTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("View Craft", 0.95, 0.79, 0.37)
			GameTooltip:AddLine("Open the recipe for this item in Cooldowns & Crafts.", 0.8, 0.75, 0.65, true)
			GameTooltip:Show()
		end
	end)
	vcb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	vcb:Hide()
	self.viewCraftBtn = vcb

	-- v1.1.0: add the selected item to the active Shopping List (Favorites > Shopping Lists)
	local slb = T.CreatePill(detail, "+ Shopping List", 20, function()
		local it = OV.selectedItem
		if not it or not it.id or not NS.CraftQueue then return end
		local l = NS.CraftQueue:AddToShoppingList(nil, it.id, 1)
		if l and NS.Print then NS.Print(string.format('Added %s to "%s".', it.name or "item", l.name)) end
	end)
	slb:SetWidth(104)
	slb:SetPoint("RIGHT", vcb, "LEFT", -4, 0)
	slb:Hide()
	self.shopListBtn = slb

	self.detChart = NS.Sparkline.CreateDetailChart(detail)
	self.detChart:SetPoint("TOPLEFT", KPI_RIGHT + 16, -32)
	self.detChart:SetPoint("BOTTOMRIGHT", -10, 8)

	-- 5) Excel-like Square Rounded Grid Container
	local gridBox = T.CreateFrame("Frame", nil, f)
	gridBox:SetPoint("TOPLEFT", bar2, "BOTTOMLEFT", 0, -6)
	gridBox:SetPoint("BOTTOMRIGHT", detail, "TOPRIGHT", 0, 8)
	T.SkinInset(gridBox)
	self.gridBox = gridBox

	-- Table Header Row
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
	self.colHandles = {}
	for i, col in ipairs(COLS) do
		local hb = CreateFrame("Button", nil, hdr)
		hb:SetHeight(26)
		hb.col = col
		local fs = hb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", 6, 0)
		fs:SetPoint("RIGHT", -6, 0)
		fs:SetJustifyH(col.align)
		fs:SetTextColor(unpack(C.bronze))
		fs:SetText(col.label)
		hb.text = fs

		hb:SetScript("OnEnter", function(self)
			if self.col.sort then self.text:SetTextColor(unpack(C.gold)) end
			if OV.colDrag or OV.colPress then return end
			ShowHeaderTip(self)
		end)
		hb:SetScript("OnLeave", function(self)
			self.text:SetTextColor(unpack(C.bronze))
			HideHeaderTip(self)
		end)
		hb:SetScript("OnHide", function(self)
			if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		end)

		-- Right-click opens the Columns menu; press + drag >= 6px moves the column with the floating
		-- squeeze-in animation (a plain left-click still sorts). Mouse down/up instead of OnDragStart so
		-- the click-vs-drag threshold is ours and the click never sorts after a drag.
		if hb.RegisterForClicks then hb:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
		hb:SetScript("OnMouseDown", function(self, button) OV:ColumnPress(self, button) end)
		hb:SetScript("OnMouseUp", function(self, button) OV:ColumnRelease(self, button) end)

		if col.sort then
			hb:SetScript("OnClick", function(self, button)
				if button == "RightButton" then
					OV:ToggleColumnsMenu(self)
					return
				end
				if OV:ConsumeDragClick(self) then return end
				local sk = col.sort
				if NS.db.subView == "cooldowns" then
					if col.key == "price" then sk = "profit"
					elseif col.key == "week" then sk = "matsCost"
					elseif col.key == "gpd" then sk = "profitPerDay" end
				end
				if NS.db.sortKey == sk then
					NS.db.sortAsc = not NS.db.sortAsc
				else
					NS.db.sortKey = sk
					NS.db.sortAsc = (sk == "name" or sk == "hoursLeft")
				end
				OV:RefreshRows()
			end)
		else
			hb:SetScript("OnClick", function(self, button)
				if button == "RightButton" then OV:ToggleColumnsMenu(self) end
				OV:ConsumeDragClick(self)
			end)
		end

		-- Vertical column divider & drag-to-resize handle (on this column's right edge)
		do
			local grip = CreateFrame("Button", nil, hdr)
			grip:SetWidth(7)
			grip:SetHeight(26)
			local div = grip:CreateTexture(nil, "OVERLAY")
			div:SetWidth(1)
			div:SetPoint("TOP", 0, -3)
			div:SetPoint("BOTTOM", 0, 3)
			div:SetColorTexture(unpack(C.lineMed))
			grip.div = div
			grip:SetScript("OnEnter", function(self) self.div:SetColorTexture(unpack(C.gold)) end)
			grip:SetScript("OnLeave", function(self) self.div:SetColorTexture(unpack(C.lineMed)) end)
			grip:SetScript("OnMouseDown", function(self)
				self.dragging = true
				self.startX = GetCursorPosition() / self:GetEffectiveScale()
				self.startW = NS.db.colWidths[col.key] or col.minW
			end)
			grip:SetScript("OnMouseUp", function(self) self.dragging = false end)
			grip:SetScript("OnUpdate", function(self)
				if not self.dragging then return end
				if not IsMouseButtonDown("LeftButton") then
					self.dragging = false
					return
				end
				local cx = GetCursorPosition() / self:GetEffectiveScale()
				local newW = max(col.minW, min(420, floor(self.startW + (cx - self.startX) + 0.5)))
				if newW ~= NS.db.colWidths[col.key] then
					NS.db.colWidths[col.key] = newW
					OV:LayoutColumns()
				end
			end)
			self.colHandles[i] = grip
		end
		self.colHeaders[i] = hb
	end

	-- Scrollable Rows Area (virtualized FauxScrollFrame style for instant 60 FPS scrolling)
	local listArea = CreateFrame("Frame", nil, gridBox)
	-- v1.1.0: inner padding so rows/stars never sit tight against the list box border
	listArea:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 3, -2)
	listArea:SetPoint("BOTTOMRIGHT", gridBox, "BOTTOMRIGHT", -18, 6)
	listArea:EnableMouseWheel(true)
	listArea:EnableMouse(true)
	listArea:SetScript("OnMouseUp", function() OV:ClearSelection() end)
	self.listArea = listArea
	if listArea.SetClipsChildren then listArea:SetClipsChildren(true) end -- keep rows from drawing past the list edge
	if gridBox.SetClipsChildren then gridBox:SetClipsChildren(true) end -- keep rows from drawing past the list edge

	-- Gold drop-line indicator shown while a column header is being dragged
	local drop = hdr:CreateTexture(nil, "OVERLAY")
	drop:SetWidth(3)
	drop:SetPoint("TOP", hdr, "TOPLEFT", 0, 0)
	drop:SetPoint("BOTTOM", listArea, "BOTTOMLEFT", 0, 0)
	drop:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.95)
	drop:Hide()
	self.dropLine = drop

	local slider = CreateFrame("Slider", "UmbralMarketGridSlider", gridBox, "UIPanelScrollBarTemplate")
	slider:SetPoint("TOPRIGHT", -2, -44)
	slider:SetPoint("BOTTOMRIGHT", -2, 18)
	slider:SetMinMaxValues(0, 0)
	slider:SetValueStep(1)
	slider:SetScript("OnValueChanged", function(_, value)
		self.scrollOffset = floor(value + 0.5)
		self:RenderVisibleRows()
	end)
	slider:SetValue(0)
	self.slider = slider
	self.scrollOffset = 0

	listArea:SetScript("OnMouseWheel", function(_, delta)
		local cur = self.slider:GetValue()
		local _, hi = self.slider:GetMinMaxValues()
		local nxt = max(0, min(hi, cur - delta * 3))
		self.slider:SetValue(nxt)
	end)

	local empty = listArea:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	empty:SetPoint("TOP", 0, -40)
	empty:SetWidth(520)
	empty:SetJustifyH("CENTER")
	empty:SetTextColor(unpack(C.textMuted))
	empty:Hide()
	self.emptyLbl = empty

	self.rows = {}
	self:EnsureRowPool(24)

	-- v1.0.2: restyle the toolbar as connected tabs
	self:StyleToolbarTabs()
	-- v1.0.2: closing the window/tab mid column-drag cancels cleanly (no stuck floating header)
	local function cancelDrag() OV:CancelColumnDrag() end
	if NS.UI and NS.UI.frame then NS.UI.frame:HookScript("OnHide", cancelDrag) end
	f:HookScript("OnHide", cancelDrag)
	hdr:HookScript("OnHide", cancelDrag)

	f:SetScript("OnSizeChanged", function()
		self:LayoutTiles()
		self:LayoutColumns()
		self:UpdateScrollRange()
		self:RenderVisibleRows()
	end)

	return f
end

function OV:EnsureRowPool(count)
	local before = #self.rows
	for i = #self.rows + 1, count do
		local row = CreateFrame("Button", nil, self.listArea)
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

		row.cells = {}
		row.vlines = {}
		for ci, col in ipairs(COLS) do
			local cell = CreateFrame("Frame", nil, row)
			cell:SetHeight(ROW_H)
			row.cells[col.key] = cell
			do
				local vl = row:CreateTexture(nil, "BORDER")
				vl:SetWidth(1)
				vl:SetPoint("TOP", cell, "TOPRIGHT", 0, 0)
				vl:SetPoint("BOTTOM", cell, "BOTTOMRIGHT", 0, 0)
				vl:SetColorTexture(unpack(C.gridLine))
				row.vlines[col.key] = vl
			end
		end

		-- Cell widgets
		row.rankTxt = row.cells.rank:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.rankTxt:SetPoint("CENTER")

		row.star = CreateStarButton(row.cells.item, 16, function()
			return row.data and row.data.id or nil
		end)
		row.star.row = row
		row.star:SetPoint("LEFT", 3, 0)
		row.star:SetFrameLevel(row:GetFrameLevel() + 3)
		-- leaving the star back onto the row: restore the row tooltip
		row.star.onLeaveRestore = function(self)
			local r = self.row
			if r and r:IsShown() and r:IsMouseOver() and r.data then
				local enter = r:GetScript("OnEnter")
				if enter then enter(r) end
			end
		end

		row.icon = T.CreateItemIcon(row.cells.item, 24)
		row.icon:SetPoint("LEFT", 23, 0)
		row.nameTxt = row.cells.item:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.nameTxt:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 7, -1)
		row.nameTxt:SetPoint("RIGHT", -4, 0)
		row.nameTxt:SetJustifyH("LEFT")
		row.nameTxt:SetWordWrap(false)
		row.subTxt = row.cells.item:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.subTxt:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 7, 1)
		row.subTxt:SetPoint("RIGHT", -4, 0)
		row.subTxt:SetJustifyH("LEFT")
		row.subTxt:SetWordWrap(false)

		row.priceTxt = row.cells.price:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.priceTxt:SetPoint("RIGHT", -6, 0)
		row.priceTxt:SetJustifyH("RIGHT")

		row.weekBadge = T.CreateBadge(row.cells.week, 74, 18)
		row.weekBadge:SetPoint("CENTER")

		row.spark = NS.Sparkline.CreateMini(row.cells.spark, 94, 24)
		row.spark:SetPoint("CENTER")

		row.gpdTxt = row.cells.gpd:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.gpdTxt:SetPoint("TOPRIGHT", -6, -4)
		row.gpdTxt:SetJustifyH("RIGHT")
		row.gpdBar = T.CreateBar(row.cells.gpd, 84, 5)
		row.gpdBar:SetPoint("BOTTOMLEFT", 6, 6)
		row.gpdBar:SetPoint("BOTTOMRIGHT", -6, 6)

		row.spdTxt = row.cells.spd:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.spdTxt:SetPoint("RIGHT", -6, 0)
		row.spdTxt:SetJustifyH("RIGHT")

		row.srTxt = row.cells.sr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.srTxt:SetPoint("RIGHT", -6, 0)
		row.srTxt:SetJustifyH("RIGHT")

		row.stockTxt = row.cells.stock:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.stockTxt:SetPoint("TOPRIGHT", -6, -4)
		row.stockTxt:SetJustifyH("RIGHT")
		row.stockBar = T.CreateBar(row.cells.stock, 76, 5)
		row.stockBar:SetPoint("BOTTOMLEFT", 6, 6)
		row.stockBar:SetPoint("BOTTOMRIGHT", -6, 6)

		row:SetScript("OnEnter", function(self)
			self.hovered = true
			self.bg:SetColorTexture(unpack(C.rowHover))
			if self.data then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(NS.QualityName(self.data.name, self.data.q))
				GameTooltip:AddDoubleLine("Price Now (mkt):", NS.FormatMoney(self.data.mkt), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("7-Day Week Mark:", NS.FormatMoney(self.data.weekMed), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("vs Week Mark:", NS.FormatPct(self.data.pct, true), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("Gold / Day:", NS.FormatMoney(self.data.gpd, true), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("Sold / Day:", string.format("%.1f (%.0f%% sell)", self.data.spd or 0, (self.data.sr or 0) * 100), 0.8, 0.75, 0.65, 1, 1, 1)
				if self.data.hoursLeft then
					GameTooltip:AddDoubleLine("Stock:", string.format("%d listed (usual %d, ~%.1fh)", self.data.qty or 0, floor(self.data.usualQty or 0), self.data.hoursLeft), 0.8, 0.75, 0.65, 1, 1, 1)
				end
				if self.data.isCooldownRow then
					GameTooltip:AddLine(" ")
					GameTooltip:AddDoubleLine("Craft Profit (95%):", NS.FormatMoney(self.data.profit), 0.95, 0.79, 0.37, 1, 1, 1)
					GameTooltip:AddDoubleLine("Mats Cost:", NS.FormatMoney(self.data.matsCost), 0.8, 0.75, 0.65, 1, 1, 1)
					if self.data.cdDays and self.data.cdDays > 0 then
						GameTooltip:AddDoubleLine("Cooldown:", self.data.cdDays .. " days (" .. NS.FormatMoney(self.data.profitPerDay, true) .. "/day)", 0.8, 0.75, 0.65, 1, 1, 1)
					end
				end
				GameTooltip:AddLine("|cff978a73Click row to inspect chart below (click again to deselect)|r")
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function(self)
			self.hovered = false
			GameTooltip:Hide()
			OV:ApplyRowBg(self, self.rowIndex)
		end)
		row:SetScript("OnClick", function(self, button)
			if self.data then
				if NS.HandleShiftClick(self.data.id, self.data.name, button) then return end
				OV:ToggleItem(self.data)
			end
		end)
		row:Hide()
		self.rows[i] = row
	end
	-- newly created rows need the current column order / visibility / widths
	if #self.rows > before and self.colLayout then
		if self.colDrag then
			-- v1.0.5: growing the row pool mid column-drag keeps the drag (and the lifted column) alive
			local prev = self.colDragInternal
			self.colDragInternal = true
			self:LayoutColumns()
			self.colDragInternal = prev
		else
			self:LayoutColumns()
		end
	end
end

function OV:ApplyRowBg(row, idx)
	if row.data and self.selectedItem and SameItem(row.data, self.selectedItem) then
		row.bg:SetColorTexture(unpack(C.rowSelect))
	elseif idx % 2 == 0 then
		row.bg:SetColorTexture(unpack(C.rowAlt))
	else
		row.bg:SetColorTexture(0, 0, 0, 0)
	end
end

function OV:LayoutTiles()
	local w = self.tileStrip:GetWidth()
	if not w or w < 100 then return end
	local gap = 8
	local n = #self.tileCards
	local cw = floor((w - gap * (n - 1)) / n)
	for i, card in ipairs(self.tileCards) do
		card:ClearAllPoints()
		card:SetSize(cw, 68)
		card:SetPoint("TOPLEFT", (i - 1) * (cw + gap), 0)
	end
end

local COL_BY_KEY = {}
for _, c in ipairs(COLS) do COL_BY_KEY[c.key] = c end
OV.COLS = COLS

function OV:HeaderFor(key)
	for _, hb in ipairs(self.colHeaders or {}) do
		if hb.col.key == key then return hb end
	end
	return nil
end

function OV:HandleFor(key)
	for i, hb in ipairs(self.colHeaders or {}) do
		if hb.col.key == key then return self.colHandles[i] end
	end
	return nil
end

-- Lays out the visible columns in the saved order and fits them exactly to the table width:
-- extra room goes to Item; overflow shrinks columns proportionally toward their minimums.
function OV:LayoutColumns()
	if self.colDrag and not self.colDragInternal then
		self:CancelColumnDrag() -- window resized / columns changed from elsewhere mid-drag
	end
	if not self.hdr or not self.colHeaders then return end
	local totalW = self.hdr:GetWidth()
	if not totalW or totalW < 200 then return end

	local vis = NS.GetVisibleMarketColumns()
	local widths, mins = {}, {}
	local sum, minSum = 0, 0
	for _, key in ipairs(vis) do
		local col = COL_BY_KEY[key]
		local w = max(col.minW, (NS.db.colWidths and NS.db.colWidths[key]) or col.minW)
		widths[key] = w
		mins[key] = col.minW
		sum = sum + w
		minSum = minSum + col.minW
	end

	if sum < totalW then
		local grow = vis[1]
		for _, k in ipairs(vis) do if k == "item" then grow = "item" end end
		if grow then widths[grow] = widths[grow] + (totalW - sum) end
	elseif sum > totalW then
		if minSum < totalW then
			local excess, slack = sum - totalW, sum - minSum
			for _, k in ipairs(vis) do
				widths[k] = widths[k] - excess * (widths[k] - mins[k]) / slack
			end
		else
			for _, k in ipairs(vis) do widths[k] = mins[k] * totalW / minSum end
		end
	end
	-- round to whole pixels and absorb rounding drift in the widest column so edges line up exactly
	local rounded, rsum, widest = {}, 0, vis[1]
	for _, k in ipairs(vis) do
		rounded[k] = floor(widths[k] + 0.5)
		rsum = rsum + rounded[k]
		if rounded[k] > rounded[widest] then widest = k end
	end
	if widest and minSum <= totalW then rounded[widest] = rounded[widest] + (totalW - rsum) end
	widths = rounded

	local visibleSet = {}
	for _, k in ipairs(vis) do visibleSet[k] = true end
	local xOf, pos = {}, {}
	local x = 0
	for p, key in ipairs(vis) do
		xOf[key] = x
		pos[key] = p
		x = x + widths[key]
	end
	self.colLayout = { vis = vis, widths = widths, xOf = xOf, totalW = totalW }

	for i, hb in ipairs(self.colHeaders) do
		local key = hb.col.key
		local grip = self.colHandles[i]
		if visibleSet[key] then
			hb:ClearAllPoints()
			hb:SetPoint("TOPLEFT", xOf[key], 0)
			hb:SetWidth(widths[key])
			hb:Show()
			if grip then
				grip:ClearAllPoints()
				grip:SetPoint("CENTER", hb, "RIGHT", 0, 0)
				grip:SetShown(pos[key] < #vis)
			end
		else
			hb:Hide()
			if grip then grip:Hide() end
		end
	end

	for _, row in ipairs(self.rows) do
		for _, col in ipairs(COLS) do
			local key = col.key
			local cell = row.cells[key]
			local vl = row.vlines[key]
			if visibleSet[key] then
				cell:ClearAllPoints()
				cell:SetPoint("TOPLEFT", xOf[key], 0)
				cell:SetWidth(widths[key])
				cell:Show()
				if vl then vl:SetShown(pos[key] < #vis) end
			else
				cell:Hide()
				if vl then vl:Hide() end
			end
		end
		if widths.spark then row.spark:SetWidth(max(50, widths.spark - 12)) end
		if widths.week then row.weekBadge:SetWidth(max(62, min(86, widths.week - 10))) end
	end
	if self.dragKey then self:UpdateDropLine() end
	-- v1.0.5: while a column is lifted, any relayout (drop, new rows) must not put its header / cells back
	if self.colDrag and self.LiftDraggedColumn then self:LiftDraggedColumn() end
end

-- Called after any column order/visibility change: relayout + refresh menu state.
function OV:ApplyColumnLayout()
	self:LayoutColumns()
	self:UpdateHeaderLabels()
	self:RenderVisibleRows()
	self:RefreshColumnsMenu()
end

-- ---------------------------------------------------------------------------
-- v1.0.2: Drag a column header left/right to reorder, with a floating header and a flowy
-- "squeeze in between" gap. Press + move < 6px = plain click (sorts). Press + move >= 6px = drag.
-- ---------------------------------------------------------------------------
local DRAG_THRESHOLD = 6
local EASE_RATE = 18
local FLOAT_RATE = 26
local SETTLE_TIME = 0.12
local SETTLE_MAX = 0.30
local exp = math.exp

function OV:CursorXInHeader()
	local cx = GetCursorPosition() / (self.hdr:GetEffectiveScale() or 1)
	return cx - (self.hdr:GetLeft() or 0)
end

-- Kept for compatibility: drop boundary (0..#visible) and the visible key that follows it.
function OV:DropTargetAt(x)
	local L = self.colLayout
	if not L then return 0, nil end
	local vis = L.vis
	for p, key in ipairs(vis) do
		local mid = L.xOf[key] + L.widths[key] / 2
		if x < mid then return p - 1, key end
	end
	return #vis, nil
end

local function LeftDown()
	if not IsMouseButtonDown then return true end
	return IsMouseButtonDown("LeftButton") and true or false
end

local function EnsureDriver(self)
	if self.colDragDriver then return self.colDragDriver end
	local w = CreateFrame("Frame", nil, self.hdr)
	w:SetScript("OnUpdate", function(_, elapsed) OV:ColumnDragUpdate(elapsed or 0) end)
	w:Hide()
	self.colDragDriver = w
	self.dragWatcher = w
	return w
end

local function EnsureFloat(self)
	if self.dragFloat then return self.dragFloat end
	local fl = T.CreateFrame("Frame", nil, self.hdr)
	fl:SetFrameStrata("TOOLTIP")
	fl:SetHeight(28)
	if fl.EnableMouse then fl:EnableMouse(false) end
	local shadow = fl:CreateTexture(nil, "BACKGROUND")
	shadow:SetPoint("TOPLEFT", -3, 3)
	shadow:SetPoint("BOTTOMRIGHT", 4, -5)
	shadow:SetColorTexture(0, 0, 0, 0.45)
	fl.shadow = shadow
	T.SkinPanel(fl, true)
	if fl.SetBackdropColor then fl:SetBackdropColor(0.16, 0.12, 0.07, 0.98) end
	if fl.SetBackdropBorderColor then fl:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.95) end
	local fs = fl:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("LEFT", 6, 0)
	fs:SetPoint("RIGHT", -6, 0)
	fs:SetWordWrap(false)
	fs:SetTextColor(unpack(C.gold2 or C.gold))
	fl.text = fs
	fl:Hide()
	self.dragFloat = fl
	return fl
end

local function EnsureSlot(self)
	if self.dropSlot then return self.dropSlot end
	local slot = CreateFrame("Frame", nil, self.hdr)
	slot:SetFrameLevel(self.hdr:GetFrameLevel())
	local fill = slot:CreateTexture(nil, "BACKGROUND")
	fill:SetPoint("TOPLEFT", 1, 0)
	fill:SetPoint("BOTTOMRIGHT", self.listArea, "BOTTOMRIGHT", -1, 0)
	fill:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.10)
	slot.fill = fill
	local l = slot:CreateTexture(nil, "ARTWORK")
	l:SetWidth(2)
	l:SetPoint("TOPLEFT", 0, 0)
	l:SetPoint("BOTTOMLEFT", self.listArea, "BOTTOMLEFT", 0, 0)
	l:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.75)
	local rr = slot:CreateTexture(nil, "ARTWORK")
	rr:SetWidth(2)
	rr:SetPoint("TOPRIGHT", 0, 0)
	rr:SetPoint("BOTTOMRIGHT", self.listArea, "BOTTOMRIGHT", 0, 0)
	rr:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.75)
	slot:Hide()
	self.dropSlot = slot
	-- keep the old drop line object (hidden) so anything referencing it stays safe
	if self.dropLine then self.dropLine:Hide() end
	return slot
end

-- Left edge X (relative to hdr) of the gap at insertion slot s (0..nOthers).
-- v1.0.4: ComputeTargets puts the column AFTER the gap at targetX, so the gap's left edge is that
-- targetX minus the dragged width (v1.0.2/v1.0.3 returned the gap's RIGHT edge, so the gold slot and
-- the settle animation aimed one dragged-column width too far right).
local function GapX(D, s)
	local n = D.nOthers
	if n == 0 then return 0 end
	if s < 0 then s = 0 elseif s > n then s = n end
	if s < n then return D.others[s + 1].targetX - D.dragW end
	local last = D.others[n]
	return last.targetX + last.w
end

local function PlaceColumn(self, key, x)
	local hb = self:HeaderFor(key)
	if hb then
		hb:ClearAllPoints()
		hb:SetPoint("TOPLEFT", x, 0)
	end
	for _, row in ipairs(self.rows) do
		local cell = row.cells[key]
		if cell then
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", x, 0)
		end
	end
end

-- Recomputes target X for every non-dragged column so a gap of the dragged width opens at slot s.
local function ComputeTargets(D)
	local x = 0
	local s = D.slot
	for j = 1, D.nOthers do
		if j - 1 == s then x = x + D.dragW end
		local o = D.others[j]
		o.targetX = x
		x = x + o.w
	end
end

-- Insertion slot from the floating header's center vs. the ORIGINAL midpoints of the other columns
-- (stable: never oscillates while the other columns are sliding).
local function SlotFor(D, centerX)
	local s = 0
	for j = 1, D.nOthers do
		if centerX > D.others[j].mid then s = s + 1 end
	end
	return s
end

function OV:ColumnPress(hb, button)
	if button == "RightButton" then
		if self.colDrag or self.colPress then self:CancelColumnDrag() end
		return
	end
	if button ~= "LeftButton" or not hb or not hb.col then return end
	if self.colDrag then self:CancelColumnDrag() end
	self.dragClickSuppress = nil -- a new press: any stale post-drag flag is gone
	if not self.colLayout then return end
	self.colPress = hb
	self.colPressX = self:CursorXInHeader()
	EnsureDriver(self):Show()
end

-- ---------------------------------------------------------------------------
-- v1.0.5: the dragged column is lifted as a whole. Its original header, divider grip and row cells
-- leave the old slot completely; the row cells ride along under the floating header (same x) and are
-- drawn above the neighbouring columns on an opaque lifted strip. Only the gold drop slot marks the
-- gap. The real header/cells are shown again only when the float has settled (finish) or on cancel.
-- ---------------------------------------------------------------------------
local LIFT_LEVEL_BUMP = 20

-- Frame levels are snapshotted for the whole subtree BEFORE anything is raised, because WoW shifts a
-- frame's children by the same amount when its own level changes. Raising is then absolute
-- (snapshot + bump) and restoring is absolute (snapshot), so it is correct either way.
local function SnapshotTree(f, depth)
	if not f or depth > 6 then return end
	if f.umLiftBaseLevel == nil then
		f.umLiftBaseLevel = (f.GetFrameLevel and f:GetFrameLevel()) or base or 1
	end
	if f.GetChildren then
		local kids = { f:GetChildren() }
		for i = 1, #kids do SnapshotTree(kids[i], depth + 1) end
	end
end

local function ApplyTree(f, bump, depth)
	if not f or depth > 6 then return end
	if f.umLiftBaseLevel ~= nil and f.SetFrameLevel then
		f:SetFrameLevel(bump and (f.umLiftBaseLevel + bump) or f.umLiftBaseLevel)
	end
	if f.GetChildren then
		local kids = { f:GetChildren() }
		for i = 1, #kids do ApplyTree(kids[i], bump, depth + 1) end
	end
end

local function RaiseTree(f, bump)
	if not f then return end
	SnapshotTree(f, 0)
	ApplyTree(f, bump, 0)
end

local function RestoreTree(f)
	if not f or f.umLiftBaseLevel == nil then return end
	ApplyTree(f, nil, 0)
	local function clear(g, depth)
		if not g or depth > 6 then return end
		g.umLiftBaseLevel = nil
		if g.GetChildren then
			local kids = { g:GetChildren() }
			for i = 1, #kids do clear(kids[i], depth + 1) end
		end
	end
	clear(f, 0)
end

-- Opaque strip + thin gold side edges on a lifted cell so it reads as part of one lifted column
-- while it passes over its neighbours.
local function EnsureLiftSkin(cell)
	if cell.umLiftFill then return end
	local fill = cell:CreateTexture(nil, "BACKGROUND")
	fill:SetAllPoints(cell)
	fill:SetColorTexture(0.105, 0.082, 0.058, 1)
	cell.umLiftFill = fill
	local l = cell:CreateTexture(nil, "BORDER")
	l:SetWidth(1)
	l:SetPoint("TOPLEFT", cell, "TOPLEFT", 0, 0)
	l:SetPoint("BOTTOMLEFT", cell, "BOTTOMLEFT", 0, 0)
	l:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.55)
	cell.umLiftEdgeL = l
	local r = cell:CreateTexture(nil, "BORDER")
	r:SetWidth(1)
	r:SetPoint("TOPRIGHT", cell, "TOPRIGHT", 0, 0)
	r:SetPoint("BOTTOMRIGHT", cell, "BOTTOMRIGHT", 0, 0)
	r:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.55)
	cell.umLiftEdgeR = r
end

local function SetLiftSkin(cell, on)
	if on then EnsureLiftSkin(cell) end
	if cell.umLiftFill then cell.umLiftFill:SetShown(on) end
	if cell.umLiftEdgeL then cell.umLiftEdgeL:SetShown(on) end
	if cell.umLiftEdgeR then cell.umLiftEdgeR:SetShown(on) end
end

-- Widgets inside a cell that are frames (their own level): listed explicitly so they are raised even
-- where GetChildren is unavailable.
local function LiftWidgets(row, key)
	local t = {}
	local function add(w) if type(w) == "table" and w.SetFrameLevel then t[#t + 1] = w end end
	if key == "item" then add(row.star); add(row.icon)
	elseif key == "week" then add(row.weekBadge)
	elseif key == "spark" then add(row.spark)
	elseif key == "gpd" then add(row.gpdBar)
	elseif key == "stock" then add(row.stockBar) end
	return t
end

-- Hides the dragged column in its old slot and places its row cells at the floating header's x.
function OV:LiftDraggedColumn()
	local D = self.colDrag
	if not D or not D.key then return end
	local key = D.key
	local x = D.floatX or D.origX or 0
	local hb = D.hb or self:HeaderFor(key)
	if hb then hb:SetAlpha(0) end -- original header gone (not a ghost)
	local grip = self:HandleFor(key)
	if grip then grip:Hide() end -- its divider / resize grip goes with it
	D.liftedCells = D.liftedCells or {}
	for _, row in ipairs(self.rows) do
		local cell = row.cells and row.cells[key]
		if cell then
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", x, 0)
			RaiseTree(cell, LIFT_LEVEL_BUMP)
			for _, w in ipairs(LiftWidgets(row, key)) do if w.umLiftBaseLevel == nil then RaiseTree(w, LIFT_LEVEL_BUMP) end end
			SetLiftSkin(cell, true)
			D.liftedCells[cell] = true
		end
	end
end

-- Puts every lifted cell back to its normal level and removes the lifted strip.
local function ReleaseLiftedColumn(self, D)
	if not D then return end
	local key = D.key
	for _, row in ipairs(self.rows or {}) do
		local cell = row.cells and key and row.cells[key]
		if cell then
			RestoreTree(cell)
			SetLiftSkin(cell, false)
		end
		if key then for _, w in ipairs(LiftWidgets(row, key)) do RestoreTree(w) end end
	end
	if D.liftedCells then
		for cell in pairs(D.liftedCells) do
			RestoreTree(cell)
			SetLiftSkin(cell, false)
		end
		D.liftedCells = nil
	end
end

function OV:BeginColumnDrag(hb)
	local L = self.colLayout
	if not L or not hb then return end
	local key = hb.col.key
	local D = self.colDragState or { others = {} }
	self.colDragState = D
	D.key = key
	D.hb = hb
	D.phase = "drag"
	D.dragW = L.widths[key] or hb:GetWidth() or 40
	D.origX = L.xOf[key] or 0
	D.totalW = L.totalW
	D.n = #L.vis
	local n = 0
	D.origIndex = 1
	for p, k in ipairs(L.vis) do
		if k == key then
			D.origIndex = p
		else
			n = n + 1
			local o = D.others[n] or {}
			D.others[n] = o
			o.key = k
			o.w = L.widths[k]
			o.baseX = L.xOf[k]
			o.mid = L.xOf[k] + L.widths[k] / 2
			o.curX = L.xOf[k]
			o.targetX = L.xOf[k]
		end
	end
	D.nOthers = n
	-- grab offset: where inside the header the cursor pressed
	D.grabDX = (self.colPressX or (D.origX + D.dragW / 2)) - D.origX
	if D.grabDX < 0 then D.grabDX = 0 elseif D.grabDX > D.dragW then D.grabDX = D.dragW end
	D.floatX = D.origX
	D.floatTargetX = D.origX
	D.lift = 0
	-- original slot among the others
	local s = 0
	for j = 1, n do if D.others[j].baseX < D.origX then s = s + 1 end end
	D.slot = s
	D.origSlot = s
	self.colDrag = D
	self.dragKey = key
	self.dragHeader = hb
	self.colPress = nil

	if GameTooltip then GameTooltip:Hide() end
	hb:SetAlpha(0) -- v1.0.5: the original header leaves its slot (the floating header is the column)

	local fl = EnsureFloat(self)
	fl:SetWidth(D.dragW)
	fl.text:SetJustifyH(hb.col.align or "LEFT")
	fl.text:SetText(hb.text:GetText() or hb.col.label)
	fl:ClearAllPoints()
	fl:SetPoint("TOPLEFT", self.hdr, "TOPLEFT", D.floatX, 0)
	fl:Show()

	local slot = EnsureSlot(self)
	slot:SetWidth(D.dragW)
	self:UpdateDropSlot()
	slot:Show()
	ComputeTargets(D)
	self:LiftDraggedColumn()
	EnsureDriver(self):Show()
end

function OV:UpdateDropSlot()
	local D = self.colDrag
	local slot = self.dropSlot
	if not D or not slot then return end
	slot:ClearAllPoints()
	slot:SetPoint("TOPLEFT", self.hdr, "TOPLEFT", GapX(D, D.slot), 0)
	slot:SetPoint("BOTTOMLEFT", self.listArea, "BOTTOMLEFT", GapX(D, D.slot), 0)
end

-- Moves the non-dragged headers + their row cells toward their targets (exponential easing).
local function EaseColumns(self, D, a)
	local settled = true
	for j = 1, D.nOthers do
		local o = D.others[j]
		local diff = o.targetX - o.curX
		if abs(diff) > 0.35 then
			o.curX = o.curX + diff * a
			settled = false
		else
			o.curX = o.targetX
		end
		PlaceColumn(self, o.key, o.curX)
	end
	return settled
end

function OV:ColumnDragUpdate(elapsed)
	local D = self.colDrag
	if not D then
		-- waiting for the press to become a drag
		local hb = self.colPress
		if not hb then
			if self.colDragDriver then self.colDragDriver:Hide() end
			return
		end
		if not LeftDown() then
			self.colPress = nil
			if self.colDragDriver then self.colDragDriver:Hide() end
			return
		end
		if self.hdr.IsVisible and not self.hdr:IsVisible() then
			self.colPress = nil
			self.colDragDriver:Hide()
			return
		end
		if abs(self:CursorXInHeader() - (self.colPressX or 0)) >= DRAG_THRESHOLD then
			self:BeginColumnDrag(hb)
		end
		return
	end

	if self.hdr.IsVisible and not self.hdr:IsVisible() then
		self:CancelColumnDrag()
		return
	end
	if IsKeyDown and D.phase == "drag" and IsKeyDown("ESCAPE") then
		self:CancelColumnDrag()
		return
	end

	local a = 1 - exp(-EASE_RATE * elapsed)
	local fl = self.dragFloat

	if D.phase == "drag" then
		if not LeftDown() then
			self:DropColumnDrag()
			return
		end
		local cx = self:CursorXInHeader()
		local tx = cx - D.grabDX
		local maxX = D.totalW - D.dragW
		if tx < 0 then tx = 0 elseif tx > maxX then tx = maxX end
		D.floatTargetX = tx
		local fa = 1 - exp(-FLOAT_RATE * elapsed)
		D.floatX = D.floatX + (tx - D.floatX) * fa
		if abs(tx - D.floatX) < 0.3 then D.floatX = tx end
		D.lift = D.lift + (3 - D.lift) * fa
		if fl then
			fl:ClearAllPoints()
			fl:SetPoint("TOPLEFT", self.hdr, "TOPLEFT", D.floatX, D.lift)
		end
		local s = SlotFor(D, D.floatX + D.dragW / 2)
		if s ~= D.slot then
			D.slot = s
			ComputeTargets(D)
			self:UpdateDropSlot()
		end
		EaseColumns(self, D, a)
		self:LiftDraggedColumn() -- cells ride with the floating header; recycled rows stay lifted
		return
	end

	-- settle: floating header glides into its final slot, then everything snaps back to static anchors
	D.settleT = (D.settleT or 0) + elapsed
	local gx = GapX(D, D.slot)
	D.floatX = D.floatX + (gx - D.floatX) * a
	D.lift = D.lift + (0 - D.lift) * a
	if fl then
		fl:ClearAllPoints()
		fl:SetPoint("TOPLEFT", self.hdr, "TOPLEFT", D.floatX, D.lift)
	end
	local settled = EaseColumns(self, D, a)
	self:LiftDraggedColumn() -- the lifted column glides into the gap together with the float
	if (D.settleT >= SETTLE_TIME and settled and abs(gx - D.floatX) < 0.6) or D.settleT >= SETTLE_MAX then
		self:FinishColumnDrag()
	end
end

-- Mouse released over the header (OnMouseUp). The driver also catches releases elsewhere.
function OV:ColumnRelease(hb, button)
	if button ~= "LeftButton" then
		if button == "RightButton" and self.colDrag then self:CancelColumnDrag() end
		return
	end
	if self.colDrag and self.colDrag.phase == "drag" then
		self:DropColumnDrag()
	elseif self.colPress then
		self.colPress = nil
		if self.colDragDriver then self.colDragDriver:Hide() end
	end
end

function OV:DropColumnDrag()
	local D = self.colDrag
	if not D or D.phase ~= "drag" then return end
	D.phase = "settle"
	D.settleT = 0
	self.dragClickSuppress = true
	-- settle from the exact cursor position (no easing lag) and re-evaluate the slot there
	if D.grabDX and GetCursorPosition then
		local tx = self:CursorXInHeader() - D.grabDX
		local maxX = D.totalW - D.dragW
		if tx < 0 then tx = 0 elseif tx > maxX then tx = maxX end
		D.floatTargetX = tx
		local s = SlotFor(D, tx + D.dragW / 2)
		if s ~= D.slot then D.slot = s; ComputeTargets(D) end
	end
	local key = D.key
	-- beforeKey = the visible column that should follow the dragged one (nil = end)
	local beforeKey = (D.slot < D.nOthers) and D.others[D.slot + 1].key or nil
	self.colDragInternal = true
	if D.slot ~= D.origSlot and beforeKey ~= key then
		NS.MoveMarketColumnBefore(key, beforeKey)
	end
	-- final layout for the new order (LayoutColumns is skipped while colDragInternal)
	self:LayoutColumns()
	self.colDragInternal = nil
	local L = self.colLayout
	if L then
		for j = 1, D.nOthers do
			local o = D.others[j]
			if L.xOf[o.key] then o.targetX = L.xOf[o.key] end
		end
		-- the gap after the drop is where the dragged column landed
		if L.xOf[key] then
			local s = 0
			for j = 1, D.nOthers do if L.xOf[D.others[j].key] < L.xOf[key] then s = s + 1 end end
			D.slot = s
		end
	end
	-- v1.0.5: the real column stays hidden until the float settles into the gap (FinishColumnDrag)
	self:LiftDraggedColumn()
	self:UpdateDropSlot()
end

function OV:FinishColumnDrag()
	local D = self.colDrag
	self.colDrag = nil
	self.dragKey = nil
	self.dragHeader = nil
	ReleaseLiftedColumn(self, D)
	if self.dragFloat then self.dragFloat:Hide() end
	if self.dropSlot then self.dropSlot:Hide() end
	if self.dropLine then self.dropLine:Hide() end
	if self.colDragDriver then self.colDragDriver:Hide() end
	if D and D.hb then D.hb:SetAlpha(1) end
	for _, h in ipairs(self.colHeaders or {}) do h:SetAlpha(1) end
	self:ApplyColumnLayout()
end

-- Immediate cancel (window hidden, Escape, right-click, resize): no reorder, no stuck state.
function OV:CancelColumnDrag()
	local D = self.colDrag
	self.colPress = nil
	if not D then
		if self.colDragDriver then self.colDragDriver:Hide() end
		return
	end
	if D.phase == "drag" then self.dragClickSuppress = true end
	self.colDrag = nil
	self.dragKey = nil
	self.dragHeader = nil
	ReleaseLiftedColumn(self, D)
	if self.dragFloat then self.dragFloat:Hide() end
	if self.dropSlot then self.dropSlot:Hide() end
	if self.dropLine then self.dropLine:Hide() end
	if self.colDragDriver then self.colDragDriver:Hide() end
	for _, h in ipairs(self.colHeaders or {}) do h:SetAlpha(1) end
	self:LayoutColumns() -- restores the column (header, grip, cells) in its original slot
end

-- True (once) if the click that just happened ended a drag, so it must not sort.
function OV:ConsumeDragClick(hb)
	if self.colPress == hb then return false end -- this press never became a drag (plain click)
	if self.dragClickSuppress then
		self.dragClickSuppress = nil
		return true
	end
	return false
end

-- Back-compat wrappers for the old drag API.
function OV:StartColumnDrag(hb) self:ColumnPress(hb, "LeftButton") end
function OV:StopColumnDrag() if self.colDrag then self:DropColumnDrag() end end
function OV:UpdateDropLine() self:UpdateDropSlot() end

-- ---------------------------------------------------------------------------
-- Columns menu: checkbox to show/hide, < > to move, Reset Default.
-- ---------------------------------------------------------------------------
local MENU_ROW_H = 24

local function MenuButton(parent, label, w, h)
	local b = T.CreatePill(parent, label, h or 20, nil)
	b:SetWidth(w)
	return b
end

function OV:CreateColumnsMenu()
	if self.colMenu then return self.colMenu end
	local m = T.CreateFrame("Frame", "UmbralMarketColumnsMenu", UIParent)
	m:SetFrameStrata("DIALOG")
	m:SetClampedToScreen(true)
	m:EnableMouse(true)
	T.SkinPanel(m, true)
	if m.SetBackdropColor then m:SetBackdropColor(0.067, 0.055, 0.043, 0.99) end
	if m.SetBackdropBorderColor then m:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.6) end
	local W = 236
	m:SetWidth(W)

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
		r:SetHeight(MENU_ROW_H)
		r:SetPoint("TOPLEFT", 8, -(top + (i - 1) * MENU_ROW_H))
		r:SetPoint("TOPRIGHT", -8, -(top + (i - 1) * MENU_ROW_H))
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

		local right = MenuButton(r, ">", 22, 18)
		right:SetPoint("RIGHT", -4, 0)
		local left = MenuButton(r, "<", 22, 18)
		left:SetPoint("RIGHT", right, "LEFT", -4, 0)
		r.check, r.left, r.right = cb, left, right

		cb:SetScript("OnClick", function()
			local key = r.key
			if not key or NS.MARKET_COL_LOCKED[key] then return end
			NS.SetMarketColumnVisible(key, not NS.IsMarketColumnVisible(key))
			OV:ApplyColumnLayout()
		end)
		cb:SetScript("OnEnter", function(self)
			if not GameTooltip then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			if r.key and NS.MARKET_COL_LOCKED[r.key] then
				GameTooltip:SetText("Item is always shown", 0.953, 0.788, 0.373)
			else
				GameTooltip:SetText(r.key and NS.IsMarketColumnVisible(r.key) and "Hide this column" or "Show this column", 0.953, 0.788, 0.373)
			end
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		left:SetScript("OnClick", function()
			if r.key and NS.MoveMarketColumn(r.key, -1) then OV:ApplyColumnLayout() end
		end)
		right:SetScript("OnClick", function()
			if r.key and NS.MoveMarketColumn(r.key, 1) then OV:ApplyColumnLayout() end
		end)
		m.rows[i] = r
	end

	local resetY = top + #COLS * MENU_ROW_H + 8
	local reset = T.CreatePill(m, "Reset Default", 22, function()
		NS.ResetMarketColumns()
		OV:ApplyColumnLayout()
	end)
	reset:SetPoint("BOTTOMLEFT", 10, 10)
	reset:SetPoint("BOTTOMRIGHT", -10, 10)
	m.resetBtn = reset
	m:SetHeight(resetY + 22 + 10)

	-- close when the main window closes or the Market Grid is hidden (tab switch)
	local function closeMenu()
		if m:IsShown() then m:Hide() end
		if OV.colBtn then OV.colBtn:SetActive(false) end
	end
	if NS.UI and NS.UI.frame then NS.UI.frame:HookScript("OnHide", closeMenu) end
	if self.frame then self.frame:HookScript("OnHide", closeMenu) end
	m:HookScript("OnHide", function() if OV.colBtn then OV.colBtn:SetActive(false) end end)
	m:Hide()
	self.colMenu = m
	if UISpecialFrames then tinsert(UISpecialFrames, "UmbralMarketColumnsMenu") end
	return m
end

function OV:RefreshColumnsMenu()
	local m = self.colMenu
	if not m then return end
	local order = NS.GetMarketColumnOrder()
	for i, r in ipairs(m.rows) do
		local key = order[i]
		r.key = key
		local col = key and COL_BY_KEY[key]
		r.label:SetText(col and col.label or "")
		local vis = key and NS.IsMarketColumnVisible(key)
		local locked = key and NS.MARKET_COL_LOCKED[key]
		r.check.mark:SetShown(vis and true or false)
		if locked then
			r.check:SetAlpha(0.45)
			r.label:SetText((col and col.label or "") .. "  |cff6e6354(always shown)|r")
		else
			r.check:SetAlpha(1)
		end
		if not vis then r.label:SetTextColor(unpack(C.textMuted)) else r.label:SetTextColor(unpack(C.text)) end
		r.left:SetAlpha(i > 1 and 1 or 0.35)
		r.right:SetAlpha(i < #order and 1 or 0.35)
	end
end

function OV:ToggleColumnsMenu(anchor)
	local m = self:CreateColumnsMenu()
	if m:IsShown() then
		m:Hide()
		if self.colBtn then self.colBtn:SetActive(false) end
		return
	end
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

function OV:ApplyTileBorder(card)
	if card.item and self.selectedItem and SameItem(card.item, self.selectedItem) then
		local a = card.def.accent
		card:SetBackdropBorderColor(a[1], a[2], a[3], 1)
		if card.SetBackdropColor then card:SetBackdropColor(0.20, 0.16, 0.09, 0.98) end
	else
		card:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.42)
		if card.SetBackdropColor then card:SetBackdropColor(C.panel2[1], C.panel2[2], C.panel2[3], C.panel2[4]) end
	end
end

function OV:UpdateTileSelection()
	for _, card in ipairs(self.tileCards or {}) do
		self:ApplyTileBorder(card)
	end
end

function OV:UpdateTiles()
	local tiles = NS.Engine.tiles or {}
	for _, card in ipairs(self.tileCards) do
		local id = card.def.id
		local it = tiles[id]
		card.item = it
		if not it then
			card.val:SetText("|cff6e6354--|r")
			card.sub:SetText("No data")
		elseif id == "biggest" then
			card.val:SetText(NS.FormatMoney(it.gpd, true) .. "|cff978a73/d|r")
			card.sub:SetText(NS.QualityName(it.name, it.q))
		elseif id == "bestCooldown" then
			card.val:SetText(NS.FormatMoney(it.profit, true) .. "|cff978a73/cd|r")
			card.sub:SetText(NS.QualityName(it.name, it.q) .. " (" .. (it.cdDays or 1) .. "d)")
		elseif id == "cheapToday" then
			card.val:SetText(NS.FormatPct(it.pct, true))
			card.sub:SetText(NS.QualityName(it.name, it.q))
		elseif id == "dearToday" then
			card.val:SetText(NS.FormatPct(it.pct, true))
			card.sub:SetText(NS.QualityName(it.name, it.q))
		elseif id == "sellingOut" then
			card.val:SetText(string.format("|cfff07a62~%.1fh left|r", it.hoursLeft or 0))
			card.sub:SetText(NS.QualityName(it.name, it.q))
		end
	end
end

function OV:UpdateHeaderLabels()
	local isCD = (NS.db.subView == "cooldowns")
	for _, hb in ipairs(self.colHeaders) do
		local col = hb.col
		local lbl = col.label
		if isCD then
			if col.key == "price" then lbl = "Profit"
			elseif col.key == "week" then lbl = "Mats Cost"
			elseif col.key == "gpd" then lbl = "Profit / Day" end
		end
		local sk = col.sort
		if isCD then
			if col.key == "price" then sk = "profit"
			elseif col.key == "week" then sk = "matsCost"
			elseif col.key == "gpd" then sk = "profitPerDay" end
		end
		if sk and NS.db.sortKey == sk then
			lbl = lbl .. (NS.db.sortAsc and " ^" or " v")
		end
		hb.text:SetText(lbl)
	end
end

function OV:UpdateFavButton()
	-- v1.0.4: no Favorites filter on the Market Grid any more (kept as a no-op for callers).
end

	function OV:Refresh()
	if not self.frame then return end
	if NS.db.subView == "cooldowns" then NS.db.subView = "all" end
	for id, b in pairs(self.subButtons) do b:SetActive(id == NS.db.subView) end
	for id, b in pairs(self.catButtons) do b:SetActive(id == NS.db.category) end
	self:UpdateFavButton()
	self:UpdateTiles()
	self:UpdateTileSelection()
	self:LayoutTiles()
	self:LayoutColumns()
	self:RefreshRows()
end

function OV:RefreshRows()
	local E = NS.Engine
	if not E.ready then
		-- No snapshot for the selected house: clear rows and the detail pane left from the previous house
		self.filtered = {}
		self.selectedItem = nil
		for _, row in ipairs(self.rows or {}) do if row then row.data = nil; row:Hide() end end
		if self.countLbl then self.countLbl:SetText("0 items") end
		if self.emptyLbl then
			self.emptyLbl:SetText("No price data for the selected auction house yet.")
			self.emptyLbl:Show()
		end
		if self.slider then
			self.scrollOffset = 0
			self.slider:SetMinMaxValues(0, 0)
			self.slider:SetValue(0)
		end
		if self.UpdateDetail then self:UpdateDetail() end
		return
	end
	-- Re-point the selection at this house's own item record (prices differ per house)
	if self.selectedItem and self.selectedItem.id then
		self.selectedItem = (E.byId and E.byId[self.selectedItem.id]) or nil
	end
	self:UpdateHeaderLabels()

	local src
	local sv = NS.db.subView or "all"
	if sv == "cheap" then src = E.cheap
	elseif sv == "dear" then src = E.dear
	elseif sv == "biggest" then src = E.biggest
	elseif sv == "selling" then src = E.sellingOut
	elseif sv == "cooldowns" then
		src = {}
		for i = 1, #E.cooldowns do src[#src + 1] = E.cooldowns[i] end
		for i = 1, #E.crafts do src[#src + 1] = E.crafts[i] end
	else
		src = E.allItems
	end

	local cat = NS.db.category or "all"
	local q = self.searchText or ""
	local out = {}
	for i = 1, #src do
		local it = src[i]
		local okCat = (cat == "all") or (it.catId == cat)
		local okQ = (q == "") or (it.nameLower and it.nameLower:find(q, 1, true) ~= nil)
		if okCat and okQ then
			out[#out + 1] = it
		end
	end

	local sk = NS.db.sortKey or "gpd"
	local asc = NS.db.sortAsc
	table.sort(out, function(a, b)
		local va, vb = a[sk], b[sk]
		if sk == "name" then
			va, vb = a.nameLower or "", b.nameLower or ""
		else
			va = va or (asc and 1e15 or -1e15)
			vb = vb or (asc and 1e15 or -1e15)
		end
		if va == vb then return (a.id or 0) < (b.id or 0) end
		if asc then return va < vb else return va > vb end
	end)

	self.filtered = out
	self.countLbl:SetText(string.format("%d items", #out))
	self:UpdateFavButton()

	if self.emptyLbl then
		if #out == 0 then
		self.emptyLbl:SetText("No items match the current filters.")
		self.emptyLbl:Show()
		else
		self.emptyLbl:Hide()
		end
	end

	if not self.selectedItem and not self.userCleared and out[1] then
		self.selectedItem = out[1]
	end
	self:UpdateScrollRange()
	self.slider:SetValue(0)
	self.scrollOffset = 0
	self:RenderVisibleRows()
	self:UpdateDetail()
	self:UpdateTileSelection()
end

function OV:UpdateScrollRange()
	local h = self.listArea:GetHeight() or 300
	local vis = max(4, floor(h / ROW_H))
	self.visibleCount = vis
	self:EnsureRowPool(vis + 2)
	local maxOff = max(0, #self.filtered - vis)
	self.slider:SetMinMaxValues(0, maxOff)
	if self.scrollOffset > maxOff then self.scrollOffset = maxOff end
end

function OV:RenderVisibleRows()
	if not self.rows then return end -- slider may fire OnValueChanged during Create, before the row pool exists
	local vis = self.visibleCount or VISIBLE_ROWS
	local off = self.scrollOffset or 0
	local isCD = (NS.db.subView == "cooldowns")

	for i = 1, #self.rows do
		local row = self.rows[i]
		local idx = off + i
		local it = (i <= vis) and self.filtered[idx] or nil
		if it then
			row.data = it
			row.rowIndex = idx
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -((i - 1) * ROW_H))
			row:SetPoint("TOPRIGHT", 0, -((i - 1) * ROW_H))
			self:ApplyRowBg(row, idx)

			row.rankTxt:SetText(idx == 1 and "|cfff3c95f1|r" or ("|cff978a73" .. idx .. "|r"))
			row.icon:SetItem(it.icon, it.q)
			row.star:Update()
			row.nameTxt:SetText(NS.QualityName(it.name, it.q))

			-- Sub-label: category + trend tag or cooldown interval
			local tag = ""
			if it.isCooldownRow then
				tag = it.cdDays and it.cdDays > 0 and (" |cfff3c95f[" .. it.cdDays .. "d CD]|r") or " |cff8fd494[Craft]|r"
			elseif it.trendTag == "dip" then tag = " |cfff07a62[dip]|r"
			elseif it.trendTag == "sliding" then tag = " |cfff07a62[sliding]|r"
			elseif it.trendTag == "jump" then tag = " |cff4fd18b[jump]|r"
			elseif it.trendTag == "climbing" then tag = " |cff4fd18b[climbing]|r" end
			row.subTxt:SetText("|cff978a73" .. (it.catLabel or "") .. "|r" .. tag)

			if isCD and it.isCooldownRow then
				row.priceTxt:SetText(NS.FormatMoney(it.profit, true))
				row.weekBadge.text:SetText(NS.FormatMoney(it.matsCost, true))
				row.weekBadge:SetBackdropColor(0.10, 0.08, 0.06, 0.7)
				row.weekBadge:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.25)
				row.gpdTxt:SetText(NS.FormatMoney(it.profitPerDay, true) .. "|cff978a73/d|r")
				row.gpdBar:SetValue(min(1, max(0, (it.profitPerDay or 0) / 150000)), it.profit > 0 and "cheap" or "urgent")
			else
				row.priceTxt:SetText(NS.FormatMoney(NS.DisplayPrice and NS.DisplayPrice(it.id, it.mkt) or it.mkt, true))
				row.weekBadge:SetPct(it.pct)
				row.gpdTxt:SetText(NS.FormatMoney(it.gpd, true))
				row.gpdBar:SetValue(it.gpdBar or 0, "gold")
			end

			row.spark:SetSeries(it.spark7, it.weekMed, it.pct)
			row.spdTxt:SetText(it.spd >= 100 and NS.FormatInt(it.spd) or string.format("%.1f", it.spd or 0))
			row.srTxt:SetText(string.format("|cffcdbfa7%d%%|r", floor((it.sr or 0) * 100 + 0.5)))

			if it.isSellingOut then
				local col = it.isUrgent and "|cfff07a62" or "|cfff3c95f"
				row.stockTxt:SetText(string.format("%s<%.0fh|r |cff978a73(%d)|r", col, max(1, it.hoursLeft or 1), it.qty or 0))
				row.stockBar:SetValue(min(1, it.stockRatio or 0), "urgent")
				row.stockBar:Show()
			else
				row.stockTxt:SetText("|cffcdbfa7" .. NS.FormatInt(it.qty or 0) .. "|r")
				row.stockBar:Hide()
			end

			row:Show()
		else
			row.data = nil
			row:Hide()
		end
	end
end

	-- Any favorite toggle (row star, detail star, crafts tab, Favorites tab) refreshes the row stars.
	NS.RegisterFavoritesListener(function()
	if not OV.frame then return end
	-- v1.0.4: starring only repaints stars here; it never changes this tab's view, category or search.
	for _, row in ipairs(OV.rows) do
		if row.star and row:IsShown() then row.star:Update() end
	end
	OV:UpdateDetailStar()
	end)

-- Scrolls the Market Grid so the given item's row is visible (centered when possible).
function OV:ScrollToItem(it)
	if not it or not self.slider then return false end
	local idx
	for i, row in ipairs(self.filtered or {}) do
		if SameItem(row, it) then idx = i; break end
	end
	if not idx then
		for i, row in ipairs(self.filtered or {}) do
			if row.id == it.id then idx = i; break end
		end
	end
	if not idx then return false end
	self:UpdateScrollRange()
	local vis = self.visibleCount or VISIBLE_ROWS
	local hi = max(0, #(self.filtered or {}) - vis)
	local off = max(0, min(hi, idx - 1 - floor(vis / 2)))
	self.scrollOffset = off
	self.slider:SetValue(off)
	self:RenderVisibleRows()
	return true
end

-- Clears the Overview search box text without leaving stale filter state.
function OV:ClearSearch()
	self.searchText = ""
	if self.searchBox and (self.searchBox:GetText() or "") ~= "" then
		self.searchBox:SetText("")
	end
	self.searchText = ""
end

-- v1.0.2: Bubble Chart click -> select the item in the Market Grid list and scroll to its row.
-- Current view / category / search filters are kept when the item is already listed;
-- only filters that hide it are cleared (keeping the current sort order).
function OV:SelectItemInList(it)
	if not it then return false end
	if type(it) == "number" then
		local E = NS.Engine
		if E and not E.ready and E.Build then E:Build() end
		it = E and E.byId and E.byId[it] or nil
		if not it then return false end
	end
	local function find()
		for _, row in ipairs(self.filtered or {}) do
			if SameItem(row, it) or row.id == it.id then return row end
		end
		return nil
	end
	if NS.UI then
		if not NS.UI.frame then NS.UI:Create() end
		if NS.db.activeTab ~= "overview" or not (NS.UI.frame and NS.UI.frame:IsShown()) then
			NS.UI:ShowTab("overview")
		end
		if NS.UI.frame then
			NS.UI.frame:Show()
			if NS.UI.frame.Raise then pcall(NS.UI.frame.Raise, NS.UI.frame) end
		end
	end
	self.selectedItem = it
	self.userCleared = false
	self:RefreshRows()
	local row = find()
	if not row then
		NS.db.subView = "all"
		NS.db.category = "all"
		self:ClearSearch()
		self.selectedItem = it
		self:Refresh()
		row = find()
	end
	if row then self.selectedItem = row end
	self:ScrollToItem(self.selectedItem)
	self:UpdateDetail()
	self:RenderVisibleRows()
	self:UpdateTileSelection()
	return row ~= nil
end

-- Top summary cards: jump straight to the card's item.
--   biggest                       -> All Markets, Gold/Day desc
--   cheap / dear / selling        -> that filter
--   bestCooldown (view "crafts")  -> Cooldowns & Crafts tab, that recipe
-- Category and search filters are cleared so the item is always visible.
function OV:JumpToTile(def, it)
	if not def or not it then return false end
	if def.view == "crafts" then
		if NS.CraftsTab and NS.UI then
			NS.CraftsTab:OpenRecipe(it, true)
			return true
		end
		return false
	end
	local view = def.view or "all"
	if view == "biggest" then view = "all" end -- Biggest Market lives in All Markets, sorted by Gold / Day
	NS.db.subView = view
	NS.db.category = "all"
	if view == "cheap" or view == "dear" then
		NS.db.sortKey = "impact"
		NS.db.sortAsc = false
	elseif view == "selling" then
		NS.db.sortKey = "hoursLeft"
		NS.db.sortAsc = true
	else
		NS.db.sortKey = "gpd"
		NS.db.sortAsc = false
	end
	self:ClearSearch()
	if NS.UI and NS.UI.frame and NS.db.activeTab ~= "overview" then NS.UI:ShowTab("overview") end
	self.selectedItem = it
	self.userCleared = false
	self:Refresh()
	-- the selected row may be a different table instance for the same item
	for _, row in ipairs(self.filtered or {}) do
		if SameItem(row, it) or row.id == it.id then self.selectedItem = row; break end
	end
	self:ScrollToItem(self.selectedItem)
	self:UpdateDetail()
	self:RenderVisibleRows()
	self:UpdateTileSelection()
	return true
end

function OV:ToggleItem(item)
	if not item then return end
	if SameItem(self.selectedItem, item) then
		self:ClearSelection()
	else
		self:SelectItem(item)
	end
end

function OV:SelectItem(item)
	self.selectedItem = item
	self.userCleared = false
	self:UpdateDetail()
	self:RenderVisibleRows()
	self:UpdateTileSelection()
end

function OV:ClearSelection()
	if not self.selectedItem and self.userCleared then return end
	self.selectedItem = nil
	self.userCleared = true
	self:UpdateDetail()
	self:RenderVisibleRows()
	self:UpdateTileSelection()
end

-- v1.1.0: the RANGE KPI never truncates with "...": full compact money first, then drop copper from
-- silver amounts >= 10s, then also drop the % change, then whole silver / gold only.
local function StripColors(t)
	if NS.StripMoneyMarkup then return NS.StripMoneyMarkup(t) end
	return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function RangeMoneyTight(copper)
	local v = floor(math.abs(copper or 0) + 0.5)
	local g = floor(v / 10000)
	local sv = floor((v % 10000) / 100)
	if g == 0 and sv >= 10 then return "|cffc9d0d8" .. sv .. "|r" .. NS.COIN_ICON.s end
	return NS.FormatMoney(copper, true)
end
local function RangeMoneyWhole(copper)
	local v = floor(math.abs(copper or 0) + 0.5)
	local g = floor(v / 10000)
	local sv = floor((v % 10000) / 100)
	if g >= 1 then return "|cfff3c95f" .. g .. "|r" .. NS.COIN_ICON.g end
	if sv >= 1 then return "|cffc9d0d8" .. sv .. "|r" .. NS.COIN_ICON.s end
	return NS.FormatMoney(copper, true)
end
function FitRangeText(fs, lo, hi, change)
	-- the value is anchored LEFT 10 .. RIGHT -6 inside a fixed KPI_W cell
	local avail = KPI_W - 16
	local function W(t)
		if fs and fs.SetText and fs.GetStringWidth then
			local prev = fs.GetText and fs:GetText()
			fs:SetText(t)
			local w = fs:GetStringWidth() or 0
			if prev ~= nil then fs:SetText(prev) end
			-- mock / unloaded fonts can report 0: fall back to a character estimate
			if w <= 0 then w = #StripColors(t) * 6 end
			return w
		end
		return #StripColors(t) * 6
	end
	local pct = change and ("  " .. NS.FormatPct(change, true)) or ""
	local sep = " |cff978a73-|r "
	local cands = {
		NS.FormatMoney(lo, true) .. sep .. NS.FormatMoney(hi, true) .. pct,
		RangeMoneyTight(lo) .. sep .. RangeMoneyTight(hi) .. pct,
		RangeMoneyTight(lo) .. sep .. RangeMoneyTight(hi),
		RangeMoneyWhole(lo) .. sep .. RangeMoneyWhole(hi),
	}
	for _, t in ipairs(cands) do
		if W(t) <= avail then return t end
	end
	return cands[#cands]
end
OV.FitRangeText = FitRangeText

function OV:SetRange(rangeId)
	if not RANGE_SECS[rangeId] then return end
	self.detailMode = rangeId
	if NS.db then NS.db.chartRange = rangeId end
	self:UpdateDetail()
end

function OV:UpdateRangeButtons()
	for id, b in pairs(self.rangeButtons or {}) do
		b:SetActive(id == self.detailMode)
	end
end

function OV:UpdateDetailStar()
	local star = self.detStar
	if not star then return end
	star:Update()
	if self.selectedItem and self.selectedItem.id then
		local tw = self.detTitle:GetStringWidth() or 0
		tw = math.min(tw, (self.detTitle:GetWidth() or 360) - 2)
		star:ClearAllPoints()
		star:SetPoint("LEFT", self.detTitle, "LEFT", tw + 8, 0)
		if self.detTitleBtn then self.detTitleBtn:SetWidth(math.max(10, tw)) end
	end
	end

function OV:UpdateDetail()
	local it = self.selectedItem
	self:UpdateRangeButtons()
	if self.btnClear then self.btnClear:SetShown(it ~= nil) end
	if self.viewCraftBtn then
		local show = false
		if it and it.id and NS.CraftsTab and NS.CraftsTab.HasKnownRecipeForItem then
			local ok, known = pcall(NS.CraftsTab.HasKnownRecipeForItem, NS.CraftsTab, it.id)
			show = ok and known == true
		end
		self.viewCraftBtn:SetShown(show)
	end
	if self.shopListBtn then
		self.shopListBtn:SetShown(it ~= nil and it.id ~= nil)
		local anchor = (self.viewCraftBtn and self.viewCraftBtn:IsShown()) and self.viewCraftBtn or self.btnClear
		if anchor then
			self.shopListBtn:ClearAllPoints()
			self.shopListBtn:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
		end
	end

	if not it then
		self.detIcon:SetItem(nil, 1)
		self.detTitle:SetText("|cff978a73Select any item row, highlight tile, or bubble to inspect|r")
		self.detSub:SetText("")
		for _, cell in ipairs(self.kpiCells or {}) do
			cell.value:SetText("|cff6e6354--|r")
		end
		if self.kpiCells and self.kpiCells[6] then self.kpiCells[6].label:SetText(tostring(self.detailMode or "7d"):upper() .. " RANGE") end
		self.detChart.itemName = nil
		self.detChart:SetEmptyText("No item selected - click any item to inspect its price history")
		self.detChart:SetData(nil)
		self:UpdateDetailStar()
		return
	end

	self.detIcon:SetItem(it.icon, it.q)
	self.detTitle:SetText(NS.QualityName(it.name, it.q))
	local statusStr = it.isSellingOut and string.format("  |cfff07a62SELLING OUT (~%.1fh left)|r", it.hoursLeft or 0) or ""
	self.detSub:SetText((it.catLabel or "") .. "  |  ID " .. tostring(it.id) .. statusStr)

	local K = self.kpiCells
	local pctTxt = it.pct and ("  " .. NS.FormatPct(it.pct, true)) or ""
	K[1].value:SetText(NS.FormatMoney(NS.DisplayPrice and NS.DisplayPrice(it.id, it.mkt) or it.mkt) .. pctTxt)
	K[2].value:SetText(NS.FormatMoney(it.weekMed))
	K[3].value:SetText(string.format("%s  |cff978a73(%d%% sell)|r",
		(it.spd or 0) >= 100 and NS.FormatInt(it.spd) or string.format("%.1f", it.spd or 0),
		floor((it.sr or 0) * 100 + 0.5)))
	K[4].value:SetText(NS.FormatMoney(it.gpd, true))
	K[5].value:SetText(string.format("%s  |cff978a73(avg %s)|r", NS.FormatInt(it.qty or 0), NS.FormatInt(it.usualQty or 0)))

	local points, st, info = NS.Engine:GetRangeSeries(it, self.detailMode)
	local rangeId = (info and info.id) or self.detailMode
	st = st or {}
	K[6].label:SetText(tostring(rangeId):upper() .. " RANGE")
	if st.lo and st.hi and (st.lo > 0 or st.hi > 0) then
		K[6].value:SetText(FitRangeText(K[6].value, st.lo, st.hi, st.change))
	else
		K[6].value:SetText("|cff6e6354--|r")
	end

	self.detChart.itemName = it.name
	self.detChart:SetEmptyText("No price history for this item")
	self.detChart:SetData(points, it.weekMed, it.pct, info)
	self:UpdateDetailStar()

end

-- ---------------------------------------------------------------------------
-- v1.0.2: professional toolbar. View tabs as one connected strip on a
-- bottom divider; category sub-tabs as low-profile connected tabs; utilities flush right.
-- ---------------------------------------------------------------------------
local function StyleTab(b, sub)
	if not b or b.umTab then return end
	b.umTab = true
	if b.SetBackdropColor then b:SetBackdropColor(0, 0, 0, 0) end
	if b.SetBackdropBorderColor then b:SetBackdropBorderColor(0, 0, 0, 0) end
	local fill = b:CreateTexture(nil, "BACKGROUND")
	fill:SetPoint("TOPLEFT", 0, 0)
	fill:SetPoint("BOTTOMRIGHT", 0, 1)
	b.tabFill = fill
	local under = b:CreateTexture(nil, "OVERLAY")
	under:SetHeight(2)
	under:SetPoint("BOTTOMLEFT", 0, 0)
	under:SetPoint("BOTTOMRIGHT", 0, 0)
	under:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 1)
	b.tabUnderline = under
	if not sub then
		local top = b:CreateTexture(nil, "OVERLAY")
		top:SetHeight(1)
		top:SetPoint("TOPLEFT", 1, 0)
		top:SetPoint("TOPRIGHT", -1, 0)
		top:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.55)
		b.tabTop = top
		-- thin separator between neighbouring tabs
		local sep = b:CreateTexture(nil, "ARTWORK")
		sep:SetWidth(1)
		sep:SetPoint("TOPRIGHT", 0, -6)
		sep:SetPoint("BOTTOMRIGHT", 0, 6)
		sep:SetColorTexture(C.lineMed[1], C.lineMed[2], C.lineMed[3], 0.55)
		b.tabSep = sep
	end
	b:SetScript("OnEnter", function(self)
		if not self.active then
			self.tabFill:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.06)
			self.text:SetTextColor(unpack(C.text))
		end
		if self.umTip then self.umTip(self) end
	end)
	b:SetScript("OnLeave", function(self)
		self:SetActive(self.active)
		if GameTooltip then GameTooltip:Hide() end
	end)
	function b:SetActive(active)
		self.active = active and true or false
		if self.SetBackdropColor then self:SetBackdropColor(0, 0, 0, 0) end
		if self.SetBackdropBorderColor then self:SetBackdropBorderColor(0, 0, 0, 0) end
		if self.active then
			self.tabFill:SetColorTexture(0.22, 0.17, 0.10, sub and 0.55 or 0.85)
			self.tabUnderline:Show()
			if self.tabTop then self.tabTop:Show() end
			self.text:SetTextColor(unpack(C.gold))
		else
			self.tabFill:SetColorTexture(0, 0, 0, 0)
			self.tabUnderline:Hide()
			if self.tabTop then self.tabTop:Hide() end
			self.text:SetTextColor(unpack(sub and C.textMuted or C.textDim))
		end
	end
	b:SetActive(b.active)
end

function OV:LayoutToolbar()
	if not self.bar1 or not self.subButtons then return end
	local px = 0
	for _, sv in ipairs(SUB_VIEWS) do
		local b = self.subButtons[sv.id]
		if b then
			b:ClearAllPoints()
			b:SetPoint("LEFT", px, 0)
			px = px + b:GetWidth()
		end
	end
end

function OV:StyleToolbarTabs()
	for _, sv in ipairs(SUB_VIEWS) do
		local b = self.subButtons[sv.id]
		if b then
			StyleTab(b, false)
			b:SetHeight(26)
			b:SetWidth((b.text:GetStringWidth() or 50) + 16)
		end
	end
	for _, cat in ipairs(NS.CATEGORIES) do
		local b = self.catButtons[cat.id]
		if b then
			StyleTab(b, true)
			b:SetWidth((b.text:GetStringWidth() or 30) + 16)
		end
	end
	local cx = 0
	for _, cat in ipairs(NS.CATEGORIES) do
		local b = self.catButtons[cat.id]
		if b then
			b:ClearAllPoints()
			b:SetPoint("LEFT", cx, 0)
			cx = cx + b:GetWidth()
		end
	end
	-- Columns: compact quiet utility button
	local cb = self.colBtn
	if cb then
		cb:SetHeight(22)
		cb:SetWidth(max(62, (cb.text:GetStringWidth() or 44) + 18))
	end
	self:UpdateFavButton()
	self:LayoutToolbar()
end
