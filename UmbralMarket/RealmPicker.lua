-- RealmPicker: first-launch and Settings modal to choose WoW Forever region, realm type, and faction.
-- Matches BetterBags Classic gold beveled styling via Theme.SkinWindow / Theme.SkinPanel / Theme.CreatePill.
-- Data by Umbral Market (https://umbralmarket.com/forever)
local _, NS = ...
local RP = {}
NS.RealmPicker = RP

local C = NS.C
local T = NS.Theme

local WIN_W, WIN_H = 460, 384
local MUTED = "|cff8f8472"
local GREEN = "|cff8fd494"

local function MakeSectionLabel(parent, text, y)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 20, y)
	fs:SetTextColor(unpack(C.bronze))
	fs:SetText(text)
	return fs
end

function RP:Create()
	if self.frame then return self.frame end
	if type(CreateFrame) ~= "function" then return nil end

	local f = T.CreateFrame("Frame", "UmbralMarketRealmPickerFrame", UIParent)
	f:SetSize(WIN_W, WIN_H)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 30)
	f:SetFrameStrata("DIALOG")
	if f.SetToplevel then f:SetToplevel(true) end
	if f.SetClampedToScreen then f:SetClampedToScreen(true) end
	f:EnableMouse(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)

	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetScript("OnClick", function() RP:Close(true) end)
	T.SkinWindow(f, { title = "Tradewind — Select Realm", close = close })

	if UISpecialFrames then
		local found = false
		for _, n in ipairs(UISpecialFrames) do
			if n == "UmbralMarketRealmPickerFrame" then found = true; break end
		end
		if not found then table.insert(UISpecialFrames, "UmbralMarketRealmPickerFrame") end
	end

	-- Escape (UISpecialFrames) and any other Hide() bypass the X button, so treat an
	-- external hide exactly like closing: on first launch the preselected house is saved.
	f:SetScript("OnHide", function(self)
		-- OnHide also fires when a parent (UIParent) is hidden, e.g. Alt-Z or a cinematic,
		-- while this frame is still shown. Only a real hide of the picker counts as a close.
		if self:IsShown() then return end
		if not RP.closing then RP:Close(true) end
	end)

	local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	sub:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -34)
	sub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -20, -34)
	sub:SetJustifyH("LEFT")
	if sub.SetWordWrap then sub:SetWordWrap(true) end
	sub:SetTextColor(unpack(C.text))
	sub:SetText("Choose your WoW Forever region, realm type, and faction (saved per character).")
	self.subtitle = sub

	-- 1. Region
	self.lblRegion = MakeSectionLabel(f, "Region", -72)
	self.regionBtns = {}
	local rx = 20
	for _, r in ipairs(NS.REALM_REGIONS or {}) do
		local rid = r.id
		local b = T.CreatePill(f, r.label, 24, function() RP:Select(rid, nil, nil) end)
		b:SetWidth(96)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", rx, -90)
		self.regionBtns[rid] = b
		rx = rx + 102
	end

	-- 2. Realm Type
	self.lblSet = MakeSectionLabel(f, "Realm Type", -126)
	self.setBtns = {}
	local setWidths = { A = 86, B = 86, D = 108, E = 122 }
	local sx = 20
	for _, s in ipairs(NS.REALM_SETS or {}) do
		local sid = s.id
		local w = setWidths[sid] or 96
		local b = T.CreatePill(f, s.label, 24, function() RP:Select(nil, sid, nil) end)
		b:SetWidth(w)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", sx, -144)
		self.setBtns[sid] = b
		sx = sx + w + 6
	end

	-- 3. Faction
	self.lblFaction = MakeSectionLabel(f, "Faction", -180)
	self.factionBtns = {}
	local fx = 20
	for _, fac in ipairs(NS.REALM_FACTIONS or {}) do
		local fid = fac.id
		local b = T.CreatePill(f, fac.label, 24, function() RP:Select(nil, nil, fid) end)
		b:SetWidth(120)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", fx, -198)
		self.factionBtns[fid] = b
		fx = fx + 126
	end

	-- Preview card
	local card = T.CreateFrame("Frame", nil, f)
	T.SkinPanel(card, true)
	card:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -236)
	card:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -236)
	card:SetHeight(68)
	self.previewCard = card

	local pTitle = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	pTitle:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -10)
	pTitle:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -10)
	pTitle:SetJustifyH("LEFT")
	self.previewTitle = pTitle

	local pStatus = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	pStatus:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -30)
	pStatus:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -30)
	pStatus:SetJustifyH("LEFT")
	self.previewStatus = pStatus

	local pHint = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	pHint:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -48)
	pHint:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, -48)
	pHint:SetJustifyH("LEFT")
	pHint:SetTextColor(unpack(C.textMuted or C.bronze))
	pHint:SetText("You can change or revert this anytime in Settings (or /um realm).")
	self.previewHint = pHint

	-- Action buttons
	self.btnConfirm = T.CreatePill(f, "Confirm & Load", 26, function() RP:Confirm() end)
	self.btnConfirm:SetWidth(148)
	self.btnConfirm:SetActive(true)

	self.btnRevert = T.CreatePill(f, "Revert", 26, function() RP:Revert() end)
	self.btnRevert:SetWidth(116)

	self.btnCancel = T.CreatePill(f, "Cancel", 26, function() RP:Close(true) end)
	self.btnCancel:SetWidth(86)

	-- Attribution footer
	local credit = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	credit:SetPoint("BOTTOM", f, "BOTTOM", 0, 10)
	credit:SetTextColor(unpack(C.textMuted or C.bronze))
	credit:SetText("Unofficial addon · Data by Umbral Market (umbralmarket.com/forever)")
	self.credit = credit

	f:Hide()
	self.frame = f
	return f
end

function RP:LayoutButtons()
	if not self.frame then return end
	local showRevert = (not self.firstLaunch) and (NS.GetPreviousHouse and NS.GetPreviousHouse() ~= nil)
	local showCancel = not self.firstLaunch

	self.btnConfirm:ClearAllPoints()
	self.btnRevert:ClearAllPoints()
	self.btnCancel:ClearAllPoints()

	if showRevert and showCancel then
		self.btnConfirm:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", 48, 32)
		self.btnRevert:SetPoint("LEFT", self.btnConfirm, "RIGHT", 8, 0)
		self.btnCancel:SetPoint("LEFT", self.btnRevert, "RIGHT", 8, 0)
		self.btnRevert:Show()
		self.btnCancel:Show()
	elseif showCancel then
		self.btnConfirm:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", 108, 32)
		self.btnCancel:SetPoint("LEFT", self.btnConfirm, "RIGHT", 10, 0)
		self.btnRevert:Hide()
		self.btnCancel:Show()
	else
		self.btnConfirm:SetPoint("BOTTOM", self.frame, "BOTTOM", 0, 32)
		self.btnRevert:Hide()
		self.btnCancel:Hide()
	end
end

function RP:UpdateView()
	if not self.frame then return end
	for id, b in pairs(self.regionBtns or {}) do b:SetActive(id == self.selRegion) end
	for id, b in pairs(self.setBtns or {}) do b:SetActive(id == self.selSet) end
	for id, b in pairs(self.factionBtns or {}) do b:SetActive(id == self.selFaction) end

	local info = NS.GetHouseInfo and NS.GetHouseInfo(self.selRegion, self.selSet, self.selFaction)
	if info then
		self.previewTitle:SetText("|cfff3c95f" .. info.displayName .. "|r")
		local st = NS.GetHouseDataStatus and NS.GetHouseDataStatus(info.key) or { label = "Snapshot", ts = 0 }
		local ago = (st.ts and st.ts > 0 and NS.FormatAgo) and (" · synced " .. NS.FormatAgo(st.ts)) or ""
		local col = (st.source == "live") and GREEN or MUTED
		self.previewStatus:SetText(col .. st.label .. ago .. "|r")
	end

	local prev = NS.GetPreviousHouse and NS.GetPreviousHouse()
	if prev and self.btnRevert and self.btnRevert.label then
		self.btnRevert.label:SetText("Revert")
	end
	if self.btnConfirm and self.btnConfirm.label then
		self.btnConfirm.label:SetText(self.firstLaunch and "Confirm & Load" or "Apply Realm")
	end
	self:LayoutButtons()
end

function RP:Select(region, set, faction)
	if region then self.selRegion = region end
	if set then self.selSet = set end
	if faction then self.selFaction = faction end
	self:UpdateView()
end

function RP:Open(opts)
	opts = opts or {}
	if not self.frame then self:Create() end
	if not self.frame then return end

	self.firstLaunch = opts.firstLaunch and true or false
	local init
	if self.firstLaunch and NS.GetInitialPickerDefaults then
		init = NS.GetInitialPickerDefaults()
	else
		local cur = NS.GetSelectedHouse and NS.GetSelectedHouse()
		local det = NS.DetectRealmDefaults and NS.DetectRealmDefaults() or {}
		init = {
			region = cur and cur.region or det.region or "us",
			set = cur and cur.set or det.set or "E",
			faction = cur and cur.faction or det.faction or "alliance",
			fromExisting = false,
			regionDetected = det.regionDetected,
			setDetected = det.setDetected,
			factionDetected = det.factionDetected,
		}
	end

	self.selRegion = init.region or "us"
	self.selSet = init.set or "E"
	self.selFaction = init.faction or "alliance"

	if self.lblRegion then
		self.lblRegion:SetText(init.regionDetected and ("Region  " .. GREEN .. "(detected)|r") or "Region")
	end
	if self.lblSet then
		self.lblSet:SetText(init.setDetected and ("Realm Type  " .. GREEN .. "(detected)|r") or "Realm Type")
	end
	if self.lblFaction then
		self.lblFaction:SetText(init.factionDetected and ("Faction  " .. GREEN .. "(detected)|r") or "Faction")
	end

	if self.subtitle then
		if self.firstLaunch and init.fromExisting then
			self.subtitle:SetText("Your current auction house is preselected below. Confirm to keep it, or pick another realm.")
		elseif self.firstLaunch then
			self.subtitle:SetText("Welcome! Select your WoW Forever region, realm type, and faction to load its auction house data.")
		else
			self.subtitle:SetText("Switch your WoW Forever region, realm type, or faction. Prices and charts refresh right away.")
		end
	end

	self:UpdateView()
	self.frame:Show()
end

function RP:Confirm()
	local ok = NS.SwitchHouse and NS.SwitchHouse(self.selRegion, self.selSet, self.selFaction)
	self:HideFrame()
	self.firstLaunch = false
	return ok
end

function RP:Revert()
	local ok = NS.RevertHouse and NS.RevertHouse()
	self:HideFrame()
	self.firstLaunch = false
	return ok
end

-- Hides the frame without re-entering RP:Close through the OnHide handler.
function RP:HideFrame()
	if not self.frame then return end
	self.closing = true
	self.frame:Hide()
	self.closing = false
end

function RP:Close(fromCancel)
	self:HideFrame()
	-- If closed on first launch via X/Escape, persist the preselected house silently so it doesn't nag on every login.
	if fromCancel and self.firstLaunch and NS.NeedsRealmPicker and NS.NeedsRealmPicker() and NS.SwitchHouse then
		NS.SwitchHouse(self.selRegion, self.selSet, self.selFaction, { silent = true })
	end
	self.firstLaunch = false
end

function RP:IsShown()
	return self.frame and self.frame.IsShown and self.frame:IsShown() and true or false
end
