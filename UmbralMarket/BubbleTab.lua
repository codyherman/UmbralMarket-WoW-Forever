-- BubbleTab: Interactive WoW Lua Scatter / Bubble Chart
-- X = % vs 7-Day Week Mark (red cheap/down left, green dear/up right), Y = Gold/Day (log scale), Size = Sold/Day.
local _, NS = ...
local BB = {}
NS.BubbleTab = BB

local C = NS.C
local T = NS.Theme
local floor, max, min, abs, log10 = math.floor, math.max, math.min, math.abs, math.log10

local MAX_BUBBLES = 110
local MIN_GPD_OPTS = {
	{ val = 200000,  label = ">= 20g/d" },
	{ val = 1000000, label = ">= 100g/d" },
	{ val = 3000000, label = ">= 300g/d" },
}

function BB:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	self.frame = f
	self.bubbles = {}
	self.gridLines = {}
	self.axisLabels = {}

	-- Top controls bar
	local ctrl = CreateFrame("Frame", nil, f)
	ctrl:SetPoint("TOPLEFT", 0, 0)
	ctrl:SetPoint("TOPRIGHT", 0, 0)
	ctrl:SetHeight(26)

	self.catBtns = {}
	local cx = 0
	local bubbleCats = {
		{ id = "all", label = "All" },
		{ id = "herbs", label = "Herbs" },
		{ id = "consumables", label = "Consumables" },
		{ id = "metal", label = "Metal" },
		{ id = "cloth", label = "Cloth" },
		{ id = "elemental", label = "Elemental" },
		{ id = "enchanting", label = "Enchanting" },
	}
	for _, cat in ipairs(bubbleCats) do
		local b = T.CreatePill(ctrl, cat.label, 22, function()
			if NS.db.bubbleCat == cat.id and cat.id ~= "all" then
				NS.db.bubbleCat = "all" -- clicking the active category again clears it
			else
				NS.db.bubbleCat = cat.id
			end
			BB:Refresh()
		end)
		b:SetPoint("LEFT", cx, 0)
		cx = cx + b:GetWidth() + 4
		self.catBtns[cat.id] = b
	end

	self.gpdBtns = {}
	local rx = 0
	for i = #MIN_GPD_OPTS, 1, -1 do
		local opt = MIN_GPD_OPTS[i]
		local b = T.CreatePill(ctrl, opt.label, 22, function()
			NS.db.bubbleMinGpd = opt.val
			BB:Refresh()
		end)
		b:SetPoint("RIGHT", -rx, 0)
		rx = rx + b:GetWidth() + 4
		self.gpdBtns[opt.val] = b
	end

	-- Legend & hint bar at bottom
	local legend = T.CreateFrame("Frame", nil, f)
	legend:SetPoint("BOTTOMLEFT", 0, 0)
	legend:SetPoint("BOTTOMRIGHT", 0, 0)
	legend:SetHeight(28)
	T.SkinPanel(legend, false)
	local legTxt = legend:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	legTxt:SetPoint("LEFT", 12, 0)
	legTxt:SetText("|cfff07a62Red Bubbles|r = Cheap vs 7d Week Mark (down)   |   |cff4fd18bGreen Bubbles|r = Dear vs 7d Week Mark (up)   |   |cfff3c95fBubble Size|r = Sold/Day   |   |cff978a73Click any bubble to inspect|r")
	self.countTxt = legend:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.countTxt:SetPoint("RIGHT", -12, 0)
	self.countTxt:SetTextColor(unpack(C.bronze))

	-- Main scatter plot container
	local plotBox = T.CreateFrame("Frame", nil, f)
	plotBox:SetPoint("TOPLEFT", ctrl, "BOTTOMLEFT", 0, -8)
	plotBox:SetPoint("BOTTOMRIGHT", legend, "TOPRIGHT", 0, 8)
	T.SkinInset(plotBox)
	self.plotBox = plotBox

	local plot = CreateFrame("Frame", nil, plotBox)
	plot:SetPoint("TOPLEFT", 64, -26)
	plot:SetPoint("BOTTOMRIGHT", -24, 34)
	self.plot = plot

	-- Zone headers
	local buyZone = plotBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	buyZone:SetPoint("TOPLEFT", plot, "TOPLEFT", 6, 18)
	buyZone:SetText("|cfff07a62<< BUY ZONE (CHEAP VS 7D)|r")

	local sellZone = plotBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sellZone:SetPoint("TOPRIGHT", plot, "TOPRIGHT", -6, 18)
	sellZone:SetText("|cff4fd18bSELL ZONE (DEAR VS 7D) >>|r")

	local xTitle = plotBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	xTitle:SetPoint("BOTTOM", plot, "BOTTOM", 0, -28)
	xTitle:SetTextColor(unpack(C.bronze))
	xTitle:SetText("% vs 7-Day Week Mark")

	-- Pre-create bubble button pool
	for i = 1, MAX_BUBBLES do
		local b = CreateFrame("Button", nil, plot)
		b:SetSize(16, 16)
		local halo = T.CreateCircleTexture(b, "BACKGROUND", 22)
		halo:SetPoint("CENTER")
		b.halo = halo

		local orb = T.CreateCircleTexture(b, "ARTWORK", 16)
		orb:SetPoint("CENTER")
		b.orb = orb

		local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("BOTTOM", b, "TOP", 0, 2)
		lbl:SetTextColor(unpack(C.text))
		lbl:Hide()
		b.lbl = lbl

		b:SetScript("OnEnter", function(self)
			self.halo:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 0.55)
			self:SetFrameLevel(plot:GetFrameLevel() + 20)
			if self.data then
				local it = self.data
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(NS.QualityName(it.name, it.q))
				GameTooltip:AddDoubleLine("Price Now:", NS.FormatMoney(it.mkt), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("7d Week Mark:", NS.FormatMoney(it.weekMed), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("vs Week Mark:", NS.FormatPct(it.pct, true), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("Gold / Day:", NS.FormatMoney(it.gpd, true), 0.8, 0.75, 0.65, 1, 1, 1)
				GameTooltip:AddDoubleLine("Sold / Day:", string.format("%.1f (%d%% sell)", it.spd or 0, floor((it.sr or 0) * 100 + 0.5)), 0.8, 0.75, 0.65, 1, 1, 1)
				if it.hoursLeft then
					GameTooltip:AddDoubleLine("Stock:", string.format("%d listed (~%.1fh supply)", it.qty or 0, it.hoursLeft), 0.8, 0.75, 0.65, 1, 1, 1)
				end
				GameTooltip:AddLine("|cff978a73Click bubble to open in Auction House|r")
				GameTooltip:Show()
			end
		end)
		b:SetScript("OnLeave", function(self)
			GameTooltip:Hide()
			BB:ApplyBubbleState(self)
		end)
		b:SetScript("OnClick", function(self, button)
			if not self.data then return end
			-- v1.0.3: Shift-click links the bubble's item to chat / AH / TSM
			if NS.HandleShiftClick(self.data.id, self.data.name, button) then return end
			local OV = NS.OverviewTab
			if OV.SameItem and OV.SameItem(OV.selectedItem, self.data) then
				-- clicking the already-selected bubble again deselects it
				OV.selectedItem = nil
				OV.userCleared = true
				BB:UpdateBubbleSelection()
				return
			end
			OV.selectedItem = self.data
			OV.userCleared = false
			if OV.SelectItemInList then
				OV:SelectItemInList(self.data) -- opens the Market Grid, selects the row and scrolls to it
			elseif NS.UI then
				NS.UI:ShowTab("overview")
			end
		end)
		b:Hide()
		self.bubbles[i] = b
	end

	plot:SetScript("OnSizeChanged", function() self:Redraw() end)
	return f
end

function BB:AcquireGridLine(idx)
	local t = self.gridLines[idx]
	if not t then
		t = self.plot:CreateTexture(nil, "BORDER")
		self.gridLines[idx] = t
	end
	t:Show()
	return t
end

function BB:AcquireAxisLabel(idx)
	local fs = self.axisLabels[idx]
	if not fs then
		fs = self.plotBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetTextColor(unpack(C.textMuted))
		self.axisLabels[idx] = fs
	end
	fs:Show()
	return fs
end

function BB:IsSelected(b)
	local OV = NS.OverviewTab
	return (b.data and OV and OV.selectedItem and OV.SameItem and OV.SameItem(OV.selectedItem, b.data)) and true or false
end

function BB:ApplyBubbleState(b)
	if not b.col then return end
	local sz = b.orbW or 16
	if self:IsSelected(b) then
		b.halo:SetSize(sz + 14, sz + 14)
		b.halo:SetVertexColor(C.gold[1], C.gold[2], C.gold[3], 0.85)
		b:SetFrameLevel(self.plot:GetFrameLevel() + 12)
	else
		b.halo:SetSize(sz + 8, sz + 8)
		b.halo:SetVertexColor(b.col[1], b.col[2], b.col[3], 0.22)
		b:SetFrameLevel(self.plot:GetFrameLevel() + 5)
	end
end

function BB:UpdateBubbleSelection()
	for _, b in ipairs(self.bubbles or {}) do
		if b.data and b:IsShown() then self:ApplyBubbleState(b) end
	end
end

function BB:Refresh()
	if not self.frame then return end
	for id, b in pairs(self.catBtns) do b:SetActive(id == (NS.db.bubbleCat or "all")) end
	for val, b in pairs(self.gpdBtns) do b:SetActive(val == (NS.db.bubbleMinGpd or 200000)) end
	self:Redraw()
end

function BB:Redraw()
	local E = NS.Engine
	if not self.plot then return end
	if not E.ready then
		-- No snapshot for the selected house: clear bubbles, gridlines, and axis labels left from the previous house
		for _, gl in ipairs(self.gridLines or {}) do gl:Hide() end
		for _, al in ipairs(self.axisLabels or {}) do al:Hide() end
		for _, b in ipairs(self.bubbles or {}) do b.item = nil; b:Hide() end
		if self.countTxt then self.countTxt:SetText("0 markets plotted") end
		return
	end
	local pw = self.plot:GetWidth()
	local ph = self.plot:GetHeight()
	if not pw or pw < 80 or not ph or ph < 80 then return end

	for i = 1, #self.gridLines do self.gridLines[i]:Hide() end
	for i = 1, #self.axisLabels do self.axisLabels[i]:Hide() end
	for i = 1, #self.bubbles do self.bubbles[i]:Hide() end

	local minGpd = NS.db.bubbleMinGpd or 200000
	local cat = NS.db.bubbleCat or "all"

	local pts = {}
	for _, it in ipairs(E.biggest or {}) do
		if it.gpd >= minGpd and it.pct and (cat == "all" or it.catId == cat) then
			pts[#pts + 1] = it
			if #pts >= MAX_BUBBLES then break end
		end
	end
	self.countTxt:SetText(string.format("%d markets plotted", #pts))

	-- X domain: -70% to +100% (clamped visually)
	local xMin, xMax = -0.70, 1.00
	local function MapX(pct)
		local p = max(xMin, min(xMax, pct))
		return ((p - xMin) / (xMax - xMin)) * pw
	end

	-- Y domain: log10(gold/day in gold)
	local yMinG = max(10, floor(minGpd / 10000))
	local yMaxG = max(500, floor((E.maxGpd or 30000000) / 10000) * 1.15)
	local logMin, logMax = log10(yMinG), log10(yMaxG)
	local function MapY(gpdCopper)
		local g = max(yMinG, (gpdCopper or 0) / 10000)
		return ((log10(g) - logMin) / max(0.1, logMax - logMin)) * ph
	end

	-- Draw X-axis vertical gridlines
	local gi, li = 0, 0
	local xTicks = { -0.60, -0.40, -0.20, 0, 0.25, 0.50, 0.75, 1.00 }
	for _, tk in ipairs(xTicks) do
		local x = MapX(tk)
		gi = gi + 1
		local gl = self:AcquireGridLine(gi)
		gl:ClearAllPoints()
		gl:SetPoint("TOP", self.plot, "TOPLEFT", x, 0)
		gl:SetPoint("BOTTOM", self.plot, "BOTTOMLEFT", x, 0)
		if tk == 0 then
			gl:SetWidth(2)
			gl:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.45)
		else
			gl:SetWidth(1)
			gl:SetColorTexture(unpack(C.gridLine))
		end

		li = li + 1
		local fs = self:AcquireAxisLabel(li)
		fs:ClearAllPoints()
		fs:SetPoint("TOP", self.plot, "BOTTOMLEFT", x, -4)
		fs:SetText(tk == 0 and "|cfff3c95f0%|r" or string.format("%+d%%", floor(tk * 100 + 0.5)))
	end

	-- Draw Y-axis horizontal gridlines
	local yTicks = { 20, 50, 100, 250, 500, 1000, 2000, 3500 }
	for _, yg in ipairs(yTicks) do
		if yg >= yMinG and yg <= yMaxG then
			local y = MapY(yg * 10000)
			gi = gi + 1
			local gl = self:AcquireGridLine(gi)
			gl:ClearAllPoints()
			gl:SetPoint("LEFT", self.plot, "BOTTOMLEFT", 0, y)
			gl:SetPoint("RIGHT", self.plot, "BOTTOMRIGHT", 0, y)
			gl:SetHeight(1)
			gl:SetColorTexture(unpack(C.gridLine))

			li = li + 1
			local fs = self:AcquireAxisLabel(li)
			fs:ClearAllPoints()
			fs:SetPoint("RIGHT", self.plot, "BOTTOMLEFT", -8, y)
			fs:SetText(yg >= 1000 and string.format("%.1fkg", yg / 1000) or (yg .. "g"))
		end
	end

	-- Plot bubbles
	for i, it in ipairs(pts) do
		local b = self.bubbles[i]
		local bx = MapX(it.pct)
		local by = MapY(it.gpd)
		-- Bubble size scaled by log(1 + sold/day), 10px to 32px
		local spdLog = log10(1 + max(0, it.spd or 0))
		local sz = floor(max(10, min(32, 9 + spdLog * 5.8)) + 0.5)

		local col = C.flat
		if it.pct <= -0.04 then col = C.cheap
		elseif it.pct >= 0.04 then col = C.dear end

		b.data = it
		b.col = col
		b:SetSize(sz + 4, sz + 4)
		b:ClearAllPoints()
		b:SetPoint("CENTER", self.plot, "BOTTOMLEFT", bx, by)
		b:SetFrameLevel(self.plot:GetFrameLevel() + 5)

		b.orb:SetSize(sz, sz)
		b.orbW = sz
		b.orb:SetVertexColor(col[1], col[2], col[3], 0.85)
		b.halo:SetSize(sz + 8, sz + 8)
		b.halo:SetVertexColor(col[1], col[2], col[3], 0.22)

		-- Label top 12 highest-gold/day or sharpest-move bubbles for instant readability
		if i <= 10 or abs(it.pct) >= 0.42 then
			b.lbl:SetText(it.name)
			b.lbl:Show()
		else
			b.lbl:Hide()
		end
		b:Show()
		self:ApplyBubbleState(b)
	end
end
