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

function S.CreateDetailChart(parent)
	local f = NS.Theme.CreateFrame("Frame", nil, parent)
	NS.Theme.SkinInset(f)
	f.lines = {}
	f.dashes = {}
	f.dots = {}
	f.xlabels = {}
	f.points = {}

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

	f.lblRange = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.lblRange:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 3)
	f.lblRange:SetTextColor(unpack(C.textMuted))
	f.lblRange:SetJustifyH("RIGHT")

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
		self.lblHover:SetText(string.format("|cff978a73%s history (%d pts) - hover chart for date & price|r", info.label or "7-day", #pts))
		local a, b = pts[1], pts[#pts]
		if a and b and a.t and b.t then
			self.lblRange:SetText("|cff6e6354" .. date("%b %d", a.t) .. " - " .. date("%b %d", b.t) .. "|r")
		else
			self.lblRange:SetText("")
		end
	end

	function f:Redraw()
		HidePool(self.lines)
		HidePool(self.dashes)
		HidePool(self.dots)
		HidePool(self.xlabels)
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

		local tmin, tmax = pts[1].t or 1, pts[#pts].t or #pts
		if not tmin or not tmax or tmax <= tmin then
			tmin, tmax = 0, max(1, #pts - 1)
		end

		local function X(i)
			local t = pts[i].t
			if not t or tmax <= tmin then return ((i - 1) / max(1, #pts - 1)) * pw end
			return ((t - tmin) / (tmax - tmin)) * pw
		end
		local function Y(v)
			return ((v - lo) / span) * ph
		end
		self.scale = { X = X, Y = Y, pw = pw, ph = ph }

		self.lblHi:SetText(NS.FormatMoney(hi, true))
		self.lblLo:SetText(NS.FormatMoney(lo, true))
		if self.weekMed and self.weekMed > 0 then
			self.lblMid:SetText("7d " .. NS.FormatMoney(self.weekMed, true))
			local wy = Y(self.weekMed)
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

		-- Date labels under the plot (first, middle, last)
		local hourly = self.info and self.info.hourly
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
		self.hoverIdx = best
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

		local hourly = self.info and self.info.hourly
		local whenStr = p.now and ("Now (" .. date("%b %d, %H:%M", p.t) .. ")") or FmtWhen(p.t, hourly)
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
