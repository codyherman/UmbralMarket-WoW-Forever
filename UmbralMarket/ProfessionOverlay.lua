-- ProfessionOverlay: UmbralMarket profit badges inside Blizzard's profession window and at profession trainers.
-- WoW Forever 1.60.1 uses the retail-style ProfessionsFrame (RecipeList.ScrollBox, CraftingPage.SchematicForm)
-- and the retail ClassTrainerFrame (ScrollBox). Rows are decorated through each ScrollBox's own
-- OnInitializedFrame callback (after Blizzard initialises the row), never by wrapping Blizzard mixins.
local _, NS = ...
local PO = {}
NS.ProfessionOverlay = PO

local floor = math.floor

local function Setting(key)
	if NS.GetSetting then return NS.GetSetting(key) end
	return true
end

local function Enabled()
	return Setting("showProfessionOverlay") ~= false
end

local function PlainMoney(copper)
	local txt = NS.FormatMoney and NS.FormatMoney(math.abs(copper or 0), true) or tostring(copper)
	return (txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function Signed(v)
	if type(v) ~= "number" then return "|cff6e6354--|r" end
	if v > 0 then return "|cff4fd18b+" .. PlainMoney(v) .. "|r" end
	if v < 0 then return "|cfff06458-" .. PlainMoney(v) .. "|r" end
	return PlainMoney(0)
end

-- ---------------------------------------------------------------------------
-- Recipe lookup: UmbralMarket craft rows (already priced with live scan / vendor net by CraftsTab)
-- ---------------------------------------------------------------------------
local function AllRows()
	local CT = NS.CraftsTab
	if not (CT and CT.GetAllRows) then return {} end
	local ok, rows = pcall(CT.GetAllRows, CT)
	return (ok and type(rows) == "table") and rows or {}
end

-- opts.vendorNet: use the Crafts tab's current pricing (default). Rows are refreshed lazily.
local priced = false
local function EnsurePriced()
	local CT = NS.CraftsTab
	if priced or not CT then return end
	priced = true
	if CT.ApplyVendorNet and CT.GetCraftFilters then
		local ok, f = pcall(CT.GetCraftFilters, CT)
		pcall(CT.ApplyVendorNet, CT, AllRows(), ok and type(f) == "table" and f.vendorNet == true)
	end
end
function PO:Invalidate() priced = false end

function PO:FindRow(recipeID, itemID, name)
	EnsurePriced()
	recipeID = tonumber(recipeID)
	itemID = tonumber(itemID)
	local byName
	for _, r in ipairs(AllRows()) do
		if recipeID and (r.recipeId == recipeID or r.spell == recipeID) then return r end
		if itemID and r.id == itemID then return r end
		if name and not byName and (r.name == name or r.prodName == name) then byName = r end
	end
	return byName
end

-- Profit summary for a recipe: { profit, margin, matsCost, sellNet, row } or nil
function PO:GetProfit(recipeID, itemID, name)
	local r = self:FindRow(recipeID, itemID, name)
	if not r then
		-- schematic output item fallback
		if recipeID and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
			local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
			if ok and type(sch) == "table" and sch.outputItemID then r = self:FindRow(nil, sch.outputItemID, sch.name) end
		end
	end
	if not r or type(r.profit) ~= "number" then return nil end
	local sellNet = r.sellTotal and (r.soldToVendor and r.sellTotal or floor(r.sellTotal * 0.95 + 0.5)) or nil
	return { profit = r.profit, margin = r.margin, matsCost = r.matsCost, sellNet = sellNet, row = r }
end

function PO:SummaryText(p)
	if not p then return nil end
	local pct = type(p.margin) == "number" and string.format(" (%+.0f%%)", p.margin * 100) or ""
	return "|cffc9a36bCost:|r " .. (p.matsCost and NS.FormatMoney(p.matsCost, true) or "--")
		.. "  |cff6e6354·|r  |cffc9a36bSell (net):|r " .. (p.sellNet and NS.FormatMoney(p.sellNet, true) or "--")
		.. "  |cff6e6354·|r  |cffc9a36bProfit:|r " .. Signed(p.profit) .. pct
end

-- ---------------------------------------------------------------------------
-- Profession window recipe list + schematic
-- ---------------------------------------------------------------------------
local function NodeRecipeInfo(node)
	if type(node) ~= "table" then return nil end
	local data = node
	if type(node.GetData) == "function" then
		local ok, d = pcall(node.GetData, node)
		if ok and type(d) == "table" then data = d end
	end
	return data.recipeInfo or (data.recipeID and data) or nil
end

function PO:UpdateRecipeRow(row, node)
	if not row or not row.Label then return end
	local info = NodeRecipeInfo(node)
	if not row.umProfit then
		local tag = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		tag:SetJustifyH("RIGHT")
		tag:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		if tag.SetWordWrap then tag:SetWordWrap(false) end
		row.umProfit = tag
	end
	local tag = row.umProfit
	if not Enabled() or not info or not info.recipeID then tag:Hide(); return end
	local p = self:GetProfit(info.recipeID, info.outputItemID, info.name)
	if not p then tag:Hide(); return end
	tag:SetText(Signed(p.profit))
	tag:ClearAllPoints()
	if row.LockedIcon and row.LockedIcon.IsShown and row.LockedIcon:IsShown() then
		tag:SetPoint("RIGHT", row.LockedIcon, "LEFT", -2, 0)
	else
		tag:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	end
	tag:Show()
	-- keep the recipe name from running under the badge
	if row.Label.GetStringWidth and row.GetWidth then
		local w = (row:GetWidth() or 0) - 110
		if w > 30 and (row.Label:GetStringWidth() or 0) > w then row.Label:SetWidth(w) end
	end
end

function PO:UpdateSchematic(form, recipeInfo)
	if not form then return end
	if not form.umSummary then
		local fs = form:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("BOTTOM", form, "BOTTOM", 0, 8)
		fs:SetJustifyH("CENTER")
		if fs.SetWordWrap then fs:SetWordWrap(false) end
		form.umSummary = fs
	end
	local fs = form.umSummary
	local info = recipeInfo
	if not info and type(form.GetRecipeInfo) == "function" then
		local ok, i = pcall(form.GetRecipeInfo, form)
		if ok then info = i end
	end
	if not Enabled() or type(info) ~= "table" or not info.recipeID then fs:Hide(); return end
	local p = self:GetProfit(info.recipeID, info.outputItemID, info.name)
	local txt = self:SummaryText(p)
	if not txt then fs:Hide(); return end
	fs:SetText(txt)
	fs:Show()
end

function PO:RefreshProfession()
	local pf = rawget(_G, "ProfessionsFrame")
	local page = pf and pf.CraftingPage
	if not page then return end
	local list = page.RecipeList
	if list and list.ScrollBox and type(list.ScrollBox.ForEachFrame) == "function" then
		list.ScrollBox:ForEachFrame(function(frame, elementData) PO:UpdateRecipeRow(frame, elementData) end)
	end
	if page.SchematicForm then self:UpdateSchematic(page.SchematicForm, nil) end
end

function PO:SetupProfession()
	if self.profReady then return end
	local pf = rawget(_G, "ProfessionsFrame")
	local page = pf and pf.CraftingPage
	if not (page and page.SchematicForm and page.RecipeList and page.RecipeList.ScrollBox) then return end
	local scrollBox = page.RecipeList.ScrollBox
	local initEvent = ScrollBoxListMixin and ScrollBoxListMixin.Event and ScrollBoxListMixin.Event.OnInitializedFrame
	if initEvent and type(scrollBox.RegisterCallback) == "function" then
		pcall(scrollBox.RegisterCallback, scrollBox, initEvent, function(_, frame, elementData)
			PO:UpdateRecipeRow(frame, elementData)
		end, PO)
	end
	if hooksecurefunc and type(page.SchematicForm.Init) == "function" then
		pcall(hooksecurefunc, page.SchematicForm, "Init", function(form, recipeInfo)
			PO:UpdateSchematic(form, recipeInfo)
		end)
	end
	self.profReady = true
	self:RefreshProfession()
end

-- ---------------------------------------------------------------------------
-- Profession trainer (ClassTrainerFrame)
-- ---------------------------------------------------------------------------
local function TrainerService(index)
	local s = { index = index }
	if type(GetTrainerServiceInfo) == "function" then
		local ok, name, stype = pcall(GetTrainerServiceInfo, index)
		if ok then s.name, s.type = name, stype end
	end
	if type(GetTrainerServiceItemLink) == "function" then
		local ok, link = pcall(GetTrainerServiceItemLink, index)
		if ok and type(link) == "string" then
			s.itemID = tonumber(link:match("item:(%d+)"))
			s.spellID = tonumber(link:match("spell:(%d+)") or link:match("enchant:(%d+)"))
		end
	end
	return s
end

function PO:UpdateTrainerRow(button)
	if not button or not button.money or not button.subText then return end -- category headers
	if not button.umTrainerTag then
		local tag = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		tag:SetJustifyH("RIGHT")
		tag:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -8, 7)
		if tag.SetWordWrap then tag:SetWordWrap(false) end
		button.umTrainerTag = tag
	end
	local tag = button.umTrainerTag
	button.umProfit = nil
	local index = type(button.GetID) == "function" and button:GetID() or nil
	local tradeskill = type(IsTradeskillTrainer) ~= "function" or IsTradeskillTrainer()
	if not Enabled() or not tradeskill or not index or index <= 0 then tag:Hide(); return end
	local s = TrainerService(index)
	if not s.name or s.type == "header" then tag:Hide(); return end
	local p = self:GetProfit(s.spellID, s.itemID, s.name)
	if not p then tag:Hide(); return end
	button.umProfit = p
	button.umServiceName = s.name
	tag:SetText(Signed(p.profit))
	tag:Show()
end

function PO:RefreshTrainer()
	local f = rawget(_G, "ClassTrainerFrame")
	if not (f and f.ScrollBox and type(f.ScrollBox.ForEachFrame) == "function") then return end
	if f.IsShown and not f:IsShown() then return end
	f.ScrollBox:ForEachFrame(function(frame) PO:UpdateTrainerRow(frame) end)
end

function PO:SetupTrainer()
	if self.trainerReady then return end
	local f = rawget(_G, "ClassTrainerFrame")
	if not (f and f.ScrollBox) then return end
	local initEvent = ScrollBoxListMixin and ScrollBoxListMixin.Event and ScrollBoxListMixin.Event.OnInitializedFrame
	if initEvent and type(f.ScrollBox.RegisterCallback) == "function" then
		pcall(f.ScrollBox.RegisterCallback, f.ScrollBox, initEvent, function(_, frame) PO:UpdateTrainerRow(frame) end, PO)
	end
	self.trainerReady = true
end

function PO:InstallTrainerTooltip()
	if self.tooltipReady or not GameTooltip then return end
	local function add(tooltip)
		local owner = tooltip.GetOwner and tooltip:GetOwner()
		if owner and owner.umProfit then
			tooltip:AddLine(" ")
			tooltip:AddLine("|cfff3c95fUmbral Market|r")
			tooltip:AddLine(PO:SummaryText(owner.umProfit))
			tooltip:Show()
		end
	end
	if GameTooltip.SetTrainerService and hooksecurefunc then
		pcall(hooksecurefunc, GameTooltip, "SetTrainerService", function(tooltip) pcall(add, tooltip) end)
		self.tooltipReady = true
	end
end

function PO:ApplyVisibility()
	self:Invalidate()
	self:RefreshProfession()
	self:RefreshTrainer()
end

if type(CreateFrame) == "function" then
	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRAINER_SHOW", "TRAINER_UPDATE" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event, arg1)
		if event == "ADDON_LOADED" then
			if arg1 == "Blizzard_Professions" then PO:SetupProfession() end
			if arg1 == "Blizzard_TrainerUI" then PO:SetupTrainer() end
		elseif event == "PLAYER_LOGIN" then
			PO:SetupProfession(); PO:SetupTrainer(); PO:InstallTrainerTooltip()
		elseif event == "TRADE_SKILL_SHOW" then
			PO:Invalidate(); PO:SetupProfession(); PO:RefreshProfession()
		elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
			PO:Invalidate(); PO:SetupTrainer(); PO:InstallTrainerTooltip(); PO:RefreshTrainer()
		end
	end)
	PO.watcher = ev
end
