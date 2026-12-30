-- ProfessionOverlay: UmbralMarket profit badges inside Blizzard's profession window and at profession trainers.
-- WoW Forever 1.60.1 uses the retail-style ProfessionsFrame (RecipeList.ScrollBox, CraftingPage.SchematicForm)
-- and the retail ClassTrainerFrame (ScrollBox). Rows are decorated through each ScrollBox's own
-- OnInitializedFrame callback (after Blizzard initialises the row), never by wrapping Blizzard mixins.
local _, NS = ...
local PO = {}
NS.ProfessionOverlay = PO

local floor = math.floor
local SummaryCoins

local function Setting(key)
	if NS.GetSetting then return NS.GetSetting(key) end
	return true
end

local function Enabled()
	return Setting("showProfessionOverlay") ~= false
end

local function PlainMoney(copper)
	local txt = NS.FormatMoney and NS.FormatMoney(math.abs(copper or 0), true) or tostring(copper)
	-- Strip colour codes only: the |T...|t gold / silver / copper coin icons must stay (signed profits
	-- used to lose them here, leaving "+21 57" as "+21 57" with blank gaps).
	return (tostring(txt):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function Signed(v)
	if type(v) ~= "number" then return "|cff6e6354--|r" end
	if v > 0 then return "|cff4fd18b+" .. PlainMoney(v) .. "|r" end
	if v < 0 then return "|cfff06458-" .. PlainMoney(v) .. "|r" end
	return PlainMoney(0)
end

-- ---------------------------------------------------------------------------
-- Recipe lookup: O(1) indexed + cached profit lookup over CraftsTab rows.
-- Previously FindRow called CraftsTab:GetAllRows() (allocating + scanning all
-- 2,400+ recipes) on every row update, scroll, and click. Now we build the
-- index ONCE per price/filter change and cache per-recipe profit results.
-- ---------------------------------------------------------------------------
local indexReady = false
local cachedScan, cachedVendorNet, cachedPsSig
-- bySpellId: WoW spell id (r.spell) -> row. On WoW Forever, Blizzard's recipeInfo.recipeID IS the spell id.
-- byRowId: UmbralData internal row id (r.recipeId) -> row. Kept separate: internal ids collide with
-- unrelated recipes' spell ids (e.g. Shadoweave Mask id=6617 vs Rage Potion spell=6617).
local bySpellId, byRowId, byItemId, byName = {}, {}, {}, {}
local outputShared = {}
local profitCache = {}
local FALSE_SENTINEL = {}

local function CurrentPriceVersion()
	local scan = (NS.UmbralScan and type(NS.UmbralScan.GetLastScan) == "function") and (NS.UmbralScan:GetLastScan() or 0) or 0
	local CT = NS.CraftsTab
	local vendorNet = false
	if CT and type(CT.GetCraftFilters) == "function" then
		local ok, f = pcall(CT.GetCraftFilters, CT)
		if ok and type(f) == "table" then vendorNet = f.vendorNet == true end
	end
	local ps = NS.db and NS.db.priceSources
	local psSig = (type(ps) == "table") and table.concat(ps, ",") or "default"
	return scan, vendorNet, psSig
end

local function EnsureIndex()
	local CT = NS.CraftsTab
	if not CT then return end
	local scan, vendorNet, psSig = CurrentPriceVersion()
	if indexReady and scan == cachedScan and vendorNet == cachedVendorNet and psSig == cachedPsSig then
		return
	end
	indexReady = true
	cachedScan, cachedVendorNet, cachedPsSig = scan, vendorNet, psSig
	bySpellId, byRowId, byItemId, byName = {}, {}, {}, {}
	outputShared = {}
	profitCache = {}
	if type(CT.GetAllRows) ~= "function" then return end
	local ok, rows = pcall(CT.GetAllRows, CT)
	if not ok or type(rows) ~= "table" then return end
	if type(CT.ApplyVendorNet) == "function" then
		pcall(CT.ApplyVendorNet, CT, rows, vendorNet)
	end
	for i = 1, #rows do
		local r = rows[i]
		if r.spell and not bySpellId[r.spell] then bySpellId[r.spell] = r end
		if r.recipeId and not byRowId[r.recipeId] then byRowId[r.recipeId] = r end
		if r.id and not byItemId[r.id] then byItemId[r.id] = r
		elseif r.id and byItemId[r.id] ~= r and byItemId[r.id].recipeId ~= r.recipeId then outputShared[r.id] = true end
		if r.name and not byName[r.name] then byName[r.name] = r end
		if r.prodName and not byName[r.prodName] then byName[r.prodName] = r end
	end
end

function PO:Invalidate()
	indexReady = false
	bySpellId, byRowId, byItemId, byName = {}, {}, {}, {}
	outputShared = {}
	profitCache = {}
	self.nativeSig = nil
end

function PO:FindRow(recipeID, itemID, name)
	EnsureIndex()
	recipeID = tonumber(recipeID)
	itemID = tonumber(itemID)
	-- 1) exact WoW spell id (never shadowed by another row's internal id)
	if recipeID and bySpellId[recipeID] then return bySpellId[recipeID] end
	-- 2) exact recipe name (WAA-53: a recipe name identifies the recipe; the output item
	--    can be shared, e.g. Transmute: Iron to Gold and Smelt Gold both make Gold Bar)
	if name and byName[name] and byName[name].name == name then return byName[name] end
	-- 3) exact output item id, unless several recipes make that item and none is this recipeID
	if itemID and byItemId[itemID] then
		local row = byItemId[itemID]
		local shared = outputShared and outputShared[itemID]
		if not shared or not recipeID or row.recipeId == recipeID or row.spell == recipeID then return row end
		-- shared output and recipeID matches none of them: try the internal row id below,
		-- otherwise leave it unresolved rather than borrowing another recipe's reagents.
		if recipeID and byRowId[recipeID] then return byRowId[recipeID] end
		return nil
	end
	-- 4) product / recipe name
	if name and byName[name] then return byName[name] end
	-- 5) last resort: internal UmbralData row id
	if recipeID and byRowId[recipeID] then return byRowId[recipeID] end
	return nil
end

-- Profit summary for a recipe: { profit, margin, matsCost, sellNet, row } or nil (O(1) cached)
function PO:GetProfit(recipeID, itemID, name)
	EnsureIndex()
	local rid = tonumber(recipeID)
	local iid = tonumber(itemID)
	local ckey = rid or (iid and ("i:" .. iid)) or (name and ("n:" .. name))
	if ckey ~= nil then
		local cached = profitCache[ckey]
		if cached ~= nil then
			if cached == FALSE_SENTINEL then return nil end
			return cached
		end
	end
	local r = self:FindRow(rid, iid, name)
	if not r and rid and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
		local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, rid, false)
		if ok and type(sch) == "table" and sch.outputItemID then
			r = self:FindRow(nil, sch.outputItemID, sch.name)
		end
	end
	local res
	if r and type(r.profit) == "number" then
		local sellNet = r.sellTotal and (r.soldToVendor and r.sellTotal or floor(r.sellTotal * 0.95 + 0.5)) or nil
		-- spd / sr: Umbral Market sold-per-day and sale rate of the crafted item (same fields the
		-- Crafts / Market tables use). nil when the snapshot has no value for it.
		res = { profit = r.profit, margin = r.margin, matsCost = r.matsCost, sellNet = sellNet, row = r,
			spd = tonumber(r.spd), sr = tonumber(r.sr) }
	end
	if ckey ~= nil then
		profitCache[ckey] = res or FALSE_SENTINEL
	end
	return res
end

-- The three summary lines separately: costLine, sellLine, profitLine (nil when there is no pricing).
function PO:SummaryLines(p)
	if not p then return nil end
	local pct = type(p.margin) == "number" and string.format(" (%+.0f%%)", p.margin * 100) or ""
	local costLine = "|cffc9a36bCost:|r " .. (p.matsCost and NS.FormatMoney(p.matsCost, true) or "--")
	local sellLine = "|cffc9a36bSell (net):|r " .. (p.sellNet and NS.FormatMoney(p.sellNet, true) or "--")
	local profitLine = "|cffc9a36bProfit:|r " .. Signed(p.profit) .. pct
	return costLine, sellLine, profitLine
end

-- Sell rate line for the detail summary: "Sell rate: 51% (4.2/day)".
-- sr is a 0..1 sale rate, spd is units sold per day (Umbral Market snapshot, carried on the
-- CraftsTab row). Percent is rounded like the Market "Sale %" column; sold/day uses the same
-- one-decimal / integer-at-100+ format as the Sold / Day column. A value of 0 or less counts as
-- no data (the snapshot writes 0 when an item has no sale history). Returns nil when neither exists.
function PO:SellRateLine(p)
	if type(p) ~= "table" then return nil end
	local row = type(p.row) == "table" and p.row or nil
	local sr = tonumber(p.sr) or (row and tonumber(row.sr)) or nil
	local spd = tonumber(p.spd) or (row and tonumber(row.spd)) or nil
	if sr and sr <= 0 then sr = nil end
	if spd and spd <= 0 then spd = nil end
	if not sr and not spd then return nil end
	local pctTxt = sr and (tostring(floor(sr * 100 + 0.5)) .. "%") or nil
	local spdTxt = nil
	if spd then
		spdTxt = ((spd >= 100 and NS.FormatInt) and NS.FormatInt(spd) or string.format("%.1f", spd)) .. "/day"
	end
	local value
	if pctTxt and spdTxt then
		value = "|cffcdbfa7" .. pctTxt .. "|r |cff8f8472(" .. spdTxt .. ")|r"
	elseif pctTxt then
		value = "|cffcdbfa7" .. pctTxt .. "|r"
	else
		value = "|cffcdbfa7" .. spdTxt .. "|r"
	end
	return "|cffc9a36bSell rate:|r " .. value
end

-- Newline-joined form (kept for callers that want all three lines as one string).
function PO:SummaryText(p)
	local costLine, sellLine, profitLine = self:SummaryLines(p)
	if not costLine then return nil end
	return costLine .. "\n" .. sellLine .. "\n" .. profitLine
end

-- Trainer tooltips add one line, so keep the compact single-line form there.
function PO:SummaryTooltipText(p)
	local txt = self:SummaryText(p)
	if not txt then return nil end
	return (txt:gsub("\n", "  |cff6e6354·|r  "))
end

-- ---------------------------------------------------------------------------
-- Profession window (ProfessionsFrame)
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

function PO:ApplyProfitTag(row, p)
	if not row or not row.Label then return end
	if not row.umProfit then
		local tag = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		tag:SetJustifyH("RIGHT")
		tag:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		if tag.SetWordWrap then tag:SetWordWrap(false) end
		row.umProfit = tag
	end
	local tag = row.umProfit
	if row.umQueueBtn then row.umQueueBtn:Hide() end -- no per-row + buttons (queueing is on the detail pane)
	if not Enabled() or not p then
		tag:Hide()
		return
	end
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

function PO:UpdateRecipeRow(row, node)
	if not row or not row.Label then return end
	local info = NodeRecipeInfo(node)
	if not Enabled() or not info or not info.recipeID then
		self:ApplyProfitTag(row, nil)
		return
	end
	local p = self:GetProfit(info.recipeID, info.outputItemID, info.name)
	self:ApplyProfitTag(row, p)
end

local function HideSummary(form)
	if form.umCostFS then form.umCostFS:Hide() end
	if form.umSellFS then form.umSellFS:Hide() end
	if form.umProfitFS then form.umProfitFS:Hide() end
	if form.umSellRateFS then form.umSellRateFS:Hide() end
	form.umSellRateShown = false
	if form.umSummary and form.umSummary ~= form.umProfitFS then form.umSummary:Hide() end
end
PO.HideSummary = function(_, form) if form then HideSummary(form) end end

function PO:UpdateSchematic(form, recipeInfo)
	self:UpdateScanLabel()
	if not form then return end
	if not form.umProfitFS and type(form.CreateFontString) ~= "function" then return end
	if not form.umProfitFS then
		-- An earlier load may have left the old single multi-line FontString; retire it.
		if form.umSummary then form.umSummary:Hide() end
		form.umCostFS = self:CreateSummaryLine(form)
		form.umSellFS = self:CreateSummaryLine(form)
		form.umProfitFS = self:CreateSummaryLine(form)
		form.umSellRateFS = self:CreateSummaryLine(form)
		form.umSummary = form.umProfitFS -- bottom line, kept for older callers
		self:PlaceSummary(form)
	elseif not form.umSellRateFS and type(form.CreateFontString) == "function" then
		form.umSellRateFS = self:CreateSummaryLine(form)
	end
	local info = recipeInfo
	if not info and type(form.GetRecipeInfo) == "function" then
		local ok, i = pcall(form.GetRecipeInfo, form)
		if ok then info = i end
	end
	local qb = self:EnsureDetailQueue(form)
	if qb then
		qb.umInfo = (type(info) == "table" and info.recipeID) and info or nil
		local show = Enabled() and qb.umInfo ~= nil
		qb:SetShown(show)
		if form.umQueueQty then
			form.umQueueQty:SetShown(show)
			if show and form.umQueueQtyFor ~= qb.umInfo.recipeID then
				form.umQueueQtyFor = qb.umInfo.recipeID
				form.umQueueQty:SetText("1")
			end
		end
	end
	if not Enabled() or type(info) ~= "table" or not info.recipeID then HideSummary(form); return end
	if self.pendingID and self.pendingID == info.recipeID then self.pendingID = nil end
	local p = self:GetProfit(info.recipeID, info.outputItemID, info.name)
	local costLine, sellLine, profitLine = self:SummaryLines(p)
	if not costLine then HideSummary(form); return end
	form.umCostFS:SetText(SummaryCoins(costLine))
	form.umSellFS:SetText(SummaryCoins(sellLine))
	form.umProfitFS:SetText(SummaryCoins(profitLine))
	form.umCostFS:Show()
	form.umSellFS:Show()
	form.umProfitFS:Show()
	-- Optional 4th line under Profit. Shown only when the item has sell-rate data; otherwise the
	-- three lines stay flush at SUMMARY_BOTTOM with no empty gap.
	local rateLine = self:SellRateLine(p)
	if rateLine and not form.umSellRateFS and type(form.CreateFontString) == "function" then
		form.umSellRateFS = self:CreateSummaryLine(form)
	end
	form.umSellRateShown = rateLine ~= nil and form.umSellRateFS ~= nil
	if form.umSellRateFS then
		if form.umSellRateShown then
			form.umSellRateFS:SetText(rateLine)
			form.umSellRateFS:Show()
		else
			form.umSellRateFS:Hide()
		end
	end
	self:PlaceSummary(form)
end

function PO:RefreshProfession()
	self:InstallFilterMenu()
	local pf = rawget(_G, "ProfessionsFrame")
	local page = pf and pf.CraftingPage
	if not page then return end
	local list = page.RecipeList
	if list and list.ScrollBox and type(list.ScrollBox.ForEachFrame) == "function" and not self.covered then
		list.ScrollBox:ForEachFrame(function(frame, elementData) PO:UpdateRecipeRow(frame, elementData) end)
	end
	if page.SchematicForm then self:UpdateSchematic(page.SchematicForm, nil) end
	self:RefreshList()
	self:UpdateScanLabel()
end

PO.LIST_REFRESH_COALESCE_SEC = 0.35
local NodeChildren, NodeCollapsed, NodeDataOf -- defined with the list tree reader below

local function PlayerMidCast()
	if type(UnitCastingInfo) == "function" then
		local ok, name = pcall(UnitCastingInfo, "player")
		if ok and name then return true end
	end
	return false
end

-- Cheap signature of Blizzard's recipe list (categories, collapse state, recipe ids) that does NOT
-- compute any profit. Crafting only changes reagent counts, so the signature stays the same and
-- the sorted/filtered overlay does not need a full ReadTree + re-sort + redraw.
local function SourceSig(dataProvider)
	if type(dataProvider) ~= "table" then return nil end
	local root = dataProvider
	if type(dataProvider.GetRootNode) == "function" then
		local ok, r = pcall(dataProvider.GetRootNode, dataProvider)
		if not ok or not r then return nil end
		root = r
	end
	local out = {}
	local function walk(node, depth)
		for _, child in ipairs(NodeChildren(node)) do
			local d = NodeDataOf(child)
			if type(d) == "table" and d.categoryInfo then
				local ci = d.categoryInfo
				out[#out + 1] = "c" .. tostring(ci.categoryID or (depth .. ":" .. tostring(ci.name or ""))) .. (NodeCollapsed(child) and "-" or "+")
				walk(child, depth + 1)
				out[#out + 1] = "."
			elseif type(d) == "table" and d.recipeInfo and d.recipeInfo.recipeID then
				out[#out + 1] = "r" .. tostring(d.recipeInfo.recipeID)
			elseif type(d) == "table" and d.isDivider then
				out[#out + 1] = "d"
			elseif type(d) == "table" and (d.topPadding or d.bottomPadding) then
				out[#out + 1] = "p"
			end
		end
	end
	walk(root, 0)
	return table.concat(out)
end
PO.SourceSig = SourceSig

function PO:ScheduleListRefresh()
	if not (self.overlay and self.overlay:IsShown()) then return end
	if C_Timer and type(C_Timer.After) == "function" then
		if self.listRefreshPending then return end
		self.listRefreshPending = true
		local function run()
			if not (PO.overlay and PO.overlay:IsShown()) then PO.listRefreshPending = false; return end
			-- Mid-craft: wait until the cast ends instead of rebuilding between two potions.
			if PlayerMidCast() then
				C_Timer.After(PO.LIST_REFRESH_COALESCE_SEC, run)
				return
			end
			PO.listRefreshPending = false
			local dp = PO.lastDataProvider or PO:CurrentDataProvider()
			local sig = SourceSig(dp)
			if sig and PO.sourceSig == sig and PO.displayRows and PO.cachedTree then
				-- Same recipes / categories as the last build: only reagent counts changed.
				PO:UpdateCraftableCounts()
				PO:UpdateSelection()
				return
			end
			PO:RefreshList()
		end
		C_Timer.After(PO.LIST_REFRESH_COALESCE_SEC, run)
	else
		self:RefreshList()
	end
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
			-- Only update the selection highlight on visible rows; never rebuild the whole list on a click.
			PO:UpdateSelection()
		end)
	end
	if hooksecurefunc and type(scrollBox.SetDataProvider) == "function" then
		-- Remember the list Blizzard just built (read only) so our filtered/sorted view follows search / filters.
		-- Coalesced to 1 frame so rapid bursts during recipe selection don't thrash.
		pcall(hooksecurefunc, scrollBox, "SetDataProvider", function(_, dataProvider)
			PO.lastDataProvider = dataProvider
			PO:ScheduleListRefresh()
		end)
	end
	self:InstallFilterMenu(page)
	self.profReady = true
	self:RefreshProfession()
end


-- ---------------------------------------------------------------------------
-- Profession window: sort / Profitable only / quick queue (UmbralMarket)
--
-- Matches CraftProfit's ProfitList architecture:
--   * Blizzard's data provider is only READ (categories, recipes, dividers, padding, search & filters);
--   * All normal Blizzard categories are preserved — sorting orders recipes WITHIN each category, and
--     Profitable only removes non-profitable recipes and hides categories emptied by the filter;
--   * When Blizzard's native WowScrollBoxList + ProfessionsRecipeList templates are available, the
--     filtered/sorted list is drawn with those exact native templates so it looks 100% identical to
--     Blizzard's standard profession frame;
--   * Clicking a recipe primes the child skill line (avoiding WoW Forever 1.60.1's first-click stall)
--     and calls C_TradeSkillUI.OpenRecipe(recipeID) without rebuilding the list.
-- With Sort = Default and Profitable off, our frame hides and Blizzard's list is shown as it is.
-- ---------------------------------------------------------------------------
PO.SORT_MODES = {
	{ key = "default", label = "Default" },
	{ key = "profit",  label = "Profit" },
	{ key = "margin",  label = "Margin %" },
	{ key = "spd",     label = "Sold / Day" },
	{ key = "name",    label = "Name" },
}
local SORT_LABEL = {}
for _, m in ipairs(PO.SORT_MODES) do SORT_LABEL[m.key] = m.label end
local DEFAULT_ASC = { default = true, profit = false, margin = false, spd = false, name = true }

local function DB()
	if type(NS.db) == "table" then return NS.db end
	if type(UmbralMarketDB) == "table" then return UmbralMarketDB end
	return nil
end

function PO:GetSortMode()
	local db = DB()
	local m = db and db.profSort
	if type(m) == "string" and SORT_LABEL[m] then return m end
	return "default"
end

function PO:GetSortAsc()
	local db = DB()
	local mode = self:GetSortMode()
	if db and type(db.profSortAsc) == "boolean" and db.profSortAscFor == mode then return db.profSortAsc end
	return DEFAULT_ASC[mode]
end

function PO:GetOnlyProfit()
	local db = DB()
	return (db and db.profOnlyProfit == true) or false
end

function PO:ListModified()
	return self:GetSortMode() ~= "default" or self:GetOnlyProfit()
end

function PO:SetSortMode(mode)
	if not SORT_LABEL[mode] then mode = "default" end
	local db = DB()
	if db then
		db.profSort = mode
		db.profSortAsc = DEFAULT_ASC[mode]
		db.profSortAscFor = mode
	end
	self:RefreshProfession()
	return mode
end

function PO:CycleSortMode()
	local cur = self:GetSortMode()
	for i, m in ipairs(self.SORT_MODES) do
		if m.key == cur then
			return self:SetSortMode(self.SORT_MODES[(i % #self.SORT_MODES) + 1].key)
		end
	end
	return self:SetSortMode("default")
end

function PO:SetSortAsc(asc)
	local db = DB()
	if db then
		db.profSortAsc = asc and true or false
		db.profSortAscFor = self:GetSortMode()
	end
	self:RefreshProfession()
end

function PO:ToggleSortAsc()
	self:SetSortAsc(not self:GetSortAsc())
end

function PO:SetOnlyProfit(on)
	local db = DB()
	if db then db.profOnlyProfit = on and true or false end
	self:RefreshProfession()
end

function PO:ToggleOnlyProfit()
	self:SetOnlyProfit(not self:GetOnlyProfit())
end

-- Metrics for one recipe node: profit, margin, sold/day (nil when unknown). O(1) cached.
function PO:RecipeMetrics(info)
	if type(info) ~= "table" then return nil end
	local p = self:GetProfit(info.recipeID, info.outputItemID, info.name)
	local row = p and p.row
	return {
		profit = p and p.profit or nil,
		margin = p and p.margin or nil,
		spd = row and tonumber(row.spd) or nil,
		profitInfo = p,
	}
end

NodeChildren = function(node)
	if type(node) ~= "table" then return {} end
	if type(node.GetNodes) == "function" then
		local ok, n = pcall(node.GetNodes, node)
		if ok and type(n) == "table" then return n end
	end
	return node.nodes or {}
end

NodeCollapsed = function(node)
	if type(node) == "table" and type(node.IsCollapsed) == "function" then
		local ok, c = pcall(node.IsCollapsed, node)
		if ok then return c and true or false end
	end
	return (type(node) == "table" and node.collapsed) and true or false
end

NodeDataOf = function(node)
	if type(node) ~= "table" then return nil end
	if type(node.GetData) == "function" then
		local ok, d = pcall(node.GetData, node)
		if ok and type(d) == "table" then return d end
	end
	return node.data or node
end

-- Reads Blizzard's data provider (read only) into a tree preserving categories, recipes, dividers, and padding.
function PO:ReadTree(dataProvider)
	local tree = {}
	if type(dataProvider) ~= "table" then return tree end
	local root = dataProvider
	if type(dataProvider.GetRootNode) == "function" then
		local ok, r = pcall(dataProvider.GetRootNode, dataProvider)
		if not ok or not r then return tree end
		root = r
	end
	local order = 0
	local function walk(node, out, depth)
		for _, child in ipairs(NodeChildren(node)) do
			local d = NodeDataOf(child)
			if type(d) == "table" and d.categoryInfo then
				local ci = d.categoryInfo
				local key = ci.categoryID or (depth .. ":" .. tostring(ci.name or ""))
				local cat = {
					kind = "category", name = ci.name or "", key = key,
					unlearned = ci.unlearned and true or false,
					data = d, node = child, children = {}, depth = depth,
				}
				walk(child, cat.children, depth + 1)
				out[#out + 1] = cat
			elseif type(d) == "table" and d.recipeInfo and d.recipeInfo.recipeID then
				order = order + 1
				local info = d.recipeInfo
				local m = self:RecipeMetrics(info) or {}
				out[#out + 1] = {
					kind = "recipe", info = info, data = d, node = child, order = order, depth = depth,
					recipeID = info.recipeID, name = info.name or "",
					profit = m.profit, margin = m.margin, spd = m.spd, profitInfo = m.profitInfo,
				}
			elseif type(d) == "table" and d.isDivider then
				out[#out + 1] = { kind = "divider", data = d, depth = depth }
			elseif type(d) == "table" and (d.topPadding or d.bottomPadding) then
				out[#out + 1] = { kind = "pad", data = d, depth = depth }
			end
		end
	end
	walk(root, tree, 0)
	return tree
end

local function IsProfitable(it)
	return type(it.profit) == "number" and it.profit > 0
end

local function CompareFor(mode, asc)
	local key = (mode == "profit" and "profit") or (mode == "margin" and "margin") or (mode == "spd" and "spd") or nil
	return function(a, b)
		if mode == "name" then
			local an, bn = tostring(a.name):lower(), tostring(b.name):lower()
			if an ~= bn then
				if asc then return an < bn else return an > bn end
			end
			return a.order < b.order
		end
		local av, bv = a[key], b[key]
		if av == nil and bv == nil then return a.order < b.order end
		if av == nil then return false end -- unknown values always last
		if bv == nil then return true end
		if av ~= bv then
			if asc then return av < bv else return av > bv end
		end
		return a.order < b.order
	end
end
PO.CompareFor = CompareFor

-- Filters and sorts the recipe tree while preserving ALL normal Blizzard categories (exact CraftProfit behavior):
--   * Profitable only removes recipes with profit == nil or profit <= 0;
--   * Categories emptied by the filter are hidden (empty headers Blizzard kept on purpose stay);
--   * Sort by profit (or margin/spd/name) sorts recipes WITHIN each category.
function PO:FilterSortTree(tree, opts)
	opts = opts or {}
	local mode = opts.mode or "default"
	local asc = opts.asc
	if asc == nil then asc = DEFAULT_ASC[mode] end
	local onlyProfit = opts.onlyProfit and true or false
	local collapsed = opts.collapsed or {}
	local cmp = (mode ~= "default") and CompareFor(mode, asc) or nil

	local function emit(items)
		local recipes, had = {}, false
		for _, it in ipairs(items) do
			if it.kind == "recipe" then
				had = true
				if not onlyProfit or IsProfitable(it) then
					recipes[#recipes + 1] = it
				end
			end
		end
		if cmp and #recipes > 1 then
			table.sort(recipes, cmp)
		end

		local out, shown, placed = {}, #recipes, false
		for _, it in ipairs(items) do
			if it.kind == "category" then
				local sub, n, subHad = emit(it.children)
				had = had or subHad
				shown = shown + n
				-- Drop categories emptied by the filter (just like CraftProfit's ProfitList:Emit)
				if not (n == 0 and subHad) then
					local key = it.key or ((it.depth or 0) .. ":" .. tostring(it.name))
					local isCol = collapsed[key]
					if isCol == nil then isCol = NodeCollapsed(it.node) end
					out[#out + 1] = {
						kind = "category", name = it.name, key = key, unlearned = it.unlearned,
						collapsed = isCol and true or false, data = it.data, node = it.node,
						depth = it.depth, children = sub,
					}
				end
			elseif it.kind == "divider" or it.kind == "pad" then
				out[#out + 1] = it
			elseif it.kind == "recipe" and not placed then
				placed = true
				for _, r in ipairs(recipes) do out[#out + 1] = r end
			end
		end
		return out, shown, had
	end

	local filtered, shown = emit(tree or {})
	return filtered, shown
end

-- Flattens a filtered/sorted tree into visible display rows (categories + non-collapsed recipes).
local function FlattenTree(items, out)
	for _, it in ipairs(items) do
		if it.kind == "category" then
			out[#out + 1] = it
			if not it.collapsed then
				FlattenTree(it.children, out)
			end
		elseif it.kind == "recipe" then
			out[#out + 1] = it
		end
	end
	return out
end

-- Builds the rows to display. Returns flat visible rows (preserving categories) plus filtered tree.
function PO:BuildDisplayRows(tree, opts)
	local filtered = self:FilterSortTree(tree, opts)
	local rows = FlattenTree(filtered, {})
	return rows, filtered
end
function PO:DisplayNames(rows)
	local out = {}
	for _, r in ipairs(rows or {}) do
		out[#out + 1] = r.kind == "category" and ("[" .. tostring(r.name) .. "]") or tostring(r.name)
	end
	return out
end


-- ---------------------------------------------------------------------------
-- Quick queue
-- ---------------------------------------------------------------------------
function PO:QueueQuantity(shift)
	if shift then return 5 end
	local CQ = NS.CraftQueue
	local q = CQ and tonumber(CQ.quickQty)
	if q and q > 1 then return floor(q) end
	return 1
end

function PO:OpenQueuePanel()
	local CQ = NS.CraftQueue
	if not CQ then return end
	if Setting("showProfessionQueuePanel") == false then return end
	CQ.profHidden = false
	if CQ.CreateProfPanel then pcall(CQ.CreateProfPanel, CQ) end
	if CQ.RefreshProfPanel then pcall(CQ.RefreshProfPanel, CQ) end
end

-- Queues a recipe (recipeID or recipeInfo) qty times. Returns true when added.
function PO:QuickQueue(recipe, qty)
	local CQ = NS.CraftQueue
	if not (CQ and CQ.Add) then return false end
	local recipeID, itemID, name, icon
	if type(recipe) == "table" then
		recipeID = tonumber(recipe.recipeID)
		itemID = tonumber(recipe.outputItemID)
		name, icon = recipe.name, recipe.icon
	else
		recipeID = tonumber(recipe)
	end
	if not itemID and recipeID and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeSchematic) == "function" then
		local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
		if ok and type(sch) == "table" then itemID = tonumber(sch.outputItemID) end
	end
	local row = self:FindRow(recipeID, itemID, name)
	local payload
	if row then
		payload = { id = row.id, recipeId = row.recipeId or recipeID, spell = row.spell, name = row.name, prof = row.prof, icon = row.icon }
	elseif itemID then
		payload = { id = itemID, recipeId = recipeID, spell = recipeID, name = name, icon = icon }
	else
		return false
	end
	qty = floor(tonumber(qty) or 1)
	if qty < 1 then qty = 1 end
	local ok, res = pcall(CQ.Add, CQ, payload, qty)
	if not ok or res == false then return false end
	self:OpenQueuePanel()
	return true, payload.id, qty
end

local function TipTop(owner, title, lines)
	if not GameTooltip then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	GameTooltip:AddLine(title, 0.95, 0.79, 0.37)
	for _, l in ipairs(lines or {}) do GameTooltip:AddLine(l, 1, 1, 1, true) end
	GameTooltip:Show()
end
local function TipHide() if GameTooltip then GameTooltip:Hide() end end

-- ---------------------------------------------------------------------------
-- Overlay list (native Blizzard WowScrollBoxList when available, plain fallback in tests)
-- ---------------------------------------------------------------------------
local ROW_H, CAT_H = 20, 24
local PENDING_SECONDS = 3
PO.childLine = {}

local function Page()
	local pf = rawget(_G, "ProfessionsFrame")
	local page = pf and pf.CraftingPage
	local list = page and page.RecipeList
	local sb = list and list.ScrollBox
	return pf, page, list, sb
end

local function External()
	local T = C_TradeSkillUI
	if not T then return false end
	for _, n in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting" }) do
		if type(T[n]) == "function" then
			local ok, yes = pcall(T[n])
			if ok and yes then return true end
		end
	end
	return false
end

local function ClickSound()
	if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
		pcall(PlaySound, SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
	end
end

function PO:CurrentDataProvider()
	local _, _, _, sb = Page()
	if sb and type(sb.GetDataProvider) == "function" then
		local ok, dp = pcall(sb.GetDataProvider, sb)
		if ok then return dp end
	end
	return nil
end

-- Primes the child skill line before OpenRecipe (CraftProfit's fix for WoW Forever 1.60.1's
-- multi-second stall on the first recipe click after opening a profession window).
function PO:PrimeChildLine(recipeID)
	local T = C_TradeSkillUI
	if not (T and T.SetProfessionChildSkillLineID and T.GetProfessionChildSkillLineID and T.GetBaseProfessionInfo) then return end
	if T.IsDataSourceChanging and T.IsDataSourceChanging() then return end
	local okb, base = pcall(T.GetBaseProfessionInfo)
	local baseID = okb and type(base) == "table" and base.professionID or nil
	if not baseID or baseID == 0 then return end
	local okc, current = pcall(T.GetProfessionChildSkillLineID)
	if okc and current and current ~= 0 then
		self.childLine[baseID] = current
		return
	end
	local line
	if recipeID and T.GetTradeSkillLineForRecipe then
		local ok, l, _, parent = pcall(T.GetTradeSkillLineForRecipe, recipeID)
		if ok and l and l ~= 0 and l ~= baseID and parent == baseID then line = l end
	end
	if not line and T.GetChildProfessionInfos then
		local ok, infos = pcall(T.GetChildProfessionInfos)
		if ok and type(infos) == "table" and #infos == 1 and type(infos[1]) == "table" then line = infos[1].professionID end
	end
	line = line or self.childLine[baseID]
	if line and line ~= 0 and line ~= baseID then
		pcall(T.SetProfessionChildSkillLineID, line)
		self.childLine[baseID] = line
	end
end

-- Select recipeID in Blizzard's window. Returns "open", "row" or nil.
function PO:SelectRecipe(recipeID)
	recipeID = tonumber(recipeID)
	if not recipeID then return nil end
	self.selectedID = recipeID
	self.pendingID = recipeID
	self.pendingAt = type(GetTime) == "function" and GetTime() or 0
	local T = C_TradeSkillUI
	if T and type(T.OpenRecipe) == "function" and not External() then
		self:PrimeChildLine(recipeID)
		local ok = pcall(T.OpenRecipe, recipeID)
		if ok then return "open" end
	end
	local _, _, _, sb = Page()
	local clicked = false
	if sb and type(sb.ForEachFrame) == "function" then
		pcall(sb.ForEachFrame, sb, function(frame, elementData)
			if clicked then return end
			local info = NodeRecipeInfo(elementData)
			if info and info.recipeID == recipeID and type(frame.Click) == "function" then
				local ok = pcall(frame.Click, frame, "LeftButton")
				clicked = ok
			end
		end)
	end
	if clicked then return "row" end
	return nil
end

function PO:SelectedRecipeID()
	local _, page = Page()
	local form = page and page.SchematicForm
	local formID
	if form and type(form.GetRecipeInfo) == "function" then
		local ok, info = pcall(form.GetRecipeInfo, form)
		if ok and type(info) == "table" and info.recipeID then formID = info.recipeID end
	end
	if self.pendingID then
		if formID == self.pendingID or (type(GetTime) == "function" and (GetTime() - (self.pendingAt or 0) > PENDING_SECONDS)) then
			self.pendingID = nil
		else
			return self.pendingID
		end
	end
	return formID or self.selectedID
end

function PO:IsSelected(recipeID)
	local sel = self:SelectedRecipeID()
	return recipeID ~= nil and sel ~= nil and recipeID == sel
end

local function NativeAvailable()
	return type(CreateScrollBoxListTreeListView) == "function"
		and type(CreateTreeDataProvider) == "function"
		and type(ScrollUtil) == "table" and type(ScrollUtil.InitScrollBoxListWithScrollBar) == "function"
		and type(ProfessionsRecipeListRecipeMixin) == "table"
		and type(ProfessionsRecipeListCategoryMixin) == "table"
end

local function NativeRecipeClicked(button, buttonName, info)
	if not (info and info.recipeID) then return end
	if buttonName == "LeftButton" then
		if type(IsModifiedClick) == "function" and IsModifiedClick() then
			local ok, link = pcall(C_TradeSkillUI.GetRecipeLink, info.recipeID)
			local handled = ok and link and type(HandleModifiedItemClick) == "function" and HandleModifiedItemClick(link)
			if not handled and IsModifiedClick("RECIPEWATCHTOGGLE") and C_TradeSkillUI.IsRecipeTracked and C_TradeSkillUI.SetRecipeTracked then
				local ok2, tracked = pcall(C_TradeSkillUI.IsRecipeTracked, info.recipeID, false)
				if ok2 then pcall(C_TradeSkillUI.SetRecipeTracked, info.recipeID, not tracked, false) end
			end
		else
			PO:SelectRecipe(info.recipeID)
			PO:UpdateSelection()
		end
	elseif buttonName == "RightButton" then
		if info.learned and type(MenuUtil) == "table" and type(MenuUtil.CreateContextMenu) == "function"
			and C_TradeSkillUI and C_TradeSkillUI.IsRecipeFavorite and C_TradeSkillUI.SetRecipeFavorite then
			pcall(MenuUtil.CreateContextMenu, button, function(_, rootDescription)
				local rid = info.recipeID
				if C_TradeSkillUI.IsRecipeFavorite(rid) then
					rootDescription:CreateButton(BATTLE_PET_UNFAVORITE or "Unfavorite", function() C_TradeSkillUI.SetRecipeFavorite(rid, false) end)
				else
					rootDescription:CreateButton(BATTLE_PET_FAVORITE or "Favorite", function() C_TradeSkillUI.SetRecipeFavorite(rid, true) end)
				end
			end)
		end
	end
	ClickSound()
end

local function TreeSig(items, out)
	out = out or {}
	for _, it in ipairs(items or {}) do
		if it.kind == "category" then
			out[#out + 1] = "c" .. tostring(it.key) .. (it.collapsed and "-" or "+")
			TreeSig(it.children, out)
			out[#out + 1] = "."
		elseif it.kind == "recipe" then
			out[#out + 1] = "r" .. tostring(it.recipeID)
		else
			out[#out + 1] = it.kind == "divider" and "d" or "p"
		end
	end
	return table.concat(out)
end

function PO:EnsureNative()
	if self.native then return true end
	if self.nativeFailed or not NativeAvailable() then return false end
	local f = self.overlay
	if not f then return false end
	local ok = pcall(function()
		local box = CreateFrame("Frame", "UmbralMarketProfScrollBox", f, "WowScrollBoxList")
		box:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
		box:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
		local bar = CreateFrame("EventFrame", "UmbralMarketProfScrollBar", f, "MinimalScrollBar")
		bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 0, 0)
		bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 0, 0)

		-- Exact indent, padding and spacing of Blizzard's default ProfessionsFrame recipe list.
		local view = CreateScrollBoxListTreeListView(10, 5, 5, 0, 5, 1)
		view:SetElementFactory(function(factory, node)
			local data = node:GetData()
			if data.categoryInfo then
				factory("ProfessionsRecipeListCategoryTemplate", function(button, n)
					button:Init(n)
					button:SetScript("OnClick", function(btn)
						n:ToggleCollapsed()
						btn:UpdateCollapsedState(n:IsCollapsed())
						PO.collapsed = PO.collapsed or {}
						PO.collapsed[data.umKey] = n:IsCollapsed() and true or false
						-- Update cached tree & signature in place so no full rebuild is needed.
						if PO.filteredTree then
							local function mark(list)
								for _, it in ipairs(list) do
									if it.kind == "category" then
										if PO.collapsed[it.key] ~= nil then it.collapsed = PO.collapsed[it.key] end
										mark(it.children)
									end
								end
							end
							mark(PO.filteredTree)
							PO.nativeSig = TreeSig(PO.filteredTree)
						end
					end)
					button:SetScript("OnEnter", function() ProfessionsRecipeListCategoryMixin.OnEnter(button) end)
				end)
			elseif data.recipeInfo then
				factory("ProfessionsRecipeListRecipeTemplate", function(button, n)
					button:Init(n, false)
					button:SetSelected(PO:IsSelected(data.recipeInfo.recipeID))
					PO:UpdateRecipeRow(button, n)
					button:SetScript("OnClick", function(btn, buttonName) NativeRecipeClicked(btn, buttonName, data.recipeInfo) end)
					button:SetScript("OnEnter", function()
						if HIGHLIGHT_FONT_COLOR and button.SetLabelFontColors then button:SetLabelFontColors(HIGHLIGHT_FONT_COLOR) end
						if button.Label and button.Label.IsTruncated and button.Label:IsTruncated() and GameTooltip then
							GameTooltip:SetOwner(button.Label, "ANCHOR_RIGHT")
							GameTooltip:AddLine(data.recipeInfo.name, 1, 1, 1)
							GameTooltip:Show()
						end
					end)
				end)
			elseif data.isDivider then
				factory("ProfessionsRecipeListDividerTemplate")
			else
				factory("Frame")
			end
		end)
		view:SetElementExtentCalculator(function(_, node)
			local data = node:GetData()
			if data.recipeInfo then return 20 end
			if data.categoryInfo then return 25 end
			if data.dividerHeight then return data.dividerHeight end
			if data.topPadding then return 1 end
			if data.bottomPadding then return 10 end
			return 1
		end)
		ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
		self.nativeBox, self.nativeBar = box, bar
	end)
	if not ok then
		self.nativeFailed = true
		if self.nativeBox then self.nativeBox:Hide() end
		if self.nativeBar then self.nativeBar:Hide() end
		self.nativeBox, self.nativeBar = nil, nil
		return false
	end
	self.native = true
	return true
end

function PO:NativeSelection()
	if not (self.native and self.nativeBox and type(self.nativeBox.ForEachFrame) == "function") then return end
	pcall(self.nativeBox.ForEachFrame, self.nativeBox, function(frame)
		local node = type(frame.GetElementData) == "function" and frame:GetElementData() or nil
		local data = node and NodeDataOf(node)
		if data and data.recipeInfo and type(frame.SetSelected) == "function" then
			frame:SetSelected(PO:IsSelected(data.recipeInfo.recipeID))
		end
	end)
end

-- Craftable amounts ("Elixir [20]") on the visible rows. Blizzard's row template only reads them when
-- a row is built, and this list keeps its rows while crafting, so they are re-read here.
function PO:UpdateCraftableCounts()
	local f = self.overlay
	if not (f and self.native and self.nativeBox and type(self.nativeBox.ForEachFrame) == "function") then return end
	-- IsVisible, not IsShown: the overlay stays "shown" after the profession window closes.
	if type(f.IsVisible) == "function" and not f:IsVisible() then return end
	pcall(self.nativeBox.ForEachFrame, self.nativeBox, function(frame)
		local node = type(frame.GetElementData) == "function" and frame:GetElementData() or nil
		local data = node and NodeDataOf(node)
		if data and data.recipeInfo and type(frame.SetCraftableCount) == "function" then
			pcall(frame.SetCraftableCount, frame, false)
		end
	end)
end

PO.COUNT_REFRESH_COALESCE_SEC = 0.15

-- One cheap count refresh per burst of bag / recipe events. Runs mid-cast too, so the numbers follow
-- a "Create All" run potion by potion. Never rebuilds or re-sorts the list.
function PO:ScheduleCountRefresh()
	local f = self.overlay
	if not (f and self.native) or self.countRefreshPending then return end
	if type(f.IsVisible) == "function" and not f:IsVisible() then return end
	if C_Timer and type(C_Timer.After) == "function" then
		self.countRefreshPending = true
		C_Timer.After(PO.COUNT_REFRESH_COALESCE_SEC, function()
			PO.countRefreshPending = false
			PO:UpdateCraftableCounts()
		end)
	else
		self:UpdateCraftableCounts()
	end
end

function PO:NativeUpdateRows()
	if not (self.native and self.nativeBox and type(self.nativeBox.ForEachFrame) == "function") then return end
	pcall(self.nativeBox.ForEachFrame, self.nativeBox, function(frame)
		local node = type(frame.GetElementData) == "function" and frame:GetElementData() or nil
		local data = node and NodeDataOf(node)
		if data and data.recipeInfo then
			PO:UpdateRecipeRow(frame, node)
			if type(frame.SetSelected) == "function" then
				frame:SetSelected(PO:IsSelected(data.recipeInfo.recipeID))
			end
		end
	end)
end

function PO:PopulateNative()
	if not (self.native and self.nativeBox) then return end
	local sig = TreeSig(self.filteredTree)
	if sig == self.nativeSig then
		self:NativeUpdateRows()
		self:UpdateCraftableCounts()
		return
	end
	local dp = CreateTreeDataProvider()
	local function add(parent, items)
		for _, it in ipairs(items) do
			local d = it.data or {}
			if it.kind == "recipe" then
				parent:Insert({ recipeInfo = it.info, order = d.order })
			elseif it.kind == "category" then
				local node = parent:Insert({ categoryInfo = d.categoryInfo, umKey = it.key })
				add(node, it.children)
				node:SetCollapsed(it.collapsed and true or false, false, true)
			elseif it.kind == "divider" then
				parent:Insert({ isDivider = true, dividerHeight = d.dividerHeight })
			elseif it.kind == "pad" then
				parent:Insert({ topPadding = d.topPadding, bottomPadding = d.bottomPadding, order = d.order })
			end
		end
	end
	add(dp:GetRootNode(), self.filteredTree or {})
	local keep = ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition
	self.nativeBox:SetDataProvider(dp, keep)
	self.nativeSig = sig
end

function PO:UpdateSelection()
	if not (self.overlay and self.overlay:IsShown()) then return end
	if self.native then
		self:NativeSelection()
	else
		self:DrawOverlay()
	end
end

local function MakeOverlayRow(f)
	local r = CreateFrame("Button", nil, f)
	r:SetHeight(ROW_H)
	if r.RegisterForClicks then r:RegisterForClicks("LeftButtonUp") end
	local bg = r:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	r.bg = bg
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(0.95, 0.79, 0.37, 0.12)
	local label = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetJustifyH("LEFT")
	if label.SetWordWrap then label:SetWordWrap(false) end
	r.Label = label
	r:SetScript("OnClick", function(self)
		local e = self.umEntry
		if not e then return end
		if e.kind == "category" then
			PO.collapsed = PO.collapsed or {}
			PO.collapsed[e.key] = not e.collapsed
			-- Re-flatten already-read tree in O(n); never re-read Blizzard's DataProvider or recompute prices.
			if PO.cachedTree then
				PO.displayRows, PO.filteredTree = PO:BuildDisplayRows(PO.cachedTree, {
					mode = PO:GetSortMode(), asc = PO:GetSortAsc(), onlyProfit = PO:GetOnlyProfit(), collapsed = PO.collapsed,
				})
				PO:DrawOverlay()
			else
				PO:RefreshList()
			end
		elseif e.recipeID then
			PO:SelectRecipe(e.recipeID)
			PO:UpdateSelection()
			ClickSound()
		end
	end)
	return r
end

function PO:EnsureOverlay()
	if self.overlay then return self.overlay end
	local _, _, list, sb = Page()
	if not (sb and type(CreateFrame) == "function") then return nil end
	local f = CreateFrame("Frame", "UmbralMarketProfList", list or sb)
	f:SetPoint("TOPLEFT", sb, "TOPLEFT", 0, 0)
	f:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", 0, 0)
	f:EnableMouse(true)
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	if sb.GetFrameLevel and f.SetFrameLevel then f:SetFrameLevel((sb:GetFrameLevel() or 1) + 20) end
	f.rows = {}
	f.offset = 0
	f:SetScript("OnMouseWheel", function(self, delta)
		if PO.native then return end
		self.offset = (self.offset or 0) - (delta or 0) * 3
		PO:DrawOverlay()
	end)
	f:SetScript("OnSizeChanged", function() if not PO.native then PO:DrawOverlay() end end)
	local empty = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	empty:SetPoint("TOP", f, "TOP", 0, -30)
	empty:SetText("|cff978a73No profitable recipes here.|r")
	empty:Hide()
	f.empty = empty
	local bar = CreateFrame("Slider", nil, f)
	bar:SetWidth(6)
	bar:SetPoint("TOPLEFT", f, "TOPRIGHT", 2, 0)
	bar:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 2, 0)
	if bar.SetOrientation then bar:SetOrientation("VERTICAL") end
	local thumb = bar:CreateTexture(nil, "ARTWORK")
	thumb:SetSize(6, 30)
	thumb:SetColorTexture(0.79, 0.64, 0.42, 0.8)
	if bar.SetThumbTexture then bar:SetThumbTexture(thumb) end
	bar:SetScript("OnValueChanged", function(_, v)
		if f.settingBar or PO.native then return end
		f.offset = floor((v or 0) + 0.5)
		PO:DrawOverlay()
	end)
	f.bar = bar
	f:Hide()
	self.overlay = f
	return f
end

local function CoverBlizzard(covered)
	local _, _, list, sb = Page()
	if not sb then return end
	if sb.SetAlpha then pcall(sb.SetAlpha, sb, covered and 0 or 1) end
	if list and list.ScrollBar and list.ScrollBar.SetAlpha then pcall(list.ScrollBar.SetAlpha, list.ScrollBar, covered and 0 or 1) end
end

function PO:DrawOverlay()
	local f = self.overlay
	if not f or not f:IsShown() then return end
	if self.native then
		for _, r in ipairs(f.rows) do r:Hide() end
		if f.bar then f.bar:Hide() end
		if f.empty then f.empty:SetShown(#(self.displayRows or {}) == 0) end
		self:NativeSelection()
		return
	end
	local rows = self.displayRows or {}
	local h = f:GetHeight() or 0
	local visible = math.max(1, floor(h / ROW_H))
	local maxOff = math.max(0, #rows - visible)
	if (f.offset or 0) > maxOff then f.offset = maxOff end
	if (f.offset or 0) < 0 then f.offset = 0 end
	local off = f.offset or 0
	local sel = self:SelectedRecipeID()
	local width = f:GetWidth() or 200
	for i = 1, visible do
		local e = rows[off + i]
		local r = f.rows[i]
		if not r then r = MakeOverlayRow(f); f.rows[i] = r end
		if e then
			r.umEntry = e
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(i - 1) * ROW_H)
			r:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, -(i - 1) * ROW_H)
			r:SetHeight(e.kind == "category" and CAT_H - 2 or ROW_H)
			r.Label:ClearAllPoints()
			if e.kind == "category" then
				r.bg:SetColorTexture(0.20, 0.15, 0.08, 0.85)
				r.Label:SetPoint("LEFT", r, "LEFT", 6, 0)
				r.Label:SetText("|cfff3c95f" .. (e.collapsed and "+ " or "- ") .. tostring(e.name) .. "|r")
				if r.umProfit then r.umProfit:Hide() end
				if r.umQueueBtn then r.umQueueBtn:Hide() end
			else
				local selected = sel and e.recipeID == sel
				if selected then r.bg:SetColorTexture(0.35, 0.27, 0.12, 0.75)
				else r.bg:SetColorTexture(i % 2 == 0 and 0.08 or 0.05, i % 2 == 0 and 0.07 or 0.045, 0.05, 0.55) end
				local indent = 18
				r.Label:SetPoint("LEFT", r, "LEFT", indent, 0)
				local learned = e.info and e.info.learned ~= false
				r.Label:SetText((learned and "|cffffffff" or "|cff808080") .. tostring(e.name) .. "|r")
				if r.Label.SetWidth then r.Label:SetWidth(math.max(30, width - indent - 118)) end
				-- Use already-cached profitInfo from ReadTree (zero GetProfit calls on click/scroll!).
				self:ApplyProfitTag(r, e.profitInfo)
			end
			r:Show()
		else
			r.umEntry = nil
			r:Hide()
		end
	end
	for i = visible + 1, #f.rows do f.rows[i].umEntry = nil; f.rows[i]:Hide() end
	if f.empty then f.empty:SetShown(#rows == 0) end
	if f.bar then
		f.settingBar = true
		if f.bar.SetMinMaxValues then f.bar:SetMinMaxValues(0, maxOff) end
		if f.bar.SetValue then f.bar:SetValue(off) end
		f.settingBar = false
		f.bar:SetShown(maxOff > 0)
	end
end

-- ---------------------------------------------------------------------------
-- Sort / Profitable only: exact CraftProfit-style entries in Blizzard's own
-- Filter dropdown (MENU_PROFESSIONS_FILTER). Clean, zero clutter, zero taint.
-- ---------------------------------------------------------------------------
local function AddFilterEntries(root)
	if type(root) ~= "table" then return end
	local function safe(fn, ...) if type(fn) == "function" then pcall(fn, root, ...) end end
	safe(root.CreateDivider)
	safe(root.CreateTitle, "Tradewind")
	if type(root.CreateCheckbox) == "function" then
		pcall(root.CreateCheckbox, root, "Sort by profit",
			function() return PO:GetSortMode() == "profit" end,
			function() PO:SetSortMode(PO:GetSortMode() == "profit" and "default" or "profit") end)
		pcall(root.CreateCheckbox, root, "Profitable only",
			function() return PO:GetOnlyProfit() end,
			function() PO:ToggleOnlyProfit() end)
	end
end
PO.AddFilterEntries = AddFilterEntries

function PO:InstallFilterMenu(page)
	if self.filterMenuReady then
		self:HookFilterSetup()
		return
	end
	local Menu = rawget(_G, "Menu")
	if not (Menu and type(Menu.ModifyMenu) == "function") then
		self:HookFilterSetup()
		return
	end
	local ok = pcall(Menu.ModifyMenu, "MENU_PROFESSIONS_FILTER", function(_, rootDescription)
		if not Enabled() then return end
		-- Match CraftProfit: skip only while the controller UI is actually driving menus.
		-- C_GamePad.IsEnabled() is true whenever the machine supports a gamepad, even for
		-- mouse/keyboard players, and that hid Sort by profit / Profitable only.
		local util = InputUtil
		if util and type(util.IsGamepadUIEnabled) == "function" then
			local okG, pad = pcall(util.IsGamepadUIEnabled)
			if okG and pad then return end
		end
		if type(rootDescription) == "table" and rootDescription.umbralFilterAdded then return end
		if type(rootDescription) == "table" then rootDescription.umbralFilterAdded = true end
		AddFilterEntries(rootDescription)
	end)
	self.filterMenuReady = ok and true or false
	self:HookFilterSetup()
end

-- Fallback when Menu.ModifyMenu is missing: append to the menu Blizzard builds.
-- If ModifyMenu is registered, it marks the root so this does not add the entries twice.
function PO:HookFilterSetup()
	if self.filterSetupHooked then return end
	local P = rawget(_G, "Professions")
	if not (P and type(P.SetupFilterMenu) == "function" and hooksecurefunc) then return end
	local ok = pcall(hooksecurefunc, P, "SetupFilterMenu", function(_, rootDescription)
		if not Enabled() then return end
		if type(rootDescription) ~= "table" or rootDescription.umbralFilterAdded then return end
		local util = InputUtil
		if util and type(util.IsGamepadUIEnabled) == "function" then
			local okG, pad = pcall(util.IsGamepadUIEnabled)
			if okG and pad then return end
		end
		rootDescription.umbralFilterAdded = true
		AddFilterEntries(rootDescription)
	end)
	self.filterSetupHooked = ok and true or false
end

-- The old floating Sort / direction / Profitable buttons are gone; hide any left from an earlier load.
function PO:EnsureControls()
	if self.controls then self.controls:Hide() end
	return nil
end

function PO:UpdateControls()
	if self.controls then self.controls:Hide() end
end

-- Detail pane: [ qty InputBox ] [ Add to Queue ], on the Track Recipe row (left side), just above
-- Blizzard's Create All / Create bar and below the stacked Cost / Sell / Profit lines.
-- Both controls use Blizzard's own templates so they look like Create All / the [ 0 ] box / Create.
PO.QUEUE_ROW_BOTTOM = 24
function PO:ReadQueueQty(box)
	local n = box and box.GetText and tonumber(box:GetText()) or nil
	n = n and floor(n) or 1
	if n < 1 then n = 1 end
	if n > 9999 then n = 9999 end
	return n
end

function PO:SubmitDetailQueue(form)
	form = form or (self.detailForm)
	if not form then return false end
	local info = form.umQueueBtn and form.umQueueBtn.umInfo
	if not info and type(form.GetRecipeInfo) == "function" then
		local ok, i = pcall(form.GetRecipeInfo, form)
		if ok then info = i end
	end
	if not (info and info.recipeID) then return false end
	local qty = self:ReadQueueQty(form.umQueueQty)
	local ok = self:QuickQueue(info, qty)
	if form.umQueueQty then form.umQueueQty:SetText("1") end
	return ok
end

local function CreateTemplated(kind, parent, template)
	local ok, frame = pcall(CreateFrame, kind, nil, parent, template)
	if ok and frame then
		frame.umTemplate = template
		return frame
	end
	local fallback = CreateFrame(kind, nil, parent)
	return fallback
end

function PO:EnsureDetailQueue(form)
	if not form or type(CreateFrame) ~= "function" then return form and form.umQueueBtn end
	if form.umQueueBtn and form.umQueueQty then return form.umQueueBtn end
	if form.umQueueBtn then form.umQueueBtn:Hide() end -- old bare "+ Queue" button
	self.detailForm = form

	local box = CreateTemplated("EditBox", form, "InputBoxTemplate")
	box:SetSize(42, 22)
	box:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 18, PO.QUEUE_ROW_BOTTOM)
	if box.SetAutoFocus then box:SetAutoFocus(false) end
	if box.SetNumeric then box:SetNumeric(true) end
	if box.SetMaxLetters then box:SetMaxLetters(3) end
	if box.SetJustifyH then box:SetJustifyH("CENTER") end
	box:SetText("1")
	box:SetScript("OnEnterPressed", function(self) PO:SubmitDetailQueue(form); if self.ClearFocus then self:ClearFocus() end end)
	box:SetScript("OnEscapePressed", function(self) self:SetText("1"); if self.ClearFocus then self:ClearFocus() end end)
	box:SetScript("OnEditFocusGained", function(self) if self.HighlightText then self:HighlightText() end end)
	box:SetScript("OnEnter", function(self)
		TipTop(self, "Quantity", { "Type how many to queue, then press Enter or click Add to Queue." })
	end)
	box:SetScript("OnLeave", function() TipHide() end)
	form.umQueueQty = box

	local b = CreateTemplated("Button", form, "UIPanelButtonTemplate")
	b:SetSize(106, 22)
	-- InputBoxTemplate draws left/right caps about 5px past the box, so leave 8px between them.
	b:SetPoint("LEFT", box, "RIGHT", 8, 0)
	if b.SetText then b:SetText("Add to Queue") end
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp") end
	if form.GetFrameLevel and b.SetFrameLevel then b:SetFrameLevel((form:GetFrameLevel() or 1) + 6) end
	b:SetScript("OnClick", function() PO:SubmitDetailQueue(form) end)
	b:SetScript("OnEnter", function(self)
		TipTop(self, "Add to Queue", { "Queues this recipe for the typed quantity.", "Its reagents are added to the Craft Queue shopping list at the Auction House." })
	end)
	b:SetScript("OnLeave", function() TipHide() end)
	b.umInfo = nil
	form.umQueueBtn = b
	box:Hide()
	b:Hide()
	return b
end

-- Places the stacked Cost / Sell (net) / Profit (/ Sell rate) lines so they never sit on the Track Recipe checkbox
-- or the [ qty ] [ Add to Queue ] row. Track Recipe sits at the bottom-right of the detail pane on
-- WoW Forever, so the lines go on their own rows above the queue row, left aligned.
--
-- Three separate single-line FontStrings, not one multi-line FontString: with SetWordWrap(false)
-- WoW Forever draws newline-separated text as ONE line and truncates the rest with "...", which cut
-- off Sell (net) and Profit entirely.
PO.SUMMARY_BOTTOM = 54   -- bottom of the lowest summary line (Profit, or Sell rate when shown) (queue row: bottom 24 + height 22 = top 46)
PO.SUMMARY_GAP = 4       -- gap between stacked lines
PO.SUMMARY_WIDTH = 340   -- generous single-line width so a long gold value never clips
PO.SUMMARY_FONT_SIZE = 16

-- Coin icons on the 16px summary lines: the shared CraftProfit-style markup
-- "|T...UI-SilverIcon:0:0:2:0|t" (size 0 = font height) draws the coins about 19px too high on this
-- 16px outlined font when the summary was one multi-line FontString. Now that each line is its own
-- single-line FontString there is no multi-line lift, so the offset is 0 and the shared markup
-- "|T...UI-SilverIcon:0:0:2:0|t" is kept as-is (inline-texture y offsets are in pixels, positive = up).
PO.SUMMARY_COIN_Y = 0
SummaryCoins = function(text)
	if type(text) ~= "string" then return text end
	local y = PO.SUMMARY_COIN_Y or 0
	return (text:gsub("(|TInterface\\MoneyFrame\\UI%-%a+Icon:%d+:%d+:%-?%d+:)%-?%d+|t", function(head)
		return head .. y .. "|t"
	end))
end

function PO:CreateSummaryLine(form)
	local fs = form:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	if fs.SetFont then
		local font = fs.GetFont and select(1, fs:GetFont())
		if font then pcall(fs.SetFont, fs, font, PO.SUMMARY_FONT_SIZE, "OUTLINE") end
	end
	if fs.SetJustifyH then fs:SetJustifyH("LEFT") end
	if fs.SetJustifyV then fs:SetJustifyV("MIDDLE") end
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	if fs.SetWidth then fs:SetWidth(PO.SUMMARY_WIDTH) end
	fs:Hide()
	return fs
end

function PO:PlaceSummary(form, fs)
	if fs and not form.umProfitFS then
		-- Legacy single-FontString call: just anchor it above the queue row.
		fs:ClearAllPoints()
		fs:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 14, PO.SUMMARY_BOTTOM)
		fs.umPlacement = "aboveTrack"
		return
	end
	local profitFS, sellFS, costFS = form.umProfitFS, form.umSellFS, form.umCostFS
	if not (profitFS and sellFS and costFS) then return end
	local rateFS = form.umSellRateFS
	local rateOn = rateFS ~= nil and form.umSellRateShown == true
	if rateFS then
		rateFS:ClearAllPoints()
		rateFS:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 14, PO.SUMMARY_BOTTOM)
		rateFS.umPlacement = "aboveTrack"
	end
	profitFS:ClearAllPoints()
	if rateOn then
		-- Sell rate takes the bottom slot; Cost / Sell / Profit shift up by exactly one line.
		profitFS:SetPoint("BOTTOMLEFT", rateFS, "TOPLEFT", 0, PO.SUMMARY_GAP)
	else
		profitFS:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 14, PO.SUMMARY_BOTTOM)
	end
	sellFS:ClearAllPoints()
	sellFS:SetPoint("BOTTOMLEFT", profitFS, "TOPLEFT", 0, PO.SUMMARY_GAP)
	costFS:ClearAllPoints()
	costFS:SetPoint("BOTTOMLEFT", sellFS, "TOPLEFT", 0, PO.SUMMARY_GAP)
	for _, line in ipairs({ costFS, sellFS, profitFS, rateFS }) do
	  if line then
		if line.SetJustifyH then line:SetJustifyH("LEFT") end
		if line.SetWordWrap then line:SetWordWrap(false) end
		if line.SetWidth then line:SetWidth(PO.SUMMARY_WIDTH) end
		line.umPlacement = "aboveTrack"
	  end
	end
end

function PO:RefreshList()
	local pf, page, list, sb = Page()
	if not sb then return end
	self:EnsureControls()
	self:UpdateControls()
	local active = Enabled() and self:ListModified() and not External()
	if not active then
		if self.overlay then self.overlay:Hide() end
		if self.covered then CoverBlizzard(false); self.covered = false end
		self.displayRows = nil
		self.filteredTree = nil
		self.cachedTree = nil
		self.nativeSig = nil
		return
	end
	local f = self:EnsureOverlay()
	if not f then return end
	local dp = self.lastDataProvider or self:CurrentDataProvider()
	local tree = self:ReadTree(dp)
	self.sourceSig = SourceSig(dp)
	self.cachedTree = tree
	self.displayRows, self.filteredTree = self:BuildDisplayRows(tree, {
		mode = self:GetSortMode(), asc = self:GetSortAsc(), onlyProfit = self:GetOnlyProfit(), collapsed = self.collapsed,
	})
	f:Show()
	CoverBlizzard(true)
	self.covered = true
	if self:EnsureNative() then
		self:PopulateNative()
	end
	self:DrawOverlay()
end

-- ---------------------------------------------------------------------------
-- Profession window header: "Last scan: 12m ago" next to the profession title.
--
-- Timestamp = the freshest scan the addon actually prices from:
--   * In-game AH scan (UmbralMarketDB.liveScan.ts) while NS.GetLivePrice would overlay it, i.e. the
--     same rule UmbralScan uses: newer than 2h (US.MAX_AGE_SEC) and not older than the snapshot;
--   * otherwise the Umbral Market snapshot, using the same meta field order the header "Synced"
--     label, item tooltips and minimap use: meta.scanned or meta.ts or meta.generatedAt;
--   * otherwise, when there is no Umbral data at all and TSM is loaded, "TSM" (TSM exposes no scan
--     time through its API, so no age is shown);
--   * otherwise "No scan data".
-- Relative age uses NS.FormatAgo ("just now", "12m ago", "2h ago", "3d ago").
-- ---------------------------------------------------------------------------
PO.SCAN_LABEL_GAP = 11          -- px between the profession title and the label
PO.SCAN_LABEL_MAX_WIDTH = 170  -- single-line cap so it never reaches the right-side header widgets
PO.SCAN_LABEL_FALLBACK = { 70, -6 }
PO.SCAN_LABEL_COLOR = { 0.72, 0.66, 0.55 } -- muted warm grey / gold, native to the header

local SCAN_SOURCE_LABEL = {
	live = "In-game AH scan",
	umbral = "Umbral Market snapshot",
	tsm = "TSM",
}

local function ScanNow()
	return (type(time) == "function" and time()) or 0
end

local function SnapshotScanTime()
	local activeRaw = NS.GetMarketData()
	local meta = (NS.Engine and NS.Engine.meta) or (type(activeRaw) == "table" and activeRaw.meta)
	if type(meta) ~= "table" then return 0 end
	return tonumber(meta.scanned or meta.ts or meta.generatedAt) or 0
end

-- Returns ts (number or nil), sourceKey ("live" | "umbral" | "tsm" | "auctionator" | nil)
function PO:GetLastScanInfo()
	local US = NS.UmbralScan
	local live = (US and type(US.GetLastScan) == "function") and (tonumber(US:GetLastScan()) or 0) or 0
	local snap = SnapshotScanTime()
	if live > 0 then
		local maxAge = (US and tonumber(US.MAX_AGE_SEC)) or (2 * 3600)
		local age = math.max(0, ScanNow() - live)
		if age <= maxAge and not (snap > 0 and live < snap) then
			return live, "live"
		end
	end
	local stale = NS.IsUmbralSnapshotStale and NS.IsUmbralSnapshotStale()
	if stale then
		if NS.IsPriceSourceAvailable and NS.IsPriceSourceAvailable("tsm") then return snap > 0 and snap or nil, "tsm" end
		if NS.IsPriceSourceAvailable and NS.IsPriceSourceAvailable("auctionator") then return snap > 0 and snap or nil, "auctionator" end
	end
	if snap > 0 then return snap, "umbral" end
	if NS.IsPriceSourceAvailable and NS.IsPriceSourceAvailable("tsm") then return nil, "tsm" end
	if NS.IsPriceSourceAvailable and NS.IsPriceSourceAvailable("auctionator") then return nil, "auctionator" end
	return nil, nil
end

local function ClockText(ts)
	if not ts or ts <= 0 or type(date) ~= "function" then return nil end
	local ok, s = pcall(date, "%I:%M %p", ts)
	if not ok or type(s) ~= "string" then return nil end
	return (s:gsub("^0", ""))
end

local function ExactText(ts)
	if not ts or ts <= 0 or type(date) ~= "function" then return nil end
	local ok, s = pcall(date, "%b %d, %Y %I:%M %p", ts)
	if not ok or type(s) ~= "string" then return nil end
	return (s:gsub(" 0(%d:)", " %1"))
end

-- Returns labelText, ts, sourceKey
function PO:LastScanLabelText()
	local ts, src = self:GetLastScanInfo()
	if src == "tsm" then
		return (ts and ts > 0) and "Last scan: TSM (fallback)" or "Last scan: TSM", ts, src
	end
	if src == "auctionator" then
		return (ts and ts > 0) and "Last scan: Auctionator (fallback)" or "Last scan: Auctionator", ts, src
	end
	if ts and ts > 0 then
		local ago = NS.FormatAgo and NS.FormatAgo(ts) or ""
		return "Last scan: " .. ago, ts, src
	end
	return "Last scan: No scan data", nil, nil
end

-- Tooltip lines: { text, r, g, b }
function PO:LastScanTooltipLines()
	local ts, src = self:GetLastScanInfo()
	local lines = {}
	if ts and ts > 0 then
		local ago = NS.FormatAgo and NS.FormatAgo(ts) or ""
		local clock = ClockText(ts)
		lines[#lines + 1] = { ago .. (clock and (" (" .. clock .. ")") or ""), 0.92, 0.89, 0.82 }
		local exact = ExactText(ts)
		if exact then lines[#lines + 1] = { exact, 0.75, 0.70, 0.60 } end
		lines[#lines + 1] = { "Source: " .. (SCAN_SOURCE_LABEL[src] or tostring(src)), 0.78, 0.64, 0.42 }
		if src == "live" then
			local snap = SnapshotScanTime()
			if snap > 0 then
				lines[#lines + 1] = { "Umbral Market snapshot: " .. (NS.FormatAgo and NS.FormatAgo(snap) or ""), 0.65, 0.60, 0.50 }
			end
		end
	elseif src == "tsm" or src == "auctionator" then
		local lbl = (src == "tsm") and "TSM" or "Auctionator"
		lines[#lines + 1] = { "Source: " .. lbl .. " (fallback)", 0.78, 0.64, 0.42 }
		local snap = SnapshotScanTime()
		if snap > 0 then
			lines[#lines + 1] = { "Umbral Market snapshot stale: " .. (NS.FormatAgo and NS.FormatAgo(snap) or ""), 0.65, 0.60, 0.50 }
		else
			lines[#lines + 1] = { "No Umbral Market scan data loaded.", 0.75, 0.70, 0.60 }
		end
	else
		lines[#lines + 1] = { "No scan data", 0.75, 0.70, 0.60 }
	end
	return lines
end

local function ProfessionTitleText(pf)
	if not pf then return nil end
	local tc = pf.TitleContainer
	if tc and tc.TitleText then return tc.TitleText end
	if pf.TitleText then return pf.TitleText end
	local g = rawget(_G, "ProfessionsFrameTitleText")
	if g then return g end
	if type(pf.GetTitleText) == "function" then
		local ok, t = pcall(pf.GetTitleText, pf)
		if ok and type(t) == "table" then return t end
	end
	return nil
end
PO.ProfessionTitleText = function(_, pf) return ProfessionTitleText(pf) end

function PO:AnchorScanLabel(holder)
	local pf = rawget(_G, "ProfessionsFrame")
	if not (holder and pf) then return end
	holder:ClearAllPoints()
	-- Pin inside the top title bar immediately to the right of the profession portrait icon.
	holder:SetPoint("LEFT", pf, "TOPLEFT", 66, -11)
	holder.umAnchor = "titlebar-left"
end

function PO:EnsureScanLabel()
	local pf = rawget(_G, "ProfessionsFrame")
	if not pf or type(CreateFrame) ~= "function" then return nil end
	if self.scanLabel then return self.scanLabel end
	local holder = CreateFrame("Frame", "UmbralMarketProfScanLabel", pf)
	holder:SetSize(PO.SCAN_LABEL_MAX_WIDTH, 16)
	if holder.EnableMouse then holder:EnableMouse(true) end
	local base = 1
	local title = ProfessionTitleText(pf)
	local tc = pf.TitleContainer
	if tc and type(tc.GetFrameLevel) == "function" then base = math.max(base, tc:GetFrameLevel() or 1) end
	if title and type(title.GetParent) == "function" then
		local tp = title:GetParent()
		if tp and type(tp.GetFrameLevel) == "function" then base = math.max(base, tp:GetFrameLevel() or 1) end
	end
	if type(pf.GetFrameLevel) == "function" then base = math.max(base, pf:GetFrameLevel() or 1) end
	if holder.SetFrameLevel then holder:SetFrameLevel(base + 10) end
	local fs = holder:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs:SetPoint("LEFT", holder, "LEFT", 0, 0)
	if fs.SetJustifyH then fs:SetJustifyH("LEFT") end
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	if fs.SetMaxLines then fs:SetMaxLines(1) end
	if fs.SetWidth then fs:SetWidth(PO.SCAN_LABEL_MAX_WIDTH) end
	local c = PO.SCAN_LABEL_COLOR
	if fs.SetTextColor then fs:SetTextColor(c[1], c[2], c[3]) end
	holder.text = fs
	holder:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Last scan", 0.95, 0.79, 0.37)
		for _, l in ipairs(PO:LastScanTooltipLines()) do
			GameTooltip:AddLine(l[1], l[2], l[3], l[4])
		end
		GameTooltip:Show()
	end)
	holder:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)
	-- Keep the relative age fresh while the window stays open.
	holder._elapsed = 0
	holder:SetScript("OnUpdate", function(self, elapsed)
		self._elapsed = (self._elapsed or 0) + (elapsed or 0)
		if self._elapsed >= 15 then
			self._elapsed = 0
			PO:UpdateScanLabel()
		end
	end)
	holder:Hide()
	self.scanLabel = holder
	if not self.scanLabelShowHooked and type(pf.HookScript) == "function" then
		self.scanLabelShowHooked = true
		pcall(pf.HookScript, pf, "OnShow", function() PO:UpdateScanLabel() end)
	end
	if not self.scanListenerReady and NS.UmbralScan and type(NS.UmbralScan.RegisterListener) == "function" then
		self.scanListenerReady = true
		NS.UmbralScan:RegisterListener(function()
			PO:Invalidate()
			PO:UpdateScanLabel()
		end)
	end
	return holder
end

function PO:UpdateScanLabel()
	local pf = rawget(_G, "ProfessionsFrame")
	if not pf then return end
	if not Enabled() then
		if self.scanLabel then self.scanLabel:Hide() end
		return
	end
	local holder = self:EnsureScanLabel()
	if not holder then return end
	self:AnchorScanLabel(holder)
	local txt = self:LastScanLabelText()
	holder.text:SetText(txt)
	local w = PO.SCAN_LABEL_MAX_WIDTH
	if holder.text.GetStringWidth then
		local sw = tonumber(holder.text:GetStringWidth()) or 0
		if sw > 0 then w = math.min(PO.SCAN_LABEL_MAX_WIDTH, math.ceil(sw) + 4) end
	end
	holder:SetWidth(w)
	if pf.IsShown and not pf:IsShown() then holder:Hide(); return end
	holder:Show()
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
			tooltip:AddLine("|cfff3c95fTradewind|r")
			tooltip:AddLine(PO:SummaryTooltipText(owner.umProfit))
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
	for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "TRADE_SKILL_SHOW", "TRAINER_SHOW", "TRAINER_UPDATE",
		"BAG_UPDATE_DELAYED", "TRADE_SKILL_LIST_UPDATE" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event, arg1)
		if event == "ADDON_LOADED" then
			if arg1 == "Blizzard_Professions" then PO:SetupProfession() end
			if arg1 == "Blizzard_TrainerUI" then PO:SetupTrainer() end
		elseif event == "PLAYER_LOGIN" then
			PO:InstallFilterMenu()
			PO:SetupProfession(); PO:SetupTrainer(); PO:InstallTrainerTooltip()
		elseif event == "TRADE_SKILL_SHOW" then
			PO:Invalidate(); PO:SetupProfession(); PO:RefreshProfession()
		elseif event == "BAG_UPDATE_DELAYED" or event == "TRADE_SKILL_LIST_UPDATE" then
			PO:ScheduleCountRefresh()
		elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
			PO:Invalidate(); PO:SetupTrainer(); PO:InstallTrainerTooltip(); PO:RefreshTrainer()
		end
	end)
	PO.watcher = ev
end
