-- SettingsTab: v1.1.0 Settings tab. Item tooltip lines (drag to reorder) + live tooltip preview
-- + Dashboard / QoL toggles.
-- Two gold-beveled cards side by side: Item Tooltips (~60%, options + live preview) and
-- Dashboard & QoL (~40%). Fits at the minimum window size with no overlap.
local _, NS = ...
local ST = {}
NS.SettingsTab = ST

local C = NS.C
local T = NS.Theme
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local LEFT_FRAC = 0.60      -- Item Tooltips card share of the tab width
local LEFT_COL_W = 268      -- options column inside the Item Tooltips card
local ROW_H = 24            -- draggable tooltip-line row height
-- y of the credits divider: below cbPct (top at -136 - ROW_H*8 - 8, height 24) plus a 10px gap
local CREDITS_DIV_Y = -136 - ROW_H * 8 - 8 - 24 - 10
local DRAG_THRESHOLD = 4    -- px of vertical movement before a press becomes a drag
local MUTED = "|cff8f8472"

local function Get(key) return NS.GetSetting and NS.GetSetting(key) end

local function Money(copper)
	if NS.FormatMoney then return NS.FormatMoney(copper) end
	return tostring(copper)
end

local function MakeCard(parent, title)
	local card = T.CreateFrame("Frame", nil, parent)
	T.SkinPanel(card, true)
	local h = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	h:SetPoint("TOPLEFT", 16, -14)
	h:SetText("|cfff3c95f" .. title .. "|r")
	card.title = h
	local div = card:CreateTexture(nil, "ARTWORK")
	div:SetHeight(1)
	div:SetPoint("TOPLEFT", 14, -36)
	div:SetPoint("TOPRIGHT", -14, -36)
	div:SetColorTexture(unpack(C.lineMed or C.bronze))
	return card
end

local function MakeCheck(card, label, key, onChange)
	local cb = CreateFrame("CheckButton", nil, card, "UICheckButtonTemplate")
	cb:SetSize(24, 24)
	local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("LEFT", cb, "RIGHT", 4, 0)
	fs:SetText(label)
	fs:SetTextColor(unpack(C.text))
	cb.label = fs
	cb.settingKey = key
	cb:SetScript("OnClick", function(self)
		local v = self:GetChecked() and true or false
		if key then NS.SetSetting(key, v) end
		if onChange then onChange(v) end
		ST:Refresh()
	end)
	cb:SetScript("OnEnter", function(self)
		if self:IsEnabled() then fs:SetTextColor(unpack(C.gold)) end
	end)
	cb:SetScript("OnLeave", function(self) fs:SetTextColor(unpack((not self.IsEnabled or self:IsEnabled()) and C.text or (C.textMuted or C.text))); ST:Refresh() end)
	return cb
end

local function MakeButton(card, label, w, onClick)
	local b = T.CreatePill(card, label, 24, onClick)
	b:SetWidth(w)
	return b
end

-- Tooltip line rows, keyed by the tooltipOrder keys.
local LINE_DEFS = {
	price = { "AH price", "tooltipShowPrice", "Lowest current Auction House buyout (uses live Tradewind Scan when fresher)." },
	avg7d = { "7-day avg, vs 7d % & listed", "tooltipShow7d", "7-day average AH price, optional % difference vs 7d, and current listed count." },
	sold = { "Sold per day", "tooltipShowSold", "Estimated average units sold per day on your realm." },
	myAvgSale = { "Your avg sale price", "tooltipShowMyAvgSale", "Your personal average AH sale price from your sales ledger." },
	myAvgBuy = { "Your avg buy price", "tooltipShowMyAvgBuy", "Your personal average AH purchase price from your buy ledger." },
	onHand = { "On-hand inventory", "tooltipShowOnHand", "Total count across your bags, bank, mail, and active auctions." },
	craftProfit = { "Profit per craft", "tooltipShowCraftProfit", "Net crafting profit after the 5% AH cut using cheapest reagent prices." },
	vendorBuy = { "Vendor buy price", "tooltipShowVendorBuy", "NPC vendor purchase price when an item can be bought from a vendor." },
}
ST.LINE_DEFS = LINE_DEFS

-- Realistic sample values for the live preview (same colors / formatting as ItemTooltip.lua).
local PREVIEW_LINES = {
	price = { "AH Price", function() return Money(152500) end },
	avg7d = { "7-day average", function()
		if NS.GetSetting and NS.GetSetting("tooltipShowPct") == false then
			return Money(167200) .. "  " .. MUTED .. "(123 listed)|r"
		end
		return Money(167200) .. "  " .. MUTED .. "(|r|cfff07a62-8.8%|r" .. MUTED .. " · 123 listed)|r"
	end },
	sold = { "Sold per day", function() return "132.3" end },
	myAvgSale = { "Your avg sale", function() return Money(164000) end },
	myAvgBuy = { "Your avg buy", function() return Money(141000) end },
	onHand = { "On hand", function() return "20  " .. MUTED .. "(20 AH)|r" end },
	craftProfit = { "Profit per craft", function() return "|cff4fd18b+" .. Money(18400) .. "|r" end },
	vendorBuy = { "Vendor buy", function() return Money(800) end },
}
local PREVIEW_MAX_LINES = 12 -- 3 generic WoW lines + Umbral Market header + 8 lines

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------
function ST:Layout()
	local f = self.frame
	if not f then return end
	local w = (f.GetWidth and f:GetWidth()) or 0
	if not w or w < 200 then w = 852 end
	local h = (f.GetHeight and f:GetHeight()) or 0
	if not h or h < 200 then h = 462 end
	local split = floor(w * LEFT_FRAC + 0.5)
	self.left:ClearAllPoints()
	self.left:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
	self.left:SetSize(split - 5, h)
	self.right:ClearAllPoints()
	self.right:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
	self.right:SetSize(w - split - 5, h)

	-- preview column: fills the rest of the Item Tooltips card
	local pw = max(180, (split - 5) - LEFT_COL_W - 14 - 12)
	self.previewCol:ClearAllPoints()
	self.previewCol:SetPoint("TOPLEFT", self.left, "TOPLEFT", LEFT_COL_W + 12, -44)
	self.previewCol:SetSize(pw, max(100, h - 60))
	local boxW = min(pw, 300)
	self.preview:SetWidth(boxW)
	self:LayoutRows()
	self:UpdatePreview()
	self:LayoutPriceSources()
end

-- Price Sources sits under the live preview, inside the preview column.
function ST:LayoutPriceSources()
	if not self.psAnchor then return end
	local pcol = self.previewCol
	local pw = (pcol.GetWidth and pcol:GetWidth()) or 220
	local boxH = (self.preview.GetHeight and self.preview:GetHeight()) or 200
	local top = -(22 + boxH + 30)
	self.psLabel:ClearAllPoints()
	self.psLabel:SetPoint("TOPLEFT", pcol, "TOPLEFT", 2, top)
	self.psAnchor:ClearAllPoints()
	self.psAnchor:SetPoint("TOPLEFT", pcol, "TOPLEFT", 0, top - 18)
	self.psAnchor:SetPoint("TOPRIGHT", pcol, "TOPRIGHT", 0, top - 18)
	self:LayoutPriceRows()
end

-- ---------------------------------------------------------------------------
-- Draggable tooltip-line rows
-- ---------------------------------------------------------------------------
function ST:LayoutRows()
	if not self.lineRows then return end
	local order = NS.GetTooltipOrder and NS.GetTooltipOrder() or {}
	self.rowOrder = order
	for i, key in ipairs(order) do
		local row = self.lineRows[key]
		if row then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", self.linesAnchor, "TOPLEFT", 0, -(i - 1) * ROW_H)
			row:SetPoint("TOPRIGHT", self.linesAnchor, "TOPRIGHT", 0, -(i - 1) * ROW_H)
			row.orderIndex = i
		end
	end
	-- keep lineChecks in the default key order (stable indexes for callers)
	self.lineChecks = {}
	for _, key in ipairs(NS.SETTING_DEFAULTS and NS.SETTING_DEFAULTS.tooltipOrder or {}) do
		if self.lineRows[key] then self.lineChecks[#self.lineChecks + 1] = self.lineRows[key].check end
	end
end

local function CursorY()
	if type(GetCursorPosition) ~= "function" then return nil end
	local ok, _, y = pcall(GetCursorPosition)
	if not ok or type(y) ~= "number" then return nil end
	local scale = 1
	local f = ST.frame
	if f and f.GetEffectiveScale then scale = f:GetEffectiveScale() or 1 end
	if not scale or scale == 0 then scale = 1 end
	return y / scale
end

-- Insertion slot (1 = above the first row ... n+1 = below the last row) under the cursor.
function ST:InsertionSlot()
	local cy = CursorY()
	local top = self.linesAnchor and self.linesAnchor.GetTop and self.linesAnchor:GetTop()
	local n = #(self.rowOrder or {})
	if not cy or not top then return nil end
	local slot = floor((top - cy) / ROW_H + 0.5) + 1
	return max(1, min(n + 1, slot))
end

local function ShowInsertBar(slot)
	local bar = ST.insertBar
	if not bar then return end
	if not slot then bar:Hide(); return end
	bar:ClearAllPoints()
	bar:SetPoint("TOPLEFT", ST.linesAnchor, "TOPLEFT", 0, -(slot - 1) * ROW_H + 1)
	bar:SetPoint("TOPRIGHT", ST.linesAnchor, "TOPRIGHT", 0, -(slot - 1) * ROW_H + 1)
	bar:Show()
end

local function SetRowHighlight(row, on)
	if row and row.bg then row.bg:SetShown(on and true or false) end
end

function ST:BeginDrag(row)
	local d = self.drag
	if not d or d.active then return end
	d.active = true
	d.row = row
	SetRowHighlight(row, true)
	if row.SetAlpha then row:SetAlpha(0.85) end
end

function ST:UpdateDrag()
	local d = self.drag
	if not d or not d.pressed then return end
	if not d.active then
		local cy = CursorY()
		if cy and d.startY and abs(cy - d.startY) >= DRAG_THRESHOLD then
			self:BeginDrag(d.row)
		elseif not cy and d.forceDrag then
			self:BeginDrag(d.row)
		end
	end
	if d.active then
		d.slot = self:InsertionSlot() or d.slot
		ShowInsertBar(d.slot)
	end
end

-- Moves key so it lands at insertion slot (slot counted in the list BEFORE removal).
function ST:MoveLineToSlot(key, slot)
	local order = NS.GetTooltipOrder()
	local from
	for i, k in ipairs(order) do if k == key then from = i end end
	if not from or not slot then return false end
	local to = slot
	if from < slot then to = slot - 1 end
	if to == from then return false end
	table.remove(order, from)
	table.insert(order, max(1, min(#order + 1, to)), key)
	NS.SetSetting("tooltipOrder", order)
	return true
end

function ST:EndDrag()
	local d = self.drag
	if not d then return end
	local row = d.row
	if d.active and row then
		local slot = self:InsertionSlot() or d.slot
		if slot then self:MoveLineToSlot(row.lineKey, slot) end
	end
	if row then
		SetRowHighlight(row, false)
		if row.SetAlpha then row:SetAlpha(1) end
	end
	if self.insertBar then self.insertBar:Hide() end
	self.drag = nil
	if self.dragDriver then self.dragDriver:Hide() end
	self:LayoutRows()
	self:Refresh()
end

local function PressRow(row, button, forceDrag)
	if button and button ~= "LeftButton" then return end
	ST.drag = { pressed = true, row = row, startY = CursorY(), forceDrag = forceDrag }
	if ST.dragDriver then ST.dragDriver:Show() end
end

local function ReleaseRow()
	if ST.drag then ST:EndDrag() end
end

local function MakeLineRow(parent, key)
	local def = LINE_DEFS[key]
	local row = CreateFrame("Button", nil, parent)
	row:SetHeight(ROW_H)
	row:EnableMouse(true)
	row.lineKey = key
	row.settingKey = def[2]

	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(row)
	bg:SetColorTexture(0.95, 0.79, 0.37, 0.16)
	bg:Hide()
	row.bg = bg

	local hover = row:CreateTexture(nil, "BORDER")
	hover:SetAllPoints(row)
	hover:SetColorTexture(1, 1, 1, 0.04)
	hover:Hide()
	row.hover = hover

	local handle = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	handle:SetPoint("LEFT", row, "LEFT", 2, 0)
	handle:SetWidth(14)
	handle:SetText("|cff8f8472::|r")
	row.handle = handle

	local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	cb:SetSize(24, 24)
	cb:SetPoint("LEFT", row, "LEFT", 18, 0)
	local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("LEFT", cb, "RIGHT", 4, 0)
	-- Keep every label inside the options column, clear of the Live Preview divider.
	fs:SetWidth((LEFT_COL_W - 28) - 18 - 24 - 4 - 6)
	fs:SetJustifyH("LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	fs:SetText(def[1])
	fs:SetTextColor(unpack(C.text))
	cb.label = fs
	cb.settingKey = def[2]
	cb:SetScript("OnClick", function(self)
		local v = self:GetChecked() and true or false
		NS.SetSetting(def[2], v)
		ST:Refresh()
	end)
	local function ShowLineTip(owner)
		if def[3] and GameTooltip then
			GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
			GameTooltip:SetText(def[1], 0.95, 0.79, 0.37)
			GameTooltip:AddLine(def[3], 0.8, 0.75, 0.65, true)
			GameTooltip:Show()
		end
	end
	local function HideLineTip()
		if GameTooltip then GameTooltip:Hide() end
	end
	cb:SetScript("OnEnter", function(self)
		if self:IsEnabled() then fs:SetTextColor(unpack(C.gold)) end
		ShowLineTip(row)
	end)
	cb:SetScript("OnLeave", function(self)
		fs:SetTextColor(unpack((not self.IsEnabled or self:IsEnabled()) and C.text or (C.textMuted or C.text)))
		HideLineTip()
		ST:Refresh()
	end)
	row.check = cb

	row:SetScript("OnMouseDown", function(self, button) PressRow(self, button, false) end)
	row:SetScript("OnMouseUp", function() ReleaseRow() end)
	row:SetScript("OnEnter", function(self)
		hover:Show()
		ShowLineTip(self)
	end)
	row:SetScript("OnLeave", function()
		hover:Hide()
		HideLineTip()
	end)
	return row
end

-- ---------------------------------------------------------------------------
-- Live tooltip preview (WoW GameTooltip replica)
-- ---------------------------------------------------------------------------
local function MakePreviewLine(box)
	local left = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	left:SetJustifyH("LEFT")
	left:SetWordWrap(true)
	local right = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	right:SetJustifyH("RIGHT")
	right:SetWordWrap(false)
	return { left = left, right = right }
end

function ST:UpdatePreview()
	local box = self.preview
	if not box then return end
	local boxW = (box.GetWidth and box:GetWidth()) or 260
	local padX, padY, gap = 10, 9, 2
	local innerW = max(60, boxW - padX * 2)
	local entries = {}
	-- generic WoW item tooltip lines
	entries[#entries + 1] = { "|cffffffffFlask of Supreme Power|r" }
	entries[#entries + 1] = { "|cff1eff00Use: Increases spell damage by up to 150 for 2 hrs.|r" }
	entries[#entries + 1] = { "|cffffffffSell Price:|r |cffc9d0d8" .. "50|r" .. ((NS.COIN_ICON and NS.COIN_ICON.s) or "|cff978a73s|r") }

	local enabled = Get("tooltipEnabled") ~= false
	local shownKeys = {}
	if enabled then
		entries[#entries + 1] = { "|cfff3c95fTradewind|r", MUTED .. "12m ago|r", spacer = true }
		for _, key in ipairs(NS.GetTooltipOrder and NS.GetTooltipOrder() or {}) do
			local def = LINE_DEFS[key]
			local pv = PREVIEW_LINES[key]
			if def and pv and Get(def[2]) ~= false then
				entries[#entries + 1] = { pv[1], pv[2](), umbral = true }
				shownKeys[#shownKeys + 1] = key
			end
		end
	end
	self.previewKeys = shownKeys
	self.previewUmbralShown = enabled

	local y = -padY
	for i = 1, PREVIEW_MAX_LINES do
		local pl = self.previewLines[i]
		local e = entries[i]
		if e then
			if e.spacer then y = y - 4 end
			local l, r = pl.left, pl.right
			l:ClearAllPoints()
			r:ClearAllPoints()
			l:SetPoint("TOPLEFT", box, "TOPLEFT", padX, y)
			r:SetPoint("TOPRIGHT", box, "TOPRIGHT", -padX, y)
			l:SetText(e[1] or "")
			r:SetText(e[2] or "")
			l:Show()
			local lineH
			if e[2] and e[2] ~= "" then
				r:Show()
				local rw = (r.GetStringWidth and r:GetStringWidth()) or 0
				l:SetWidth(max(30, innerW - rw - 12))
			else
				r:Hide()
				l:SetWidth(innerW)
			end
			local sh = l.GetStringHeight and l:GetStringHeight() or 12
			lineH = max(12, sh or 12)
			y = y - lineH - gap
		else
			pl.left:Hide()
			pl.right:Hide()
		end
	end
	box:SetHeight(floor(-y - gap + padY + 0.5))
	self.previewEntryCount = #entries

	-- notes under the box
	local note
	if not enabled then
		note = MUTED .. "Tooltip disabled|r"
	elseif Get("tooltipShiftOnly") == true then
		note = MUTED .. "Shown while holding Shift|r"
	end
	self.previewNote:ClearAllPoints()
	self.previewNote:SetPoint("TOP", box, "BOTTOM", 0, -6)
	self.previewNote:SetText(note or "")
	self.previewNote:SetShown(note ~= nil)
end

-- ---------------------------------------------------------------------------
-- v1.1.0: Price Sources priority list (drag to reorder + enable toggles)
-- ---------------------------------------------------------------------------
local PS_ROW_H = 22
local PS_DEFS = {
	live = { "Live Scan", "Your most recent in-game Tradewind Scan of the Auction House (used while it is fresher than the Umbral Market snapshot)." },
	umbral = { "Umbral Market", "The Umbral Market realm snapshot price (umbralmarket.com data bundled with this addon)." },
	tsm = { "TSM", "TradeSkillMaster minimum buyout (DBMinBuyout), falling back to DBMarket. Skipped when TSM is not loaded." },
	auctionator = { "Auctionator", "Auctionator's latest scanned price for the item. Skipped when Auctionator is not loaded." },
}
ST.PRICE_SOURCE_DEFS = PS_DEFS

-- Refresh every price-dependent view after the priority or toggles change.
function ST:RefreshPriceViews()
	local function Try(obj, method, ...)
		if obj and type(obj[method]) == "function" then pcall(obj[method], obj, ...) end
	end
	if NS.Engine and NS.Engine.Build then pcall(NS.Engine.Build, NS.Engine) end
	Try(NS.CraftsTab, "Refresh", true)
	if NS.CraftsTab and NS.CraftsTab.selected then Try(NS.CraftsTab, "UpdateDetail") end
	Try(NS.OverviewTab, "Refresh")
	Try(NS.OverviewTab, "UpdateDetail")
	Try(NS.FavoritesTab, "Refresh")
	Try(NS.RaidTab, "Refresh")
	Try(NS.CraftQueue, "RefreshAll")
	Try(NS.DashboardTab, "Refresh")
	Try(NS.ProfessionOverlay, "RefreshProfession")
	if NS.ItemTooltip then NS.ItemTooltip.cache = nil end
end

function ST:LayoutPriceRows()
	if not self.psRows then return end
	local order = NS.GetPriceSourceOrder and NS.GetPriceSourceOrder() or {}
	self.psOrder = order
	for i, key in ipairs(order) do
		local row = self.psRows[key]
		if row then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", self.psAnchor, "TOPLEFT", 0, -(i - 1) * PS_ROW_H)
			row:SetPoint("TOPRIGHT", self.psAnchor, "TOPRIGHT", 0, -(i - 1) * PS_ROW_H)
			row.orderIndex = i
			if row.rank then row.rank:SetText("|cff6e6354" .. i .. "|r") end
		end
	end
end

function ST:PriceInsertionSlot()
	local cy = CursorY()
	local top = self.psAnchor and self.psAnchor.GetTop and self.psAnchor:GetTop()
	local n = #(self.psOrder or {})
	if not cy or not top then return nil end
	local slot = floor((top - cy) / PS_ROW_H + 0.5) + 1
	return max(1, min(n + 1, slot))
end

local function ShowPriceInsertBar(slot)
	local bar = ST.psInsertBar
	if not bar then return end
	if not slot then bar:Hide(); return end
	bar:ClearAllPoints()
	bar:SetPoint("TOPLEFT", ST.psAnchor, "TOPLEFT", 0, -(slot - 1) * PS_ROW_H + 1)
	bar:SetPoint("TOPRIGHT", ST.psAnchor, "TOPRIGHT", 0, -(slot - 1) * PS_ROW_H + 1)
	bar:Show()
end

function ST:MovePriceSourceToSlot(key, slot)
	local order = NS.GetPriceSourceOrder()
	local from
	for i, k in ipairs(order) do if k == key then from = i end end
	if not from or not slot then return false end
	local to = slot
	if from < slot then to = slot - 1 end
	if to == from then return false end
	table.remove(order, from)
	table.insert(order, max(1, min(#order + 1, to)), key)
	NS.SetSetting("priceSourceOrder", order)
	return true
end

function ST:UpdatePriceDrag()
	local d = self.psDrag
	if not d or not d.pressed then return end
	if not d.active then
		local cy = CursorY()
		if cy and d.startY and abs(cy - d.startY) >= DRAG_THRESHOLD then
			d.active = true
			SetRowHighlight(d.row, true)
			if d.row.SetAlpha then d.row:SetAlpha(0.85) end
		elseif not cy and d.forceDrag then
			d.active = true
		end
	end
	if d.active then
		d.slot = self:PriceInsertionSlot() or d.slot
		ShowPriceInsertBar(d.slot)
	end
end

function ST:EndPriceDrag()
	local d = self.psDrag
	if not d then return end
	local row = d.row
	local changed = false
	if d.active and row then
		local slot = self:PriceInsertionSlot() or d.slot
		if slot then changed = self:MovePriceSourceToSlot(row.sourceKey, slot) end
	end
	if row then
		SetRowHighlight(row, false)
		if row.SetAlpha then row:SetAlpha(1) end
	end
	if self.psInsertBar then self.psInsertBar:Hide() end
	self.psDrag = nil
	if self.psDragDriver then self.psDragDriver:Hide() end
	self:LayoutPriceRows()
	self:Refresh()
	if changed then self:RefreshPriceViews() end
end

local function MakePriceRow(parent, key)
	local def = PS_DEFS[key]
	local row = CreateFrame("Button", nil, parent)
	row:SetHeight(PS_ROW_H)
	row:EnableMouse(true)
	row.sourceKey = key

	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(row)
	bg:SetColorTexture(0.95, 0.79, 0.37, 0.16)
	bg:Hide()
	row.bg = bg
	local hover = row:CreateTexture(nil, "BORDER")
	hover:SetAllPoints(row)
	hover:SetColorTexture(1, 1, 1, 0.04)
	hover:Hide()
	row.hover = hover

	local handle = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	handle:SetPoint("LEFT", row, "LEFT", 2, 0)
	handle:SetWidth(14)
	handle:SetText("|cff8f8472::|r")
	row.handle = handle

	local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	cb:SetSize(22, 22)
	cb:SetPoint("LEFT", row, "LEFT", 18, 0)
	local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("LEFT", cb, "RIGHT", 3, 0)
	fs:SetWidth(104)
	fs:SetJustifyH("LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	fs:SetText(def[1])
	fs:SetTextColor(unpack(C.text))
	cb.label = fs
	cb.sourceKey = key
	cb:SetScript("OnClick", function(self)
		NS.SetPriceSourceEnabled(key, self:GetChecked() and true or false)
		ST:Refresh()
		ST:RefreshPriceViews()
	end)
	row.check = cb

	local status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	status:SetPoint("RIGHT", row, "RIGHT", -2, 0)
	status:SetJustifyH("RIGHT")
	row.status = status

	local function ShowTip(owner)
		if not GameTooltip then return end
		GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
		GameTooltip:SetText(def[1], 0.95, 0.79, 0.37)
		GameTooltip:AddLine(def[2], 0.8, 0.75, 0.65, true)
		GameTooltip:AddLine("Drag the row to change its priority. Uncheck to skip this source.", 0.6, 0.55, 0.45, true)
		GameTooltip:Show()
	end
	local function HideTip() if GameTooltip then GameTooltip:Hide() end end
	cb:SetScript("OnEnter", function(self) fs:SetTextColor(unpack(C.gold)); ShowTip(row) end)
	cb:SetScript("OnLeave", function() ST:Refresh(); HideTip() end)
	row:SetScript("OnMouseDown", function(self, button)
		if button and button ~= "LeftButton" then return end
		ST.psDrag = { pressed = true, row = self, startY = CursorY() }
		if ST.psDragDriver then ST.psDragDriver:Show() end
	end)
	row:SetScript("OnMouseUp", function() if ST.psDrag then ST:EndPriceDrag() end end)
	row:SetScript("OnEnter", function() hover:Show(); ShowTip(row) end)
	row:SetScript("OnLeave", function() hover:Hide(); HideTip() end)
	return row
end

function ST:BuildPriceSources(pcol)
	local head = pcol:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	head:SetTextColor(unpack(C.bronze))
	head:SetText("Price Sources")
	self.psLabel = head
	local hint = pcol:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("LEFT", head, "RIGHT", 8, 0)
	hint:SetTextColor(unpack(C.textMuted or C.bronze))
	hint:SetText("Drag to reorder")
	self.psHint = hint
	local anchor = CreateFrame("Frame", nil, pcol)
	anchor:SetHeight(PS_ROW_H * 4)
	self.psAnchor = anchor
	self.psRows = {}
	for key in pairs(PS_DEFS) do self.psRows[key] = MakePriceRow(anchor, key) end
	local bar = anchor:CreateTexture(nil, "OVERLAY")
	bar:SetHeight(2)
	bar:SetColorTexture(0.95, 0.79, 0.37, 0.95)
	bar:Hide()
	self.psInsertBar = bar
	local driver = CreateFrame("Frame", nil, self.frame)
	driver:Hide()
	driver:SetScript("OnUpdate", function()
		local d = ST.psDrag
		if not d then driver:Hide(); return end
		if type(IsMouseButtonDown) == "function" then
			local ok, down = pcall(IsMouseButtonDown, "LeftButton")
			if ok and down == false then ST:EndPriceDrag(); return end
		end
		ST:UpdatePriceDrag()
	end)
	self.psDragDriver = driver
	self:LayoutPriceRows()
end

function ST:RefreshPriceSources()
	if not self.psRows then return end
	for key, row in pairs(self.psRows) do
		local on = NS.GetPriceSourceEnabled(key)
		row.check:SetChecked(on)
		row.check.label:SetTextColor(unpack(on and C.text or (C.textMuted or C.bronze)))
		row.handle:SetText(on and "|cff8f8472::|r" or "|cff5a5246::|r")
		local txt
		if key == "live" then
			txt = "|cff8f8472Live|r"
		elseif NS.IsPriceSourceAvailable and NS.IsPriceSourceAvailable(key) then
			txt = "|cff8fd494Loaded|r"
		elseif key == "umbral" then
			txt = "|cff8f8472Snapshot|r"
		else
			txt = "|cff6e6354Not installed|r"
		end
		row.status:SetText(txt)
	end
	if not self.psDrag then self:LayoutPriceRows() end
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------
function ST:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints(parent)
	self.frame = f

	local left = MakeCard(f, "Item Tooltips")
	self.left = left
	local right = MakeCard(f, "Dashboard & QoL")
	self.right = right

	-- Left column: master toggles + draggable rows
	self.cbEnabled = MakeCheck(left, "Enable Tradewind item tooltips", "tooltipEnabled")
	self.cbEnabled:SetPoint("TOPLEFT", left, "TOPLEFT", 14, -46)
	self.cbShift = MakeCheck(left, "Only show tooltips while holding Shift", "tooltipShiftOnly")
	self.cbShift:SetPoint("TOPLEFT", self.cbEnabled, "BOTTOMLEFT", 0, -4)

	local div = left:CreateTexture(nil, "ARTWORK")
	div:SetHeight(1)
	div:SetPoint("TOPLEFT", left, "TOPLEFT", 14, -108)
	div:SetPoint("TOPRIGHT", left, "TOPLEFT", LEFT_COL_W - 4, -108)
	div:SetColorTexture(unpack(C.lineMed or C.bronze))
	local sub = left:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", 18, -116)
	sub:SetTextColor(unpack(C.bronze))
	sub:SetText("Tooltip lines")
	self.linesLabel = sub
	local hint = left:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("LEFT", sub, "RIGHT", 8, 0)
	hint:SetTextColor(unpack(C.textMuted or C.bronze))
	hint:SetText("Drag to reorder")
	self.linesHint = hint

	local anchor = CreateFrame("Frame", nil, left)
	anchor:SetPoint("TOPLEFT", left, "TOPLEFT", 16, -136)
	anchor:SetWidth(LEFT_COL_W - 28)
	anchor:SetHeight(ROW_H * 8)
	self.linesAnchor = anchor

	self.lineRows = {}
	for key in pairs(LINE_DEFS) do
		self.lineRows[key] = MakeLineRow(anchor, key)
	end

	local bar = anchor:CreateTexture(nil, "OVERLAY")
	bar:SetHeight(2)
	bar:SetColorTexture(0.95, 0.79, 0.37, 0.95)
	bar:Hide()
	self.insertBar = bar

	-- drag driver: follows the cursor while a row is pressed (works even if the cursor leaves the row)
	local driver = CreateFrame("Frame", nil, f)
	driver:Hide()
	driver:SetScript("OnUpdate", function()
		local d = ST.drag
		if not d then driver:Hide(); return end
		-- safety: if the button was released outside any row, finish the drag
		if type(IsMouseButtonDown) == "function" then
			local ok, down = pcall(IsMouseButtonDown, "LeftButton")
			if ok and down == false then ST:EndDrag(); return end
		end
		ST:UpdateDrag()
	end)
	self.dragDriver = driver

	-- v1.1.0: toggle the colored % vs 7-day average on the 7-day average line
	self.cbPct = MakeCheck(left, "Show % vs 7-day avg", "tooltipShowPct")
	self.cbPct:SetPoint("TOPLEFT", left, "TOPLEFT", 18, -136 - ROW_H * 8 - 8)

	-- Visible data-provider & addon attribution (always shown on Settings tab).
	-- Laid out top-down under the "% vs 7-day avg" toggle so wrapped credit lines grow
	-- downward and never run into the header, even at the minimum window size.
	local cdiv = left:CreateTexture(nil, "ARTWORK")
	cdiv:SetHeight(1)
	cdiv:SetPoint("TOPLEFT", self.cbPct, "BOTTOMLEFT", -4, -10)
	cdiv:SetPoint("TOPRIGHT", left, "TOPLEFT", LEFT_COL_W - 4, CREDITS_DIV_Y)
	cdiv:SetColorTexture(unpack(C.lineMed or C.bronze))
	self.creditsDivider = cdiv

	local cHdr = left:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cHdr:SetPoint("TOPLEFT", cdiv, "BOTTOMLEFT", 2, -6)
	cHdr:SetTextColor(unpack(C.bronze))
	cHdr:SetText("Credits (Unofficial Addon)")
	self.creditsHeader = cHdr

	local cBody = left:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cBody:SetPoint("TOPLEFT", cHdr, "BOTTOMLEFT", 0, -4)
	cBody:SetWidth(LEFT_COL_W - 24)
	cBody:SetJustifyH("LEFT")
	if cBody.SetWordWrap then cBody:SetWordWrap(true) end
	cBody:SetTextColor(unpack(C.textMuted or C.text))
	cBody:SetText("Data by Umbral Market (umbralmarket.com/forever)\nPricing data from TradeSkillMaster (tradeskillmaster.com)")
	self.creditsText = cBody

	-- Right column: live preview
	local pcol = CreateFrame("Frame", nil, left)
	self.previewCol = pcol
	local vdiv = left:CreateTexture(nil, "ARTWORK")
	vdiv:SetWidth(1)
	vdiv:SetPoint("TOPLEFT", left, "TOPLEFT", LEFT_COL_W + 2, -44)
	vdiv:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT", LEFT_COL_W + 2, 14)
	vdiv:SetColorTexture(unpack(C.lineMed or C.bronze))
	self.previewDivider = vdiv

	local plabel = pcol:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	plabel:SetPoint("TOPLEFT", pcol, "TOPLEFT", 2, 0)
	plabel:SetTextColor(unpack(C.bronze))
	plabel:SetText("Live Preview")
	self.previewLabel = plabel

	local box = T.CreateFrame("Frame", nil, pcol)
	box:SetPoint("TOP", pcol, "TOP", 0, -22)
	box:SetSize(260, 200)
	if box.SetBackdrop then
		box:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false,
			edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		box:SetBackdropColor(0.05, 0.06, 0.10, 0.96)
		box:SetBackdropBorderColor(0.78, 0.68, 0.48, 1)
	end
	self.preview = box
	self.previewLines = {}
	for i = 1, PREVIEW_MAX_LINES do self.previewLines[i] = MakePreviewLine(box) end

	local note = pcol:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	note:SetPoint("TOP", box, "BOTTOM", 0, -6)
	note:SetText("")
	note:Hide()
	self.previewNote = note

	self:BuildPriceSources(pcol)

	-- Dashboard & QoL card (compact vertical rhythm so all toggles + reset buttons fit at 880x560)
	self.cbDash = MakeCheck(right, "Open to Dashboard tab on launch", "openToDashboard")
	self.cbDash:SetPoint("TOPLEFT", right, "TOPLEFT", 14, -40)

	local modeLabel = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	modeLabel:SetPoint("TOPLEFT", right, "TOPLEFT", 18, -68)
	modeLabel:SetText("Default Dashboard chart")
	modeLabel:SetTextColor(unpack(C.text))
	self.modeLabel = modeLabel
	self.modeClean = T.CreatePill(right, "Clean", 22, function() ST:SetChartMode("clean") end)
	self.modeExact = T.CreatePill(right, "Exact", 22, function() ST:SetChartMode("exact") end)
	self.modeBars = T.CreatePill(right, "Bars", 22, function() ST:SetChartMode("bars") end)
	self.modeExact:SetWidth(60)
	self.modeBars:SetWidth(60)
	self.modeClean:SetWidth(60)
	self.modeClean:SetPoint("TOPLEFT", modeLabel, "BOTTOMLEFT", 0, -4)
	self.modeExact:SetPoint("LEFT", self.modeClean, "RIGHT", 4, 0)
	self.modeBars:SetPoint("LEFT", self.modeExact, "RIGHT", 4, 0)

	self.cbMinimap = MakeCheck(right, "Show minimap button", "showMinimap", function()
		if NS.Minimap and NS.Minimap.ApplyVisibility then NS.Minimap:ApplyVisibility() end
	end)
	self.cbMinimap:SetPoint("TOPLEFT", right, "TOPLEFT", 14, -112)
	self.cbTSM = MakeCheck(right, "Auto-import TSM gold history on startup", "autoImportTSM")
	self.cbTSM:SetPoint("TOPLEFT", self.cbMinimap, "BOTTOMLEFT", 0, 0)
	self.cbHeaderGold = MakeCheck(right, "Show player gold in header", "showHeaderGold", function()
		if NS.UI and NS.UI.UpdateHeaderGold then NS.UI:UpdateHeaderGold() end
	end)
	self.cbHeaderGold:SetPoint("TOPLEFT", self.cbTSM, "BOTTOMLEFT", 0, 0)
	self.cbUmbralScan = MakeCheck(right, "Show Tradewind Scan button on AH", "showUmbralScanButton", function()
		if NS.UmbralScan and NS.UmbralScan.ApplyVisibility then NS.UmbralScan:ApplyVisibility() end
	end)
	self.cbUmbralScan:SetPoint("TOPLEFT", self.cbHeaderGold, "BOTTOMLEFT", 0, 0)
	self.cbAHQueue = MakeCheck(right, "Show Craft Queue beside Auction House", "showAHQueuePanel", function()
		if NS.CraftQueue and NS.CraftQueue.ApplyVisibility then NS.CraftQueue:ApplyVisibility() end
	end)
	self.cbAHQueue:SetPoint("TOPLEFT", self.cbUmbralScan, "BOTTOMLEFT", 0, 0)
	self.cbProfQueue = MakeCheck(right, "Show Craft Queue beside Profession window", "showProfessionQueuePanel", function()
		if NS.CraftQueue and NS.CraftQueue.ApplyVisibility then NS.CraftQueue:ApplyVisibility() end
	end)
	self.cbProfQueue:SetPoint("TOPLEFT", self.cbAHQueue, "BOTTOMLEFT", 0, 0)
	self.cbProfOverlay = MakeCheck(right, "Show profit in profession & trainer windows", "showProfessionOverlay", function()
		if NS.ProfessionOverlay and NS.ProfessionOverlay.ApplyVisibility then NS.ProfessionOverlay:ApplyVisibility() end
	end)
	self.cbProfOverlay:SetPoint("TOPLEFT", self.cbProfQueue, "BOTTOMLEFT", 0, 0)
	self.cbVendorBuy = MakeCheck(right, "Offer to buy queued reagents at vendors", "promptVendorBuy")
	self.cbVendorBuy:SetPoint("TOPLEFT", self.cbProfOverlay, "BOTTOMLEFT", 0, 0)
	self.cbProfitPct = MakeCheck(right, "Show % margin in Profit / Craft box", "showProfitMarginPct", function()
		if NS.CraftsTab and NS.CraftsTab.selected and NS.CraftsTab.UpdateDetail then
			pcall(NS.CraftsTab.UpdateDetail, NS.CraftsTab, NS.CraftsTab.selected)
		end
	end)
	self.cbProfitPct:SetPoint("TOPLEFT", self.cbVendorBuy, "BOTTOMLEFT", 0, 0)

	-- Alt characters: inventory from alts, and the alt mats mailing prompts.
	self.cbIncludeAlts = MakeCheck(right, "Include alts (count alts in inventory totals)", "includeAlts", function()
		if NS.AltMail and NS.AltMail.OnSettingChanged then NS.AltMail:OnSettingChanged() end
	end)
	self.cbIncludeAlts:SetPoint("TOPLEFT", self.cbProfitPct, "BOTTOMLEFT", 0, 0)
	self.cbAltMail = MakeCheck(right, "Prompt alts to mail mats for queued crafts", "promptAltMail", function()
		if NS.AltMail and NS.AltMail.OnSettingChanged then NS.AltMail:OnSettingChanged() end
	end)
	self.cbAltMail:SetPoint("TOPLEFT", self.cbIncludeAlts, "BOTTOMLEFT", 12, 0)
	-- Compact the Dashboard & QoL rows slightly (24 -> 21) so both alt options fit above the
	-- realm section even at the smallest window size.
	for _, cb in ipairs({ self.cbDash, self.cbMinimap, self.cbTSM, self.cbHeaderGold, self.cbUmbralScan,
		self.cbAHQueue, self.cbProfQueue, self.cbProfOverlay, self.cbVendorBuy, self.cbProfitPct,
		self.cbIncludeAlts, self.cbAltMail }) do
		if cb and cb.SetHeight then cb:SetHeight(21) end
	end

	-- Realm / Auction House picker & revert section
	local rdiv = right:CreateTexture(nil, "ARTWORK")
	rdiv:SetHeight(1)
	rdiv:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 14, 112)
	rdiv:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -14, 112)
	rdiv:SetColorTexture(unpack(C.lineMed or C.bronze))
	self.realmDivider = rdiv

	local rlbl = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	rlbl:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 16, 92)
	rlbl:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT", -16, 92)
	rlbl:SetJustifyH("LEFT")
	rlbl:SetTextColor(unpack(C.text))
	rlbl:SetText("Realm: not selected")
	self.realmLabel = rlbl

	self.btnChangeRealm = T.CreatePill(right, "Change Realm...", 22, function()
		if NS.RealmPicker and NS.RealmPicker.Open then
			NS.RealmPicker:Open({ firstLaunch = false })
		end
	end)
	self.btnChangeRealm:SetWidth(130)
	self.btnChangeRealm:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 16, 66)

	self.btnRevertRealm = T.CreatePill(right, "Revert", 22, function()
		if NS.RevertHouse then NS.RevertHouse() end
		ST:Refresh()
	end)
	self.btnRevertRealm:SetWidth(76)
	self.btnRevertRealm:SetPoint("LEFT", self.btnChangeRealm, "RIGHT", 8, 0)
	self.btnRevertRealm:Hide()

	-- reset buttons side-by-side so everything fits cleanly at 880x560
	self.btnResetWindow = MakeButton(right, "Reset Window", 136, function()
		NS.ResetLayout()
		if NS.Print then NS.Print("Window size, position, and column widths reset.") end
	end)
	self.btnResetWindow:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 16, 14)
	self.btnResetSettings = MakeButton(right, "Reset Settings", 136, function()
		NS.ResetSettings()
		ST:LayoutRows()
		ST:Refresh()
		if NS.DashboardTab and NS.DashboardTab.frame and NS.DashboardTab.SetChartMode then
			pcall(NS.DashboardTab.SetChartMode, NS.DashboardTab, "clean")
		end
		ST:LayoutPriceRows()
		ST:RefreshPriceViews()
		if NS.Print then NS.Print("Settings reset to defaults.") end
	end)
	self.btnResetSettings:SetPoint("LEFT", self.btnResetWindow, "RIGHT", 8, 0)

	local note2 = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	note2:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 16, 44)
	note2:SetPoint("RIGHT", right, "RIGHT", -16, 0)
	note2:SetJustifyH("LEFT")
	note2:SetTextColor(unpack(C.textMuted or C.bronze))
	note2:SetText("Changes apply right away and are saved for next time.")

	self:LayoutRows()
	f:SetScript("OnSizeChanged", function() ST:Layout() end)
	f:SetScript("OnShow", function() ST:Layout(); ST:Refresh() end)
	f:Hide()
	self:Layout()
	return f
end

function ST:SetChartMode(mode)
	if mode ~= "bars" and mode ~= "exact" then mode = "clean" end
	if NS.db then NS.db.dashChartMode = mode end
	local D = NS.DashboardTab
	if D then
		if D.SetChartMode then pcall(D.SetChartMode, D, mode)
		else D.chartMode = mode end
		if D.Refresh and not (D.frame and D.frame.IsShown and D.frame:IsShown()) then pcall(D.Refresh, D) end
		if D.frame and D.frame.IsShown and D.frame:IsShown() and D.Refresh then pcall(D.Refresh, D) end
	end
	self:Refresh()
end

local function Sync(cb)
	if not cb then return end
	cb:SetChecked(Get(cb.settingKey) and true or false)
end

function ST:Refresh()
	if not self.frame then return end
	Sync(self.cbEnabled)
	Sync(self.cbShift)
	Sync(self.cbPct)
	Sync(self.cbDash)
	Sync(self.cbMinimap)
	Sync(self.cbTSM)
	Sync(self.cbHeaderGold)
	Sync(self.cbUmbralScan)
	Sync(self.cbAHQueue)
	Sync(self.cbProfQueue)
	Sync(self.cbProfOverlay)
	Sync(self.cbVendorBuy)
	Sync(self.cbProfitPct)
	Sync(self.cbIncludeAlts)
	Sync(self.cbAltMail)
	if self.cbAltMail then
		local altsOn = Get("includeAlts") ~= false
		if self.cbAltMail.SetEnabled then self.cbAltMail:SetEnabled(altsOn) end
		if self.cbAltMail.label then self.cbAltMail.label:SetTextColor(unpack(altsOn and C.text or C.textMuted or C.bronze)) end
	end
	local master = Get("tooltipEnabled") ~= false
	if self.cbShift.SetEnabled then self.cbShift:SetEnabled(master) end
	self.cbShift.label:SetTextColor(unpack(master and C.text or C.textMuted or C.bronze))
	for _, row in pairs(self.lineRows or {}) do
		local cb = row.check
		Sync(cb)
		if cb.SetEnabled then cb:SetEnabled(master) end
		if master then
			cb.label:SetTextColor(unpack(C.text))
			if cb.SetAlpha then cb:SetAlpha(1) end
		else
			cb.label:SetTextColor(unpack(C.textMuted or C.bronze))
			if cb.SetAlpha then cb:SetAlpha(0.55) end
		end
		row.handle:SetText(master and "|cff8f8472::|r" or "|cff5a5246::|r")
	end
	local saved = NS.db and NS.db.dashChartMode
	local mode = (saved == "bars" or saved == "exact") and saved or "clean"
	self.modeClean:SetActive(mode == "clean")
	self.modeExact:SetActive(mode == "exact")
	self.modeBars:SetActive(mode == "bars")
	if not self.drag then self:LayoutRows() end
	self:UpdatePreview()
	self:RefreshPriceSources()
	self:LayoutPriceSources()
	if self.realmLabel and NS.GetSelectedHouse then
		local info = NS.GetSelectedHouse()
		self.realmLabel:SetText("|cffc9a36bRealm:|r " .. (info and info.shortName or "Not selected"))
	end
	if self.btnRevertRealm and NS.GetPreviousHouse then
		local prev = NS.GetPreviousHouse()
		if prev then
			self.btnRevertRealm:Show()
		else
			self.btnRevertRealm:Hide()
		end
	end
end
