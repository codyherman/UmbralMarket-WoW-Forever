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
	{ id = "cooldowns", label = "Cooldowns & Crafts" },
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

local ROW_H = 34
local VISIBLE_ROWS = 14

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
		{ id = "bestCooldown", kicker = "BEST COOLDOWN",  view = "cooldowns", accent = C.gold2 },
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
		card:SetScript("OnClick", function(self)
			local it = self.item
			if not it then return end
			if SameItem(OV.selectedItem, it) then
				-- clicking the already-selected tile again clears the selection
				OV:ClearSelection()
				return
			end
			OV.selectedItem = it
			OV.userCleared = false
			OV:UpdateDetail()
			OV:RenderVisibleRows()
			OV:UpdateTileSelection()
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
		local b = T.CreatePill(bar1, sv.label, 24, function()
			if NS.db.subView == sv.id and sv.id ~= "all" then
				sv = SUB_VIEWS[1] -- clicking the active view pill again returns to All Markets
			end
			NS.db.subView = sv.id
			if sv.id == "cheap" or sv.id == "dear" then
				NS.db.sortKey = "impact"
				NS.db.sortAsc = false
			elseif sv.id == "selling" then
				NS.db.sortKey = "hoursLeft"
				NS.db.sortAsc = true
			elseif sv.id == "cooldowns" then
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

	local searchBox = T.CreateSearchBox(bar1, 185, 24, function(txt)
		self.searchText = txt:lower()
		self:RefreshRows()
	end)
	searchBox:SetPoint("RIGHT", 0, 0)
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

	-- 4) Bottom Item Detail Pane (160px tall)
	local detail = T.CreateFrame("Frame", nil, f)
	detail:SetPoint("BOTTOMLEFT", 0, 0)
	detail:SetPoint("BOTTOMRIGHT", 0, 0)
	detail:SetHeight(160)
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
		if IsShiftKeyDown and IsShiftKeyDown() and HandleModifiedItemClick then
			pcall(HandleModifiedItemClick, ItemLink(it))
		end
	end)

	self.detTitle = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.detTitle:SetPoint("TOPLEFT", self.detIcon, "TOPRIGHT", 10, 2)
	self.detTitle:SetWidth(360)
	self.detTitle:SetJustifyH("LEFT")
	self.detTitle:SetWordWrap(false)

	self.detSub = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detSub:SetPoint("TOPLEFT", self.detTitle, "BOTTOMLEFT", 0, -3)
	self.detSub:SetTextColor(unpack(C.textMuted))

	self.detStats1 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats1:SetPoint("TOPLEFT", 12, -54)
	self.detStats1:SetWidth(420)
	self.detStats1:SetJustifyH("LEFT")

	self.detStats2 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats2:SetPoint("TOPLEFT", 12, -74)
	self.detStats2:SetWidth(420)
	self.detStats2:SetJustifyH("LEFT")

	self.detStats3 = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.detStats3:SetPoint("TOPLEFT", 12, -94)
	self.detStats3:SetWidth(420)
	self.detStats3:SetJustifyH("LEFT")
	self.detStats3:SetWordWrap(false)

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

	self.detChart = NS.Sparkline.CreateDetailChart(detail)
	self.detChart:SetPoint("TOPLEFT", 442, -32)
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

		if col.sort then
			hb:SetScript("OnClick", function()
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
			hb:SetScript("OnEnter", function(self) self.text:SetTextColor(unpack(C.gold)) end)
			hb:SetScript("OnLeave", function(self) self.text:SetTextColor(unpack(C.bronze)) end)
		end

		-- Vertical column divider & drag-to-resize handle
		if i < #COLS then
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
	listArea:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, 0)
	listArea:SetPoint("BOTTOMRIGHT", gridBox, "BOTTOMRIGHT", -18, 1)
	listArea:EnableMouseWheel(true)
	listArea:EnableMouse(true)
	listArea:SetScript("OnMouseUp", function() OV:ClearSelection() end)
	self.listArea = listArea

	local slider = CreateFrame("Slider", "UmbralMarketGridSlider", gridBox, "UIPanelScrollBarTemplate")
	slider:SetPoint("TOPRIGHT", -2, -44)
	slider:SetPoint("BOTTOMRIGHT", -2, 18)
	slider:SetMinMaxValues(0, 0)
	slider:SetValueStep(1)
	slider:SetValue(0)
	slider:SetScript("OnValueChanged", function(_, value)
		self.scrollOffset = floor(value + 0.5)
		self:RenderVisibleRows()
	end)
	self.slider = slider
	self.scrollOffset = 0

	listArea:SetScript("OnMouseWheel", function(_, delta)
		local cur = self.slider:GetValue()
		local _, hi = self.slider:GetMinMaxValues()
		local nxt = max(0, min(hi, cur - delta * 3))
		self.slider:SetValue(nxt)
	end)

	self.rows = {}
	self:EnsureRowPool(24)

	f:SetScript("OnSizeChanged", function()
		self:LayoutTiles()
		self:LayoutColumns()
		self:UpdateScrollRange()
		self:RenderVisibleRows()
	end)

	return f
end

function OV:EnsureRowPool(count)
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
			if ci < #COLS then
				local vl = row:CreateTexture(nil, "BORDER")
				vl:SetWidth(1)
				vl:SetPoint("TOP", cell, "TOPRIGHT", 0, 0)
				vl:SetPoint("BOTTOM", cell, "BOTTOMRIGHT", 0, 0)
				vl:SetColorTexture(unpack(C.gridLine))
				row.vlines[ci] = vl
			end
		end

		-- Cell widgets
		row.rankTxt = row.cells.rank:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.rankTxt:SetPoint("CENTER")

		row.icon = T.CreateItemIcon(row.cells.item, 24)
		row.icon:SetPoint("LEFT", 6, 0)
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
		row:SetScript("OnClick", function(self)
			if self.data then
				OV:ToggleItem(self.data)
			end
		end)
		row:Hide()
		self.rows[i] = row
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

function OV:LayoutColumns()
	local totalW = self.hdr:GetWidth()
	if not totalW or totalW < 200 then return end

	local widths = {}
	local fixedSum = 0
	for i, col in ipairs(COLS) do
		local w = NS.db.colWidths[col.key] or col.minW
		widths[i] = max(col.minW, w)
		fixedSum = fixedSum + widths[i]
	end
	-- Stretch the "item" column if extra horizontal room exists
	if fixedSum < totalW then
		widths[2] = widths[2] + (totalW - fixedSum)
	end

	local x = 0
	for i, col in ipairs(COLS) do
		local w = widths[i]
		local hb = self.colHeaders[i]
		hb:ClearAllPoints()
		hb:SetPoint("TOPLEFT", x, 0)
		hb:SetWidth(w)
		if self.colHandles[i] then
			self.colHandles[i]:ClearAllPoints()
			self.colHandles[i]:SetPoint("CENTER", hb, "RIGHT", 0, 0)
		end
		x = x + w
	end

	for _, row in ipairs(self.rows) do
		local rx = 0
		for i, col in ipairs(COLS) do
			local w = widths[i]
			local cell = row.cells[col.key]
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", rx, 0)
			cell:SetWidth(w)
			rx = rx + w
		end
		row.spark:SetWidth(max(50, widths[5] - 12))
		row.weekBadge:SetWidth(max(62, min(86, widths[4] - 10)))
	end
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

function OV:Refresh()
	if not self.frame then return end
	for id, b in pairs(self.subButtons) do b:SetActive(id == NS.db.subView) end
	for id, b in pairs(self.catButtons) do b:SetActive(id == NS.db.category) end
	self:UpdateTiles()
	self:UpdateTileSelection()
	self:LayoutTiles()
	self:LayoutColumns()
	self:RefreshRows()
end

function OV:RefreshRows()
	local E = NS.Engine
	if not E.ready then return end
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
		local okCat = (cat == "all") or (sv == "cooldowns") or (it.catId == cat)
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
			row.nameTxt:SetText(NS.QualityName(it.name, it.q))

			-- Sub-label: category + trend tag or cooldown interval
			local tag = ""
			if it.isCooldownRow then
				tag = it.cdDays and it.cdDays > 0 and (" |cfff3c95f[" .. it.cdDays .. "d CD]|r") or " |cff8fd494[Craft]|r"
			elseif it.trendTag == "dip" then tag = " |cff4fd18b[dip]|r"
			elseif it.trendTag == "sliding" then tag = " |cff5fb9ee[sliding]|r"
			elseif it.trendTag == "jump" then tag = " |cfff07a62[jump]|r"
			elseif it.trendTag == "climbing" then tag = " |cfff07a62[climbing]|r" end
			row.subTxt:SetText("|cff978a73" .. (it.catLabel or "") .. "|r" .. tag)

			if isCD and it.isCooldownRow then
				row.priceTxt:SetText(NS.FormatMoney(it.profit, true))
				row.weekBadge.text:SetText(NS.FormatMoney(it.matsCost, true))
				row.weekBadge:SetBackdropColor(0.10, 0.08, 0.06, 0.7)
				row.weekBadge:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.25)
				row.gpdTxt:SetText(NS.FormatMoney(it.profitPerDay, true) .. "|cff978a73/d|r")
				row.gpdBar:SetValue(min(1, max(0, (it.profitPerDay or 0) / 150000)), it.profit > 0 and "cheap" or "urgent")
			else
				row.priceTxt:SetText(NS.FormatMoney(it.mkt, true))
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

function OV:UpdateDetail()
	local it = self.selectedItem
	self:UpdateRangeButtons()
	if self.btnClear then self.btnClear:SetShown(it ~= nil) end

	if not it then
		self.detIcon:SetItem(nil, 1)
		self.detTitle:SetText("|cff978a73Select any item row, highlight tile, or bubble to inspect|r")
		self.detSub:SetText("")
		self.detStats1:SetText("")
		self.detStats2:SetText("")
		self.detStats3:SetText("")
		self.detChart.itemName = nil
		self.detChart:SetEmptyText("No item selected - click any item to inspect its price history")
		self.detChart:SetData(nil)
		return
	end

	self.detIcon:SetItem(it.icon, it.q)
	self.detTitle:SetText(NS.QualityName(it.name, it.q))
	local statusStr = it.isSellingOut and string.format("  |cfff07a62SELLING OUT (~%.1fh left)|r", it.hoursLeft or 0) or ""
	self.detSub:SetText((it.catLabel or "") .. "  |  ID " .. tostring(it.id) .. statusStr)

	self.detStats1:SetText(string.format(
		"|cff978a73Price Now:|r %s    |cff978a737d Week Mark:|r %s  (%s)",
		NS.FormatMoney(it.mkt), NS.FormatMoney(it.weekMed), NS.FormatPct(it.pct, true)
	))
	self.detStats2:SetText(string.format(
		"|cff978a73Gold/Day:|r %s    |cff978a73Sold/Day:|r %.1f (%d%% sell)    |cff978a73Stock:|r %s (usual %s)",
		NS.FormatMoney(it.gpd, true), it.spd or 0, floor((it.sr or 0) * 100 + 0.5),
		NS.FormatInt(it.qty or 0), NS.FormatInt(it.usualQty or 0)
	))

	local points, st, info = NS.Engine:GetRangeSeries(it, self.detailMode)
	local rangeId = (info and info.id) or self.detailMode
	local periodLine = string.format(
		"|cfff3c95f%s:|r |cff978a73Hi|r %s  |cff978a73Lo|r %s  |cff978a73Avg|r %s  |cff978a73Chg|r %s",
		rangeId, NS.FormatMoney(st.hi, true), NS.FormatMoney(st.lo, true), NS.FormatMoney(st.avg, true), NS.FormatPct(st.change, true)
	)
	if it.isCooldownRow and it.matsDetail then
		self.detStats3:SetText(periodLine .. "   |cfff3c95fProfit:|r " .. NS.FormatMoney(it.profit, true))
	else
		self.detStats3:SetText(periodLine .. string.format("   |cff978a73Min Buyout:|r %s", NS.FormatMoney(it.minp, true)))
	end

	self.detChart.itemName = it.name
	self.detChart:SetEmptyText("No price history for this item")
	self.detChart:SetData(points, it.weekMed, it.pct, info)
end
