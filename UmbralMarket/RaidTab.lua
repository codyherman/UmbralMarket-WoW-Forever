-- RaidTab: Raid Consumables & Raid Night Guide powered by live /api/forever/raid-cost data.
-- Supports all 13 roles (defaults to Caster DPS), Relaxed vs Progress nights, optional toggles
-- (Flask, Rune, Healing Potion), cheapest-alternative selection, and 10/20/40-man raid split totals.
local _, NS = ...
local RT = {}
NS.RaidTab = RT

local C = NS.C
local T = NS.Theme
local floor, max = math.floor, math.max

local min, ceil = math.min, math.ceil
local FONT_SIZE = {
	GameFontHighlightSmall = 10,
	GameFontDisableSmall = 10,
	GameFontNormalLarge = 16,
	GameFontNormalHuge = 20,
}

-- Raid Guide computes its columns from the current window and content.
local meta = setmetatable({}, { __mode = "k" })

local function Info(w)
	local m = meta[w]
	if not m then m = {}; meta[w] = m end
	return m
end

local function RegisterText(fs, font)
	local m = Info(fs)
	m.font = font or "GameFontHighlightSmall"
	m.scale = 1
	return fs
end

local function NewText(parent, font, align)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	RegisterText(fs, font)
	fs:SetJustifyH(align or "LEFT")
	if fs.SetJustifyV then fs:SetJustifyV("MIDDLE") end
	fs:SetWordWrap(false)
	if fs.SetMaxLines then fs:SetMaxLines(1) end
	return fs
end

local function Plain(s)
	s = tostring(s or "")
	s = s:gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return s
end

local function SetScaleFont(fs, scale)
	local m = Info(fs)
	if not m.font then return end
	if not m.path and fs.GetFont then
		local path, size, flags = fs:GetFont()
		if path and type(size) == "number" and size > 0 then
			m.path, m.size, m.flags = path, size, flags
		end
	end
	if m.scale == scale then return end
	if m.path and fs.SetFont then
		fs:SetFont(m.path, m.size * scale, m.flags or "")
		m.scale = scale
	elseif scale == 1 then
		m.scale = 1
	end
end

local function Measure(fs, text, scale)
	text = tostring(text ~= nil and text or fs:GetText() or "")
	if text == "" then return 0 end
	local m = Info(fs)
	local font = m.font or "GameFontHighlightSmall"
	scale = scale or 1
	local root = RT.frame or fs:GetParent()
	local measures = RT.measures
	if not measures then measures = {}; RT.measures = measures end
	local meas = measures[font]
	if not meas then
		meas = root:CreateFontString(nil, "OVERLAY", font)
		meas:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
		meas:SetAlpha(0)
		meas:SetWordWrap(false)
		RegisterText(meas, font)
		measures[font] = meas
	end
	local cache = RT.measureCache
	if not cache or (RT.measureCount or 0) > 800 then
		cache = {}; RT.measureCache = cache; RT.measureCount = 0
	end
	local key = font .. "\001" .. tostring(scale) .. "\001" .. text
	if cache[key] then return cache[key] end
	SetScaleFont(meas, scale)
	meas:SetText(text)
	local w = tonumber(meas:GetStringWidth()) or 0
	if w <= 0 then w = #Plain(text) * (FONT_SIZE[font] or 10) * 0.55 * scale end
	cache[key] = ceil(w + 1)
	RT.measureCount = (RT.measureCount or 0) + 1
	return cache[key]
end

local function Rect(w, parent, x, y, width, height)
	local m = Info(w)
	width = max(1, width)
	local key = tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(width) .. ":" .. tostring(height)
	if m.rect == key and m.parent == parent then return end
	m.rect, m.parent = key, parent
	w:ClearAllPoints()
	w:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
	w:SetWidth(width)
	if height then w:SetHeight(height) end
end

local function SetH(w, h)
	local m = Info(w)
	if m.height ~= h or w:GetHeight() ~= h then
		w:SetHeight(h)
		m.height = h
	end
end

local function ShowTextTip(owner, text)
	if GameTooltip and text and text ~= "" then
		GameTooltip:SetOwner(owner, "ANCHOR_TOP")
		GameTooltip:SetText(text, 0.95, 0.79, 0.37)
		GameTooltip:Show()
	end
end

local function HideTip()
	if GameTooltip then GameTooltip:Hide() end
end

-- Full text remains available when a summary label has to be shortened.
local function UpdateTipZone(fs, parent, x, y, width, height, truncated, fullText)
	local m = Info(fs)
	local z = m.tip
	if not truncated then
		if z then z:Hide() end
		return
	end
	if not z then
		z = CreateFrame("Frame", nil, parent)
		z:EnableMouse(true)
		z:SetScript("OnEnter", function(self) ShowTextTip(self, self.fullText) end)
		z:SetScript("OnLeave", HideTip)
		m.tip = z
	end
	z.fullText = fullText or fs:GetText() or ""
	Rect(z, parent, x, y, width, height)
	z:Show()
end

local function FitText(fs, parent, x, y, width, height, text, align, minScale)
	width = max(1, width)
	local m = Info(fs)
	if text == nil then text = m.fullText or fs:GetText() or "" end
	m.fullText = text
	if fs:GetText() ~= text then fs:SetText(text) end
	fs:SetJustifyH(align or "LEFT")
	if fs.SetJustifyV then fs:SetJustifyV("MIDDLE") end
	fs:SetWordWrap(false)
	if fs.SetMaxLines then fs:SetMaxLines(1) end
	local natural = Measure(fs, text)
	local scale = 1
	if natural > width and minScale then
		local steps = { 0.95, 0.9, 0.85, 0.8, 0.75, 0.7, 0.65, 0.6 }
		for _, s in ipairs(steps) do
			if s < minScale then break end
			scale = s
			if Measure(fs, text, s) <= width then break end
		end
	end
	SetScaleFont(fs, scale)
	Rect(fs, parent, x, y, width, height)
	return Measure(fs, text, m.scale or 1) > width
end

local function PillNatural(b)
	local m = Info(b)
	if not m.natural then
		RegisterText(b.text, "GameFontHighlightSmall")
		m.labelW = Measure(b.text)
		m.natural = max(52, m.labelW + 20)
	end
	return m.natural
end

local function PillLabelW(b)
	PillNatural(b)
	return Measure(b.text, b.text:GetText() or "")
end

local function PlacePill(b, parent, x, y, width, height)
	PillNatural(b)
	Rect(b, parent, x, y, width, height)
	local m = Info(b)
	local inner = max(1, width - 8)
	local truncated = FitText(b.text, b, 4, 0, inner, height, b.text:GetText() or "", "CENTER", 0.85)
	-- Custom hover handlers on Send Role remain intact; other pills get a full-label tooltip.
	m.truncated = truncated
	if not m.tipInstalled then
		m.tipInstalled = true
		if b.HookScript and not b.rtCustomTooltip then
			b:HookScript("OnEnter", function(self)
				if Info(self).truncated then ShowTextTip(self, Info(self.text).fullText) end
			end)
			b:HookScript("OnLeave", function(self)
				if Info(self).truncated then HideTip() end
			end)
		end
	end
end

local function LayoutFlow(list, parent, width, pad, y, height, gap, rowStep, distribute)
	local avail = max(1, width - pad * 2)
	local lines, line, used = {}, {}, 0
	for _, b in ipairs(list) do
		local w = min(avail, PillNatural(b))
		if #line > 0 and used + gap + w > avail then
			lines[#lines + 1] = line
			line, used = {}, 0
		end
		used = used + (#line > 0 and gap or 0) + w
		line[#line + 1] = b
	end
	if #line > 0 then lines[#lines + 1] = line end

	-- Prefer one row with slightly tighter padding over wrapping, as long as every label
	-- remains at its normal font size.
	if #lines > 1 and #list > 1 and distribute then
		local total = gap * (#list - 1)
		for _, b in ipairs(list) do total = total + PillLabelW(b) + 10 end
		if total <= avail then
			lines = { list }
		end
	end

	for li, ln in ipairs(lines) do
		local x = pad
		local remaining = avail - gap * (#ln - 1)
		local base, preferred = 0, 0
		for _, b in ipairs(ln) do
			base = base + PillLabelW(b) + 10
			preferred = preferred + PillNatural(b)
		end
		for i, b in ipairs(ln) do
			local w = min(avail, PillNatural(b))
			if distribute and #list > 0 then
				if base <= remaining and preferred > remaining then
					w = PillLabelW(b) + 10 + (remaining - base) / #ln
				elseif preferred <= remaining then
					w = PillNatural(b) + (remaining - preferred) / #ln
				else
					w = remaining / #ln
				end
				w = floor(w)
				if i == #ln then w = width - pad - x end
			end
			PlacePill(b, parent, x, y + (li - 1) * rowStep, max(1, w), height)
			x = x + w + gap
		end
	end
	return #lines
end

local function ControlWidth(item)
	if item.button then return PillNatural(item.w) end
	return Measure(item.w)
end

local function PlaceControl(item, parent, x, line)
	local w = min(ControlWidth(item), max(1, (RT.frame:GetWidth() or 852) - x))
	local y = 1 + line * 28
	if item.button then
		PlacePill(item.w, parent, x, y, w, 24)
	else
		w = min(ControlWidth(item), max(1, parent:GetWidth() > 0 and parent:GetWidth() - x or w))
		FitText(item.w, parent, x, y, w, 24, nil, "LEFT")
	end
	return w
end

local function LayoutControls(self, width)
	local ctrl = self.ctrl
	local items = self.ctrlItems
	local total = 2
	for i, it in ipairs(items) do total = total + ControlWidth(it) + (i > 1 and it.gap or 0) end

	-- Use two separate groups when the full bar cannot fit.
	local line, x = 0, 2
	local split = total > width - 2
	for i, it in ipairs(items) do
		local w = ControlWidth(it)
		local gap = (i == 1 or x == 2 and i > 1) and 0 or it.gap
		if split and it.splitBefore and line == 0 then
			line, x, gap = line + 1, 2, 0
		elseif x + gap + w > width - 2 and x > 2 then
			line, x, gap = line + 1, 2, 0
		end
		x = x + gap
		x = x + PlaceControl(it, ctrl, x, line)
	end
	SetH(ctrl, 26 + line * 28)
	return 26 + line * 28
end

local function LayoutRoles(self, width)
	local list = self.roleList or {}
	local box = self.roleBox
	if #list == 0 then
		SetH(box, 56)
		return 56
	end
	local first, second = 8, 8
	for i, b in ipairs(list) do
		if i <= 7 then first = first + PillNatural(b) + (i > 1 and 4 or 0)
		else second = second + PillNatural(b) + (i > 8 and 4 or 0) end
	end
	local lines
	if first <= width - 8 and second <= width - 8 then
		local x1, x2 = 8, 8
		for i, b in ipairs(list) do
			local w = PillNatural(b)
			if i <= 7 then
				PlacePill(b, box, x1, 6, w, 21); x1 = x1 + w + 4
			else
				PlacePill(b, box, x2, 30, w, 21); x2 = x2 + w + 4
			end
		end
		lines = #list > 7 and 2 or 1
	else
		lines = LayoutFlow(list, box, width, 8, 6, 21, 4, 25, false)
	end
	local h = max(56, 6 + lines * 25 + 1)
	if lines <= 2 then h = 56 end
	SetH(box, h)
	return h
end

local function ClampOffset(v, count, visible)
	return max(0, min(v or 0, max(0, count - visible)))
end

local function LayoutTable(self, tableW, tableH)
	local rowW = max(1, tableW - 2)
	local hdr = self.headers
	local data = {}
	for _, row in ipairs(self.rows) do
		if row.lineData then data[#data + 1] = row end
	end

	local actionW, qtyW, unitW, lineW = 50, Measure(hdr.qty) + 2, Measure(hdr.unit) + 2, Measure(hdr.line) + 2
	qtyW = max(qtyW, 34)
	local minMoney = tableW < 600 and 64 or 76
	unitW, lineW = max(unitW, minMoney), max(lineW, minMoney)
	for _, row in ipairs(data) do
		qtyW = max(qtyW, Measure(row.qtyTxt) + 2)
		unitW = max(unitW, Measure(row.unitTxt) + 2)
		lineW = max(lineW, Measure(row.subTxt) + 2)
		actionW = max(actionW, PillLabelW(row.queueBtn) + 14)
	end

	local gap = tableW < 600 and 8 or 12
	local actionRight = 8
	local nameStart = 44
	local available = rowW - nameStart - actionRight - actionW - gap * 4
	local minName = min(180, floor(rowW * 0.28))
	local numeric = qtyW + unitW + lineW
	if numeric > available - minName and available > minName then
		-- Preserve readable money values; reduce only the quantity column if it is unusually wide.
		local excess = numeric - (available - minName)
		local qCut = min(excess, max(0, qtyW - 34))
		qtyW = qtyW - qCut
		excess = excess - qCut
		if excess > 0 then
			-- Give the item name priority only after both price columns have a sensible width.
			local priceTotal = unitW + lineW
			local target = max(120, priceTotal - excess)
			if target < priceTotal then
				unitW = max(50, floor(unitW * target / priceTotal))
				lineW = max(50, floor(lineW * target / priceTotal))
			end
		end
	end

	local actionX = rowW - actionRight - actionW
	local lineX = actionX - gap - lineW
	local unitX = lineX - gap - unitW
	local qtyX = unitX - gap - qtyW
	local nameW = max(1, qtyX - gap - nameStart)

	local headerText = "Consumable (cheapest alt auto-picked)"
	if Measure(hdr.name, headerText) > nameW then headerText = "Consumable (cheapest alt)" end
	if Measure(hdr.name, headerText) > nameW then headerText = "Consumable" end

	local availH = max(1, tableH - 29)
	local count = #data
	local rowH = 38
	if count > 0 and count * rowH > availH then
		rowH = max(32, floor(availH / count))
	end
	local visible = min(count, floor(availH / rowH))
	self.rowOffset = ClampOffset(self.rowOffset, count, visible)
	self.rowVisible = visible
	self.rowCount = count

	if visible < count then
		headerText = string.format("Consumables %d-%d of %d (scroll)", self.rowOffset + 1, self.rowOffset + visible, count)
		if Measure(hdr.name, headerText) > nameW then
			headerText = string.format("%d-%d of %d (scroll)", self.rowOffset + 1, self.rowOffset + visible, count)
		end
	end

	FitText(hdr.name, self.hdr, 10, 0, max(1, qtyX - gap - 10), 26, headerText, "LEFT")
	FitText(hdr.qty, self.hdr, qtyX, 0, qtyW, 26, "Qty", "RIGHT")
	FitText(hdr.unit, self.hdr, unitX, 0, unitW, 26, "Unit Price", "RIGHT")
	FitText(hdr.line, self.hdr, lineX, 0, lineW, 26, "Line Cost", "RIGHT")

	for _, row in ipairs(self.rows) do
		if not row.lineData then row:Hide() end
	end
	for i, row in ipairs(data) do
		local slot = i - self.rowOffset
		local y = 27 + (slot - 1) * rowH
		local m = Info(row)
		local key = y .. ":" .. rowH
		if m.rowKey ~= key then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", self.tbl, "TOPLEFT", 1, -y)
			row:SetPoint("TOPRIGHT", self.tbl, "TOPRIGHT", -1, -y)
			row:SetHeight(rowH)
			m.rowKey = key
		end
		local lineH = floor((rowH - 4) / 2)
		local top = floor((rowH - lineH * 2) / 2)
		local name = row.rtFullName or row.nameTxt:GetText() or ""
		if row.rtBaseName and Measure(row.nameTxt, name) > nameW then
			-- Drop the secondary alternative/optional tag before truncating the item itself.
			name = row.rtBaseName
		end
		FitText(row.nameTxt, row, nameStart, top, nameW, lineH, name, "LEFT")
		FitText(row.effTxt, row, nameStart, top + lineH, nameW, lineH, row.rtEffect or row.effTxt:GetText() or "", "LEFT")
		FitText(row.qtyTxt, row, qtyX, 0, qtyW, rowH, nil, "RIGHT", 0.85)
		FitText(row.unitTxt, row, unitX, 0, unitW, rowH, nil, "RIGHT", 0.7)
		FitText(row.subTxt, row, lineX, 0, lineW, rowH, nil, "RIGHT", 0.7)
		PlacePill(row.queueBtn, row, actionX, floor((rowH - 20) / 2), actionW, 20)
		row.rtVisible = slot >= 1 and slot <= visible
		row:SetShown(row.rtVisible)
	end
end

local function LayoutBreakdown(self, sideW, top, sideH)
	local entries = self.breakdown or {}
	local rows = self.breakdownRows
	local inner = sideW - 28
	local availH = max(1, sideH - top - 42)
	local n = #entries

	local roleW, subW, perW = 0, 0, 0
	-- Ensure the breakdown pool exists before measuring.
	for i = 1, n do
		if not rows[i] then
			local r = CreateFrame("Frame", nil, self.side)
			r:EnableMouse(true)
			r.role = NewText(r, "GameFontHighlightSmall", "LEFT")
			r.sub = NewText(r, "GameFontHighlightSmall", "RIGHT")
			r.per = NewText(r, "GameFontHighlightSmall", "RIGHT")
			r.role:SetTextColor(unpack(C.textDim))
			r:SetScript("OnEnter", function(self)
				if self.tipText then
					for _, fs in ipairs({ self.role, self.sub, self.per }) do
						if Measure(fs, fs:GetText() or "", Info(fs).scale or 1) > (fs:GetWidth() or 0) + 1 then
							ShowTextTip(self, self.tipText)
							return
						end
					end
				end
			end)
			r:SetScript("OnLeave", HideTip)
			if r.EnableMouseWheel and RT.sideWheel then
				r:EnableMouseWheel(true)
				r:SetScript("OnMouseWheel", RT.sideWheel)
			end
			rows[i] = r
		end
	end
	for i, e in ipairs(entries) do
		local r = rows[i]
		e.rw = Measure(r.role, e.role)
		e.sw = Measure(r.sub, e.sub)
		e.pw = Measure(r.per, e.per)
		roleW, subW, perW = max(roleW, e.rw), max(subW, e.sw), max(perW, e.pw)
	end

	local aligned = roleW + subW + perW + 16 <= inner
	local allSingle = true
	for _, e in ipairs(entries) do
		if e.rw + e.sw + e.pw + 12 > inner then allSingle = false end
	end

	-- Decide on a consistent two-line arrangement only for entries that need it.
	local heights, totalH = {}, 0
	local singleH = 16
	for i, e in ipairs(entries) do
		e.two = not allSingle and (e.rw + e.sw + e.pw + 12 > inner)
		heights[i] = e.two and 28 or singleH
		totalH = totalH + heights[i]
	end

	if totalH > availH and n > 0 then
		-- Tighten line spacing slightly before enabling scrolling.
		totalH = 0
		for i, e in ipairs(entries) do
			heights[i] = e.two and 26 or 14
			totalH = totalH + heights[i]
		end
	elseif n > 0 then
		-- Spread rows modestly for readability when there is room.
		local extra = min(4, floor((availH - totalH) / n))
		extra = min(extra, sideH >= 450 and 4 or 1)
		totalH = 0
		for i in ipairs(entries) do
			heights[i] = heights[i] + max(0, extra)
			totalH = totalH + heights[i]
		end
	end

	local scrolling = totalH > availH
	local hint = self.breakdownHint
	if scrolling then
		availH = max(1, availH - 14)
	end

	-- Determine how many entries fit from each possible offset.
	local maxOffset = 0
	if scrolling then
		local sum = 0
		maxOffset = n
		for i = n, 1, -1 do
			sum = sum + heights[i]
			if sum > availH then break end
			maxOffset = i - 1
		end
		maxOffset = max(0, min(n - 1, maxOffset))
	end
	self.breakdownOffset = max(0, min(self.breakdownOffset or 0, maxOffset))
	self.breakdownMaxOffset = maxOffset

	local y, shown = 0, 0
	for i, r in ipairs(rows) do
		local e = entries[i]
		local show = false
		if e and i > self.breakdownOffset and y + heights[i] <= availH then
			-- Stop at the first entry that does not fit; do not leave gaps.
			if i == self.breakdownOffset + shown + 1 then show = true end
		end
		if show then
			local h = heights[i]
			Rect(r, self.side, 14, top + y, inner, h)
			r.tipText = e.full
			if not e.two then
				if aligned then
					local px = inner - perW
					local sx = px - 8 - subW
					FitText(r.role, r, 0, 0, max(1, sx - 8), h, e.role, "LEFT")
					FitText(r.sub, r, sx, 0, subW, h, e.sub, "RIGHT")
					FitText(r.per, r, px, 0, perW, h, e.per, "RIGHT")
				else
					local px = inner - e.pw
					local sx = px - 6 - e.sw
					FitText(r.role, r, 0, 0, max(1, sx - 6), h, e.role, "LEFT")
					FitText(r.sub, r, sx, 0, e.sw, h, e.sub, "RIGHT")
					FitText(r.per, r, px, 0, e.pw, h, e.per, "RIGHT")
				end
			else
				local h1 = floor(h / 2)
				local sw = min(e.sw, floor(inner * 0.6))
				FitText(r.role, r, 0, 0, max(1, inner - sw - 6), h1, e.role, "LEFT", 0.85)
				FitText(r.sub, r, inner - sw, 0, sw, h1, e.sub, "RIGHT", 0.7)
				FitText(r.per, r, 0, h1, inner, h - h1, e.per, "RIGHT", 0.7)
			end
			r:Show()
			y = y + h
			shown = shown + 1
		else
			r:Hide()
		end
	end
	if scrolling then
		local text = string.format("%d-%d of %d roles (scroll)", n > 0 and self.breakdownOffset + 1 or 0, self.breakdownOffset + shown, n)
		FitText(hint, self.side, 14, sideH - 42 - 14, inner, 14, text, "RIGHT")
		hint:Show()
	else
		hint:Hide()
	end
end

local function LayoutSide(self, sideW, sideH)
	local side = self.side
	local inner = sideW - 28
	local groups = self.groupListBtns or {}

	local compact = sideH < 410
	local p
	if compact then
		p = { k1 = 8, title = 22, total = 42, sub = 67, div = 83, k2 = 90, groups = 106 }
	else
		p = { k1 = 12, title = 28, total = 52, sub = 82, div = 104, k2 = 114, groups = 132 }
	end

	FitText(self.sideK1, side, 14, p.k1, inner, 13, nil, "LEFT")
	local function Summary(fs, y, h, minScale, fallback)
		local full = Info(fs).source
		if full == nil then full = fs:GetText() or "" end
		local shown = full
		if fallback and Measure(fs, full) > inner and Measure(fs, full, minScale or 1) > inner then
			shown = fallback
		end
		local truncated = FitText(fs, side, 14, y, inner, h, shown, "LEFT", minScale)
		Info(fs).displayed = shown
		UpdateTipZone(fs, side, 14, y, inner, h, truncated or shown ~= full, full)
	end

	Summary(self.roleTitle, p.title, 20, 0.8)
	Summary(self.totalVal, p.total, compact and 24 or 27, 0.6, self.totalCompact)
	Summary(self.totalSub, p.sub, 15, 0.85)
	local dm = Info(self.sideDiv)
	if dm.y ~= p.div then
		self.sideDiv:ClearAllPoints()
		self.sideDiv:SetPoint("TOPLEFT", side, "TOPLEFT", 12, -p.div)
		self.sideDiv:SetPoint("TOPRIGHT", side, "TOPRIGHT", -12, -p.div)
		dm.y = p.div
	end
	FitText(self.sideK2, side, 14, p.k2, inner, 13, nil, "LEFT")

	local gl = LayoutFlow(groups, side, sideW, 12, p.groups, 21, 4, 25, true)
	local gy = p.groups
	local after = gl > 0 and (gy + gl * 25 - 4 + 8) or gy
	Summary(self.groupTotal, after, 21, 0.65, self.groupCompact)
	LayoutBreakdown(self, sideW, after + 26, sideH)

	-- Send Role keeps its existing full-width anchors and explanatory tooltip.
	local send = self.sendRoleBtn
	PillNatural(send)
	local m = Info(send.text)
	m.fullText = m.fullText or send.text:GetText() or ""
	FitText(send.text, send, 6, 0, sideW - 24 - 12, 24, m.fullText, "CENTER", 0.85)
end

local function ContentSize(f)
	local w, h = f:GetWidth() or 0, f:GetHeight() or 0
	local p = f:GetParent()
	if (w <= 0 or h <= 0) and p then
		if w <= 0 then w = p:GetWidth() or 0 end
		if h <= 0 then h = p:GetHeight() or 0 end
	end
	if w <= 0 then w = 1052 end
	if h <= 0 then h = 602 end
	return floor(w + 0.5), floor(h + 0.5)
end

function RT:Layout(force)
	local f = self.frame
	if not f or not self.layoutReady or self.layoutBusy then return end
	local W, H = ContentSize(f)

	-- Rebuild only when size, content, or scroll position changed.
	local sig = { W, H, self.rowOffset or 0, self.breakdownOffset or 0,
		self.breakdownRevision or 0, #(self.roleList or {}), #(self.groupListBtns or {}) }
	local function Add(v) sig[#sig + 1] = tostring(v or "") end
	for _, fs in ipairs({ self.roleTitle, self.totalVal, self.totalSub, self.groupTotal, self.groupList }) do
		Add(Info(fs).source or fs:GetText())
	end
	for _, row in ipairs(self.rows) do
		if row.lineData then
			Add("1")
			Add(row.rtFullName or row.nameTxt:GetText())
			Add(row.rtEffect or row.effTxt:GetText())
			Add(row.qtyTxt:GetText())
			Add(row.unitTxt:GetText())
			Add(row.subTxt:GetText())
			Add(row.queueBtn.text:GetText())
			Add(row.queueBtn:IsShown() and "q" or "-")
		else
			Add("0")
		end
	end
	local key = table.concat(sig, "\030")
	if not force and key == self.layoutKey then return end

	self.layoutBusy = true
	local ok, err = pcall(function()
		local roleH = LayoutRoles(self, W)
		local ctrlH = LayoutControls(self, W)

		local presetW = 24
		local groups = self.groupListBtns or {}
		for i, b in ipairs(groups) do
			presetW = presetW + PillNatural(b) + (i > 1 and 4 or 0)
		end
		local wide = max(344, min(presetW, 460))
		local sideW
		if W >= 1052 then
			sideW = wide + min(48, floor((W - 1052) * 0.08))
		else
			local t = max(0, (W - 852) / 200)
			sideW = 326 + (wide - 326) * t
		end
		sideW = floor(min(sideW, max(240, W * 0.44)) + 0.5)
		if self.side:GetWidth() ~= sideW then self.side:SetWidth(sideW) end

		local bodyH = max(1, H - roleH - ctrlH - 16)
		local tableW = max(1, W - sideW - 10)
		LayoutTable(self, tableW, bodyH)
		LayoutSide(self, sideW, bodyH)
	end)
	self.layoutBusy = false
	if not ok then
		self.layoutKey = nil
		error(err, 0)
	end
	self.layoutKey = key
end

function RT:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	self.frame = f
	self.measures = nil
	self.layoutKey = nil
	self.layoutReady = false

	-- 1) Role selector strip (2 rows of pills covering all 13 roles)
	local roleBox = T.CreateFrame("Frame", nil, f)
	roleBox:SetPoint("TOPLEFT", 0, 0)
	roleBox:SetPoint("TOPRIGHT", 0, 0)
	roleBox:SetHeight(56)
	T.SkinPanel(roleBox, false)
	self.roleBox = roleBox

	self.roleBtns = {}
	self:EnsureRoleButtons()

	-- 2) Night Mode + Optional Consumables bar
	local ctrl = CreateFrame("Frame", nil, f)
	ctrl:SetPoint("TOPLEFT", roleBox, "BOTTOMLEFT", 0, -8)
	ctrl:SetPoint("TOPRIGHT", roleBox, "BOTTOMRIGHT", 0, -8)
	ctrl:SetHeight(26)

	local nightLbl = ctrl:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	nightLbl:SetPoint("LEFT", 2, 0)
	RegisterText(nightLbl, "GameFontHighlightSmall")
	nightLbl:SetText("NIGHT MODE:")
	self.ctrl = ctrl
	nightLbl:SetTextColor(unpack(C.bronze))

	self.btnRelaxed = T.CreatePill(ctrl, "Relaxed (8 bosses, 0 wipes)", 24, function()
		NS.db.raidNight = "relaxed"
		RT:Refresh()
	end)
	self.btnRelaxed:SetPoint("LEFT", nightLbl, "RIGHT", 8, 0)

	self.btnProgress = T.CreatePill(ctrl, "Progress (8 bosses, 10 wipes)", 24, function()
		NS.db.raidNight = "progress"
		RT:Refresh()
	end)
	self.btnProgress:SetPoint("LEFT", self.btnRelaxed, "RIGHT", 6, 0)

	local optLbl = ctrl:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	optLbl:SetPoint("LEFT", self.btnProgress, "RIGHT", 18, 0)
	RegisterText(optLbl, "GameFontHighlightSmall")
	optLbl:SetText("OPTIONAL:")
	optLbl:SetTextColor(unpack(C.bronze))

	self.btnFlask = T.CreatePill(ctrl, "+ Flask", 24, function()
		NS.db.raidOpt.flask = not NS.db.raidOpt.flask
		RT:Refresh()
	end)
	self.btnFlask:SetPoint("LEFT", optLbl, "RIGHT", 8, 0)

	self.btnRune = T.CreatePill(ctrl, "+ Dark Rune", 24, function()
		NS.db.raidOpt.rune = not NS.db.raidOpt.rune
		RT:Refresh()
	end)
	self.btnRune:SetPoint("LEFT", self.btnFlask, "RIGHT", 5, 0)

	self.btnHpot = T.CreatePill(ctrl, "+ Healing Pot", 24, function()
		NS.db.raidOpt.hpot = not NS.db.raidOpt.hpot
		RT:Refresh()
	end)
	self.btnHpot:SetPoint("LEFT", self.btnRune, "RIGHT", 5, 0)

	self.ctrlItems = {
		{ w = nightLbl, gap = 0 },
		{ w = self.btnRelaxed, gap = 8, button = true },
		{ w = self.btnProgress, gap = 6, button = true },
		{ w = optLbl, gap = 18, splitBefore = true },
		{ w = self.btnFlask, gap = 8, button = true },
		{ w = self.btnRune, gap = 5, button = true },
		{ w = self.btnHpot, gap = 5, button = true },
	}

	-- 3) Right-side Summary & Raid Group Split Card (300px wide)
	local side = T.CreateFrame("Frame", nil, f)
	side:SetPoint("TOPRIGHT", ctrl, "BOTTOMRIGHT", 0, -8)
	side:SetPoint("BOTTOMRIGHT", 0, 0)
	side:SetWidth(306)
	T.SkinPanel(side, true)
	self.side = side

	local k1 = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	k1:SetPoint("TOPLEFT", 14, -12)
	self.sideK1 = RegisterText(k1, "GameFontHighlightSmall")
	k1:SetText("PER RAID NIGHT (2 HOURS)")
	k1:SetTextColor(unpack(C.bronze))

	self.roleTitle = side:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.roleTitle:SetPoint("TOPLEFT", 14, -28)
	RegisterText(self.roleTitle, "GameFontNormalLarge")
	self.roleTitle:SetTextColor(unpack(C.text))

	self.totalVal = side:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	self.totalVal:SetPoint("TOPLEFT", 14, -52)
	RegisterText(self.totalVal, "GameFontNormalHuge")

	self.totalSub = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.totalSub:SetPoint("TOPLEFT", 14, -82)
	RegisterText(self.totalSub, "GameFontHighlightSmall")
	self.totalSub:SetTextColor(unpack(C.textMuted))

	local div1 = side:CreateTexture(nil, "BORDER")
	div1:SetHeight(1)
	div1:SetPoint("TOPLEFT", 12, -104)
	div1:SetPoint("TOPRIGHT", -12, -104)
	div1:SetColorTexture(unpack(C.lineMed))
	self.sideDiv = div1

	local k2 = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	k2:SetPoint("TOPLEFT", 14, -114)
	self.sideK2 = RegisterText(k2, "GameFontHighlightSmall")
	k2:SetText("RAID GROUP SPLIT PRESETS")
	k2:SetTextColor(unpack(C.bronze))

	self.groupBtns = {}
	self:EnsureGroupButtons()

	self.groupTotal = side:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.groupTotal:SetPoint("TOPLEFT", 14, -162)

	self.groupList = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.groupList:SetPoint("TOPLEFT", 14, -188)
	self.groupList:SetPoint("BOTTOMRIGHT", -14, 44)
	local sendRole = T.CreatePill(side, "Send Role to AH / Queue", 24, function()
		local res = RT.lastResult
		if res and NS.CraftQueue then NS.CraftQueue:SendRaidLines(res.lines, res.role and res.role.label) end
	end)
	sendRole:SetPoint("BOTTOMLEFT", 12, 10)
	sendRole:SetPoint("BOTTOMRIGHT", -12, 10)
	sendRole:SetActive(true)
	sendRole:SetScript("OnEnter", function(self)
		if GameTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Send Role to AH / Queue", 0.95, 0.79, 0.37)
			GameTooltip:AddLine("Craftable consumables go to the Craft Queue (mats flow into the AH Shopping List); the rest go straight to the AH Shopping List.", 0.8, 0.75, 0.65, true)
			GameTooltip:Show()
		end
	end)
	sendRole:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	self.sendRoleBtn = sendRole
	sendRole.rtCustomTooltip = true
	RegisterText(self.groupTotal, "GameFontNormalLarge")
	self.breakdownRows = {}
	self.breakdown = {}
	self.breakdownHint = NewText(side, "GameFontHighlightSmall", "RIGHT")
	self.breakdownHint:SetTextColor(unpack(C.textMuted))
	self.breakdownHint:Hide()
	-- Keep the combined text for compatibility; aligned entries below render the breakdown.
	self.groupList:Hide()
	self.groupList:SetJustifyH("LEFT")
	self.groupList:SetJustifyV("TOP")
	self.groupList:SetSpacing(3)

	-- 4) Left-side Excel-style Consumable Basket Table
	local tbl = T.CreateFrame("Frame", nil, f)
	tbl:SetPoint("TOPLEFT", ctrl, "BOTTOMLEFT", 0, -8)
	tbl:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -10, 0)
	T.SkinInset(tbl)
	self.tbl = tbl

	local hdr = CreateFrame("Frame", nil, tbl)
	hdr:SetPoint("TOPLEFT", 1, -1)
	hdr:SetPoint("TOPRIGHT", -1, -1)
	hdr:SetHeight(26)
	self.hdr = hdr
	local hbg = hdr:CreateTexture(nil, "BACKGROUND")
	hbg:SetAllPoints()
	hbg:SetColorTexture(unpack(C.headerBg))
	local hline = hdr:CreateTexture(nil, "BORDER")
	hline:SetHeight(1)
	hline:SetPoint("BOTTOMLEFT", 0, 0)
	hline:SetPoint("BOTTOMRIGHT", 0, 0)
	hline:SetColorTexture(unpack(C.lineMed))

	local function HdrText(text, point, relX, align)
		local fs = hdr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint(point, relX, 0)
		fs:SetJustifyH(align or "LEFT")
		fs:SetText(text)
		fs:SetTextColor(unpack(C.bronze))
		return RegisterText(fs, "GameFontHighlightSmall")
	end
	self.headers = {
		name = HdrText("Consumable (cheapest alt auto-picked)", "LEFT", 10, "LEFT"),
		qty = HdrText("Qty", "RIGHT", -284, "RIGHT"),
		unit = HdrText("Unit Price", "RIGHT", -158, "RIGHT"),
		line = HdrText("Line Cost", "RIGHT", -70, "RIGHT"),
	}

	local function TableWheel(_, delta)
		local old = RT.rowOffset or 0
		local nxt = ClampOffset(old - (delta or 0), RT.rowCount or 0, RT.rowVisible or 0)
		if nxt ~= old then
			RT.rowOffset = nxt
			RT:Layout()
		end
	end
	if tbl.EnableMouseWheel then
		tbl:EnableMouseWheel(true)
		tbl:SetScript("OnMouseWheel", TableWheel)
	end

	self.rows = {}
	for i = 1, 14 do
		local row = CreateFrame("Button", nil, tbl)
		row:SetHeight(38)
		row:SetPoint("TOPLEFT", 1, -(27 + (i - 1) * 38))
		row:SetPoint("TOPRIGHT", -1, -(27 + (i - 1) * 38))

		local bg = row:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		row.bg = bg

		local div = row:CreateTexture(nil, "BORDER")
		div:SetHeight(1)
		div:SetPoint("BOTTOMLEFT", 0, 0)
		div:SetPoint("BOTTOMRIGHT", 0, 0)
		div:SetColorTexture(unpack(C.gridLine))

		row.icon = T.CreateItemIcon(row, 26)
		row.icon:SetPoint("LEFT", 10, 0)

		row.nameTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.nameTxt:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -2)
		row.nameTxt:SetPoint("RIGHT", -235, 0)
		row.nameTxt:SetJustifyH("LEFT")
		row.nameTxt:SetWordWrap(false)

		row.effTxt = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.effTxt:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, 2)
		row.effTxt:SetPoint("RIGHT", -235, 0)
		row.effTxt:SetJustifyH("LEFT")
		row.effTxt:SetWordWrap(false)

		row.qtyTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.qtyTxt:SetPoint("RIGHT", -196, 0)
		row.qtyTxt:SetJustifyH("RIGHT")

		row.unitTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.unitTxt:SetPoint("RIGHT", -104, 0)
		row.unitTxt:SetJustifyH("RIGHT")

		row.subTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.subTxt:SetPoint("RIGHT", -66, 0)

		-- v1.1.0: Queue (craftable) / + AH (buy) for this row's raid-night quantity
		local qb = T.CreatePill(row, "Queue", 20, function(self)
			local ld = row.lineData
			if not ld or not ld.chosen or not NS.CraftQueue then return end
			local how = NS.CraftQueue:AddConsumable(ld.chosen.id, max(1, ld.qty or 1))
			if NS.Print then
				NS.Print(string.format("Added %dx %s to %s.", max(1, ld.qty or 1), ld.chosen.name,
					how == "queue" and "the Craft Queue" or "the AH Shopping List"))
			end
			RT:Refresh()
		end)
		qb:SetWidth(50)
		qb:SetPoint("RIGHT", -8, 0)
		qb:SetFrameLevel(row:GetFrameLevel() + 3)
		row.queueBtn = qb
		row.subTxt:SetJustifyH("RIGHT")
		RegisterText(row.nameTxt, "GameFontHighlightSmall")
		RegisterText(row.effTxt, "GameFontDisableSmall")
		RegisterText(row.qtyTxt, "GameFontHighlightSmall")
		RegisterText(row.unitTxt, "GameFontHighlightSmall")
		RegisterText(row.subTxt, "GameFontHighlightSmall")

		row:SetScript("OnEnter", function(self)
			self.bg:SetColorTexture(unpack(C.rowHover))
			if self.lineData then
				local ld = self.lineData
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetText(NS.QualityName(ld.chosen.name, ld.chosen.q))
				if ld.chosen.effect and ld.chosen.effect ~= "" then
					GameTooltip:AddLine(ld.chosen.effect, 0.80, 0.75, 0.65, true)
				end
				if #ld.alts > 1 then
					GameTooltip:AddLine(" ")
					GameTooltip:AddLine("|cfff3c95fAlternatives (cheapest picked):|r")
					for _, a in ipairs(ld.alts) do
						local mark = (a.id == ld.chosen.id) and "* " or "  "
						GameTooltip:AddDoubleLine(mark .. a.name, NS.FormatMoney(a.price), 0.9, 0.85, 0.75, 1, 1, 1)
					end
				end
				GameTooltip:Show()
			end
		end)
		-- v1.0.3: Shift-click links the row's item to chat / AH / TSM
		row:SetScript("OnClick", function(self, button)
			local ld = self.lineData
			if ld and ld.chosen then NS.HandleShiftClick(ld.chosen.id, ld.chosen.name, button) end
		end)
		row:SetScript("OnLeave", function(self)
			GameTooltip:Hide()
			if self.rowIdx and self.rowIdx % 2 == 0 then
				self.bg:SetColorTexture(unpack(C.rowAlt))
			else
				self.bg:SetColorTexture(0, 0, 0, 0)
			end
		end)
		for _, target in ipairs({ row, qb }) do
			if target.EnableMouseWheel then
				target:EnableMouseWheel(true)
				target:SetScript("OnMouseWheel", TableWheel)
			end
		end
		row:Hide()
		self.rows[i] = row
	end

	local function SideWheel(_, delta)
		local old = RT.breakdownOffset or 0
		local nxt = max(0, min(RT.breakdownMaxOffset or 0, old - (delta or 0)))
		if nxt ~= old then
			RT.breakdownOffset = nxt
			RT:Layout()
		end
	end
	if side.EnableMouseWheel then
		side:EnableMouseWheel(true)
		side:SetScript("OnMouseWheel", SideWheel)
	end
	self.sideWheel = SideWheel

	self.layoutReady = true
	f:SetScript("OnSizeChanged", function()
		if f:IsShown() then RT:Layout() end
	end)
	f:SetScript("OnShow", function()
		RT:Layout()
	end)
	self:Layout(true)
	return f
end

function RT:EnsureRoleButtons()
	if not self.roleBox then return end
	self.roleBtns = self.roleBtns or {}
	if next(self.roleBtns) ~= nil then return end
	local roles = (NS.Engine.raidCost and NS.Engine.raidCost.roles) or {}
	if #roles == 0 then return end
	local rx, ry = 8, -6
	self.roleList = {}
	for i, role in ipairs(roles) do
		local b = T.CreatePill(self.roleBox, role.label, 21, function()
			NS.db.raidRole = role.id
			RT:Refresh()
		end)
		if i == 8 then
			rx = 8
			ry = -30
		end
		b:SetPoint("TOPLEFT", rx, ry)
		rx = rx + b:GetWidth() + 4
		self.roleBtns[role.id] = b
		self.roleList[#self.roleList + 1] = b
	end
	self.layoutKey = nil
end

function RT:EnsureGroupButtons()
	if not self.side then return end
	self.groupBtns = self.groupBtns or {}
	if next(self.groupBtns) ~= nil then return end
	local raids = (NS.Engine.raidCost and NS.Engine.raidCost.group and NS.Engine.raidCost.group.raids) or {}
	if #raids == 0 then return end
	local gx = 12
	self.groupListBtns = {}
	for _, rd in ipairs(raids) do
		local b = T.CreatePill(self.side, rd.label .. " (" .. rd.size .. ")", 21, function()
			NS.db.raidGroup = rd.id
			RT:Refresh()
		end)
		b:SetPoint("TOPLEFT", gx, -132)
		gx = gx + b:GetWidth() + 4
		self.groupBtns[rd.id] = b
		self.groupListBtns[#self.groupListBtns + 1] = b
	end
	self.layoutKey = nil
end

local function SetSummary(fs, text)
	local m = Info(fs)
	if m.source == text then
		local displayed = m.displayed
		if displayed == nil then displayed = text end
		if fs:GetText() ~= displayed then fs:SetText(displayed) end
		return
	end
	m.source = text
	m.fullText = text
	m.displayed = nil
	if fs:GetText() ~= text then fs:SetText(text) end
end

local function ClearRaidDisplay(self, msg)
	self.lastResult = nil
	for _, row in ipairs(self.rows or {}) do if row then row.lineData = nil; row:Hide() end end
	if self.roleTitle then SetSummary(self.roleTitle, "") end
	if self.totalVal then SetSummary(self.totalVal, "--") end
	if self.totalSub then SetSummary(self.totalSub, msg or "No price data for the selected auction house yet.") end
	if self.groupTotal then SetSummary(self.groupTotal, "") end
	if self.groupList then self.groupList:SetText("") end
	self.totalCompact, self.groupCompact = nil, nil
	if not self.breakdown or #self.breakdown > 0 then
		self.breakdown = {}
		self.breakdownRevision = (self.breakdownRevision or 0) + 1
	end
end

local function RefreshData(self)
	if not self.frame then return end
	if not NS.Engine.ready then
		-- No snapshot for the selected house: clear raid lines, role title, totals, and group split
		ClearRaidDisplay(self, "No price data for the selected auction house yet.")
		return
	end
	self:EnsureRoleButtons()
	self:EnsureGroupButtons()
	local roleId = NS.db.raidRole or "caster"
	local nightMode = NS.db.raidNight or "relaxed"
	local selection = tostring(roleId) .. ":" .. tostring(nightMode)
	if self.selection ~= selection then
		self.selection = selection
		self.rowOffset = 0
	end
	if self.breakdownGroup ~= NS.db.raidGroup then
		self.breakdownGroup = NS.db.raidGroup
		self.breakdownOffset = 0
	end
	local opt = NS.db.raidOpt or {}

	for id, b in pairs(self.roleBtns) do b:SetActive(id == roleId) end
	self.btnRelaxed:SetActive(nightMode == "relaxed")
	self.btnProgress:SetActive(nightMode == "progress")
	self.btnFlask:SetActive(opt.flask)
	self.btnRune:SetActive(opt.rune)
	self.btnHpot:SetActive(opt.hpot)

	local res = NS.Engine:ComputeRaidRole(roleId, nightMode, opt)
	if not res then
		ClearRaidDisplay(self, "No raid cost data for the selected auction house yet.")
		return
	end
	self.lastResult = res

	SetSummary(self.roleTitle, res.role.label .. "  |cff978a73(" .. (nightMode == "progress" and "Progress" or "Relaxed") .. ")|r")
	SetSummary(self.totalVal, NS.FormatMoney(res.total))
	self.totalCompact = NS.FormatMoney(res.total, true)
	-- Label with the active house: the snapshot's own house, else the selected house
	local house = NS.Engine.meta and tonumber(NS.Engine.meta.house) or nil
	if not house and NS.GetSelectedHouse then
		local okSel, sel = pcall(NS.GetSelectedHouse)
		if okSel and type(sel) == "table" then house = tonumber(sel.house) end
	end
	if house and house > 0 then
		SetSummary(self.totalSub, string.format("%d of %d active lines priced live (House %d)", res.listedCount, res.neededCount, house))
	else
		SetSummary(self.totalSub, string.format("%d of %d active lines priced live", res.listedCount, res.neededCount))
	end

	for i, row in ipairs(self.rows) do
		local ld = res.lines[i]
		if ld and ld.chosen then
			row.lineData = ld
			row.rowIdx = i
			row.bg:SetColorTexture(i % 2 == 0 and C.rowAlt[1] or 0, i % 2 == 0 and C.rowAlt[2] or 0, i % 2 == 0 and C.rowAlt[3] or 0, i % 2 == 0 and C.rowAlt[4] or 0)
			row.icon:SetItem(ld.chosen.icon, ld.chosen.q)
			local tag = ""
			if ld.isOptional then
				tag = ld.enabled and " |cff4fd18b[opt ON]|r" or " |cff6e6354[opt OFF]|r"
			elseif #ld.alts > 1 then
				tag = " |cff978a73(cheapest of " .. #ld.alts .. ")|r"
			end
			row.rtBaseName = NS.QualityName(ld.chosen.name, ld.chosen.q)
			row.rtFullName = row.rtBaseName .. tag
			row.rtEffect = ld.chosen.effect or ""
			for _, fs in ipairs({ row.qtyTxt, row.unitTxt, row.subTxt }) do Info(fs).fullText = nil end
			row.qtyTxt:SetText(ld.enabled and ("x" .. tostring(ld.qty)) or ("|cff6e6354(x" .. tostring(ld.qty) .. ")|r"))
			row.unitTxt:SetText(NS.FormatMoney(ld.unit, true))
			row.subTxt:SetText(ld.enabled and NS.FormatMoney(ld.subtotal, true) or "|cff6e6354--|r")
			if row.queueBtn and NS.CraftQueue then
				local craftable = NS.CraftQueue:FindCraftForItem(ld.chosen.id) ~= nil
				local action = craftable and "Queue" or "+ AH"
				if row.queueBtn.text:GetText() ~= action then row.queueBtn.text:SetText(action) end
				row.queueBtn:SetShown((ld.qty or 0) > 0)
			end
			row:SetAlpha(ld.enabled and 1.0 or 0.45)
			if row.rtVisible == nil then row:Show() else row:SetShown(row.rtVisible) end
		else
			row.lineData = nil
			row:Hide()
		end
	end

	-- Group split calculator
	local raids = (NS.Engine.raidCost and NS.Engine.raidCost.group and NS.Engine.raidCost.group.raids) or {}
	local activeRaid = raids[1]
	for _, rd in ipairs(raids) do
		if self.groupBtns[rd.id] then
			self.groupBtns[rd.id]:SetActive(rd.id == NS.db.raidGroup)
		end
		if rd.id == NS.db.raidGroup then activeRaid = rd end
	end

	if activeRaid then
		local grandTotal = 0
		local lines = {}
		local entries = {}
		local roleMap = {}
		for _, r in ipairs(NS.Engine.raidCost.roles or {}) do roleMap[r.id] = r.group_label or r.label end
		for rid, count in pairs(activeRaid.split or {}) do
			if count and count > 0 then
				local rr = NS.Engine:ComputeRaidRole(rid, nightMode, opt)
				local per = rr and rr.total or 0
				local sub = per * count
				grandTotal = grandTotal + sub
				local line = string.format(
					"|cffcdbfa7%dx %s:|r  %s  |cff978a73(%s ea)|r",
					count, roleMap[rid] or rid, NS.FormatMoney(sub, true), NS.FormatMoney(per, true)
				)
				lines[#lines + 1] = line
				entries[#entries + 1] = {
					key = line,
					role = string.format("|cffcdbfa7%dx %s|r", count, roleMap[rid] or rid),
					sub = NS.FormatMoney(sub, true),
					per = "|cff978a73(" .. NS.FormatMoney(per, true) .. " ea)|r",
					full = line,
				}
			end
		end
		table.sort(lines)
		table.sort(entries, function(a, b) return a.key < b.key end)
		SetSummary(self.groupTotal, "|cfff3c95fRaid Total:|r " .. NS.FormatMoney(grandTotal))
		self.groupCompact = "|cfff3c95fRaid Total:|r " .. NS.FormatMoney(grandTotal, true)
		self.groupList:SetText(table.concat(lines, "\n"))
		local old = self.breakdown or {}
		local changed = #old ~= #entries
		if not changed then
			for i = 1, #entries do
				if old[i].full ~= entries[i].full then changed = true; break end
			end
		end
		if changed then
			self.breakdown = entries
			self.breakdownRevision = (self.breakdownRevision or 0) + 1
		end
	else
		if self.groupTotal then SetSummary(self.groupTotal, "") end
		if self.groupList then self.groupList:SetText("") end
		self.groupCompact = nil
		if self.breakdown and #self.breakdown > 0 then
			self.breakdown = {}
			self.breakdownRevision = (self.breakdownRevision or 0) + 1
		end
	end
end

function RT:Refresh()
	if not self.frame then return end
	RefreshData(self)
	self:Layout()
end
