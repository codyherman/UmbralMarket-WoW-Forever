-- RaidTab: Raid Consumables & Raid Night Guide powered by live /api/forever/raid-cost data.
-- Supports all 13 roles (defaults to Caster DPS), Relaxed vs Progress nights, optional toggles
-- (Flask, Rune, Healing Potion), cheapest-alternative selection, and 10/20/40-man raid split totals.
local _, NS = ...
local RT = {}
NS.RaidTab = RT

local C = NS.C
local T = NS.Theme
local floor, max = math.floor, math.max

function RT:Create(parent)
	if self.frame then return self.frame end
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	self.frame = f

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
	nightLbl:SetText("NIGHT MODE:")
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

	-- 3) Right-side Summary & Raid Group Split Card (300px wide)
	local side = T.CreateFrame("Frame", nil, f)
	side:SetPoint("TOPRIGHT", ctrl, "BOTTOMRIGHT", 0, -8)
	side:SetPoint("BOTTOMRIGHT", 0, 0)
	side:SetWidth(306)
	T.SkinPanel(side, true)
	self.side = side

	local k1 = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	k1:SetPoint("TOPLEFT", 14, -12)
	k1:SetText("PER RAID NIGHT (2 HOURS)")
	k1:SetTextColor(unpack(C.bronze))

	self.roleTitle = side:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	self.roleTitle:SetPoint("TOPLEFT", 14, -28)
	self.roleTitle:SetTextColor(unpack(C.text))

	self.totalVal = side:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	self.totalVal:SetPoint("TOPLEFT", 14, -52)

	self.totalSub = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	self.totalSub:SetPoint("TOPLEFT", 14, -82)
	self.totalSub:SetTextColor(unpack(C.textMuted))

	local div1 = side:CreateTexture(nil, "BORDER")
	div1:SetHeight(1)
	div1:SetPoint("TOPLEFT", 12, -104)
	div1:SetPoint("TOPRIGHT", -12, -104)
	div1:SetColorTexture(unpack(C.lineMed))

	local k2 = side:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	k2:SetPoint("TOPLEFT", 14, -114)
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
		return fs
	end
	HdrText("Consumable (cheapest alt auto-picked)", "LEFT", 10, "LEFT")
	HdrText("Qty", "RIGHT", -196, "RIGHT")
	HdrText("Unit Price", "RIGHT", -104, "RIGHT")
	HdrText("Line Cost", "RIGHT", -66, "RIGHT")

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
		row:Hide()
		self.rows[i] = row
	end

	return f
end

function RT:EnsureRoleButtons()
	if not self.roleBox then return end
	self.roleBtns = self.roleBtns or {}
	if next(self.roleBtns) ~= nil then return end
	local roles = (NS.Engine.raidCost and NS.Engine.raidCost.roles) or {}
	if #roles == 0 then return end
	local rx, ry = 8, -6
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
	end
end

function RT:EnsureGroupButtons()
	if not self.side then return end
	self.groupBtns = self.groupBtns or {}
	if next(self.groupBtns) ~= nil then return end
	local raids = (NS.Engine.raidCost and NS.Engine.raidCost.group and NS.Engine.raidCost.group.raids) or {}
	if #raids == 0 then return end
	local gx = 12
	for _, rd in ipairs(raids) do
		local b = T.CreatePill(self.side, rd.label .. " (" .. rd.size .. ")", 21, function()
			NS.db.raidGroup = rd.id
			RT:Refresh()
		end)
		b:SetPoint("TOPLEFT", gx, -132)
		gx = gx + b:GetWidth() + 4
		self.groupBtns[rd.id] = b
	end
end

local function ClearRaidDisplay(self, msg)
	self.lastResult = nil
	for _, row in ipairs(self.rows or {}) do if row then row.lineData = nil; row:Hide() end end
	if self.roleTitle then self.roleTitle:SetText("") end
	if self.totalVal then self.totalVal:SetText("--") end
	if self.totalSub then self.totalSub:SetText(msg or "No price data for the selected auction house yet.") end
	if self.groupTotal then self.groupTotal:SetText("") end
	if self.groupList then self.groupList:SetText("") end
end

function RT:Refresh()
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

	self.roleTitle:SetText(res.role.label .. "  |cff978a73(" .. (nightMode == "progress" and "Progress" or "Relaxed") .. ")|r")
	self.totalVal:SetText(NS.FormatMoney(res.total))
	-- Label with the active house: the snapshot's own house, else the selected house
	local house = NS.Engine.meta and tonumber(NS.Engine.meta.house) or nil
	if not house and NS.GetSelectedHouse then
		local okSel, sel = pcall(NS.GetSelectedHouse)
		if okSel and type(sel) == "table" then house = tonumber(sel.house) end
	end
	if house and house > 0 then
		self.totalSub:SetText(string.format("%d of %d active lines priced live (House %d)", res.listedCount, res.neededCount, house))
	else
		self.totalSub:SetText(string.format("%d of %d active lines priced live", res.listedCount, res.neededCount))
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
			row.nameTxt:SetText(NS.QualityName(ld.chosen.name, ld.chosen.q) .. tag)
			row.effTxt:SetText(ld.chosen.effect or "")
			row.qtyTxt:SetText(ld.enabled and ("x" .. tostring(ld.qty)) or ("|cff6e6354(x" .. tostring(ld.qty) .. ")|r"))
			row.unitTxt:SetText(NS.FormatMoney(ld.unit, true))
			row.subTxt:SetText(ld.enabled and NS.FormatMoney(ld.subtotal, true) or "|cff6e6354--|r")
			if row.queueBtn and NS.CraftQueue then
				local craftable = NS.CraftQueue:FindCraftForItem(ld.chosen.id) ~= nil
				row.queueBtn.text:SetText(craftable and "Queue" or "+ AH")
				row.queueBtn:SetShown((ld.qty or 0) > 0)
			end
			row:SetAlpha(ld.enabled and 1.0 or 0.45)
			row:Show()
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
		local roleMap = {}
		for _, r in ipairs(NS.Engine.raidCost.roles or {}) do roleMap[r.id] = r.group_label or r.label end
		for rid, count in pairs(activeRaid.split or {}) do
			if count and count > 0 then
				local rr = NS.Engine:ComputeRaidRole(rid, nightMode, opt)
				local per = rr and rr.total or 0
				local sub = per * count
				grandTotal = grandTotal + sub
				lines[#lines + 1] = string.format(
					"|cffcdbfa7%dx %s:|r  %s  |cff978a73(%s ea)|r",
					count, roleMap[rid] or rid, NS.FormatMoney(sub, true), NS.FormatMoney(per, true)
				)
			end
		end
		table.sort(lines)
		self.groupTotal:SetText("|cfff3c95fRaid Total:|r " .. NS.FormatMoney(grandTotal))
		self.groupList:SetText(table.concat(lines, "\n"))
	else
		if self.groupTotal then self.groupTotal:SetText("") end
		if self.groupList then self.groupList:SetText("") end
	end
end
