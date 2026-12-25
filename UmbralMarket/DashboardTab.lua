-- DashboardTab: Tab 1 front page — Player Gold chart, Gold Activity feed, KPI strip, and Sales/Expenses/Profit cards.
local _, NS = ...
local D = {}
NS.DashboardTab = D

local C = NS.C
local T = NS.Theme
local floor, abs, max, min = math.floor, math.abs, math.max, math.min

local WHITE = "Interface\Buttons\WHITE8X8"

local function FormatGoldSigned(copper, compact)
	if not copper or copper == 0 then
		return "|cff978a730c|r"
	end
	local prefix = copper > 0 and "|cff4fd18b+|r" or "|cfff07a62-|r"
	local body = NS.FormatMoney(abs(copper), compact)
	return prefix .. body
end

-- Axis ticks use the coin emblems too (they fall back to letters if Core has no icons).
local AXIS_G = (NS.COIN_ICON and NS.COIN_ICON.g) or "g"
local AXIS_S = (NS.COIN_ICON and NS.COIN_ICON.s) or "s"
local function FormatAxisGold(copper)
	local v = floor(abs(copper or 0) + 0.5)
	if v == 0 then return "0" .. AXIS_G end
	local g = v / 10000
	if g >= 1000 then
		return string.format("%.1fk", g / 1000) .. AXIS_G
	elseif g >= 10 then
		return string.format("%d", floor(g + 0.5)) .. AXIS_G
	elseif g >= 1 then
		return string.format("%.1f", g) .. AXIS_G
	else
		return string.format("%d", floor(v / 100 + 0.5)) .. AXIS_S
	end
end

local function FormatSessionTime(ts, now)
	if not ts or ts <= 0 then return "" end
	if type(date) ~= "function" then return tostring(ts) end
	local todayStr = date("%Y-%m-%d", now or (time and time() or ts))
	local tsStr = date("%Y-%m-%d", ts)
	if todayStr == tsStr then
		local t = date("%I:%M %p", ts)
		return t:gsub("^0", "")
	end
	return date("%b %d", ts)
end

-- v1.1.0 zoom: X-axis tick format chosen from the visible span (not the preset pill)
-- <= 36h: "3 PM"   <= 4d: "Dec 22 3p"   <= 180d: "Dec 18"   longer: "Nov '26"
local function FormatSpanTick(ts, spanSec)
	local date = date or os.date
	if not ts or ts <= 0 or type(date) ~= "function" then return "" end
	spanSec = spanSec or 0
	if spanSec <= 36 * 3600 then
		local t = date("%I %p", ts):gsub("^0", "")
		local m = tonumber(date("%M", ts)) or 0
		if m ~= 0 then
			t = date("%I:%M %p", ts):gsub("^0", "")
		end
		return t
	elseif spanSec <= 4 * 86400 then
		local h = date("%I", ts):gsub("^0", "")
		local ap = date("%p", ts):sub(1, 1):lower()
		local m = tonumber(date("%M", ts)) or 0
		if m ~= 0 then
			return date("%b %d", ts) .. " " .. h .. ":" .. date("%M", ts) .. ap
		end
		return date("%b %d", ts) .. " " .. h .. ap
	elseif spanSec <= 180 * 86400 then
		return date("%b %d", ts)
	end
	return date("%b '%y", ts)
end
D.FormatSpanTick = FormatSpanTick

local function FormatRangeLabel(ts, spanSec)
	local date = date or os.date
	if not ts or ts <= 0 or type(date) ~= "function" then return "" end
	if (spanSec or 0) <= 4 * 86400 then
		return date("%b %d ", ts) .. date("%I:%M %p", ts):gsub("^0", "")
	end
	return date("%b %d", ts)
end

-- Reusable Gold Line Chart widget (matching Sparkline.lua's clean bronze-and-gold style)
local function CreateGoldChart(parent)
	local box = T.CreateFrame("Frame", nil, parent)
	T.SkinPanel(box, false)

	local header = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	header:SetPoint("TOPLEFT", 12, -8)
	header:SetText("|cfff3c95fGold History|r")
	box.headerTitle = header

	local hoverReadout = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hoverReadout:SetPoint("TOPRIGHT", -12, -8)
	hoverReadout:SetJustifyH("RIGHT")
	hoverReadout:SetTextColor(unpack(C.textDim))
	hoverReadout:SetText("|cff978a73Hover chart for exact balance|r")
	box.hoverReadout = hoverReadout

	-- v1.1.0: Clean | Exact | Bars chart mode toggle
	box.modeBtns = {}
	local barsBtn = T.CreatePill(box, "Bars", 18, function()
		if box.onModeChange then box.onModeChange("bars") end
	end)
	barsBtn:SetWidth(44)
	barsBtn:SetPoint("RIGHT", hoverReadout, "LEFT", -12, 0)
	local exactBtn = T.CreatePill(box, "Exact", 18, function()
		if box.onModeChange then box.onModeChange("exact") end
	end)
	exactBtn:SetWidth(46)
	exactBtn:SetPoint("RIGHT", barsBtn, "LEFT", -3, 0)
	local cleanBtn = T.CreatePill(box, "Clean", 18, function()
		if box.onModeChange then box.onModeChange("clean") end
	end)
	cleanBtn:SetWidth(46)
	cleanBtn:SetPoint("RIGHT", exactBtn, "LEFT", -3, 0)
	box.modeBtns.bars = barsBtn
	box.modeBtns.exact = exactBtn
	box.modeBtns.clean = cleanBtn
	box.mode = "clean"
	box.bars = {}
	box.barTex = {}

	local hint = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("LEFT", header, "RIGHT", 10, 0)
	hint:SetText("|cff6e6354Drag point-to-point to zoom|r")
	box.hint = hint

	local resetBtn = T.CreatePill(box, "Reset Zoom", 18, function()
		if box.onResetZoom then box.onResetZoom() end
	end)
	resetBtn:SetWidth(78)
	resetBtn:SetPoint("LEFT", header, "RIGHT", 10, 0)
	resetBtn:Hide()
	box.resetBtn = resetBtn
	box.zoomed = false

	local plot = T.CreateFrame("Frame", nil, box)
	plot:SetPoint("TOPLEFT", 52, -38)
	plot:SetPoint("BOTTOMRIGHT", -12, 24)
	T.SkinInset(plot)
	plot:EnableMouse(true)
	if plot.EnableMouseWheel then plot:EnableMouseWheel(false) end -- point-to-point drag zoom only
	box.plot = plot

	local band = plot:CreateTexture(nil, "OVERLAY", nil, 1)
	band:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.16)
	band:Hide()
	box.band = band

	local selStart = plot:CreateTexture(nil, "OVERLAY", nil, 3)
	selStart:SetWidth(1)
	selStart:SetColorTexture(C.gold2[1], C.gold2[2], C.gold2[3], 0.95)
	selStart:Hide()
	box.selStart = selStart

	local selEnd = plot:CreateTexture(nil, "OVERLAY", nil, 3)
	selEnd:SetWidth(1)
	selEnd:SetColorTexture(C.gold2[1], C.gold2[2], C.gold2[3], 0.95)
	selEnd:Hide()
	box.selEnd = selEnd

	local emptyLabel = plot:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	emptyLabel:SetPoint("CENTER", 0, 0)
	emptyLabel:SetWidth(340)
	emptyLabel:SetJustifyH("CENTER")
	emptyLabel:SetTextColor(unpack(C.textMuted))
	emptyLabel:Hide()
	box.emptyLabel = emptyLabel

	box.gridLines = {}
	box.yLabels = {}
	box.xLabels = {}
	box.lines = {}

	for i = 1, 5 do
		local gl = plot:CreateTexture(nil, "BORDER")
		gl:SetHeight(1)
		gl:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.14)
		box.gridLines[i] = gl

		local yl = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		yl:SetJustifyH("RIGHT")
		yl:SetTextColor(unpack(C.textMuted))
		box.yLabels[i] = yl
	end

	local cursor = plot:CreateTexture(nil, "OVERLAY", nil, 2)
	cursor:SetWidth(1)
	cursor:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.55)
	cursor:Hide()
	box.cursor = cursor

	local hoverDot = T.CreateCircleTexture and T.CreateCircleTexture(plot, "OVERLAY", 8) or plot:CreateTexture(nil, "OVERLAY")
	if not T.CreateCircleTexture then
		hoverDot:SetSize(7, 7)
		hoverDot:SetColorTexture(C.gold2[1], C.gold2[2], C.gold2[3], 1)
	else
		hoverDot:SetVertexColor(unpack(C.gold2))
	end
	hoverDot:Hide()
	box.hoverDot = hoverDot

	local function GetLine(idx)
		local l = box.lines[idx]
		if not l then
			if plot.CreateLine then
				l = plot:CreateLine(nil, "ARTWORK")
			else
				l = plot:CreateTexture(nil, "ARTWORK")
				l.isFallback = true
			end
			box.lines[idx] = l
		end
		l:Show()
		return l
	end

	local function GetXLabel(idx)
		local fs = box.xLabels[idx]
		if not fs then
			fs = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetTextColor(unpack(C.textMuted))
			box.xLabels[idx] = fs
		end
		fs:Show()
		return fs
	end

	function box:SetSeries(series, tfId)
		self.series = series
		self.tfId = tfId or "ALL"
		self:Redraw()
	end

	function box:SetMode(mode)
		self.mode = (mode == "bars" or mode == "exact") and mode or "clean"
		for id, b in pairs(self.modeBtns) do b:SetActive(id == self.mode) end
	end

	local function GetBarTex(self, idx)
		local t = self.barTex[idx]
		if not t then
			t = self.plot:CreateTexture(nil, "ARTWORK", nil, 1)
			self.barTex[idx] = t
		end
		return t
	end

	function box:HideBars()
		for i = 1, #self.barTex do self.barTex[i]:Hide() end
		self.hoverBar = nil
	end

	function box:PaintBar(i, hover)
		local bar = self.bars[i]
		local tex = self.barTex[i]
		if not bar or not tex then return end
		local c
		if bar.delta and bar.delta < 0 then c = C.cheap else c = C.dear end
		if hover then
			tex:SetColorTexture(C.gold2[1], C.gold2[2], C.gold2[3], 0.95)
		else
			tex:SetColorTexture(c[1], c[2], c[3], 0.82)
		end
	end

	function box:Redraw()
		for i = 1, #self.lines do self.lines[i]:Hide() end
		for i = 1, #self.xLabels do self.xLabels[i]:Hide() end
		self:HideBars()
		self.cursor:Hide()
		self.hoverDot:Hide()
		if not self.dragging then
			self.band:Hide()
			self.selStart:Hide()
			self.selEnd:Hide()
		end

		local series = self.series
		local pts = series and series.points or {}
		local pw = self.plot:GetWidth() or 0
		local ph = self.plot:GetHeight() or 0
		if pw < 20 or ph < 20 then return end

		if #pts < 2 then
			for i = 1, 5 do
				self.gridLines[i]:Hide()
				self.yLabels[i]:Hide()
			end
			self.emptyLabel:SetText("Tracking starts now — gold history and activity will populate as you play and use the mailbox/AH.")
			self.emptyLabel:Show()
			self.hoverReadout:SetText("|cff978a73Waiting for history|r")
			return
		end
		self.emptyLabel:Hide()

		local minV = series.minV or 0
		local maxV = series.maxV or 0
		if maxV <= minV then
			minV = max(0, minV - 10000)
			maxV = maxV + 10000
		else
			local pad = (maxV - minV) * 0.08
			minV = max(0, minV - pad)
			maxV = maxV + pad
		end
		local rangeV = max(1, maxV - minV)

		local t0 = pts[1].t
		local t1 = pts[#pts].t
		if series.zoomed and series.t0 and series.t1 and series.t1 > series.t0 then
			t0, t1 = series.t0, series.t1
		end
		local rangeT = max(1, t1 - t0)
		self.viewT0, self.viewT1 = t0, t1

		self._plotMeta = { pw = pw, ph = ph, minV = minV, rangeV = rangeV, t0 = t0, rangeT = rangeT }

		-- Horizontal gridlines & Y-axis labels (5 evenly spaced)
		local padY = 8
		local usableH = max(10, ph - padY * 2)
		for i = 1, 5 do
			local frac = (i - 1) / 4
			local y = padY + frac * usableH
			local gl = self.gridLines[i]
			gl:ClearAllPoints()
			gl:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", 1, y)
			gl:SetPoint("BOTTOMRIGHT", self.plot, "BOTTOMRIGHT", -1, y)
			gl:Show()

			local val = minV + frac * rangeV
			local yl = self.yLabels[i]
			yl:ClearAllPoints()
			yl:SetPoint("RIGHT", self.plot, "BOTTOMLEFT", -6, y)
			yl:SetText(FormatAxisGold(val))
			yl:Show()
		end

		-- Plot line segments (emerald green for up/flat, warm gold-green tone matching UmbralMarket)
		local lr, lg, lb = C.dear[1], C.dear[2], C.dear[3]
		if pts[#pts].v < pts[1].v then
			lr, lg, lb = C.gold[1], C.gold[2], C.gold[3]
		end

		local padX = 6
		local usableW = max(10, pw - padX * 2)
		self._coords = {}
		for i = 1, #pts do
			local px = padX + ((pts[i].t - t0) / rangeT) * usableW
			local py = padY + ((pts[i].v - minV) / rangeV) * usableH
			self._coords[i] = { x = px, y = py, t = pts[i].t, v = pts[i].v }
		end

		local barsMode = self.mode == "bars" and self.series and type(self.series.bars) == "table" and #self.series.bars > 0
		self.barsDrawn = barsMode and true or false
		if barsMode then
			self._coords = {}
			self.bars = self.series.bars
			local n = #self.bars
			local slot = usableW / n
			local gap = max(1, min(4, slot * 0.22))
			local bw = max(1, slot - gap)
			-- baseline: a little below the lowest bar value so the smallest bar stays visible
			local baseV = minV
			local baseY = padY
			for i = 1, n do
				local bar = self.bars[i]
				local x = padX + (i - 1) * slot + gap / 2
				local topY = padY + ((bar.v - baseV) / rangeV) * usableH
				local h = max(1, topY - baseY)
				local tex = GetBarTex(self, i)
				tex:ClearAllPoints()
				tex:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", x, baseY)
				tex:SetSize(bw, h)
				tex:Show()
				self:PaintBar(i, false)
				-- snap point for point-to-point drag: bar center, bucket start; tEnd = bucket end
				self._coords[i] = { x = x + bw / 2, y = topY, t = bar.t, tEnd = bar.tEnd, v = bar.v, bar = bar, x1 = x, x2 = x + bw }
			end
			for i = n + 1, #self.barTex do self.barTex[i]:Hide() end
		end
		for i = 1, (barsMode and 0 or (#self._coords - 1)) do
			local a, b = self._coords[i], self._coords[i + 1]
			local l = GetLine(i)
			if l.isFallback then
				l:ClearAllPoints()
				l:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", min(a.x, b.x), min(a.y, b.y))
				l:SetSize(max(2, abs(b.x - a.x)), max(2, abs(b.y - a.y)))
				l:SetColorTexture(lr, lg, lb, 0.92)
			else
				l:SetThickness(2.2)
				l:SetColorTexture(lr, lg, lb, 0.95)
				l:SetStartPoint("BOTTOMLEFT", self.plot, a.x, a.y)
				l:SetEndPoint("BOTTOMLEFT", self.plot, b.x, b.y)
			end
		end

		-- X-axis labels: spacing depends on label width so zoomed labels never overlap
		local spanSec = rangeT
		local labelW = (spanSec <= 36 * 3600) and 52 or ((spanSec <= 4 * 86400) and 78 or 56)
		local numTicks = min(6, max(2, floor(usableW / (labelW + 22))))
		for i = 1, numTicks do
			local frac = (numTicks == 1) and 0 or ((i - 1) / (numTicks - 1))
			local tx = padX + frac * usableW
			local ts = floor(t0 + frac * rangeT + 0.5)
			local xl = GetXLabel(i)
			xl:ClearAllPoints()
			if i == 1 then
				xl:SetPoint("TOPLEFT", self.plot, "BOTTOMLEFT", tx, -5)
			elseif i == numTicks then
				xl:SetPoint("TOPRIGHT", self.plot, "BOTTOMLEFT", tx, -5)
			else
				xl:SetPoint("TOP", self.plot, "BOTTOMLEFT", tx, -5)
			end
			xl:SetText(FormatSpanTick(ts, spanSec))
			xl.tickT = ts
			xl.tickX = tx
		end
		self.axisT0, self.axisT1 = t0, t1

		local firstStr = FormatRangeLabel(t0, spanSec)
		local lastStr = FormatRangeLabel(t1, spanSec)
		if barsMode then
			self.defaultReadout = string.format("|cff978a73%s - %s (%d bars)|r", firstStr, lastStr, #self.bars)
		else
			self.defaultReadout = string.format("|cff978a73%s - %s (%d pts)|r", firstStr, lastStr, #pts)
		end
		if not self.dragging then
			self.hoverReadout:SetText(self.defaultReadout)
		end
		self:UpdateZoomChrome()
	end

	function box:UpdateZoomChrome()
		self.hint:Show()
		if self.zoomed then
			self.resetBtn:Show()
			self.hint:ClearAllPoints()
			self.hint:SetPoint("LEFT", self.resetBtn, "RIGHT", 8, 0)
			self.hint:SetText("|cff6e6354Right-click or Reset Zoom to zoom out|r")
		else
			self.resetBtn:Hide()
			self.hint:ClearAllPoints()
			self.hint:SetPoint("LEFT", self.headerTitle, "RIGHT", 10, 0)
			self.hint:SetText("|cff6e6354Drag point-to-point to zoom|r")
		end
	end

	function box:DefaultReadout()
		if self.dragging then return end
		if self.defaultReadout then
			self.hoverReadout:SetText(self.defaultReadout)
		end
	end

	plot:SetScript("OnUpdate", function(self)
		if box.dragging then return end
		if not self:IsMouseOver() then return end
		local coords = box._coords
		if not coords or #coords < 1 then return end
		if box.barsDrawn then
			local left0 = self:GetLeft()
			if not left0 then return end
			local rx = (GetCursorPosition and GetCursorPosition() or 0) / (self:GetEffectiveScale() or 1) - left0
			local hit
			for i = 1, #coords do
				if coords[i].x1 and rx >= coords[i].x1 - 1 and rx <= coords[i].x2 + 1 then hit = i; break end
			end
			if not hit then
				local bd = 1e9
				for i = 1, #coords do
					local d = abs(coords[i].x - rx)
					if d < bd then bd = d; hit = i end
				end
			end
			if hit then
				if box.hoverBar and box.hoverBar ~= hit then box:PaintBar(box.hoverBar, false) end
				box.hoverBar = hit
				box:PaintBar(hit, true)
				box.cursor:Hide()
				box.hoverDot:Hide()
				local bar = coords[hit].bar
				local span = (bar.tEnd or bar.t) - bar.t
				box.hoverReadout:SetText("|cffcdbfa7" .. FormatRangeLabel(bar.t, span) .. " - " .. FormatRangeLabel(bar.tEnd or bar.t, span) .. "|r  "
					.. NS.FormatMoney(bar.v, false)
					.. "  |cff978a73H|r " .. NS.FormatMoney(bar.high, true)
					.. " |cff978a73L|r " .. NS.FormatMoney(bar.low, true)
					.. "  " .. FormatGoldSigned(bar.delta, true))
			end
			return
		end
		if #coords < 2 then return end
		local left = self:GetLeft()
		if not left then return end
		local cx = (GetCursorPosition and GetCursorPosition() or 0) / (self:GetEffectiveScale() or 1)
		local relX = cx - left
		local best, bestDist = nil, 1e9
		for i = 1, #coords do
			local d = abs(coords[i].x - relX)
			if d < bestDist then
				bestDist = d
				best = coords[i]
			end
		end
		if best then
			box.cursor:ClearAllPoints()
			box.cursor:SetPoint("TOP", self, "TOPLEFT", best.x, -2)
			box.cursor:SetPoint("BOTTOM", self, "BOTTOMLEFT", best.x, 2)
			box.cursor:Show()

			box.hoverDot:ClearAllPoints()
			box.hoverDot:SetPoint("CENTER", self, "BOTTOMLEFT", best.x, best.y)
			box.hoverDot:Show()

			local dtStr = type(date) == "function" and date("%b %d %I:%M %p", best.t) or tostring(best.t)
			box.hoverReadout:SetText("|cffcdbfa7" .. dtStr .. "|r  " .. NS.FormatMoney(best.v, false))
		end
	end)

	plot:SetScript("OnLeave", function()
		if box.dragging then return end
		if box.hoverBar then box:PaintBar(box.hoverBar, false); box.hoverBar = nil end
		box.cursor:Hide()
		box.hoverDot:Hide()
		box:DefaultReadout()
	end)

	plot:SetScript("OnSizeChanged", function()
		if box.series then box:Redraw() end
	end)

	-- ----- Zoom interaction -----
	local PAD_X = 6
	local MIN_ZOOM_SEC = 60
	local MIN_DRAG_PX = 12

	local function CursorRelX(self)
		local left = self:GetLeft()
		if not left then return nil end
		local scale = self:GetEffectiveScale() or 1
		if scale == 0 then scale = 1 end
		local cx = (GetCursorPosition and GetCursorPosition() or 0) / scale
		return cx - left
	end

	function box:TimeAtX(relX)
		local m = self._plotMeta
		if not m or not self.viewT0 then return nil end
		local usableW = max(10, m.pw - PAD_X * 2)
		local frac = (relX - PAD_X) / usableW
		if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
		return self.viewT0 + frac * (self.viewT1 - self.viewT0)
	end

	function box:CanZoom()
		return self.series and self.series.points and #self.series.points >= 2 and self.viewT0 ~= nil
	end

	-- Nearest plotted chart point to a cursor X (point-to-point snapping)
	function box:NearestPoint(relX)
		local coords = self._coords
		if not coords or #coords == 0 or relX == nil then return nil end
		local best, bestDist = nil, 1e18
		for i = 1, #coords do
			local d = abs(coords[i].x - relX)
			if d < bestDist then
				bestDist = d
				best = coords[i]
			end
		end
		return best
	end

	local function PlaceSelLine(tex, x)
		tex:ClearAllPoints()
		tex:SetPoint("TOP", box.plot, "TOPLEFT", x, -1)
		tex:SetPoint("BOTTOM", box.plot, "BOTTOMLEFT", x, 1)
		tex:Show()
	end

	function box:BeginDrag(relX)
		if not self:CanZoom() or relX == nil then return end
		local pt = self:NearestPoint(relX)
		if not pt then return end
		self.dragging = true
		self.dragStartPt = pt
		self.dragEndPt = pt
		self.dragStartX = pt.x
		self.dragCurX = pt.x
		PlaceSelLine(self.selStart, pt.x)
		self.selEnd:Hide()
		self.band:Hide()
		self.cursor:Hide()
		self.hoverDot:Hide()
	end

	function box:UpdateDrag(relX)
		if not self.dragging or relX == nil then return end
		local pt = self:NearestPoint(relX) or self.dragEndPt
		self.dragEndPt = pt
		self.dragCurX = pt.x
		local a, b = self.dragStartPt, pt
		local x1, x2 = min(a.x, b.x), max(a.x, b.x)
		PlaceSelLine(self.selStart, a.x)
		if b ~= a then
			PlaceSelLine(self.selEnd, b.x)
			self.band:ClearAllPoints()
			self.band:SetPoint("TOPLEFT", self.plot, "TOPLEFT", x1, -1)
			self.band:SetPoint("BOTTOMRIGHT", self.plot, "BOTTOMLEFT", x2, 1)
			self.band:Show()
		else
			self.selEnd:Hide()
			self.band:Hide()
		end
		self.cursor:Hide()
		self.hoverDot:Hide()
		local ta, tb = a, b
		if tb.t < ta.t then ta, tb = tb, ta end
		local span = tb.t - ta.t
		local delta = tb.v - ta.v
		self.hoverReadout:SetText("|cffcdbfa7" .. FormatRangeLabel(ta.t, span) .. "|r |cff978a73->|r |cffcdbfa7"
			.. FormatRangeLabel(tb.t, span) .. "|r  (" .. FormatGoldSigned(delta, false) .. ")")
	end

	function box:HideSelection()
		self.band:Hide()
		self.selStart:Hide()
		self.selEnd:Hide()
	end

	function box:EndDrag(relX)
		if not self.dragging then return end
		if relX ~= nil then
			self.dragEndPt = self:NearestPoint(relX) or self.dragEndPt
		end
		self.dragging = false
		self:HideSelection()
		local a, b = self.dragStartPt, self.dragEndPt
		if not a or not b then
			self:DefaultReadout()
			return
		end
		local width = abs(b.x - a.x)
		local ta, tb = a.t, b.t
		if self.barsDrawn then
			-- bars: zoom from the earlier bar's start to the later bar's end
			local first, last = a, b
			if b.t < a.t then first, last = b, a end
			ta, tb = first.t, last.tEnd or last.t
		elseif tb < ta then
			ta, tb = tb, ta
		end
		if width < MIN_DRAG_PX or (tb - ta) < MIN_ZOOM_SEC then
			self:DefaultReadout()
			return
		end
		-- zoom into exactly [point A, point B]
		if self.onZoom then self.onZoom(ta, tb) end
	end

	plot:SetScript("OnMouseDown", function(self, button)
		if button == "RightButton" then
			if box.zoomed and box.onResetZoom then box.onResetZoom() end
			return
		end
		if button == "LeftButton" then
			box:BeginDrag(CursorRelX(self))
		end
	end)

	plot:SetScript("OnMouseUp", function(self, button)
		if button == "LeftButton" and box.dragging then
			box:EndDrag(CursorRelX(self))
		end
	end)

	-- keep the drag band following the cursor even if it leaves the plot
	local prevUpdate = plot._scripts and plot._scripts["OnUpdate"]
	plot:HookScript("OnUpdate", function(self)
		if not box.dragging then return end
		if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
			box:EndDrag(CursorRelX(self))
			return
		end
		box:UpdateDrag(CursorRelX(self))
	end)

	return box
end

-- Create one of the 3 bottom Summary Cards (SALES / EXPENSES / PROFIT)
local function CreateSummaryCard(parent, titleText, accentColor)
	local card = T.CreateFrame("Frame", nil, parent)
	T.SkinPanel(card, false)

	local accent = card:CreateTexture(nil, "ARTWORK")
	accent:SetHeight(2)
	accent:SetPoint("TOPLEFT", 3, -2)
	accent:SetPoint("TOPRIGHT", -3, -2)
	accent:SetColorTexture(accentColor[1], accentColor[2], accentColor[3], 0.85)

	local title = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title:SetPoint("TOPLEFT", 10, -10)
	title:SetText(titleText)
	title:SetTextColor(accentColor[1], accentColor[2], accentColor[3], 1)

	local function MakeRow(yOff, lblText)
		local lbl = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("TOPLEFT", 10, yOff)
		lbl:SetText(lblText)
		lbl:SetTextColor(unpack(C.textMuted))

		local val = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		val:SetPoint("TOPRIGHT", -10, yOff)
		val:SetJustifyH("RIGHT")
		val:SetTextColor(unpack(C.text))
		return lbl, val
	end

	card.lbl1, card.val1 = MakeRow(-28, "Total:")
	card.lbl2, card.val2 = MakeRow(-49, "Avg / Day:")

	-- Row 3: either Top Item (with icon + hover tooltip) or Margin/Today
	local r3Btn = CreateFrame("Button", nil, card)
	r3Btn:SetPoint("TOPLEFT", 8, -68)
	r3Btn:SetPoint("BOTTOMRIGHT", -8, 6)
	card.r3Btn = r3Btn

	local lbl3 = r3Btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lbl3:SetPoint("LEFT", 2, 0)
	lbl3:SetText("Top Item:")
	lbl3:SetTextColor(unpack(C.textMuted))
	card.lbl3 = lbl3

	local icon = r3Btn:CreateTexture(nil, "ARTWORK")
	icon:SetSize(15, 15)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	icon:Hide()
	card.itemIcon = icon

	local val3 = r3Btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	val3:SetPoint("RIGHT", -2, 0)
	val3:SetPoint("LEFT", lbl3, "RIGHT", 6, 0)
	val3:SetJustifyH("RIGHT")
	val3:SetWordWrap(false)
	card.val3 = val3

	icon:SetPoint("RIGHT", val3, "LEFT", -4, 0)

	r3Btn:SetScript("OnEnter", function(self)
		local info = card.topItemInfo
		if not info or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(NS.QualityName(info.name, info.quality))
		GameTooltip:AddDoubleLine("Total Volume:", NS.FormatInt(info.qty or 0) .. " units", 0.75, 0.70, 0.60, 0.95, 0.91, 0.84)
		GameTooltip:AddDoubleLine("Total Value:", NS.FormatMoney(info.copper or 0, false), 0.75, 0.70, 0.60, 1, 1, 1)
		GameTooltip:Show()
	end)
	r3Btn:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)

	function card:SetTopItem(info)
		self.topItemInfo = info
		if info then
			self.itemIcon:SetTexture(info.icon or "Interface\Icons\INV_Misc_QuestionMark")
			self.itemIcon:Show()
			self.val3:ClearAllPoints()
			self.val3:SetPoint("RIGHT", -2, 0)
			self.val3:SetPoint("LEFT", self.lbl3, "RIGHT", 24, 0)
			self.val3:SetText(NS.QualityName(info.name, info.quality))
			-- Anchor icon neatly to the left of the clipped text or right after lbl3
			self.itemIcon:ClearAllPoints()
			self.itemIcon:SetPoint("LEFT", self.lbl3, "RIGHT", 6, 0)
		else
			self.itemIcon:Hide()
			self.val3:ClearAllPoints()
			self.val3:SetPoint("RIGHT", -2, 0)
			self.val3:SetPoint("LEFT", self.lbl3, "RIGHT", 6, 0)
			self.val3:SetText("|cff6e6354--|r")
		end
	end

	return card
end

-- Create a pooled Activity Feed Card inside the left scroll child
local function CreateActivityCard(parent)
	local c = T.CreateFrame("Button", nil, parent)
	T.SkinInset(c)
	c:SetBackdropColor(0.086, 0.070, 0.058, 0.96)
	c:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.24)

	local charFs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	charFs:SetPoint("TOPLEFT", 8, -7)
	charFs:SetTextColor(unpack(C.text))
	c.charFs = charFs

	local timeFs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	timeFs:SetPoint("TOPRIGHT", -8, -7)
	timeFs:SetJustifyH("RIGHT")
	timeFs:SetTextColor(unpack(C.textMuted))
	c.timeFs = timeFs

	local div = c:CreateTexture(nil, "BORDER")
	div:SetHeight(1)
	div:SetPoint("TOPLEFT", 8, -22)
	div:SetPoint("TOPRIGHT", -8, -22)
	div:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.14)

	c.rows = {}
	for i = 1, 4 do
		local l = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		l:SetJustifyH("LEFT")
		local r = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r:SetJustifyH("RIGHT")
		c.rows[i] = { left = l, right = r }
	end

	local netFs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	netFs:SetPoint("BOTTOMRIGHT", -8, 6)
	netFs:SetJustifyH("RIGHT")
	c.netFs = netFs

	c:SetScript("OnEnter", function(self)
		self:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.65)
		local sess = self.session
		if not sess or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("|cfff3c95f" .. (sess.character or "Character") .. "|r  |cff978a73" .. FormatSessionTime(sess.timestamp) .. "|r")
		if sess.items and #sess.items > 0 then
			local shown = 0
			for _, it in ipairs(sess.items) do
				shown = shown + 1
				if shown > 12 then
					GameTooltip:AddLine(string.format("|cff978a73+ %d more items...|r", #sess.items - 12))
					break
				end
				local tag = it.kind == "sale" and "|cff4fd18bSold|r"
					or (it.kind == "buy" and "|cfff07a62Bought|r")
					or (it.kind == "cancel" and "|cff978a73Cancelled|r")
					or "|cff978a73Expired|r"
				local leftStr = string.format("%s %dx %s", tag, it.qty or 1, NS.QualityName(it.name, it.quality))
				local rightStr = (it.copper and it.copper > 0) and NS.FormatMoney(it.copper, true) or ""
				GameTooltip:AddDoubleLine(leftStr, rightStr)
			end
		end
		GameTooltip:Show()
	end)
	c:SetScript("OnLeave", function(self)
		self:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.24)
		if GameTooltip then GameTooltip:Hide() end
	end)

	return c
end

function D:Create(parent)
	if self.frame then return self.frame end

	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints(parent)
	f:Hide()
	self.frame = f

	-- Persisted UI selections
	self.charFilter = (NS.db and NS.db.dashChar) or "ALL"
	self.timeframe = (NS.db and NS.db.dashTimeframe) or "ALL"
	self.actFilter = (NS.db and NS.db.dashActFilter) or "all"

	-- =========================================================================
	-- 1. TOP CONTROL BAR
	-- =========================================================================
	local topBar = CreateFrame("Frame", nil, f)
	topBar:SetPoint("TOPLEFT", 0, 0)
	topBar:SetPoint("TOPRIGHT", 0, 0)
	topBar:SetHeight(32)
	self.topBar = topBar

	local titleFs = topBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	titleFs:SetPoint("LEFT", 2, 0)
	titleFs:SetText("|cfff3e9d7Player Gold|r")

	local totalGoldFs = topBar:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	totalGoldFs:SetPoint("LEFT", titleFs, "RIGHT", 12, 0)
	totalGoldFs:SetText("|cff6e6354--|r")
	self.totalGoldFs = totalGoldFs

	local srcBadge = T.CreateFrame("Frame", nil, topBar)
	srcBadge:SetSize(84, 19)
	srcBadge:SetPoint("LEFT", totalGoldFs, "RIGHT", 10, 0)
	T.SkinInset(srcBadge)
	local srcText = srcBadge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	srcText:SetPoint("CENTER", 0, 0)
	srcText:SetTextColor(unpack(C.bronze))
	self.srcBadge = srcBadge
	self.srcText = srcText

	-- Timeframe pills (right-aligned: 1D 1W 1M 3M 6M 1Y ALL)
	self.tfBtns = {}
	local rightAnchor = topBar
	for i = #NS.GoldTracker.TIMEFRAMES, 1, -1 do
		local tf = NS.GoldTracker.TIMEFRAMES[i]
		local tfId = tf.id
		local b = T.CreatePill(topBar, tf.label, 22, function()
			D.timeframe = tfId
			if NS.db then NS.db.dashTimeframe = tfId end
			D:ResetZoom()
			D:Refresh()
		end)
		b:SetWidth(tfId == "ALL" and 36 or 30)
		if rightAnchor == topBar then
			b:SetPoint("RIGHT", topBar, "RIGHT", 0, 0)
		else
			b:SetPoint("RIGHT", rightAnchor, "LEFT", -3, 0)
		end
		rightAnchor = b
		self.tfBtns[tfId] = b
	end

	-- Character filter dropdown button (left of timeframe pills)
	local charBtn = T.CreatePill(topBar, "All Characters", 22, function()
		D:ToggleCharMenu()
	end)
	charBtn:SetWidth(164)
	charBtn:SetPoint("RIGHT", rightAnchor, "LEFT", -10, 0)
	charBtn.text:ClearAllPoints()
	charBtn.text:SetPoint("LEFT", 10, 0)
	charBtn.text:SetPoint("RIGHT", -18, 0)
	charBtn.text:SetJustifyH("LEFT")
	charBtn.text:SetWordWrap(false)
	local arrowFs = charBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	arrowFs:SetPoint("RIGHT", -7, 0)
	arrowFs:SetText("v")
	arrowFs:SetTextColor(unpack(C.bronze))
	self.charBtn = charBtn

	-- Dropdown menu frame
	local charMenu = T.CreateFrame("Frame", nil, f)
	T.SkinPanel(charMenu, true)
	charMenu:SetFrameStrata("DIALOG")
	charMenu:SetWidth(220)
	charMenu:Hide()
	self.charMenu = charMenu
	self.charMenuItems = {}

	-- =========================================================================
	-- 2. LEFT COLUMN: GOLD ACTIVITY FEED
	-- =========================================================================
	local leftCol = T.CreateFrame("Frame", nil, f)
	T.SkinPanel(leftCol, false)
	self.leftCol = leftCol

	local actTitle = leftCol:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	actTitle:SetPoint("TOPLEFT", 10, -10)
	actTitle:SetText("|cfff3c95fGold Activity|r")

	local todayNetFs = leftCol:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	todayNetFs:SetPoint("TOPRIGHT", -10, -11)
	todayNetFs:SetJustifyH("RIGHT")
	self.todayNetFs = todayNetFs

	-- Activity category filter pills (All / Sales / Buys)
	self.actBtns = {}
	local actDefs = {
		{ id = "all",   label = "All" },
		{ id = "sales", label = "Sales" },
		{ id = "buys",  label = "Buys" },
	}
	local ax = 10
	for _, ad in ipairs(actDefs) do
		local aid = ad.id
		local b = T.CreatePill(leftCol, ad.label, 20, function()
			D.actFilter = aid
			if NS.db then NS.db.dashActFilter = aid end
			D:RefreshActivity()
		end)
		b:SetWidth(aid == "all" and 44 or 56)
		b:SetPoint("TOPLEFT", ax, -31)
		ax = ax + b:GetWidth() + 4
		self.actBtns[aid] = b
	end

	-- Scrollable activity container
	local scroll = CreateFrame("ScrollFrame", "UmbralMarketDashActScroll", leftCol, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 8, -58)
	scroll:SetPoint("BOTTOMRIGHT", -26, 8)
	self.actScroll = scroll

	local scrollChild = CreateFrame("Frame", nil, scroll)
	scrollChild:SetSize(240, 200)
	scroll:SetScrollChild(scrollChild)
	if scroll.SetClipsChildren then scroll:SetClipsChildren(true) end -- keep rows from drawing past the list edge
	self.actScrollChild = scrollChild

	local actEmpty = leftCol:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	actEmpty:SetPoint("CENTER", scroll, "CENTER", 0, 0)
	actEmpty:SetWidth(210)
	actEmpty:SetJustifyH("CENTER")
	actEmpty:SetTextColor(unpack(C.textMuted))
	actEmpty:SetText("No mailbox or auction activity recorded yet.")
	actEmpty:Hide()
	self.actEmpty = actEmpty

	self.actCards = {}

	-- =========================================================================
	-- 3. RIGHT COLUMN: CHART + KPI STRIP + 3 SUMMARY CARDS
	-- =========================================================================
	local rightCol = CreateFrame("Frame", nil, f)
	self.rightCol = rightCol

	-- 3a. Player Gold Chart (top)
	self.chart = CreateGoldChart(rightCol)
	self.chartMode = D.NormalizeChartMode(NS.db and NS.db.dashChartMode)
	self.chart:SetMode(self.chartMode)
	self.chart.onModeChange = function(mode)
		D:SetChartMode(mode)
	end
	self.chart.onZoom = function(t0, t1)
		D:SetZoom(t0, t1)
	end
	self.chart.onResetZoom = function()
		D:ResetZoom()
		D:Refresh(D._lastNow)
	end

	-- 3b. KPI Strip (middle, 3 columns x 2 rows)
	local kpiPanel = T.CreateFrame("Frame", nil, rightCol)
	T.SkinPanel(kpiPanel, false)
	self.kpiPanel = kpiPanel

	self.kpiCells = {}
	local kpiDefs = {
		{ key = "high52w",     label = "52W HIGH",        col = 1, row = 1 },
		{ key = "low52w",      label = "52W LOW",         col = 1, row = 2 },
		{ key = "avgSales",    label = "AVG DAILY SALES", col = 2, row = 1 },
		{ key = "dailyChange", label = "DAILY CHANGE",    col = 2, row = 2 },
		{ key = "topSale",     label = "TOP SALE",        col = 3, row = 1, tip = true },
		{ key = "topBuy",      label = "TOP PURCHASE",    col = 3, row = 2, tip = true },
	}
	for _, kd in ipairs(kpiDefs) do
		local cell = CreateFrame("Button", nil, kpiPanel)
		cell:SetHeight(22)
		local lbl = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("LEFT", 10, 0)
		lbl:SetText(kd.label)
		lbl:SetTextColor(unpack(C.textMuted))

		local val = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		val:SetPoint("RIGHT", -10, 0)
		val:SetJustifyH("RIGHT")
		val:SetTextColor(unpack(C.gold))
		cell.lbl = lbl
		cell.val = val
		cell.col = kd.col
		cell.row = kd.row

		if kd.tip then
			cell:SetScript("OnEnter", function(self)
				local info = self.tipInfo
				if not info or not GameTooltip then return end
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:SetText(NS.QualityName(info.name, info.quality))
				GameTooltip:AddDoubleLine("Quantity:", NS.FormatInt(info.qty or 1), 0.75, 0.70, 0.60, 0.95, 0.91, 0.84)
				GameTooltip:AddDoubleLine("Value:", NS.FormatMoney(info.copper or 0, false), 0.75, 0.70, 0.60, 1, 1, 1)
				GameTooltip:Show()
			end)
			cell:SetScript("OnLeave", function()
				if GameTooltip then GameTooltip:Hide() end
			end)
		end
		self.kpiCells[kd.key] = cell
	end

	-- Vertical dividers inside KPI strip
	self.kpiDiv1 = kpiPanel:CreateTexture(nil, "BORDER")
	self.kpiDiv1:SetWidth(1)
	self.kpiDiv1:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.16)
	self.kpiDiv2 = kpiPanel:CreateTexture(nil, "BORDER")
	self.kpiDiv2:SetWidth(1)
	self.kpiDiv2:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.16)

	-- 3c. Bottom 3 Summary Cards (SALES / EXPENSES / PROFIT)
	self.salesCard = CreateSummaryCard(rightCol, "SALES", C.dear)
	self.salesCard.lbl1:SetText("Total Earned:")
	self.salesCard.lbl2:SetText("Avg / Day:")
	self.salesCard.lbl3:SetText("Top Item:")

	self.expensesCard = CreateSummaryCard(rightCol, "EXPENSES", C.cheap)
	self.expensesCard.lbl1:SetText("Total Spent:")
	self.expensesCard.lbl2:SetText("Avg / Day:")
	self.expensesCard.lbl3:SetText("Top Item:")

	self.profitCard = CreateSummaryCard(rightCol, "PROFIT", C.gold)
	self.profitCard.lbl1:SetText("Total Profit:")
	self.profitCard.lbl2:SetText("Avg / Day:")
	self.profitCard.lbl3:SetText("Margin:")

	f:SetScript("OnSizeChanged", function()
		D:Layout()
	end)
	f:SetScript("OnHide", function()
		if D.charMenu then D.charMenu:Hide() end
	end)

	self:Layout()
	return f
end

function D:Layout()
	if not self.frame then return end
	local w = self.frame:GetWidth() or 1052
	local h = self.frame:GetHeight() or 600
	if w < 100 or h < 100 then return end

	local bodyTop = -38
	local gap = 10
	local leftW = max(260, min(336, floor(w * 0.315)))

	self.leftCol:ClearAllPoints()
	self.leftCol:SetPoint("TOPLEFT", 0, bodyTop)
	self.leftCol:SetPoint("BOTTOMLEFT", 0, 0)
	self.leftCol:SetWidth(leftW)

	self.rightCol:ClearAllPoints()
	self.rightCol:SetPoint("TOPLEFT", leftW + gap, bodyTop)
	self.rightCol:SetPoint("BOTTOMRIGHT", 0, 0)

	local rw = max(300, w - leftW - gap)
	local summaryH = 104
	local kpiH = 54
	local vGap = 8

	-- Chart takes all remaining vertical space on top
	self.chart:ClearAllPoints()
	self.chart:SetPoint("TOPLEFT", self.rightCol, "TOPLEFT", 0, 0)
	self.chart:SetPoint("TOPRIGHT", self.rightCol, "TOPRIGHT", 0, 0)
	self.chart:SetPoint("BOTTOM", self.rightCol, "BOTTOM", 0, summaryH + kpiH + vGap * 2)

	-- KPI strip in middle
	self.kpiPanel:ClearAllPoints()
	self.kpiPanel:SetPoint("BOTTOMLEFT", self.rightCol, "BOTTOMLEFT", 0, summaryH + vGap)
	self.kpiPanel:SetPoint("BOTTOMRIGHT", self.rightCol, "BOTTOMRIGHT", 0, summaryH + vGap)
	self.kpiPanel:SetHeight(kpiH)

	local colW = floor(rw / 3)
	for _, cell in pairs(self.kpiCells) do
		local x0 = (cell.col - 1) * colW
		local y0 = cell.row == 1 and -5 or -28
		cell:ClearAllPoints()
		cell:SetPoint("TOPLEFT", self.kpiPanel, "TOPLEFT", x0, y0)
		cell:SetWidth(colW)
	end
	self.kpiDiv1:ClearAllPoints()
	self.kpiDiv1:SetPoint("TOPLEFT", self.kpiPanel, "TOPLEFT", colW, -8)
	self.kpiDiv1:SetPoint("BOTTOMLEFT", self.kpiPanel, "BOTTOMLEFT", colW, 8)
	self.kpiDiv2:ClearAllPoints()
	self.kpiDiv2:SetPoint("TOPLEFT", self.kpiPanel, "TOPLEFT", colW * 2, -8)
	self.kpiDiv2:SetPoint("BOTTOMLEFT", self.kpiPanel, "BOTTOMLEFT", colW * 2, 8)

	-- 3 equal-width summary cards on bottom
	local cardGap = 8
	local cardW = floor((rw - cardGap * 2) / 3)
	self.salesCard:ClearAllPoints()
	self.salesCard:SetPoint("BOTTOMLEFT", self.rightCol, "BOTTOMLEFT", 0, 0)
	self.salesCard:SetSize(cardW, summaryH)

	self.expensesCard:ClearAllPoints()
	self.expensesCard:SetPoint("BOTTOMLEFT", self.rightCol, "BOTTOMLEFT", cardW + cardGap, 0)
	self.expensesCard:SetSize(cardW, summaryH)

	self.profitCard:ClearAllPoints()
	self.profitCard:SetPoint("BOTTOMLEFT", self.rightCol, "BOTTOMLEFT", (cardW + cardGap) * 2, 0)
	self.profitCard:SetPoint("BOTTOMRIGHT", self.rightCol, "BOTTOMRIGHT", 0, 0)
	self.profitCard:SetHeight(summaryH)

	-- Resize activity scroll child width to match left column
	local scrollW = max(180, leftW - 36)
	self.actScrollChild:SetWidth(scrollW)
	for i = 1, #self.actCards do
		if self.actCards[i]:IsShown() then
			self.actCards[i]:SetWidth(scrollW)
		end
	end
end

function D:ToggleCharMenu()
	if not self.charMenu then return end
	if self.charMenu:IsShown() then
		self.charMenu:Hide()
		return
	end
	local chars, total = NS.GoldTracker:GetCharacters()
	local entries = {
		{ id = "ALL", label = string.format("All Characters (%d)", #chars), gold = total },
	}
	for _, ch in ipairs(chars) do
		entries[#entries + 1] = { id = ch.name, label = ch.name, gold = ch.gold }
	end

	for i = 1, #self.charMenuItems do self.charMenuItems[i]:Hide() end
	local rowH = 24
	for i, ent in ipairs(entries) do
		local b = self.charMenuItems[i]
		if not b then
			b = CreateFrame("Button", nil, self.charMenu)
			b:SetHeight(rowH)
			local hl = b:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints(b)
			hl:SetColorTexture(C.rowHover[1], C.rowHover[2], C.rowHover[3], 0.18)

			local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			lbl:SetPoint("LEFT", 10, 0)
			lbl:SetJustifyH("LEFT")
			b.lbl = lbl

			local gfs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			gfs:SetPoint("RIGHT", -10, 0)
			gfs:SetJustifyH("RIGHT")
			b.gfs = gfs
			self.charMenuItems[i] = b
		end
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * rowH)
		b:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * rowH)
		local active = (self.charFilter == ent.id)
		b.lbl:SetText(ent.label)
		b.lbl:SetTextColor(unpack(active and C.gold or C.text))
		b.gfs:SetText(NS.FormatMoney(ent.gold, true))
		b:SetScript("OnClick", function()
			D.charFilter = ent.id
			if NS.db then NS.db.dashChar = ent.id end
			D.charMenu:Hide()
			D:ResetZoom()
			D:Refresh()
		end)
		b:Show()
	end
	self.charMenu:SetHeight(#entries * rowH + 8)
	self.charMenu:ClearAllPoints()
	self.charMenu:SetPoint("TOPRIGHT", self.charBtn, "BOTTOMRIGHT", 0, -3)
	self.charMenu:Show()
end

function D:RefreshActivity(nowOverride)
	if not self.frame then return end
	for id, b in pairs(self.actBtns) do
		b:SetActive(id == self.actFilter)
	end

	local sessions = NS.GoldTracker:GetActivityFeed(self.charFilter, self.actFilter, 50, nowOverride)
	for i = 1, #self.actCards do self.actCards[i]:Hide() end

	if #sessions == 0 then
		self.actEmpty:Show()
		self.actScrollChild:SetHeight(100)
		return
	end
	self.actEmpty:Hide()

	local scrollW = max(180, (self.leftCol:GetWidth() or 300) - 36)
	self.actScrollChild:SetWidth(scrollW)

	local y = 0
	for i, sess in ipairs(sessions) do
		local card = self.actCards[i]
		if not card then
			card = CreateActivityCard(self.actScrollChild)
			self.actCards[i] = card
		end
		card.session = sess
		card.charFs:SetText(sess.character or "Unknown")
		card.timeFs:SetText(FormatSessionTime(sess.timestamp, nowOverride))

		-- Build concise lines
		local lines = {}
		if sess.soldCount > 0 then
			lines[#lines + 1] = {
				left = string.format("|cff4fd18b%s|r Sold", NS.FormatInt(sess.soldCount)),
				right = NS.FormatMoney(sess.soldCopper, false),
			}
		end
		if sess.boughtCount > 0 then
			lines[#lines + 1] = {
				left = string.format("|cfff07a62%s|r Purchased", NS.FormatInt(sess.boughtCount)),
				right = NS.FormatMoney(sess.boughtCopper, false),
			}
		end
		if sess.cancelledCount > 0 then
			lines[#lines + 1] = {
				left = string.format("|cff978a73%s Cancelled|r", NS.FormatInt(sess.cancelledCount)),
				right = "",
			}
		end
		if sess.expiredCount > 0 then
			lines[#lines + 1] = {
				left = string.format("|cff978a73%s Expired|r", NS.FormatInt(sess.expiredCount)),
				right = "",
			}
		end

		for rIdx = 1, 4 do
			local row = card.rows[rIdx]
			local ld = lines[rIdx]
			if ld then
				local ry = -27 - (rIdx - 1) * 16
				row.left:ClearAllPoints()
				row.left:SetPoint("TOPLEFT", 10, ry)
				row.left:SetText(ld.left)
				row.left:Show()

				row.right:ClearAllPoints()
				row.right:SetPoint("TOPRIGHT", -10, ry)
				row.right:SetText(ld.right)
				row.right:Show()
			else
				row.left:Hide()
				row.right:Hide()
			end
		end

		local hasNet = (sess.soldCopper > 0 or sess.boughtCopper > 0) and sess.netCopper ~= 0
		if hasNet then
			card.netFs:SetText(FormatGoldSigned(sess.netCopper, true))
			card.netFs:Show()
		else
			card.netFs:Hide()
		end

		local cardH = 30 + max(1, #lines) * 16 + (hasNet and 18 or 4)
		card:ClearAllPoints()
		card:SetPoint("TOPLEFT", self.actScrollChild, "TOPLEFT", 0, -y)
		card:SetSize(scrollW, cardH)
		card:Show()
		y = y + cardH + 6
	end
	self.actScrollChild:SetHeight(max(100, y))
end

function D.NormalizeChartMode(mode)
	if mode == "bars" or mode == "exact" then return mode end
	return "clean"
end

function D:SetChartMode(mode)
	mode = D.NormalizeChartMode(mode)
	self.chartMode = mode
	if NS.db then NS.db.dashChartMode = mode end
	if self.chart then self.chart:SetMode(mode) end
	self:Refresh(self._lastNow)
end

function D:ResetZoom()
	self.zoomStartT, self.zoomEndT = nil, nil
end

function D:SetZoom(t0, t1)
	if type(t0) ~= "number" or type(t1) ~= "number" then return end
	if t1 < t0 then t0, t1 = t1, t0 end
	if (t1 - t0) < 60 then return end
	self.zoomStartT, self.zoomEndT = t0, t1
	self:Refresh(self._lastNow)
end

function D:IsZoomed()
	return self.zoomStartT ~= nil and self.zoomEndT ~= nil
end

function D:Refresh(nowOverride)
	if not self.frame then return end

	local chars, totalGold = NS.GoldTracker:GetCharacters()
	local srcLabel = NS.GoldTracker:GetDataSource()

	-- Validate charFilter still exists
	if self.charFilter ~= "ALL" then
		local found = false
		for _, ch in ipairs(chars) do
			if ch.name == self.charFilter then found = true; break end
		end
		if not found then self.charFilter = "ALL" end
	end

	-- Top bar updates
	local shownGold = totalGold
	if self.charFilter == "ALL" then
		self.charBtn.text:SetText(string.format("All Characters (%d)", #chars))
	else
		self.charBtn.text:SetText(self.charFilter)
		for _, ch in ipairs(chars) do
			if ch.name == self.charFilter then shownGold = ch.gold; break end
		end
	end
	self.totalGoldFs:SetText(NS.FormatMoney(shownGold, false))
	self.srcText:SetText(srcLabel or "Live Tracking")
	self.srcBadge:SetWidth(max(78, (self.srcText:GetStringWidth() or 64) + 16))

	for id, b in pairs(self.tfBtns) do
		b:SetActive(id == self.timeframe)
	end

	-- Gold chart + KPIs + Summary cards
	self._lastNow = nowOverride
	local series
	if self.zoomStartT and self.zoomEndT and self.zoomEndT > self.zoomStartT then
		series = NS.GoldTracker:GetGoldSeries(self.charFilter, self.timeframe, self.zoomStartT, self.zoomEndT, nowOverride)
		if not series.zoomed then
			self.zoomStartT, self.zoomEndT = nil, nil
		end
	else
		series = NS.GoldTracker:GetGoldSeries(self.charFilter, self.timeframe, nowOverride)
	end
	self.chart.zoomed = series.zoomed and true or false
	if self.chartMode == "clean" and NS.GoldTracker.GetGoldClean then
		if self.zoomStartT and self.zoomEndT and self.zoomEndT > self.zoomStartT and series.zoomed then
			series = NS.GoldTracker:GetGoldClean(self.charFilter, self.timeframe, self.zoomStartT, self.zoomEndT, nowOverride)
		else
			series = NS.GoldTracker:GetGoldClean(self.charFilter, self.timeframe, nowOverride)
		end
		self.chart.zoomed = series.zoomed and true or false
	elseif self.chartMode == "bars" then
		if self.zoomStartT and self.zoomEndT and self.zoomEndT > self.zoomStartT and series.zoomed then
			series = NS.GoldTracker:GetGoldBars(self.charFilter, self.timeframe, self.zoomStartT, self.zoomEndT, nowOverride)
		else
			series = NS.GoldTracker:GetGoldBars(self.charFilter, self.timeframe, nowOverride)
		end
		self.chart.zoomed = series.zoomed and true or false
	end
	self.chart:SetMode(self.chartMode or "exact")
	local stats = NS.GoldTracker:GetSummaryStats(self.charFilter, self.timeframe, nowOverride)

	self.chart:SetSeries(series, self.timeframe)

	-- Today net badge on Activity header
	self.todayNetFs:SetText("|cff978a73Today:|r " .. FormatGoldSigned(stats.todayNetCopper, true))

	-- KPI Strip
	self.kpiCells.high52w.val:SetText(NS.FormatMoney(series.high52w, true))
	self.kpiCells.low52w.val:SetText(NS.FormatMoney(series.low52w, true))
	self.kpiCells.avgSales.val:SetText(string.format("|cfff3c95f%.1f|r", stats.avgDailySalesCount or 0))
	self.kpiCells.dailyChange.val:SetText(FormatGoldSigned(series.dailyChange, true))

	self.kpiCells.topSale.val:SetText(stats.topSaleCopper > 0 and NS.FormatMoney(stats.topSaleCopper, true) or "|cff6e6354--|r")
	self.kpiCells.topSale.tipInfo = stats.topSaleItem
	self.kpiCells.topBuy.val:SetText(stats.topPurchaseCopper > 0 and NS.FormatMoney(stats.topPurchaseCopper, true) or "|cff6e6354--|r")
	self.kpiCells.topBuy.tipInfo = stats.topPurchaseItem

	-- 3 Summary Cards
	self.salesCard.val1:SetText(NS.FormatMoney(stats.totalEarned, false))
	self.salesCard.val2:SetText(NS.FormatMoney(stats.avgEarnedPerDay, false))
	self.salesCard:SetTopItem(stats.topSoldItem)

	self.expensesCard.val1:SetText(NS.FormatMoney(stats.totalSpent, false))
	self.expensesCard.val2:SetText(NS.FormatMoney(stats.avgSpentPerDay, false))
	self.expensesCard:SetTopItem(stats.topBoughtItem)

	self.profitCard.val1:SetText(FormatGoldSigned(stats.totalProfit, false))
	self.profitCard.val2:SetText(FormatGoldSigned(stats.avgProfitPerDay, false))
	self.profitCard.itemIcon:Hide()
	self.profitCard.topItemInfo = nil
	if stats.profitMarginPct ~= nil then
		self.profitCard.val3:SetText(NS.FormatPct(stats.profitMarginPct, false))
	else
		self.profitCard.val3:SetText("|cff6e6354--|r")
	end

	self:RefreshActivity(nowOverride)
end
