-- Sparkline & Detail Price Chart: inline 7-day sparkline with dashed week-mark line + green/red bubble,
-- plus full interactive detail chart (24h / 3d / 7d / 30d / 1y) with hover crosshair, date + price readout.
local _, NS = ...
local S = {}
NS.Sparkline = S

local C = NS.C
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

-- Inline mini sparkline + week-mark dashed line + colored bubble/dot
function S.CreateMini(parent, w, h)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(w or 96, h or 24)
	f.lines = {}
	f.dashes = {}

	-- End bubble dot (round!)
	local dot = NS.Theme.CreateCircleTexture(f, "OVERLAY", 8)
	dot:Hide()
	f.dot = dot

	-- Subtle halo behind bubble dot
	local halo = NS.Theme.CreateCircleTexture(f, "ARTWORK", 14)
	halo:Hide()
	f.halo = halo

	local function GetLine(idx)
		local l = f.lines[idx]
		if not l then
			if f.CreateLine then
				l = f:CreateLine(nil, "ARTWORK")
			else
				l = f:CreateTexture(nil, "ARTWORK")
				l.isFallback = true
			end
			f.lines[idx] = l
		end
		l:Show()
		return l
	end

	local function GetDash(idx)
		local d = f.dashes[idx]
		if not d then
			d = f:CreateTexture(nil, "BORDER")
			f.dashes[idx] = d
		end
		d:Show()
		return d
	end

	function f:SetSeries(series, weekMed, pct)
		for i = 1, #self.lines do self.lines[i]:Hide() end
		for i = 1, #self.dashes do self.dashes[i]:Hide() end
		self.dot:Hide()
		self.halo:Hide()

		if not series or #series < 2 then return end

		local fw = self:GetWidth()
		local fh = self:GetHeight()
		if not fw or fw < 16 then fw = w or 96 end
		if not fh or fh < 10 then fh = h or 24 end

		local padX, padY = 4, 4
		local pw = fw - padX * 2 - 4
		local ph = fh - padY * 2

		local lo, hi = series[1], series[1]
		for i = 2, #series do
			if series[i] < lo then lo = series[i] end
			if series[i] > hi then hi = series[i] end
		end
		if weekMed and weekMed > 0 then
			if weekMed < lo then lo = weekMed end
			if weekMed > hi then hi = weekMed end
		end
		local span = hi - lo
		if span <= 0 then span = max(1, hi * 0.1) end

		local function MapY(val)
			return padY + ((val - lo) / span) * ph
		end

		-- Dashed horizontal 7-day week-mark line
		if weekMed and weekMed > 0 then
			local wy = MapY(weekMed)
			local dashW, gapW = 4, 3
			local x = padX
			local di = 0
			while x < (padX + pw) do
				di = di + 1
				local d = GetDash(di)
				d:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.34)
				d:ClearAllPoints()
				d:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", x, wy)
				d:SetSize(min(dashW, padX + pw - x), 1)
				x = x + dashW + gapW
			end
		end

		-- Color: green above week mark (up), red below week mark (down), muted bronze if flat
		local col = C.flat
		if pct and pct <= -0.02 then
			col = C.cheap
		elseif pct and pct >= 0.02 then
			col = C.dear
		end

		local n = #series
		local stepX = pw / max(1, n - 1)
		local lastX, lastY = padX, MapY(series[1])
		for i = 2, n do
			local nx = padX + (i - 1) * stepX
			local ny = MapY(series[i])
			local l = GetLine(i - 1)
			if l.isFallback then
				l:SetColorTexture(col[1], col[2], col[3], 0.9)
				l:SetSize(2, 2)
				l:ClearAllPoints()
				l:SetPoint("CENTER", self, "BOTTOMLEFT", nx, ny)
			else
				l:SetColorTexture(col[1], col[2], col[3], 0.92)
				l:SetThickness(1.6)
				l:SetStartPoint("BOTTOMLEFT", self, lastX, lastY)
				l:SetEndPoint("BOTTOMLEFT", self, nx, ny)
			end
			lastX, lastY = nx, ny
		end

		-- Bubble dot at latest point (size scales slightly with magnitude of % move!)
		local mag = pct and min(1, abs(pct) / 0.5) or 0
		local dotSz = floor(6 + mag * 4 + 0.5)
		self.halo:SetSize(dotSz + 6, dotSz + 6)
		self.halo:SetVertexColor(col[1], col[2], col[3], 0.25)
		self.halo:ClearAllPoints()
		self.halo:SetPoint("CENTER", self, "BOTTOMLEFT", lastX, lastY)
		self.halo:Show()

		self.dot:SetSize(dotSz, dotSz)
		self.dot:SetVertexColor(col[1], col[2], col[3], 1.0)
		self.dot:ClearAllPoints()
		self.dot:SetPoint("CENTER", self, "BOTTOMLEFT", lastX, lastY)
		self.dot:Show()
	end

	return f
end

-- Interactive detail chart for the bottom Item Detail Pane.
-- points = { { t = unixTime, v = price, q = qtyListed, now = true? }, ... }
-- Draws a time-scaled line (CreateLine, same primitive AlchemyStocks uses on 16001) with a texture
-- fallback, point dots, a dashed 7-day week-mark line, date labels, and a hover crosshair + tooltip.
local function HidePool(pool)
	for _, o in pairs(pool) do
		if type(o) == "table" and o.Hide then o:Hide() end
	end
end

local function FmtWhen(t, hourly)
	if not t then return "" end
	if hourly then return date("%b %d, %H:%M", t) end
	return date("%a %b %d", t)
end

-- v1.0.8: label of one chart point, matching the timeframe's bucket.
local function PointWhen(p, info)
	if not p or not p.t then return "" end
	info = info or {}
	local id = info.id
	if p.now then return "Now (" .. date("%b %d, %H:%M", p.t) .. ")" end
	if id == "24h" then
		if p.daily then return date("%a %b %d", p.t + 43200) .. " (daily price)" end
		local b0 = p.b0 or p.t
		return date("%b %d, %H:00", b0) .. "-" .. date("%H:00", b0 + 3600)
	end
	if id == "3d" then
		if p.daily then return date("%a %b %d", p.t + 43200) .. " (daily price)" end
		local b0 = p.b0 or p.t
		return date("%a %b %d, %H:%M", b0) .. "-" .. date("%H:%M", b0 + 6 * 3600)
	end
	if id == "7d" or id == "30d" then
		return date("%a %b %d", (p.b0 or p.t) + 43200)
	end
	return FmtWhen(p.t, info.hourly)
end

function S.CreateDetailChart(parent)
	local f = NS.Theme.CreateFrame("Frame", nil, parent)
	NS.Theme.SkinInset(f)
	f.lines = {}
	f.dashes = {}
	f.dots = {}
	f.xlabels = {}
	f.points = {}
	f.volBars = {} -- v1.1.0: semi-transparent AH stock bars along the bottom of the plot

	local plot = CreateFrame("Frame", nil, f)
	plot:SetPoint("TOPLEFT", 68, -8)
	plot:SetPoint("BOTTOMRIGHT", -14, 32) -- room for date labels above the footer summary line
	plot:EnableMouse(true)
	f.plot = plot

	f.lblHi = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblHi:SetPoint("TOPRIGHT", plot, "TOPLEFT", -6, 2)
	f.lblHi:SetTextColor(unpack(C.textMuted))

	f.lblMid = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblMid:SetPoint("RIGHT", plot, "LEFT", -6, 0)
	f.lblMid:SetTextColor(unpack(C.gold))

	f.lblLo = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblLo:SetPoint("BOTTOMRIGHT", plot, "BOTTOMLEFT", -6, -2)
	f.lblLo:SetTextColor(unpack(C.textMuted))

	f.lblHover = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblHover:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 3)
	f.lblHover:SetTextColor(unpack(C.textDim))
	f.lblHover:SetJustifyH("LEFT")
	f.lblHover:SetWordWrap(false)

	f.lblRange = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblRange:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 3)
	f.lblRange:SetTextColor(unpack(C.textMuted))
	f.lblRange:SetJustifyH("RIGHT")
	-- v1.0.9: the right edge stops 12px before the date range label, so the footer text can never run over it
	f.lblHover:SetPoint("RIGHT", f.lblRange, "LEFT", -12, 0)

	f.ticks = {}

	local cursor = plot:CreateTexture(nil, "OVERLAY", nil, 2)
	cursor:SetWidth(1)
	cursor:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.6)
	cursor:Hide()
	f.cursor = cursor

	local hoverDot = NS.Theme.CreateCircleTexture(plot, "OVERLAY", 9)
	hoverDot:SetVertexColor(unpack(C.gold2))
	hoverDot:Hide()
	f.hoverDot = hoverDot

	local function GetLine(idx)
		local l = f.lines[idx]
		if not l then
			if plot.CreateLine then
				l = plot:CreateLine(nil, "ARTWORK")
			else
				l = plot:CreateTexture(nil, "ARTWORK")
				l.isFallback = true
			end
			f.lines[idx] = l
		end
		l:Show()
		return l
	end

	local function GetDash(idx)
		local d = f.dashes[idx]
		if not d then
			d = plot:CreateTexture(nil, "BORDER")
			f.dashes[idx] = d
		end
		d:Show()
		return d
	end

	local function GetDot(idx)
		local d = f.dots[idx]
		if not d then
			d = NS.Theme.CreateCircleTexture(plot, "OVERLAY", 6)
			f.dots[idx] = d
		end
		d:Show()
		return d
	end

	local function GetXLabel(idx)
		local l = f.xlabels[idx]
		if not l then
			l = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			l:SetTextColor(unpack(C.textMuted))
			f.xlabels[idx] = l
		end
		l:Show()
		return l
	end

	-- v1.0.8: small tick marks on the X axis
	local function GetTick(idx)
		local t = f.ticks[idx]
		if not t then
			t = f:CreateTexture(nil, "ARTWORK")
			f.ticks[idx] = t
		end
		t:Show()
		return t
	end

	-- v1.1.0: volume (listed quantity) bar, drawn on BACKGROUND so the price line / dots stay on top
	local function GetVolBar(idx)
		local b = f.volBars[idx]
		if not b then
			b = plot:CreateTexture(nil, "BACKGROUND")
			f.volBars[idx] = b
		end
		return b
	end
	f.volColor = { 0.42, 0.68, 0.74 } -- soft cool teal
	f.VOL_ALPHA, f.VOL_HOVER_ALPHA, f.VOL_FRAC = 0.26, 0.45, 0.38

	-- subtle legend in the top-right of the plot ("bars = AH stock"), shown only when bars are drawn
	f.lblVol = plot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblVol:SetPoint("TOPRIGHT", plot, "TOPRIGHT", -4, -1)
	f.lblVol:SetText("|cff6e6354bars = AH stock|r")
	f.lblVol:Hide()

	-- Recolor bars: the hovered point's bar brightens slightly.
	function f:UpdateVolHighlight()
		local bars = self.volBars
		if not bars then return end
		local col = self.volColor
		for idx, b in pairs(bars) do
			if b._shown then
				local a = (self.hoverIdx ~= nil and idx == self.hoverIdx) and self.VOL_HOVER_ALPHA or self.VOL_ALPHA
				b._alpha = a
				b:SetColorTexture(col[1], col[2], col[3], a)
			end
		end
	end

	-- Draw one bar per point that has a real listed quantity (p.q). Points without q get no bar.
	-- Returns true when at least one bar was drawn.
	function f:DrawVolBars(pts, X, pw, ph, n)
		HidePool(self.volBars)
		local maxQ, nQ = 0, 0
		for i = 1, n do
			local q = pts[i].q
			if type(q) == "number" and q >= 0 then
				nQ = nQ + 1
				if q > maxQ then maxQ = q end
			end
		end
		self.hasVol = false
		if nQ == 0 or maxQ <= 0 then
			self.lblVol:Hide()
			return false
		end
		-- typical spacing between neighbouring points -> bar width (leave a small gap)
		local gaps = {}
		for i = 2, n do
			local g = X(i) - X(i - 1)
			if g > 0.5 then gaps[#gaps + 1] = g end
		end
		table.sort(gaps)
		local spacing = (#gaps > 0) and gaps[max(1, floor(#gaps / 2))] or (pw / max(1, n))
		local bw = max(2, min(18, floor(spacing * 0.62)))
		local maxH = ph * self.VOL_FRAC
		-- Collect bars with positive qty so each bar clamps against its neighbors
		-- (prevents translucent bars from overlapping when points are closer than bw, e.g. near Now).
		local items = {}
		for i = 1, n do
			local q = pts[i].q
			if type(q) == "number" and q > 0 then
				items[#items + 1] = { i = i, q = q, cx = X(i) }
			end
		end
		local col = self.volColor
		local m = #items
		local prevRight = -1
		for k = 1, m do
			local it = items[k]
			local x1 = max(0, it.cx - bw / 2)
			local x2 = min(pw, it.cx + bw / 2)
			if k > 1 then
				local distL = it.cx - items[k - 1].cx
				local padL = (distL >= 6) and 1 or 0.5
				local limL = (items[k - 1].cx + it.cx) / 2 + padL
				if x1 < limL then x1 = limL end
			end
			if k < m then
				local distR = items[k + 1].cx - it.cx
				local padR = (distR >= 6) and 1 or 0.5
				local limR = (it.cx + items[k + 1].cx) / 2 - padR
				if x2 > limR then x2 = limR end
			end
			if prevRight >= 0 and x1 < prevRight + 0.5 then
				x1 = prevRight + 0.5
			end
			local w = x2 - x1
			if w >= 1 then
				local b = GetVolBar(it.i)
				local h = max(1, (it.q / maxQ) * maxH)
				b:ClearAllPoints()
				b:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", x1, 0)
				b:SetSize(w, h)
				b:SetColorTexture(col[1], col[2], col[3], self.VOL_ALPHA)
				b._alpha = self.VOL_ALPHA
				b._q = it.q
				b._x1 = x1
				b._x2 = x2
				b:Show()
				prevRight = x2
			end
		end
		self.hasVol = true
		if ph >= 60 and pw >= 240 then self.lblVol:Show() else self.lblVol:Hide() end
		self:UpdateVolHighlight()
		return true
	end

	function f:SetEmptyText(text)
		self.emptyText = text
	end

	-- points: array of {t, v}; weekMed: 7d week mark; pct: vs week mark; info: {label=, hourly=, id=}
	function f:SetData(points, weekMed, pct, info)
		self.points = points or {}
		self.weekMed = weekMed
		self.pct = pct
		self.info = info or { label = "7-day", id = "7d" }
		self.hoverIdx = nil
		self:Redraw()
	end

	function f:DefaultFooter()
		local pts = self.points
		if not pts or #pts < 1 then
			self.lblHover:SetText("|cff6e6354" .. (self.emptyText or "Click any item to inspect its price history") .. "|r")
			self.lblRange:SetText("")
			return
		end
		local info = self.info or {}
		local id = info.id or ""
		-- v1.0.9: short, crisp footer text (was "24-hour history, hourly (3 pts) (hourly prices build up ...) - hover chart for time & price")
		local short = ({ ["24h"] = "24h", ["3d"] = "3d", ["7d"] = "7d", ["30d"] = "30d", ["1y"] = "1y" })[id] or (info.label or "7d")
		local unit = ({ ["24h"] = "hourly", ["3d"] = "6-hour", ["7d"] = "daily", ["30d"] = "daily", ["1y"] = "daily" })[id]
		local note = ""
		if (id == "24h" or id == "3d") and not info.hourlyData then
			note = ", building up"
		elseif (id == "24h" or id == "3d") and info.partial then
			note = ", filling in"
		end
		local volHint = self.hasVol and "  |cff6e6354(bars = AH stock)|r" or ""
		self.lblHover:SetText(string.format("|cff978a73%s %s (%d pts%s) - hover for details|r",
			short, unit or "points", #pts, note) .. volHint)
		local a, b = pts[1], pts[#pts]
		if a and b and a.t and b.t then
			if info.t0 and info.t1 then
				local fmt = (info.id == "24h" or info.id == "3d") and "%b %d %H:%M" or "%b %d"
				self.lblRange:SetText("|cff6e6354" .. date(fmt, info.t0) .. " - " .. date(fmt, info.t1) .. "|r")
			else
				self.lblRange:SetText("|cff6e6354" .. date("%b %d", a.t) .. " - " .. date("%b %d", b.t) .. "|r")
			end
		else
			self.lblRange:SetText("")
		end
	end

	-- v1.0.9: keep the "7d ..." label from overlapping the high / low axis labels.
	-- wy = vertical position (px from the plot bottom) of the 7d dashed line, or nil when there is none.
	function f:PlaceMidLabel(wy)
		local mid = self.lblMid
		if wy == nil or not self.weekMed or self.weekMed <= 0 then
			mid:Show()
			return
		end
		local ph = self.plot:GetHeight() or 0
		local function LH(fs)
			local h = fs.GetStringHeight and fs:GetStringHeight()
			if not h or h < 4 then h = 12 end
			return h
		end
		local SEP = 14 -- minimum distance between label centers (labels are ~10-12px tall)
		-- label centers, measured from the plot bottom (lblHi: TOPLEFT +2, lblLo: BOTTOMLEFT -2)
		local hiC = ph + 2 - LH(self.lblHi) / 2
		local loC = -2 + LH(self.lblLo) / 2
		local half = LH(mid) / 2
		local loBound, hiBound = half - 2, ph + 2 - half -- keep the label inside the axis label band
		local y = wy
		if hiC - loC < SEP * 2 or hiBound - loBound < SEP * 2 then
			-- plot too short to fit three separate labels: hide it (the 7d value stays on the dashed line / hover)
			mid:Hide()
			return
		end
		if y - loC < SEP then y = loC + SEP end
		if hiC - y < SEP then y = hiC - SEP end
		if y < loBound then y = loBound end
		if y > hiBound then y = hiBound end
		if y - loC < SEP - 0.01 or hiC - y < SEP - 0.01 then
			mid:Hide()
			return
		end
		mid:Show()
		mid:ClearAllPoints()
		mid:SetPoint("RIGHT", self.plot, "BOTTOMLEFT", -6, y)
	end

	function f:Redraw()
		HidePool(self.lines)
		HidePool(self.dashes)
		HidePool(self.dots)
		HidePool(self.xlabels)
		HidePool(self.ticks)
		HidePool(self.volBars)
		if self.lblVol then self.lblVol:Hide() end
		self.hasVol = false
		self.cursor:Hide()
		self.hoverDot:Hide()
		self.scale = nil

		local pts = self.points
		if not pts or #pts < 1 then
			self.lblHi:SetText("")
			self.lblMid:SetText("")
			self.lblLo:SetText("")
			self:DefaultFooter()
			return
		end

		local pw = self.plot:GetWidth()
		local ph = self.plot:GetHeight()
		if not pw or pw < 30 or not ph or ph < 16 then
			-- Not laid out yet (hidden / first frame): redraw as soon as the plot gets a size or is shown.
			self.pendingLayout = true
			return
		end
		self.pendingLayout = nil

		local lo, hi = pts[1].v, pts[1].v
		for i = 2, #pts do
			local v = pts[i].v
			if v < lo then lo = v end
			if v > hi then hi = v end
		end
		if self.weekMed and self.weekMed > 0 then
			if self.weekMed < lo then lo = self.weekMed end
			if self.weekMed > hi then hi = self.weekMed end
		end
		local span = hi - lo
		if span <= 0 then span = max(1, hi * 0.1) end
		lo = max(0, lo - span * 0.08)
		hi = hi + span * 0.08
		span = hi - lo

		-- v1.0.8: the X axis spans the whole selected window (info.t0 .. info.t1) so each timeframe is a
		-- real timeline of that period, not a zoom on the last few points of the full chart.
		local info0 = self.info or {}
		local tmin, tmax = pts[1].t or 1, pts[#pts].t or #pts
		if info0.t0 and info0.t1 and info0.t1 > info0.t0 then
			tmin, tmax = info0.t0, info0.t1
			if pts[1].t and pts[1].t < tmin then tmin = pts[1].t end
		end
		if not tmin or not tmax or tmax <= tmin then
			tmin, tmax = 0, max(1, #pts - 1)
		end

		local function TX(t)
			local x = ((t - tmin) / (tmax - tmin)) * pw
			if x < 0 then x = 0 elseif x > pw then x = pw end
			return x
		end
		local function X(i)
			local t = pts[i].t
			if not t or tmax <= tmin then return ((i - 1) / max(1, #pts - 1)) * pw end
			return TX(t)
		end
		local function Y(v)
			return ((v - lo) / span) * ph
		end
		self.scale = { X = X, Y = Y, pw = pw, ph = ph }

		self.lblHi:SetText(NS.FormatMoney(hi, true))
		self.lblLo:SetText(NS.FormatMoney(lo, true))
		local wy -- v1.0.9: hoisted so PlaceMidLabel can use it
		if self.weekMed and self.weekMed > 0 then
			self.lblMid:SetText("7d " .. NS.FormatMoney(self.weekMed, true))
			wy = Y(self.weekMed)
			self.lblMid:ClearAllPoints()
			self.lblMid:SetPoint("RIGHT", self.plot, "BOTTOMLEFT", -6, wy)
			local x, di = 0, 0
			while x < pw do
				di = di + 1
				local d = GetDash(di)
				d:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 0.42)
				d:ClearAllPoints()
				d:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", x, wy)
				d:SetSize(min(6, pw - x), 1)
				x = x + 10
			end
		else
			self.lblMid:SetText("")
		end
		self:PlaceMidLabel(wy)

			-- v1.1.0: AH stock bars along the bottom (only real listed quantities; hidden when none)
			self:DrawVolBars(pts, X, pw, ph, #pts)

			local col = C.gold
			if self.pct and self.pct <= -0.02 then col = C.cheap
		elseif self.pct and self.pct >= 0.02 then col = C.dear end

		local n = #pts
		local lx, ly = X(1), Y(pts[1].v)
		if n == 1 then
			local d = GetDot(1)
			d:SetSize(9, 9)
			d:SetVertexColor(col[1], col[2], col[3], 1)
			d:ClearAllPoints()
			d:SetPoint("CENTER", self.plot, "BOTTOMLEFT", lx, ly)
		end
		local showDots = n <= 32
		if showDots then
			local ptCol = (self.weekMed and pts[1].v < self.weekMed) and C.cheap or col
			local d = GetDot(1)
			d:SetSize(5, 5)
			d:SetVertexColor(ptCol[1], ptCol[2], ptCol[3], 1)
			d:ClearAllPoints()
			d:SetPoint("CENTER", self.plot, "BOTTOMLEFT", lx, ly)
		end
		for i = 2, n do
			local nx, ny = X(i), Y(pts[i].v)
			local l = GetLine(i - 1)
			if l.isFallback then
				-- No CreateLine: stamp small squares along the segment (16001-safe textures)
				l:Hide()
				local steps = max(1, floor(abs(nx - lx) / 3))
				for s = 1, steps do
					local fx = lx + (nx - lx) * (s / steps)
					local fy = ly + (ny - ly) * (s / steps)
					local d = GetDot(1000 + i * 100 + s)
					d:SetSize(2, 2)
					d:SetVertexColor(col[1], col[2], col[3], 0.95)
					d:ClearAllPoints()
					d:SetPoint("CENTER", self.plot, "BOTTOMLEFT", fx, fy)
				end
			else
				l:SetColorTexture(col[1], col[2], col[3], 0.95)
				l:SetThickness(2.0)
				l:SetStartPoint("BOTTOMLEFT", self.plot, lx, ly)
				l:SetEndPoint("BOTTOMLEFT", self.plot, nx, ny)
			end
			if showDots or i == n then
				local ptCol = (self.weekMed and pts[i].v < self.weekMed) and C.cheap or C.dear
				if not self.weekMed then ptCol = col end
				local d = GetDot(i)
				d:SetSize(i == n and 9 or 5, i == n and 9 or 5)
				d:SetVertexColor(ptCol[1], ptCol[2], ptCol[3], 1)
				d:ClearAllPoints()
				d:SetPoint("CENTER", self.plot, "BOTTOMLEFT", nx, ny)
			end
			lx, ly = nx, ny
		end

		-- X axis labels: timeframe ticks from the engine (v1.0.8), else first / middle / last point
		local hourly = self.info and self.info.hourly
		local ticks = self.info and self.info.ticks
		if ticks and #ticks > 0 and info0.t0 then
			local li, ti = 0, 0
			local placed = {} -- label centers already used, to skip labels that would collide
			local lastDay
			for _, tk in ipairs(ticks) do
				if tk.t >= tmin and tk.t <= tmax then
					local x = TX(tk.t)
					ti = ti + 1
					local mark = GetTick(ti)
					mark:SetColorTexture(C.textMuted[1], C.textMuted[2], C.textMuted[3], tk.major and 0.8 or 0.35)
					mark:ClearAllPoints()
					mark:SetPoint("TOP", self.plot, "BOTTOMLEFT", x, 0)
					mark:SetSize(1, tk.major and 4 or 2)
					local text = tk.label
					if text and info0.id == "24h" then
						local day = date("%b %d", tk.t)
						if day ~= lastDay then text = day .. " " .. text end
						lastDay = day
					end
					if text and tk.major then
						local half = #text * 3 + 4
						local cx = x
						if cx - half < 0 then cx = half end
						if cx + half > pw then cx = pw - half end
						local clash = false
						for _, q in ipairs(placed) do
							if math.abs(q[1] - cx) < q[2] + half then clash = true; break end
						end
						-- keep clear of the "Now" label at the right edge (v1.1.0: compare the
						-- clamped label's right edge with where "Now" starts, so a shifted label
						-- like "Dec 22" can never run into "Now")
						local nowHalf = 3 * 3 + 4
						if cx + half > pw - (2 * nowHalf) - 6 then clash = true end
						if not clash then
							li = li + 1
							local lab = GetXLabel(li)
							lab:ClearAllPoints()
							lab:SetText(text)
							lab:SetPoint("TOP", self.plot, "BOTTOMLEFT", cx, -5)
							lab._cx = cx
							placed[#placed + 1] = { cx, half }
						end
					end
				end
			end
			-- "Now" at the right edge of the window
			li = li + 1
			local lab = GetXLabel(li)
			lab:ClearAllPoints()
			lab:SetText("Now")
			lab:SetPoint("TOPRIGHT", self.plot, "BOTTOMRIGHT", 0, -5)
			lab._cx = pw - #"Now" * 3
		else
			local picks = { 1 }
			if n >= 5 then picks[#picks + 1] = floor(n / 2) + 1 end
			if n >= 2 then picks[#picks + 1] = n end
			for k, idx in ipairs(picks) do
				local p = pts[idx]
				if p and p.t then
					local lab = GetXLabel(k)
					lab:ClearAllPoints()
					local x = X(idx)
					local text = p.now and "Now" or (hourly and date("%H:%M", p.t) or date("%b %d", p.t))
					lab:SetText(text)
					if idx == 1 then
						lab:SetPoint("TOPLEFT", self.plot, "BOTTOMLEFT", 0, -3)
					elseif idx == n then
						lab:SetPoint("TOPRIGHT", self.plot, "BOTTOMRIGHT", 0, -3)
					else
						lab:SetPoint("TOP", self.plot, "BOTTOMLEFT", x, -3)
					end
				end
			end
		end

		if not self.hoverIdx then self:DefaultFooter() end
	end

	local function RetryLayout(self)
		if f.pendingLayout then f:Redraw() end
	end
	plot:SetScript("OnSizeChanged", function() f:Redraw() end)
	plot:SetScript("OnShow", RetryLayout)
	f:SetScript("OnShow", RetryLayout)

	local function HideHover()
		f.cursor:Hide()
		f.hoverDot:Hide()
		f.hoverIdx = nil
		f:UpdateVolHighlight()
		if GameTooltip and GameTooltip:IsOwned(plot) then GameTooltip:Hide() end
		f:DefaultFooter()
	end

	function f:UpdateHover()
		local pts = self.points
		if not self.scale or not pts or #pts < 1 then return end
		local cx = GetCursorPosition() / plot:GetEffectiveScale()
		local left = plot:GetLeft()
		local pw = self.scale.pw
		if not left or not pw or pw <= 0 then return end
		local mx = cx - left
		local best, bd
		for i = 1, #pts do
			local d = abs(self.scale.X(i) - mx)
			if not bd or d < bd then best, bd = i, d end
		end
		if not best then return end
		-- v1.0.8: nothing changed since the last frame -> skip the redraw / tooltip rebuild
		if self.hoverIdx == best and self.hoverPts == pts and self.cursor:IsShown()
			and (not GameTooltip or GameTooltip:IsOwned(plot)) then
			return
		end
		self.hoverPts = pts
		self.hoverIdx = best
		self:UpdateVolHighlight()
		local p = pts[best]
		local px = self.scale.X(best)
		local py = self.scale.Y(p.v)

		self.cursor:ClearAllPoints()
		self.cursor:SetPoint("TOP", plot, "TOPLEFT", px, 0)
		self.cursor:SetPoint("BOTTOM", plot, "BOTTOMLEFT", px, 0)
		self.cursor:Show()

		self.hoverDot:ClearAllPoints()
		self.hoverDot:SetPoint("CENTER", plot, "BOTTOMLEFT", px, py)
		self.hoverDot:Show()

		local whenStr = PointWhen(p, self.info)
		local diffStr = ""
		if self.weekMed and self.weekMed > 0 then
			diffStr = "  (" .. NS.FormatPct((p.v / self.weekMed) - 1, true) .. " vs 7d)"
		end
		local qtyStr = p.q and ("  |cff978a73qty " .. NS.FormatInt(p.q) .. "|r") or ""
		self.lblHover:SetText(string.format("|cfff3e9d7%s:|r %s%s%s", whenStr, NS.FormatMoney(p.v), diffStr, qtyStr))

		if GameTooltip then
			GameTooltip:SetOwner(plot, "ANCHOR_CURSOR")
			GameTooltip:ClearLines()
			if self.itemName then GameTooltip:AddLine(self.itemName, 1, 1, 1) end
			GameTooltip:AddDoubleLine(whenStr, NS.FormatMoney(p.v), 0.8, 0.75, 0.65, 1, 1, 1)
			if self.weekMed and self.weekMed > 0 then
				GameTooltip:AddDoubleLine("vs 7d week mark:", NS.FormatPct((p.v / self.weekMed) - 1, true), 0.8, 0.75, 0.65, 1, 1, 1)
			end
			if p.q then GameTooltip:AddDoubleLine("Listed:", NS.FormatInt(p.q), 0.8, 0.75, 0.65, 1, 1, 1) end
			GameTooltip:Show()
		end
	end

	plot:SetScript("OnEnter", function() f.hovering = true; f:UpdateHover() end)
	plot:SetScript("OnUpdate", function() if f.hovering then f:UpdateHover() end end)
	plot:SetScript("OnLeave", function() f.hovering = false; HideHover() end)

	return f
end
