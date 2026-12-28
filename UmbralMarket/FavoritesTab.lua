-- FavoritesTab (v1.0.4): top-level "Favorites" tab.
-- One list of everything starred (UmbralMarketDB.favorites, keyed by item id): starred Market Grid items
-- plus starred Cooldowns & Crafts recipes. It has its own list, selection, search and sort, so opening it
-- never touches the Market Grid or Cooldowns & Crafts filters. Clicking a row opens that item's details
-- here in this tab; Shift-click links the item to chat / the Auction House.
local _, NS = ...
local FT = {}
NS.FavoritesTab = FT

local C = NS.C
local T = NS.Theme
local floor, max, min = math.floor, math.max, math.min

local ROW_H = 34
local DETAIL_H = 160
local KIND_ORDER = { market = 1, cooldown = 2, craft = 3 }

local COLS = {
	{ key = "rank",  label = "#",            w = 34,  align = "CENTER", sort = false },
	{ key = "item",  label = "Favorite",     w = 250, align = "LEFT",   sort = "name", grow = true },
	{ key = "type",  label = "Type",         w = 150, align = "LEFT",   sort = "kind" },
	{ key = "price", label = "Price Now",    w = 90,  align = "RIGHT",  sort = "mkt" },
	{ key = "week",  label = "vs Week Mark", w = 92,  align = "CENTER", sort = "pct" },
	{ key = "spark", label = "7-Day Trend",  w = 104, align = "CENTER", sort = false },
	{ key = "earn",  label = "Gold / Profit", w = 104, align = "RIGHT", sort = "earn" },
	{ key = "spd",   label = "Sold / Day",   w = 70,  align = "RIGHT",  sort = "spd" },
	{ key = "stock", label = "AH Stock",     w = 76,  align = "RIGHT",  sort = "qty" },
}

local RANGE_BUTTONS = {
	{ id = "24h", label = "24h" },
	{ id = "3d",  label = "3d" },
	{ id = "7d",  label = "7d" },
	{ id = "30d", label = "30d" },
	{ id = "1y",  label = "1y" },
}

-- money text without FormatMoney's own color codes, so the detail line can tint profit green/red
local function PlainFavMoney(copper)
	local t = NS.FormatMoney(copper, true) or ""
	return (tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function EntryKey(e)
	if not e then return nil end
	if e.favKind == "market" then return "m:" .. tostring(e.id) end
	return "c:" .. tostring(e.recipeId or e.name) .. ":" .. tostring(e.id)
end
FT.EntryKey = EntryKey

local function SameEntry(a, b)
	if not a or not b then return false end
	return EntryKey(a) == EntryKey(b)
end

local function KindLabel(e)
	if e.favKind == "market" and e.craftSrc then
		local c = e.craftSrc
		local kind = (c.isCD and c.cdDays and c.cdDays > 0) and "Cooldown" or "Craft"
		return "|cffcdbfa7Market|r |cff6e6354+|r |cffc9a36b" .. kind .. "|r |cff978a73" .. ((c.prof and c.prof ~= "") and c.prof or "") .. "|r"
	end
	if e.favKind == "cooldown" then
		return "|cfff3c95fCooldown|r |cff978a73" .. ((e.prof and e.prof ~= "") and e.prof or "") .. "|r"
	elseif e.favKind == "craft" then
		return "|cffc9a36bCraft|r |cff978a73" .. ((e.prof and e.prof ~= "") and e.prof or "") .. "|r"
	end
	return "|cffcdbfa7Market|r |cff978a73" .. (e.catLabel or "") .. "|r"
end

local function EarnValue(e)
	if e.favKind == "market" then return e.gpd or 0 end
	return e.profit or 0
end

local function ItemLink(it)
	if it.link then return it.link end
	if GetItemInfo then
		local ok, _, link = pcall(GetItemInfo, it.id)
		if ok and link then return link end
	end
	return "item:" .. tostring(it.id)
end

-- All starred entries: market items first-class rows, plus starred recipes (cooldowns and crafts).
-- v1.0.7: favorites are keyed by item id, so an item starred in both the Market Grid and Cooldowns &
-- Crafts (e.g. Major Mana Potion) is ONE favorite. It shows once, as its Market row (price, trend,
-- stock, sold/day) with the recipe kept in e.craftSrc for the type label, tooltip and detail pane.
-- Several recipes that make the same item also collapse into one row.
function FT:CollectEntries()
	local E = NS.Engine
	local out = {}
	local byId = {}
	for i = 1, #(E.allItems or {}) do
		local it = E.allItems[i]
		if NS.IsFavorite(it.id) and not byId[it.id] then
			local e = {}
			for k, v in pairs(it) do e[k] = v end
			e.favKind = "market"
			e.favSrc = it
			out[#out + 1] = e
			byId[it.id] = e
		end
	end
	local CT = NS.CraftsTab
	local recipes = (CT and CT.GetAllRows) and CT:GetAllRows() or {}
	for _, r in ipairs(recipes) do
		if NS.IsFavorite(r.id) then
			local prev = byId[r.id]
			if prev then
				if not prev.craftSrc then prev.craftSrc = r end
			else
				local e = {}
				for k, v in pairs(r) do e[k] = v end
				e.favKind = r.isCD and "cooldown" or "craft"
				e.favSrc = r
				e.craftSrc = r
				out[#out + 1] = e
				byId[r.id] = e
			end
		end
	end
	return out
end

function FT:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	self.frame = f
	self.searchText = ""
	self.sortKey = "name"
	self.sortAsc = true
	self.detailMode = (NS.db and NS.db.chartRange) or "7d"
	self.selected = nil
	self.userCleared = false
	self.filtered = {}
	self.rows = {}
	self.scrollOffset = 0

	-- 1) Toolbar: title + hint on the left, count + search on the right
	local bar = CreateFrame("Frame", nil, f)
	bar:SetPoint("TOPLEFT", 0, 0)
	bar:SetPoint("TOPRIGHT", 0, 0)
	bar:SetHeight(26)
	self.bar = bar

	local star = bar:CreateTexture(nil, "OVERLAY")
	star:SetSize(16, 16)
	star:SetPoint("LEFT", 2, 0)
	star:SetTexture(NS.STAR_TEXTURE)
	NS.PaintStar(star, true, false)
	self.titleStar = star

	local title = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("LEFT", star, "RIGHT", 6, 0)
	title:SetText("|cfff3c95fFavorites|r")
	self.title = title

	local hint = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("LEFT", title, "RIGHT", 12, 0)
	hint:SetTextColor(unpack(C.textMuted))
	hint:SetText("Everything you starred in the Auction House and Cooldowns & Crafts. Click a star to remove it.")
	self.hint = hint

	local line = bar:CreateTexture(nil, "ARTWORK")
	line:SetHeight(1)
	line:SetPoint("BOTTOMLEFT", 0, 0)
	line:SetPoint("BOTTOMRIGHT", 0, 0)
	line:SetColorTexture(C.lineMed[1], C.lineMed[2], C.lineMed[3], 0.7)

	local searchBox = T.CreateSearchBox(bar, 185, 22, function(txt)
		self.searchText = (txt or ""):lower()
		self:Refresh()
	end)
	searchBox:SetPoint("RIGHT", 0, 1)
	self.searchBox = searchBox

	local countLbl = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	countLbl:SetPoint("RIGHT", searchBox, "LEFT", -10, 0)
	countLbl:SetTextColor(unpack(C.textMuted))
	self.countLbl = countLbl

	-- 2) Bottom detail pane (same layout language as the Market Grid detail pane)
	local detail = T.CreateFrame("Frame", nil, f)
	detail:SetPoint("BOTTOMLEFT", 0, 0)
	detail:SetPoint("BOTTOMRIGHT", 0, 0)
	detail:SetHeight(DETAIL_H)
	T.SkinPanel(detail, true)
	detail:EnableMouse(true)
	detail:SetScript("OnMouseUp", function() FT:ClearSelection() end)
	self.detail = detail

	self.detIcon = T.CreateItemIcon(detail, 34)
	self.detIcon:SetPoint("TOPLEFT", 12, -12)
	local iconBtn = self.detIcon
	if iconBtn.EnableMouse then iconBtn:EnableMouse(true) end
	iconBtn:SetScript("OnEnter", function(self)
		local it = FT.selected
		if not it or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		local ok = false
		if GameTooltip.SetItemByID then ok = pcall(GameTooltip.SetItemByID, GameTooltip, it.id) end
		if not ok and GameTooltip.SetHyperlink then ok = pcall(GameTooltip.SetHyperlink, GameTooltip, ItemLink(it)) end
		if ok then GameTooltip:Show() else GameTooltip:Hide() end
	end)
	iconBtn:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	iconBtn:SetScript("OnMouseUp", function(_, button)
		local it = FT.selected
		if it and button == "LeftButton" then NS.HandleShiftClick(it.id, it.prodName or it.name, button) end
	end)

	self.detTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.detTitle:SetPoint("TOPLEFT", self.detIcon, "TOPRIGHT", 10, 2)
	self.detTitle:SetWidth(360)
	self.detTitle:SetJustifyH("LEFT")
	self.detTitle:SetWordWrap(false)

	local titleBtn = CreateFrame("Button", nil, detail)
	titleBtn:SetPoint("TOPLEFT", self.detTitle, "TOPLEFT", 0, 2)
	titleBtn:SetPoint("BOTTOMLEFT", self.detTitle, "BOTTOMLEFT", 0, -2)
	titleBtn:SetWidth(40)
	titleBtn:SetScript("OnClick", function(_, button)
		local it = FT.selected
		if it and NS.HandleShiftClick(it.id, it.prodName or it.name, button) then return end
		FT:ClearSelection()
	end)
	self.detTitleBtn = titleBtn

	self.detStar = NS.OverviewTab.CreateStarButton(detail, 18, function()
		local it = FT.selected
		return it and it.id or nil
	end)
	self.detStar:SetPoint("LEFT", self.detTitle, "LEFT", 0, 0)
	self.detStar:SetFrameLevel(detail:GetFrameLevel() + 5)

	self.detSub = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detSub:SetPoint("TOPLEFT", self.detTitle, "BOTTOMLEFT", 0, -3)
	self.detSub:SetTextColor(unpack(C.textMuted))

	self.kpiCells = {}
	local KPI_X, KPI_TOP, KPI_W, KPI_H, KPI_GAP = 12, -54, 134, 46, 6
	for r = 1, 2 do
		for c = 1, 3 do
			local idx = (r - 1) * 3 + c
			local cell = CreateFrame("Frame", nil, detail)
			cell:SetHeight(KPI_H)
			local bg = cell:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			bg:SetColorTexture(C.panel2[1], C.panel2[2], C.panel2[3], 0.85)
			local accent = cell:CreateTexture(nil, "BORDER")
			accent:SetWidth(2)
			accent:SetPoint("TOPLEFT", 0, 0)
			accent:SetPoint("BOTTOMLEFT", 0, 0)
			accent:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.35)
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
	local KPI_RIGHT = KPI_X + 3 * KPI_W + 2 * KPI_GAP

	self.rangeButtons = {}
	local rx = 10
	for i = #RANGE_BUTTONS, 1, -1 do
		local rb = RANGE_BUTTONS[i]
		local b = T.CreatePill(detail, rb.label, 20, function()
			FT:SetRange(rb.id)
		end)
		b:SetWidth(max(40, b:GetWidth() - 8))
		b:SetPoint("TOPRIGHT", -rx, -8)
		rx = rx + b:GetWidth() + 4
		self.rangeButtons[rb.id] = b
	end
	local clr = T.CreatePill(detail, "Clear", 20, function() FT:ClearSelection() end)
	clr:SetWidth(max(44, clr:GetWidth() - 8))
	clr:SetPoint("TOPRIGHT", -rx - 6, -8)
	self.btnClear = clr

	self.detChart = NS.Sparkline.CreateDetailChart(detail)
	self.detChart:SetPoint("TOPLEFT", KPI_RIGHT + 16, -32)
	self.detChart:SetPoint("BOTTOMRIGHT", -10, 8)

	-- 3) Grid
	local gridBox = T.CreateFrame("Frame", nil, f)
	gridBox:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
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
	for _, col in ipairs(COLS) do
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
		if col.sort then
			hb:SetScript("OnClick", function()
				if FT.sortKey == col.sort then
					FT.sortAsc = not FT.sortAsc
				else
					FT.sortKey = col.sort
					FT.sortAsc = (col.sort == "name" or col.sort == "kind")
				end
				FT:Refresh()
			end)
		end
		self.colHeaders[col.key] = hb
	end

	local listArea = CreateFrame("Frame", nil, gridBox)
	-- v1.1.0: inner padding so rows/stars never sit tight against the list box border
	listArea:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 3, -2)
	listArea:SetPoint("BOTTOMRIGHT", gridBox, "BOTTOMRIGHT", -18, 6)
	listArea:EnableMouseWheel(true)
	listArea:EnableMouse(true)
	listArea:SetScript("OnMouseUp", function() FT:ClearSelection() end)
	self.listArea = listArea
	if listArea.SetClipsChildren then listArea:SetClipsChildren(true) end -- keep rows from drawing past the list edge
	if gridBox.SetClipsChildren then gridBox:SetClipsChildren(true) end -- keep rows from drawing past the list edge

	local slider = CreateFrame("Slider", "UmbralMarketFavoritesSlider", gridBox, "UIPanelScrollBarTemplate")
	slider:SetPoint("TOPRIGHT", -2, -44)
	slider:SetPoint("BOTTOMRIGHT", -2, 18)
	slider:SetMinMaxValues(0, 0)
	slider:SetValueStep(1)
	slider:SetScript("OnValueChanged", function(_, value)
		self.scrollOffset = floor((value or 0) + 0.5)
		self:RenderVisibleRows()
	end)
	slider:SetValue(0)
	self.slider = slider

	local function wheel(_, delta)
		local cur = slider:GetValue() or 0
		local _, hi = slider:GetMinMaxValues()
		slider:SetValue(max(0, min(hi or 0, cur - (delta or 0) * 3)))
	end
	listArea:SetScript("OnMouseWheel", wheel)
	self.wheelHandler = wheel

	local empty = listArea:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	empty:SetPoint("TOP", 0, -40)
	empty:SetWidth(560)
	empty:SetJustifyH("CENTER")
	empty:SetTextColor(unpack(C.textMuted))
	empty:Hide()
	self.emptyLbl = empty

	f:SetScript("OnSizeChanged", function()
		FT:LayoutColumns()
		FT:UpdateScrollRange()
		FT:RenderVisibleRows()
	end)

	NS.RegisterFavoritesListener(function()
		if not FT.frame then return end
		FT:Refresh(true)
	end)

	f:Hide()
	self:BuildShoppingUI()
	return f
end

function FT:LayoutColumns()
	local total = (self.hdr:GetWidth() or 0)
	if total < 100 then total = 1000 end
	local fixed, grow = 0, nil
	for _, col in ipairs(COLS) do
		if col.grow then grow = col else fixed = fixed + col.w end
	end
	local widths = {}
	for _, col in ipairs(COLS) do widths[col.key] = col.w end
	if grow then widths[grow.key] = max(grow.w, total - fixed) end
	local x = 0
	self.colX = {}
	for _, col in ipairs(COLS) do
		local hb = self.colHeaders[col.key]
		hb:ClearAllPoints()
		hb:SetPoint("TOPLEFT", self.hdr, "TOPLEFT", x, 0)
		hb:SetWidth(widths[col.key])
		self.colX[col.key] = x
		x = x + widths[col.key]
		local lbl = col.label
		if col.sort and self.sortKey == col.sort then lbl = lbl .. (self.sortAsc and " ^" or " v") end
		hb.text:SetText(lbl)
	end
	self.colW = widths
	for _, row in ipairs(self.rows) do self:PlaceCells(row) end
end

function FT:PlaceCells(row)
	if not self.colX then return end
	for _, col in ipairs(COLS) do
		local cell = row.cells[col.key]
		cell:ClearAllPoints()
		cell:SetPoint("TOPLEFT", row, "TOPLEFT", self.colX[col.key], 0)
		cell:SetWidth(self.colW[col.key])
	end
end

function FT:EnsureRowPool(count)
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
		for _, col in ipairs(COLS) do
			local cell = CreateFrame("Frame", nil, row)
			cell:SetHeight(ROW_H)
			row.cells[col.key] = cell
		end

		row.rankTxt = row.cells.rank:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.rankTxt:SetPoint("CENTER")

		row.star = NS.OverviewTab.CreateStarButton(row.cells.item, 16, function()
			return row.data and row.data.id or nil
		end)
		row.star.row = row
		row.star:SetPoint("LEFT", 3, 0)
		row.star:SetFrameLevel(row:GetFrameLevel() + 3)
		if self.wheelHandler then
			row:EnableMouseWheel(true)
			row:SetScript("OnMouseWheel", self.wheelHandler)
			row.star:EnableMouseWheel(true)
			row.star:SetScript("OnMouseWheel", self.wheelHandler)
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

		row.typeTxt = row.cells.type:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.typeTxt:SetPoint("LEFT", 6, 0)
		row.typeTxt:SetPoint("RIGHT", -4, 0)
		row.typeTxt:SetJustifyH("LEFT")
		row.typeTxt:SetWordWrap(false)

		row.priceTxt = row.cells.price:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.priceTxt:SetPoint("RIGHT", -6, 0)
		row.priceTxt:SetJustifyH("RIGHT")

		row.weekBadge = T.CreateBadge(row.cells.week, 74, 18)
		row.weekBadge:SetPoint("CENTER")

		row.spark = NS.Sparkline.CreateMini(row.cells.spark, 94, 24)
		row.spark:SetPoint("CENTER")

		row.earnTxt = row.cells.earn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.earnTxt:SetPoint("RIGHT", -6, 0)
		row.earnTxt:SetJustifyH("RIGHT")

		row.spdTxt = row.cells.spd:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.spdTxt:SetPoint("RIGHT", -6, 0)
		row.spdTxt:SetJustifyH("RIGHT")

		row.stockTxt = row.cells.stock:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.stockTxt:SetPoint("RIGHT", -6, 0)
		row.stockTxt:SetJustifyH("RIGHT")

		row:SetScript("OnEnter", function(self)
			self.hovered = true
			self.bg:SetColorTexture(unpack(C.rowHover))
			local d = self.data
			if d and GameTooltip then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(NS.QualityName(d.name, d.q))
				GameTooltip:AddDoubleLine("Price Now (mkt):", NS.FormatMoney(d.mkt), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("vs Week Mark:", NS.FormatPct(d.pct, true), 0.8, 0.75, 0.65, 1, 1, 1)
				if d.favKind ~= "market" then
					GameTooltip:AddDoubleLine("Craft Profit (95%):", NS.FormatMoney(d.profit), 0.95, 0.79, 0.37, 1, 1, 1)
					GameTooltip:AddDoubleLine("Mats Cost:", NS.FormatMoney(d.matsCost), 0.8, 0.75, 0.65, 1, 1, 1)
				else
					GameTooltip:AddDoubleLine("Gold / Day:", NS.FormatMoney(d.gpd, true), 0.8, 0.75, 0.65, 1, 1, 1)
				end
				if d.favKind == "market" and d.craftSrc then
					local c = d.craftSrc
					GameTooltip:AddLine(" ")
					GameTooltip:AddDoubleLine("Crafted by:", (c.prof and c.prof ~= "") and c.prof or "Craft", 0.8, 0.75, 0.65, 1, 1, 1)
					if c.name and c.prodName and c.name ~= c.prodName then
						GameTooltip:AddDoubleLine("Recipe:", c.name, 0.8, 0.75, 0.65, 1, 1, 1)
					end
					GameTooltip:AddDoubleLine("Mats (AH):", NS.FormatMoney(c.matsCost), 0.8, 0.75, 0.65, 1, 1, 1)
					GameTooltip:AddDoubleLine("Craft Profit (95%):", NS.FormatMoney(c.profit), 0.95, 0.79, 0.37, 1, 1, 1)
				end
				GameTooltip:AddLine("|cff978a73Click to see details below. Shift-click to link.|r")
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function(self)
			self.hovered = false
			if GameTooltip then GameTooltip:Hide() end
			FT:ApplyRowBg(self)
		end)
		row:SetScript("OnClick", function(self, button)
			local d = self.data
			if not d then return end
			if NS.HandleShiftClick(d.id, d.prodName or d.name, button) then return end
			FT:ToggleEntry(d)
		end)
		row:Hide()
		self.rows[i] = row
		self:PlaceCells(row)
	end
end

function FT:ApplyRowBg(row)
	if row.data and self.selected and SameEntry(row.data, self.selected) then
		row.bg:SetColorTexture(unpack(C.rowSelect))
	elseif row.hovered then
		row.bg:SetColorTexture(unpack(C.rowHover))
	elseif (row.rowIndex or 0) % 2 == 0 then
		row.bg:SetColorTexture(unpack(C.rowAlt))
	else
		row.bg:SetColorTexture(0, 0, 0, 0)
	end
end

function FT:Refresh(keepScroll)
	if not self.frame then return end
	local E = NS.Engine
	if not E.ready then
		-- No snapshot for the selected house: clear favorite rows, detail, counters, and refresh shopping lists
		self.filtered = {}
		self.selected = nil
		self.totalStarred = 0
		for _, row in ipairs(self.rows or {}) do if row then row.data = nil; row:Hide() end end
		if self.countLbl then self.countLbl:SetText("0 favorites") end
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
		if self.subBar then
			self:EnsureRowListButtons()
			if self.subView == nil then
				self.subView = (NS.db and NS.db.favSubView) or "starred"
				local lists = self.subView == "lists"
				if self.bar then self.bar:SetShown(not lists) end
				if self.gridBox then self.gridBox:SetShown(not lists) end
				if self.detail then self.detail:SetShown(not lists) end
				if self.shopView then self.shopView:SetShown(lists) end
			end
			self:RefreshShoppingLists()
			self:UpdateSubTabs()
		end
		return
	end
	if self.subBar then
		self:EnsureRowListButtons()
		if self.subView == nil then self:SetSubView((NS.db and NS.db.favSubView) or "starred"); return end
		if self.subView == "lists" then
			self.totalStarred = #self:CollectEntries()
			self:UpdateSubTabs()
			self:RefreshShoppingLists()
			return
		end
	end
	local prevOff = self.scrollOffset or 0

	local all = self:CollectEntries()
	self.totalStarred = #all
	local q = self.searchText or ""
	local out = {}
	for _, e in ipairs(all) do
		local ok = (q == "")
		if not ok then
			ok = (e.nameLower and e.nameLower:find(q, 1, true) ~= nil)
				or (e.prodName and e.prodName:lower():find(q, 1, true) ~= nil)
				or (e.name and e.name:lower():find(q, 1, true) ~= nil)
		end
		if ok then out[#out + 1] = e end
	end

	local sk = self.sortKey or "name"
	local asc = self.sortAsc
	local function val(e)
		if sk == "name" then return e.nameLower or (e.name or ""):lower() end
		if sk == "kind" then return KIND_ORDER[e.favKind] or 9 end
		if sk == "earn" then return EarnValue(e) end
		return e[sk]
	end
	table.sort(out, function(a, b)
		local va, vb = val(a), val(b)
		if type(va) ~= "string" then va = va or (asc and 1e15 or -1e15) end
		if type(vb) ~= "string" then vb = vb or (asc and 1e15 or -1e15) end
		if va == vb then
			local na, nb = a.nameLower or "", b.nameLower or ""
			if na ~= nb then return na < nb end
			return (KIND_ORDER[a.favKind] or 9) < (KIND_ORDER[b.favKind] or 9)
		end
		if asc then return va < vb else return va > vb end
	end)
	self.filtered = out

	-- keep the selection pointing at the matching entry; drop it if it was unstarred
	if self.selected then
		local found
		for _, e in ipairs(out) do if SameEntry(e, self.selected) then found = e; break end end
		if found then
			self.selected = found
		elseif not NS.IsFavorite(self.selected.id) or q == "" then
			self.selected = nil
		end
	end
	if not self.selected and not self.userCleared and out[1] then self.selected = out[1] end

	-- v1.0.9: split into market-only, craft-only (incl. cooldowns) and merged "Market + Craft" favorites,
	-- and list only the non-zero parts, so merged items never show up as "0 crafts".
	local nMarket, nCraft, nBoth = 0, 0, 0
	for _, e in ipairs(all) do
		if e.favKind == "market" and e.craftSrc then nBoth = nBoth + 1
		elseif e.favKind == "market" then nMarket = nMarket + 1
		else nCraft = nCraft + 1 end
	end
	local parts = {}
	if nMarket > 0 then parts[#parts + 1] = nMarket .. " market" end
	if nCraft > 0 then parts[#parts + 1] = nCraft .. (nCraft == 1 and " craft" or " crafts") end
	if nBoth > 0 then parts[#parts + 1] = nBoth .. " market & craft" end
	local breakdown = #parts > 0 and ("  |cff6e6354(" .. table.concat(parts, ", ") .. ")|r") or ""
	self.countLbl:SetText(string.format("%d favorite%s%s", #all, #all == 1 and "" or "s", breakdown))

	if #out == 0 then
		if NS.GetFavoriteCount() == 0 then
			self.emptyLbl:SetText("No favorites yet - click the star on any Auction House item or recipe to pin it here.")
		elseif #all == 0 then
			self.emptyLbl:SetText("Your starred items are not in the current market data.")
		else
			self.emptyLbl:SetText("No favorites match the current search.")
		end
		self.emptyLbl:Show()
	else
		self.emptyLbl:Hide()
	end

	self:LayoutColumns()
	self:UpdateScrollRange()
	if keepScroll then
		local _, hi = self.slider:GetMinMaxValues()
		prevOff = max(0, min(hi or 0, prevOff))
		self.scrollOffset = prevOff
		self.slider:SetValue(prevOff)
	else
		self.scrollOffset = 0
		self.slider:SetValue(0)
	end
	self:RenderVisibleRows()
	self:UpdateDetail()
	self:UpdateSubTabs()
end

function FT:UpdateScrollRange()
	local h = self.listArea:GetHeight() or 300
	local vis = max(4, floor(h / ROW_H))
	self.visibleCount = vis
	self:EnsureRowPool(vis + 2)
	local maxOff = max(0, #self.filtered - vis)
	self.slider:SetMinMaxValues(0, maxOff)
	if (self.scrollOffset or 0) > maxOff then self.scrollOffset = maxOff end
end

function FT:RenderVisibleRows()
	if not self.rows then return end -- slider may fire OnValueChanged during Create, before the row pool exists
	local vis = self.visibleCount or 10
	local off = self.scrollOffset or 0
	for i = 1, #self.rows do
		local row = self.rows[i]
		local idx = off + i
		local e = (i <= vis) and self.filtered[idx] or nil
		if e then
			row.data = e
			row.rowIndex = idx
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -((i - 1) * ROW_H))
			row:SetPoint("TOPRIGHT", 0, -((i - 1) * ROW_H))
			row.rankTxt:SetText("|cff978a73" .. idx .. "|r")
			row.icon:SetItem(e.icon, e.q)
			row.star:Update()
			local qtyTag = (e.favKind ~= "market" and (e.craftQty or 1) > 1) and (" |cff978a73x" .. e.craftQty .. "|r") or ""
			row.nameTxt:SetText(NS.QualityName(e.name, e.q) .. qtyTag)
			local sub
			if e.favKind == "market" then
				sub = "|cff978a73" .. (e.catLabel or "") .. "|r"
			else
				sub = "|cff978a73" .. ((e.prof and e.prof ~= "") and e.prof or "Craft") .. "|r"
				if e.prodName and e.prodName ~= e.name then sub = sub .. " |cff6e6354- makes " .. e.prodName .. "|r" end
			end
			row.subTxt:SetText(sub)
			row.typeTxt:SetText(KindLabel(e))
			row.priceTxt:SetText(NS.FormatMoney(NS.DisplayPrice and NS.DisplayPrice(e.id, e.mkt) or e.mkt, true))
			row.weekBadge:SetPct(e.pct)
			row.spark:SetSeries(e.spark7, e.weekMed, e.pct)
			if e.favKind == "market" then
				row.earnTxt:SetText(NS.FormatMoney(e.gpd, true) .. "|cff978a73/d|r")
			else
				local p = e.profit or 0
				row.earnTxt:SetText((p >= 0 and "|cff4fd18b" or "|cfff07a62") .. NS.FormatMoney(p, true) .. "|r")
			end
			row.spdTxt:SetText((e.spd or 0) >= 100 and NS.FormatInt(e.spd) or string.format("%.1f", e.spd or 0))
			row.stockTxt:SetText("|cffcdbfa7" .. NS.FormatInt(e.qty or 0) .. "|r")
			self:ApplyRowBg(row)
			row:Show()
		else
			row.data = nil
			row:Hide()
		end
	end
end

function FT:ToggleEntry(e)
	if not e then return end
	if SameEntry(self.selected, e) then
		self:ClearSelection()
	else
		self.selected = e
		self.userCleared = false
		self:UpdateDetail()
		self:RenderVisibleRows()
	end
end

function FT:ClearSelection()
	if not self.selected and self.userCleared then return end
	self.selected = nil
	self.userCleared = true
	self:UpdateDetail()
	self:RenderVisibleRows()
end

function FT:SetRange(rangeId)
	self.detailMode = rangeId
	self:UpdateDetail()
end

function FT:UpdateDetailStar()
	local star = self.detStar
	if not star then return end
	star:Update()
	if self.selected then
		local tw = self.detTitle:GetStringWidth() or 0
		tw = min(tw, (self.detTitle:GetWidth() or 360) - 2)
		star:ClearAllPoints()
		star:SetPoint("LEFT", self.detTitle, "LEFT", tw + 8, 0)
		if self.detTitleBtn then self.detTitleBtn:SetWidth(max(10, tw)) end
	end
end

function FT:UpdateDetail()
	local it = self.selected
	for id, b in pairs(self.rangeButtons or {}) do b:SetActive(id == self.detailMode) end
	if self.btnClear then self.btnClear:SetShown(it ~= nil) end
	local K = self.kpiCells
	if not it then
		self.detIcon:SetItem(nil, 1)
		self.detTitle:SetText("|cff978a73Select a favorite to inspect its price history|r")
		self.detSub:SetText("")
		for _, cell in ipairs(K) do cell.value:SetText("|cff6e6354--|r"); end
		for i, t in ipairs({ "PRICE NOW", "7-DAY AVG", "SOLD / DAY", "GOLD / DAY", "AH STOCK", "7D RANGE" }) do K[i].label:SetText(t) end
		self.detChart.itemName = nil
		self.detChart:SetEmptyText("No favorite selected - click any favorite to inspect it")
		self.detChart:SetData(nil)
		self:UpdateDetailStar()
		return
	end

	self.detIcon:SetItem(it.icon, it.q)
	self.detTitle:SetText(NS.QualityName(it.name, it.q))
	local craft = it.favKind ~= "market"
	if craft then
		local prod = ""
		if it.prodName and it.prodName ~= it.name then prod = "  |  Makes " .. (it.craftQty or 1) .. "x " .. it.prodName end
		local cd = (it.isCD and it.cdDays and it.cdDays > 0) and (it.cdDays .. "-day cooldown") or "Repeatable craft"
		self.detSub:SetText((it.prof or "") .. "  |  " .. cd .. prod)
		K[1].label:SetText("MATS (AH)")
		K[1].value:SetText(NS.FormatMoney(it.matsCost))
		K[2].label:SetText("SELL PRICE")
		K[2].value:SetText(NS.FormatMoney(it.sellTotal))
		K[3].label:SetText("PROFIT (95%)")
		local p = it.profit or 0
		K[3].value:SetText((p >= 0 and "|cff4fd18b" or "|cfff07a62") .. NS.FormatMoney(p) .. "|r")
		K[4].label:SetText("SOLD / DAY")
		K[4].value:SetText(string.format("%s  |cff978a73(%d%% sell)|r",
			(it.spd or 0) >= 100 and NS.FormatInt(it.spd) or string.format("%.1f", it.spd or 0),
			floor((it.sr or 0) * 100 + 0.5)))
	else
		local statusStr = it.isSellingOut and string.format("  |cfff07a62SELLING OUT (~%.1fh left)|r", it.hoursLeft or 0) or ""
		local craftStr = ""
		if it.craftSrc then
			local c = it.craftSrc
			local p = c.profit or 0
			craftStr = "  |  |cffc9a36b" .. ((c.prof and c.prof ~= "") and c.prof or "Craft") .. "|r"
				.. " |cff978a73mats|r " .. NS.FormatMoney(c.matsCost, true)
				.. " |cff978a73profit|r " .. ((p >= 0 and "|cff4fd18b" or "|cfff07a62") .. PlainFavMoney(p) .. "|r")
		end
		self.detSub:SetText((it.catLabel or "") .. "  |  ID " .. tostring(it.id) .. statusStr .. craftStr)
		K[1].label:SetText("PRICE NOW")
		local pctTxt = it.pct and ("  " .. NS.FormatPct(it.pct, true)) or ""
		K[1].value:SetText(NS.FormatMoney(NS.DisplayPrice and NS.DisplayPrice(it.id, it.mkt) or it.mkt) .. pctTxt)
		K[2].label:SetText("7-DAY AVG")
		K[2].value:SetText(NS.FormatMoney(it.weekMed))
		K[4].label:SetText("GOLD / DAY")
		K[4].value:SetText(NS.FormatMoney(it.gpd, true))
	end
	if not craft then
		K[3].label:SetText("SOLD / DAY")
		K[3].value:SetText(string.format("%s  |cff978a73(%d%% sell)|r",
			(it.spd or 0) >= 100 and NS.FormatInt(it.spd) or string.format("%.1f", it.spd or 0),
			floor((it.sr or 0) * 100 + 0.5)))
	end
	K[5].label:SetText("AH STOCK")
	K[5].value:SetText(string.format("%s  |cff978a73(avg %s)|r", NS.FormatInt(it.qty or 0), NS.FormatInt(it.usualQty or 0)))

	local points, st, info = NS.Engine:GetRangeSeries(it, self.detailMode)
	local rangeId = (info and info.id) or self.detailMode
	st = st or {}
	K[6].label:SetText(tostring(rangeId):upper() .. " RANGE")
	if st.lo and st.hi and (st.lo > 0 or st.hi > 0) then
		K[6].value:SetText(NS.FormatMoney(st.lo, true) .. " |cff978a73-|r " .. NS.FormatMoney(st.hi, true)
			.. (st.change and ("  " .. NS.FormatPct(st.change, true)) or ""))
	else
		K[6].value:SetText("|cff6e6354--|r")
	end
	self.detChart.itemName = it.name
	self.detChart:SetEmptyText("No price history for this item")
	self.detChart:SetData(points, it.weekMed, it.pct, info)
	self:UpdateDetailStar()
end


-- ---------------------------------------------------------------------------
-- v1.1.0: Custom Shopping Lists inside the Favorites tab
-- Sub-tab pills: Starred Items (N) | Shopping Lists (N)
-- ---------------------------------------------------------------------------
local SL_LEFT_W = 210
local SL_ROW_H = 30
local SL_LIST_ROW_H = 38
local MUTED = "|cff978a73"
local GOLD = "|cfff3c95f"
local WHITE = "|cffeae2d3"
local EMERALD = "|cff4fd18b"
local CORAL = "|cfff06458"

local function CQ() return NS.CraftQueue end

local function Print(msg)
	if NS.Print then NS.Print(msg) end
end

local function GoldBtn(parent, label, w, h, onClick)
	local b = T.CreatePill(parent, label, h or 22, onClick)
	b:SetWidth(w or b:GetWidth())
	return b
end

local function MakeEdit(parent, w, h, placeholder)
	local box = T.CreateSearchBox(parent, w, h, nil)
	if box.placeholder then box.placeholder:SetText(placeholder or "") end
	-- search boxes carry a clear "x"; keep it for item search only
	return box
end

-- ---------- popup menu used by "+ List" on starred rows ----------
function FT:ShowListPicker(anchor, itemID, itemName)
	local m = self.listPicker
	if not m then
		m = T.CreateFrame("Frame", "UmbralMarketListPicker", UIParent)
		m:SetWidth(180)
		m:SetFrameStrata("FULLSCREEN_DIALOG")
		T.SkinPanel(m, true)
		m:EnableMouse(true)
		m.rows = {}
		m:Hide()
		self.listPicker = m
	end
	if m:IsShown() and m.itemID == itemID then m:Hide(); return end
	m.itemID = itemID
	local lists = CQ():GetShoppingLists()
	local n = #lists + 1
	for i = 1, n do
		local row = m.rows[i]
		if not row then
			row = CreateFrame("Button", nil, m)
			row:SetSize(172, 20)
			row:SetPoint("TOPLEFT", m, "TOPLEFT", 4, -4 - (i - 1) * 20)
			local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", 6, 0)
			fs:SetPoint("RIGHT", -6, 0)
			fs:SetJustifyH("LEFT")
			fs:SetWordWrap(false)
			row.text = fs
			local hl = row:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetColorTexture(0.95, 0.79, 0.37, 0.14)
			row:SetScript("OnClick", function(self)
				local l
				if self.isNew then
					l = CQ():CreateShoppingList(nil)
					l = CQ():AddToShoppingList(l.id, m.itemID, 1)
				else
					l = CQ():AddToShoppingList(self.listId, m.itemID, 1)
				end
				if l then Print(string.format('Added %s to "%s".', m.itemName or "item", l.name)) end
				m:Hide()
				FT:RefreshShoppingLists()
				FT:UpdateSubTabs()
			end)
			m.rows[i] = row
		end
		local l = lists[i]
		if l then
			row.isNew = false
			row.listId = l.id
			row.text:SetText(WHITE .. l.name .. "|r")
		else
			row.isNew = true
			row.listId = nil
			row.text:SetText(GOLD .. "+ New Shopping List|r")
		end
		row:Show()
	end
	for i = n + 1, #m.rows do m.rows[i]:Hide() end
	m.itemName = itemName
	m:SetHeight(8 + n * 20)
	m:ClearAllPoints()
	m:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -2)
	m:Show()
end

function FT:SendStarredToAH()
	local items = {}
	local n = 0
	for _, e in ipairs(self:CollectEntries()) do
		if e.id and not items[e.id] then items[e.id] = 1; n = n + 1 end
	end
	if n == 0 then Print("No starred items to send."); return 0 end
	CQ():AddDirectItems(items)
	Print(string.format("Sent %d starred item%s to the AH Shopping List.", n, n == 1 and "" or "s"))
	return n
end

-- ---------- sub-tab bar ----------
function FT:UpdateSubTabs()
	if not self.subBar then return end
	local ns = self.totalStarred or #self:CollectEntries()
	local nl = CQ() and CQ():GetShoppingListCount() or 0
	self.pillStarred.text:SetText("Starred Items (" .. ns .. ")")
	self.pillLists.text:SetText("Shopping Lists (" .. nl .. ")")
	self.pillStarred:SetWidth(math.max(52, (self.pillStarred.text:GetStringWidth() or 40) + 20))
	self.pillLists:SetWidth(math.max(52, (self.pillLists.text:GetStringWidth() or 40) + 20))
	self.pillLists:ClearAllPoints()
	self.pillLists:SetPoint("LEFT", self.pillStarred, "RIGHT", 6, 0)
	local lists = self.subView == "lists"
	self.pillStarred:SetActive(not lists)
	self.pillLists:SetActive(lists)
end

function FT:SetSubView(view)
	self.subView = (view == "lists") and "lists" or "starred"
	if NS.db then NS.db.favSubView = self.subView end
	if self.listPicker then self.listPicker:Hide() end
	local lists = self.subView == "lists"
	self.bar:SetShown(not lists)
	self.gridBox:SetShown(not lists)
	self.detail:SetShown(not lists)
	if self.shopView then self.shopView:SetShown(lists) end
	if lists then self:RefreshShoppingLists() else self:Refresh(true) end
	self:UpdateSubTabs()
end

function FT:BuildShoppingUI()
	local f = self.frame
	if self.subBar or not CQ() then return end

	-- sub-tab pill bar at the very top; existing Favorites content moves down 30px
	local sub = CreateFrame("Frame", nil, f)
	sub:SetPoint("TOPLEFT", 0, 0)
	sub:SetPoint("TOPRIGHT", 0, 0)
	sub:SetHeight(24)
	self.subBar = sub
	self.pillStarred = T.CreatePill(sub, "Starred Items (0)", 22, function() FT:SetSubView("starred") end)
	self.pillStarred:SetPoint("LEFT", 0, 0)
	self.pillLists = T.CreatePill(sub, "Shopping Lists (0)", 22, function() FT:SetSubView("lists") end)
	self.pillLists:SetPoint("LEFT", self.pillStarred, "RIGHT", 6, 0)

	self.bar:ClearAllPoints()
	self.bar:SetPoint("TOPLEFT", 0, -30)
	self.bar:SetPoint("TOPRIGHT", 0, -30)

	-- Starred view extras: Send All to AH
	local sendAll = GoldBtn(self.bar, "Send All to AH", 104, 22, function() FT:SendStarredToAH() end)
	sendAll:SetPoint("RIGHT", self.countLbl, "LEFT", -12, 0)
	sendAll:SetScript("OnEnter", function(self)
		if GameTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Send All to AH", 0.95, 0.79, 0.37)
			GameTooltip:AddLine("Adds every starred item (qty 1) to the AH Shopping List.", 0.8, 0.75, 0.65, true)
			GameTooltip:Show()
		end
	end)
	sendAll:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	self.sendAllBtn = sendAll

	-- "+ List" quick action on each starred row (pool grows in EnsureRowPool)
	self.shopView = self:CreateShoppingView(f)
	self.subView = (NS.db and NS.db.favSubView == "lists") and "lists" or "starred"
end

function FT:EnsureRowListButtons()
	for _, row in ipairs(self.rows or {}) do
		if not row.listBtn then
			local b = CreateFrame("Button", nil, row)
			b:SetSize(42, 18)
			b:SetPoint("RIGHT", row.cells.item, "RIGHT", -4, 0)
			b:SetFrameLevel(row:GetFrameLevel() + 4)
			local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("CENTER")
			fs:SetText(GOLD .. "+ List|r")
			b.text = fs
			b:SetScript("OnClick", function(self)
				local d = row.data
				if d and d.id then FT:ShowListPicker(self, d.id, d.name) end
			end)
			b:SetScript("OnEnter", function(self)
				fs:SetText(WHITE .. "+ List|r")
				if GameTooltip then
					GameTooltip:SetOwner(self, "ANCHOR_TOP")
					GameTooltip:SetText("Add to Shopping List", 0.95, 0.79, 0.37)
					GameTooltip:Show()
				end
			end)
			b:SetScript("OnLeave", function() fs:SetText(GOLD .. "+ List|r"); if GameTooltip then GameTooltip:Hide() end end)
			if self.wheelHandler then b:EnableMouseWheel(true); b:SetScript("OnMouseWheel", self.wheelHandler) end
			row.listBtn = b
			row.nameTxt:SetPoint("RIGHT", -48, 0)
			row.subTxt:SetPoint("RIGHT", -48, 0)
		end
	end
end

-- ---------- Shopping Lists view ----------
function FT:CreateShoppingView(parent)
	local v = CreateFrame("Frame", nil, parent)
	v:SetPoint("TOPLEFT", 0, -30)
	v:SetPoint("BOTTOMRIGHT", 0, 0)
	v:Hide()

	-- Left column: saved lists
	local left = T.CreateFrame("Frame", nil, v)
	left:SetPoint("TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", 0, 0)
	left:SetWidth(SL_LEFT_W)
	T.SkinPanel(left, false)
	v.left = left

	local nameBox = MakeEdit(left, SL_LEFT_W - 16 - 78, 22, "New list name...")
	nameBox:SetPoint("TOPLEFT", 8, -8)
	v.newNameBox = nameBox
	local newBtn = GoldBtn(left, "+ New List", 74, 22, function() FT:CreateListFromInput() end)
	newBtn:SetPoint("TOPRIGHT", -8, -8)
	v.newBtn = newBtn
	nameBox:SetScript("OnEnterPressed", function(self) FT:CreateListFromInput(); self:ClearFocus() end)

	local listArea = CreateFrame("Frame", nil, left)
	listArea:SetPoint("TOPLEFT", 6, -38)
	listArea:SetPoint("BOTTOMRIGHT", -6, 38)
	listArea:EnableMouseWheel(true)
	if listArea.SetClipsChildren then listArea:SetClipsChildren(true) end
	v.listArea = listArea
	v.listRows = {}
	v.listScroll = 0
	listArea:SetScript("OnMouseWheel", function(_, delta)
		v.listScroll = math.max(0, (v.listScroll or 0) - (delta or 0))
		FT:RefreshShoppingLists()
	end)
	local emptyL = listArea:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	emptyL:SetPoint("TOP", 0, -30)
	emptyL:SetWidth(SL_LEFT_W - 24)
	emptyL:SetJustifyH("CENTER")
	emptyL:SetTextColor(unpack(C.textMuted))
	emptyL:SetText("No shopping lists yet.\nType a name and click + New List.")
	v.leftEmpty = emptyL

	local renBtn = GoldBtn(left, "Rename", 92, 22, function() FT:StartRename() end)
	renBtn:SetPoint("BOTTOMLEFT", 8, 8)
	v.renameBtn = renBtn
	local delBtn = GoldBtn(left, "Delete", 92, 22, function() FT:DeleteClick() end)
	delBtn:SetPoint("BOTTOMRIGHT", -8, 8)
	v.deleteBtn = delBtn

	-- inline rename box (replaces the new-list box while renaming)
	local renBox = MakeEdit(left, SL_LEFT_W - 16 - 60, 22, "Rename list...")
	renBox:SetPoint("TOPLEFT", 8, -8)
	renBox:Hide()
	v.renameBox = renBox
	local renOk = GoldBtn(left, "Save", 56, 22, function() FT:CommitRename() end)
	renOk:SetPoint("TOPRIGHT", -8, -8)
	renOk:Hide()
	v.renameOk = renOk
	renBox:SetScript("OnEnterPressed", function(self) FT:CommitRename(); self:ClearFocus() end)
	renBox:SetScript("OnEscapePressed", function(self) FT:CancelRename(); self:ClearFocus() end)

	-- Right column
	local right = T.CreateFrame("Frame", nil, v)
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
	right:SetPoint("BOTTOMRIGHT", 0, 0)
	T.SkinInset(right)
	v.right = right

	local top = CreateFrame("Frame", nil, right)
	top:SetPoint("TOPLEFT", 1, -1)
	top:SetPoint("TOPRIGHT", -1, -1)
	top:SetHeight(34)
	local tbg = top:CreateTexture(nil, "BACKGROUND")
	tbg:SetAllPoints()
	tbg:SetColorTexture(unpack(C.headerBg))
	v.topBar = top

	v.selName = top:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	v.selName:SetPoint("LEFT", 12, 0)
	v.selName:SetWidth(170)
	v.selName:SetJustifyH("LEFT")
	v.selName:SetWordWrap(false)

	local sendBtn = T.CreatePill(top, "Send to AH", 24, function() FT:SendSelectedToAH() end)
	sendBtn:SetWidth(96)
	sendBtn:SetActive(true)
	sendBtn:SetPoint("RIGHT", -10, 0)
	v.sendBtn = sendBtn

	local addBox = MakeEdit(top, 200, 22, "Add item: name or ID...")
	addBox:SetPoint("RIGHT", sendBtn, "LEFT", -10, 0)
	v.addBox = addBox

	-- autocomplete dropdown
	local dd = T.CreateFrame("Frame", nil, right)
	dd:SetPoint("TOPLEFT", addBox, "BOTTOMLEFT", 0, -2)
	dd:SetWidth(260)
	dd:SetFrameLevel(right:GetFrameLevel() + 20)
	T.SkinPanel(dd, true)
	dd:EnableMouse(true)
	dd.rows = {}
	dd:Hide()
	v.dropdown = dd
	v.matches = {}
	addBox:SetScript("OnTextChanged", function(self)
		local txt = self:GetText() or ""
		if self.placeholder then self.placeholder:SetShown(txt == "") end
		FT:UpdateAddDropdown(txt)
	end)
	addBox:SetScript("OnEnterPressed", function(self)
		local m = v.matches[1]
		if m then FT:AddItemToSelected(m.id) end
		self:SetText("")
		self:ClearFocus()
		dd:Hide()
	end)
	addBox:SetScript("OnEscapePressed", function(self) self:ClearFocus(); dd:Hide() end)

	-- item table header
	local hdr = CreateFrame("Frame", nil, right)
	hdr:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, 0)
	hdr:SetPoint("TOPRIGHT", top, "BOTTOMRIGHT", 0, 0)
	hdr:SetHeight(24)
	local hbg = hdr:CreateTexture(nil, "BACKGROUND")
	hbg:SetAllPoints()
	hbg:SetColorTexture(unpack(C.headerBg))
	local hl = hdr:CreateTexture(nil, "BORDER")
	hl:SetHeight(1)
	hl:SetPoint("BOTTOMLEFT"); hl:SetPoint("BOTTOMRIGHT")
	hl:SetColorTexture(unpack(C.lineMed))
	v.itemHdr = hdr
	local function H(text, point, x, align)
		local fs = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint(point, x, 0)
		fs:SetJustifyH(align)
		fs:SetTextColor(unpack(C.bronze))
		fs:SetText(text)
		return fs
	end
	H("Item", "LEFT", 12, "LEFT")
	local hq = H("Quantity", "RIGHT", -262, "RIGHT"); hq:SetWidth(80); hq:SetJustifyH("CENTER")
	local hu = H("Unit Price", "RIGHT", -172, "RIGHT"); hu:SetWidth(84)
	local ho = H("On Hand", "RIGHT", -104, "RIGHT"); ho:SetWidth(62)
	local ht = H("Total Cost", "RIGHT", -28, "RIGHT"); ht:SetWidth(74)

	-- footer
	local foot = CreateFrame("Frame", nil, right)
	foot:SetPoint("BOTTOMLEFT", 1, 1)
	foot:SetPoint("BOTTOMRIGHT", -1, 1)
	foot:SetHeight(30)
	local fbg = foot:CreateTexture(nil, "BACKGROUND")
	fbg:SetAllPoints()
	fbg:SetColorTexture(unpack(C.headerBg))
	local fl = foot:CreateTexture(nil, "BORDER")
	fl:SetHeight(1)
	fl:SetPoint("TOPLEFT"); fl:SetPoint("TOPRIGHT")
	fl:SetColorTexture(unpack(C.lineMed))
	v.footer = foot
	v.footItems = foot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.footItems:SetPoint("LEFT", 12, 0)
	v.footCost = foot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.footCost:SetPoint("CENTER", 0, 0)
	v.footBuy = foot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.footBuy:SetPoint("RIGHT", -12, 0)

	local items = CreateFrame("Frame", nil, right)
	items:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 2, -2)
	items:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", -2, 2)
	items:EnableMouseWheel(true)
	if items.SetClipsChildren then items:SetClipsChildren(true) end
	v.itemArea = items
	v.itemRows = {}
	v.itemScroll = 0
	items:SetScript("OnMouseWheel", function(_, delta)
		v.itemScroll = math.max(0, (v.itemScroll or 0) - (delta or 0))
		FT:RefreshShoppingLists()
	end)
	v.rightEmpty = items:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	v.rightEmpty:SetPoint("TOP", 0, -36)
	v.rightEmpty:SetWidth(420)
	v.rightEmpty:SetJustifyH("CENTER")
	v.rightEmpty:SetTextColor(unpack(C.textMuted))

	return v
end

function FT:AcquireListRow(i)
	local v = self.shopView
	local row = v.listRows[i]
	if row then return row end
	row = CreateFrame("Button", nil, v.listArea)
	row:SetHeight(SL_LIST_ROW_H - 2)
	row:SetPoint("LEFT", 0, 0)
	row:SetPoint("RIGHT", 0, 0)
	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	row.bg = bg
	local accent = row:CreateTexture(nil, "BORDER")
	accent:SetWidth(2)
	accent:SetPoint("TOPLEFT"); accent:SetPoint("BOTTOMLEFT")
	accent:SetColorTexture(0.95, 0.79, 0.37, 1)
	accent:Hide()
	row.accent = accent
	row.nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.nameFs:SetPoint("TOPLEFT", 10, -5)
	row.nameFs:SetPoint("RIGHT", -6, 0)
	row.nameFs:SetJustifyH("LEFT")
	row.nameFs:SetWordWrap(false)
	row.subFs = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.subFs:SetPoint("BOTTOMLEFT", 10, 5)
	row.subFs:SetPoint("RIGHT", -6, 0)
	row.subFs:SetJustifyH("LEFT")
	row.subFs:SetWordWrap(false)
	row:SetScript("OnClick", function(self)
		if self.listId then
			CQ():SetActiveShoppingList(self.listId)
			v.deleteArmed = nil
			FT:CancelRename()
			FT:RefreshShoppingLists()
		end
	end)
	v.listRows[i] = row
	return row
end

function FT:AcquireItemRow(i)
	local v = self.shopView
	local row = v.itemRows[i]
	if row then return row end
	row = CreateFrame("Frame", nil, v.itemArea)
	row:SetHeight(SL_ROW_H)
	row:SetPoint("LEFT", 0, 0)
	row:SetPoint("RIGHT", 0, 0)
	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	row.bg = bg
	row.icon = T.CreateItemIcon(row, 22)
	row.icon:SetPoint("LEFT", 10, 0)
	row.nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.nameFs:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
	row.nameFs:SetPoint("RIGHT", row, "RIGHT", -350, 0)
	row.nameFs:SetJustifyH("LEFT")
	row.nameFs:SetWordWrap(false)

	local function SmallBtn(label, color)
		local b = CreateFrame("Button", nil, row)
		b:SetSize(18, 20)
		local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		fs:SetPoint("CENTER"); fs:SetText(color .. label .. "|r")
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(0.95, 0.79, 0.37, 0.14)
		return b
	end
	row.plus = SmallBtn("+", GOLD)
	row.plus:SetPoint("RIGHT", row, "RIGHT", -306, 0)
	row.minus = SmallBtn("-", MUTED)
	row.minus:SetPoint("RIGHT", row, "RIGHT", -364, 0)
	local qb = CreateFrame("EditBox", nil, row)
	qb:SetSize(36, 20)
	qb:SetPoint("RIGHT", row.plus, "LEFT", -2, 0)
	qb:SetAutoFocus(false)
	qb:SetNumeric(true)
	qb:SetMaxLetters(4)
	qb:SetFontObject(GameFontHighlightSmall)
	qb:SetJustifyH("CENTER")
	qb:SetTextColor(unpack(C.text))
	T.SkinInset(qb)
	row.qtyBox = qb
	row.minus:SetPoint("RIGHT", qb, "LEFT", -2, 0)

	local function Commit()
		if not row.itemID then return end
		local n = tonumber(qb:GetText())
		if n then CQ():SetShoppingListItemQty(FT.shopView.selectedId, row.itemID, n) end
		FT:RefreshShoppingLists()
	end
	qb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	qb:SetScript("OnEditFocusLost", Commit)
	qb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	row.minus:SetScript("OnClick", function()
		if row.itemID then CQ():SetShoppingListItemQty(v.selectedId, row.itemID, (row.qty or 1) - 1); FT:RefreshShoppingLists() end
	end)
	row.plus:SetScript("OnClick", function()
		if row.itemID then CQ():SetShoppingListItemQty(v.selectedId, row.itemID, (row.qty or 1) + 1); FT:RefreshShoppingLists() end
	end)

	row.unitFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.unitFs:SetPoint("RIGHT", row, "RIGHT", -172, 0)
	row.unitFs:SetWidth(84); row.unitFs:SetJustifyH("RIGHT")
	row.haveFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.haveFs:SetPoint("RIGHT", row, "RIGHT", -104, 0)
	row.haveFs:SetWidth(62); row.haveFs:SetJustifyH("RIGHT")
	row.totalFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.totalFs:SetPoint("RIGHT", row, "RIGHT", -28, 0)
	row.totalFs:SetWidth(74); row.totalFs:SetJustifyH("RIGHT")

	row.xBtn = SmallBtn("x", CORAL)
	row.xBtn:SetPoint("RIGHT", row, "RIGHT", -6, 0)
	row.xBtn:SetScript("OnClick", function()
		if row.itemID then CQ():RemoveFromShoppingList(v.selectedId, row.itemID); FT:RefreshShoppingLists() end
	end)
	v.itemRows[i] = row
	return row
end

function FT:UpdateAddDropdown(txt)
	local v = self.shopView
	local dd = v.dropdown
	local matches = (v.selectedId and txt and txt ~= "") and CQ():SearchItems(txt, 8) or {}
	v.matches = matches
	for i = 1, #matches do
		local row = dd.rows[i]
		if not row then
			row = CreateFrame("Button", nil, dd)
			row:SetSize(252, 22)
			row:SetPoint("TOPLEFT", dd, "TOPLEFT", 4, -4 - (i - 1) * 22)
			row.icon = T.CreateItemIcon(row, 16)
			row.icon:SetPoint("LEFT", 4, 0)
			local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
			fs:SetPoint("RIGHT", -6, 0)
			fs:SetJustifyH("LEFT")
			fs:SetWordWrap(false)
			row.text = fs
			local hl = row:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetColorTexture(0.95, 0.79, 0.37, 0.14)
			row:SetScript("OnClick", function(self)
				if self.itemID then FT:AddItemToSelected(self.itemID) end
				v.addBox:SetText("")
				dd:Hide()
			end)
			dd.rows[i] = row
		end
		local it = matches[i]
		row.itemID = it.id
		row.icon:SetItem(it.icon, it.q)
		row.text:SetText(NS.QualityName(it.name, it.q))
		row:Show()
	end
	for i = #matches + 1, #dd.rows do dd.rows[i]:Hide() end
	if #matches > 0 then dd:SetHeight(8 + #matches * 22); dd:Show() else dd:Hide() end
end

function FT:AddItemToSelected(itemID)
	local v = self.shopView
	if not v.selectedId then return end
	CQ():AddToShoppingList(v.selectedId, itemID, 1)
	self:RefreshShoppingLists()
end

function FT:CreateListFromInput()
	local v = self.shopView
	local name = v.newNameBox:GetText()
	local l = CQ():CreateShoppingList(name)
	v.newNameBox:SetText("")
	v.newNameBox:ClearFocus()
	if l then CQ():SetActiveShoppingList(l.id) end
	self:RefreshShoppingLists()
	self:UpdateSubTabs()
end

function FT:StartRename()
	local v = self.shopView
	local l = v.selectedId and CQ():GetShoppingList(v.selectedId)
	if not l then return end
	v.newNameBox:Hide(); v.newBtn:Hide()
	v.renameBox:SetText(l.name)
	v.renameBox:Show(); v.renameOk:Show()
	v.renameBox:SetFocus()
	v.renameBox:HighlightText()
end

function FT:CommitRename()
	local v = self.shopView
	if not v.renameBox:IsShown() then return end
	if v.selectedId then CQ():RenameShoppingList(v.selectedId, v.renameBox:GetText()) end
	self:CancelRename()
	self:RefreshShoppingLists()
end

function FT:CancelRename()
	local v = self.shopView
	if not v or not v.renameBox then return end
	v.renameBox:Hide(); v.renameOk:Hide()
	v.newNameBox:Show(); v.newBtn:Show()
end

-- Delete asks for confirmation: first click arms, second click deletes.
function FT:DeleteClick()
	local v = self.shopView
	if not v.selectedId then return end
	if v.deleteArmed == v.selectedId then
		local l = CQ():GetShoppingList(v.selectedId)
		CQ():DeleteShoppingList(v.selectedId)
		v.deleteArmed = nil
		if l then Print(string.format('Deleted shopping list "%s".', l.name)) end
	else
		v.deleteArmed = v.selectedId
	end
	self:RefreshShoppingLists()
	self:UpdateSubTabs()
end

function FT:SendSelectedToAH()
	local v = self.shopView
	if not v or not v.selectedId then return 0 end
	return CQ():SendShoppingListToAH(v.selectedId)
end

function FT:RefreshShoppingLists()
	local v = self.shopView
	if not v or not CQ() then return end
	local lists = CQ():GetShoppingLists()
	local active = CQ():GetActiveShoppingList()
	v.selectedId = active and active.id or nil

	-- left list
	local vis = math.max(1, math.floor(((v.listArea:GetHeight() or 300)) / SL_LIST_ROW_H))
	local maxOff = math.max(0, #lists - vis)
	v.listScroll = math.min(v.listScroll or 0, maxOff)
	for i = 1, math.max(#v.listRows, math.min(#lists, vis + 1)) do
		local row = self:AcquireListRow(i)
		local l = (i <= vis + 1) and lists[i + v.listScroll] or nil
		if l then
			row.listId = l.id
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -((i - 1) * SL_LIST_ROW_H))
			row:SetPoint("TOPRIGHT", 0, -((i - 1) * SL_LIST_ROW_H))
			local s = CQ():GetShoppingListSummary(l.id)
			local sel = l.id == v.selectedId
			row.nameFs:SetText((sel and GOLD or WHITE) .. l.name .. "|r")
			row.subFs:SetText(string.format("%d item%s  |cff6e6354-|r  %s", s.totalItems, s.totalItems == 1 and "" or "s",
				s.totalCost > 0 and NS.FormatMoney(s.totalCost, true) or "--"))
			if sel then
				row.bg:SetColorTexture(unpack(C.rowSelect))
				row.accent:Show()
			else
				row.bg:SetColorTexture(i % 2 == 0 and C.rowAlt[1] or 0, i % 2 == 0 and C.rowAlt[2] or 0, i % 2 == 0 and C.rowAlt[3] or 0, i % 2 == 0 and C.rowAlt[4] or 0)
				row.accent:Hide()
			end
			row:Show()
		else
			row.listId = nil
			row:Hide()
		end
	end
	v.leftEmpty:SetShown(#lists == 0)
	v.renameBtn:SetActive(false)
	v.deleteBtn:SetActive(v.deleteArmed ~= nil and v.deleteArmed == v.selectedId)
	v.deleteBtn.text:SetText(v.deleteArmed and v.deleteArmed == v.selectedId and "Confirm?" or "Delete")

	-- right side
	if not active then
		v.selName:SetText(MUTED .. "No list selected|r")
		for _, r in ipairs(v.itemRows) do r:Hide() end
		v.rightEmpty:SetText("Create a shopping list on the left to get started.")
		v.rightEmpty:Show()
		v.footItems:SetText(""); v.footCost:SetText(""); v.footBuy:SetText("")
		v.sendBtn:SetAlpha(0.5)
		return
	end
	v.sendBtn:SetAlpha(1)
	v.selName:SetText(GOLD .. active.name .. "|r")
	local s = CQ():GetShoppingListSummary(active.id)
	local ivis = math.max(1, math.floor(((v.itemArea:GetHeight() or 300)) / SL_ROW_H))
	local imax = math.max(0, #s.items - ivis)
	v.itemScroll = math.min(v.itemScroll or 0, imax)
	for i = 1, math.max(#v.itemRows, math.min(#s.items, ivis + 1)) do
		local row = self:AcquireItemRow(i)
		local it = (i <= ivis + 1) and s.items[i + v.itemScroll] or nil
		if it then
			row.itemID = it.itemID
			row.qty = it.qty
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -((i - 1) * SL_ROW_H))
			row:SetPoint("TOPRIGHT", 0, -((i - 1) * SL_ROW_H))
			local E = NS.Engine
			local meta = E and E.byId and E.byId[it.itemID]
			row.icon:SetItem(it.icon, meta and meta.q or 1)
			row.nameFs:SetText(NS.QualityName(it.name, meta and meta.q or 1) .. (it.isVendor and (MUTED .. "  vendor|r") or ""))
			if not (row.qtyBox.HasFocus and row.qtyBox:HasFocus()) then row.qtyBox:SetText(tostring(it.qty)) end
			if it.unitCost > 0 then
				row.unitFs:SetText(NS.FormatMoney(it.unitCost, true))
			else
				row.unitFs:SetText(MUTED .. "--|r")
			end
			row.haveFs:SetText((it.have >= it.qty and EMERALD or WHITE) .. tostring(it.have) .. "|r")
			row.totalFs:SetText(it.totalCost > 0 and NS.FormatMoney(it.totalCost, true) or (MUTED .. "--|r"))
			row.bg:SetColorTexture(i % 2 == 0 and C.rowAlt[1] or 0, i % 2 == 0 and C.rowAlt[2] or 0, i % 2 == 0 and C.rowAlt[3] or 0, i % 2 == 0 and C.rowAlt[4] or 0)
			row:Show()
		else
			row.itemID = nil
			row:Hide()
		end
	end
	if #s.items == 0 then
		v.rightEmpty:SetText("This list is empty. Use Add Item above, or + List on a starred item.")
		v.rightEmpty:Show()
	else
		v.rightEmpty:Hide()
	end
	v.footItems:SetText(MUTED .. "Total items  |r" .. WHITE .. s.totalItems .. "|r" .. MUTED .. "  (" .. s.totalUnits .. " units)|r")
	v.footCost:SetText(MUTED .. "Total cost  |r" .. NS.FormatMoney(s.totalCost))
	v.footBuy:SetText(MUTED .. "Still to buy  |r" .. GOLD .. NS.FormatMoney(s.stillToBuy) .. "|r")
end
