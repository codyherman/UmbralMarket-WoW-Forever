-- UI: Main resizable UmbralMarket window, bronze-and-gold header, tab bar, resize grip, and Umbral Market credit footer.
local _, NS = ...
local UI = {}
NS.UI = UI

local C = NS.C
local T = NS.Theme
local floor, max, min = math.floor, math.max, math.min

local DEFAULT_W, DEFAULT_H = 1080, 700
local MIN_W, MIN_H = 880, 580
local MAX_W, MAX_H = 1640, 1080

local function ClampSize(w, h)
	local sw = (UIParent and UIParent:GetWidth()) or MAX_W
	local sh = (UIParent and UIParent:GetHeight()) or MAX_H
	local maxW = max(MIN_W, min(MAX_W, floor(sw - 36)))
	local maxH = max(MIN_H, min(MAX_H, floor(sh - 36)))
	w = max(MIN_W, min(maxW, floor((w or DEFAULT_W) + 0.5)))
	h = max(MIN_H, min(maxH, floor((h or DEFAULT_H) + 0.5)))
	return w, h, maxW, maxH
end

function UI:Create()
	if self.frame then return self.frame end

	local f = T.CreateFrame("Frame", "UmbralMarketFrame", UIParent)
	self.frame = f
	local sz = NS.db and NS.db.windowSize
	local w, h, maxW, maxH = ClampSize(sz and sz[1], sz and sz[2])
	f:SetSize(w, h)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:SetResizable(true)
	if f.SetResizeBounds then
		f:SetResizeBounds(MIN_W, MIN_H, maxW, maxH)
	else
		if f.SetMinResize then f:SetMinResize(MIN_W, MIN_H) end
		if f.SetMaxResize then f:SetMaxResize(maxW, maxH) end
	end
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint()
		NS.db.windowPos = { point, relPoint, x, y }
	end)

	local pos = NS.db and NS.db.windowPos
	if pos then
		f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
	else
		f:SetPoint("CENTER")
	end

	T.SkinWindow(f)
	if f.SetToplevel then f:SetToplevel(true) end -- raise the whole window together when clicked
	tinsert(UISpecialFrames, "UmbralMarketFrame")
	f:Hide()

	-- Header bar
	local logo = f:CreateTexture(nil, "ARTWORK")
	logo:SetSize(26, 26)
	logo:SetPoint("TOPLEFT", 14, -12)
	logo:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
	logo:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("LEFT", logo, "RIGHT", 9, 5)
	title:SetText("|cfff3c95fUmbral|r |cfff3e9d7Market|r")

	local subtitle = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -1)
	subtitle:SetTextColor(unpack(C.bronze))
	self.subtitle = subtitle

	-- Main navigation tabs
	local tabDefs = {
		{ id = "overview", label = "Market Grid" },
		{ id = "bubble",   label = "Bubble Chart" },
		{ id = "crafts",   label = "Cooldowns & Crafts" },
		{ id = "raid",     label = "Raid Guide" },
		{ id = "favorites", label = "Favorites" }, -- v1.0.4: Favorites is its own top-level tab
	}
	self.tabBtns = {}
	-- v1.0.4: five tabs now; start a bit earlier and tighten gaps so Favorites clears the freshness text at min width
	local tx = 270
	for _, td in ipairs(tabDefs) do
		local tabId = td.id -- captured per tab
		local b = T.CreatePill(f, td.label, 26, function()
			UI:ShowTab(tabId)
		end)
		if tabId == "favorites" then
			local st = b:CreateTexture(nil, "OVERLAY")
			st:SetSize(13, 13)
			st:SetPoint("LEFT", 8, 0)
			st:SetTexture(NS.STAR_TEXTURE)
			b.star = st
			b.text:ClearAllPoints()
			b.text:SetPoint("LEFT", st, "RIGHT", 4, 0)
			b:SetWidth(math.max(52, (b.text:GetStringWidth() or 54) + 20) + 17) -- room for the star (width not laid out yet)
			NS.PaintStar(st, true, false)
		end
		b:SetPoint("TOPLEFT", tx, -34)
		tx = tx + b:GetWidth() + 4
		self.tabBtns[td.id] = b
	end

	-- Close button
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)
	-- BetterBags' UIPanelCloseButtonDefaultAnchors spot: 28x28 at TOPRIGHT 0, 3, above the border art
	close:SetSize(28, 28)
	close:ClearAllPoints()
	close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 3)
	if close.SetFrameLevel then close:SetFrameLevel((f:GetFrameLevel() or 1) + 4) end

	-- Freshness badge next to close button
	local fresh = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fresh:SetPoint("RIGHT", close, "LEFT", -8, 0)
	fresh:SetTextColor(unpack(C.textMuted))
	self.fresh = fresh

	-- Header divider
	local hdiv = f:CreateTexture(nil, "BORDER")
	hdiv:SetHeight(1)
	hdiv:SetPoint("TOPLEFT", 12, -46)
	hdiv:SetPoint("TOPRIGHT", -12, -46)
	hdiv:SetColorTexture(unpack(C.lineMed))
	-- the BetterBags metal title band already separates the header
	if rawget(f, "bbChrome") then hdiv:Hide() end

	-- Footer bar with mandatory Umbral Market credit
	local footer = CreateFrame("Frame", nil, f)
	footer:SetPoint("BOTTOMLEFT", 12, 8)
	footer:SetPoint("BOTTOMRIGHT", -24, 8)
	footer:SetHeight(18)

	local credit = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	credit:SetPoint("LEFT", 0, 0)
	-- v1.0.7: addon version in front of the credit (TOC version first, NS.version as fallback)
	local ver
	if C_AddOns and type(C_AddOns.GetAddOnMetadata) == "function" then
		local ok, v = pcall(C_AddOns.GetAddOnMetadata, NS.name or "UmbralMarket", "Version")
		if ok and type(v) == "string" and v ~= "" then ver = v end
	end
	if not ver and type(GetAddOnMetadata) == "function" then
		local ok, v = pcall(GetAddOnMetadata, NS.name or "UmbralMarket", "Version")
		if ok and type(v) == "string" and v ~= "" then ver = v end
	end
	ver = ver or NS.version or ""
	credit:SetText("|cfff3c95fv" .. ver .. "|r  |cff6e6354||r  |cffc9a36bData by Umbral Market (umbralmarket.com/forever)|r")
	UI.creditText = credit

	local hint = footer:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("RIGHT", 0, 0)
	hint:SetText("/um reset  |  Drag corner or column dividers to resize")

	-- BetterBags title band: "Umbral Market" goes inside the gold band; subtitle, tabs and freshness
	-- sit in a row below the band (top at -34), and the content starts under that row.
	if T.SetChromeTitle and T.SetChromeTitle(f, "Umbral Market") then
		logo:Hide()
		title:Hide()
		subtitle:ClearAllPoints()
		subtitle:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -40)
		fresh:ClearAllPoints()
		fresh:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -40)
	end

	-- Content area
	local content = CreateFrame("Frame", nil, f)
	content:SetPoint("TOPLEFT", 14, -68)
	content:SetPoint("BOTTOMRIGHT", -14, 30)
	self.content = content

	self.tabs = {
		overview = NS.OverviewTab:Create(content),
		bubble   = NS.BubbleTab:Create(content),
		crafts   = NS.CraftsTab:Create(content),
		raid     = NS.RaidTab:Create(content),
		favorites = NS.FavoritesTab:Create(content),
	}

	-- Bottom-right resize grip (double-click to reset)
	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(18, 18)
	grip:SetPoint("BOTTOMRIGHT", -4, 4)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetScript("OnMouseDown", function(_, btn)
		if btn == "LeftButton" then f:StartSizing("BOTTOMRIGHT") end
	end)
	grip:SetScript("OnMouseUp", function()
		f:StopMovingOrSizing()
		NS.db.windowSize = { floor(f:GetWidth() + 0.5), floor(f:GetHeight() + 0.5) }
	end)
	grip:SetScript("OnDoubleClick", function()
		NS.ResetLayout()
		NS.Print("Layout reset to default size.")
	end)
	grip:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Drag to resize window")
		GameTooltip:AddLine("Double-click to reset layout", 0.7, 0.7, 0.7)
		GameTooltip:Show()
	end)
	grip:SetScript("OnLeave", function() GameTooltip:Hide() end)

	self:UpdateHeaderMeta()
	return f
end

function UI:UpdateHeaderMeta()
	local meta = NS.Engine.meta or {}
	local label = meta.label or "Roleplay PvP"
	local faction = (meta.faction or "alliance"):gsub("^%l", string.upper)
	local house = meta.house or 123
	if self.subtitle then
		self.subtitle:SetText(string.format("US %s · %s (House %d)", label, faction, house))
	end
	if self.fresh then
		local ts = meta.scanned or meta.ts or meta.generatedAt or 0
		self.fresh:SetText("Synced " .. NS.FormatAgo(ts))
	end
end

function UI:ShowTab(tabId)
	if not self.frame then self:Create() end
	if not NS.Engine.ready then NS.Engine:Build() end
	tabId = tabId or NS.db.activeTab or "overview"
	if not self.tabs[tabId] then tabId = "overview" end
	NS.db.activeTab = tabId

	for id, b in pairs(self.tabBtns) do b:SetActive(id == tabId) end
	for id, pane in pairs(self.tabs) do pane:SetShown(id == tabId) end

	self:UpdateHeaderMeta()
	self.frame:Show()

	if tabId == "overview" then NS.OverviewTab:Refresh()
	elseif tabId == "bubble" then NS.BubbleTab:Refresh()
	elseif tabId == "crafts" then NS.CraftsTab:Refresh()
	elseif tabId == "raid" then NS.RaidTab:Refresh()
	elseif tabId == "favorites" then NS.FavoritesTab:Refresh() end
end

function UI:Toggle()
	if not self.frame then self:Create() end
	if self.frame:IsShown() then
		self.frame:Hide()
	else
		self:ShowTab(NS.db.activeTab or "overview")
	end
end

function UI:ApplyResetLayout()
	if not self.frame then return end
	local w, h = ClampSize(DEFAULT_W, DEFAULT_H)
	self.frame:SetSize(w, h)
	self.frame:ClearAllPoints()
	self.frame:SetPoint("CENTER")
	if NS.OverviewTab and NS.OverviewTab.frame then
		NS.OverviewTab:LayoutTiles()
		NS.OverviewTab:LayoutColumns()
		NS.OverviewTab:RenderVisibleRows()
	end
end
