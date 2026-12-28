-- UmbralScan: fast live Auction House scan for Umbral Market.
-- Supports WoW Forever 1.60.1's modern C_AuctionHouse browse API (primary) and Classic
-- QueryAuctionItems getAll API (fallback), with chunked OnUpdate processing so the client
-- never freezes. Stores lowest unit buyout + total listed quantity per itemID in
-- UmbralMarketDB.liveScan and overlays fresher prices onto tooltips, Crafts, and Craft Queue.
local _, NS = ...
local US = {}
NS.UmbralScan = US

local C = NS.C
local T = NS.Theme
local floor, max, min = math.floor, math.max, math.min

US.MAX_AGE_SEC = 2 * 3600       -- live scan overlay stays active for 2 hours
US.STALL_TIMEOUT = 20           -- seconds without AH progress before finishing partial
US.CHUNK_SIZE = 400             -- rows processed per OnUpdate frame

US.ahOpen = false
US.running = false
US.mode = nil                   -- "retail" | "classic"
US.pages = 0
US.keysByItem = {}
US.listeners = {}

local function Now()
	return (type(time) == "function" and time()) or 0
end

local function Clock()
	return (type(GetTime) == "function" and GetTime()) or Now()
end

local function Setting(key)
	if NS.GetSetting then return NS.GetSetting(key) end
	return true
end

local function ActiveHouseKey()
	if NS.GetSelectedHouseKey then return NS.GetSelectedHouseKey() end
	return "us:E:alliance"
end

local function SnapshotTimestamp()
	local raw = NS.GetMarketData()
	local meta = (NS.Engine and NS.Engine.meta) or (type(raw) == "table" and raw.meta)
	if type(meta) ~= "table" then return 0 end
	return tonumber(meta.ts or meta.scanned or meta.generatedAt) or 0
end

local function ReadLiveScan(db)
	if type(db) ~= "table" then return nil end
	local key = ActiveHouseKey()
	if type(db.liveScanByHouse) == "table" and type(db.liveScanByHouse[key]) == "table" then
		return db.liveScanByHouse[key]
	end
	local ls = db.liveScan
	if type(ls) == "table" then
		local lsKey = ls.houseKey or (NS.DEFAULT_HOUSE_KEY or "us:E:alliance")
		if lsKey == key then return ls end
	end
	return nil
end

local function EnsureLiveDB()
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	if type(db) ~= "table" then
		db = {}
		NS.db = db
	end
	local key = ActiveHouseKey()
	if type(db.liveScanByHouse) ~= "table" then db.liveScanByHouse = {} end
	if type(db.liveScan) == "table" and (tonumber(db.liveScan.ts) or 0) > 0 then
		local legacyKey = db.liveScan.houseKey or (NS.DEFAULT_HOUSE_KEY or "us:E:alliance")
		if not db.liveScanByHouse[legacyKey] then
			db.liveScanByHouse[legacyKey] = db.liveScan
			db.liveScanByHouse[legacyKey].houseKey = legacyKey
		end
	end
	local ls = db.liveScanByHouse[key]
	if type(ls) ~= "table" then
		ls = { ts = 0, prices = {}, qty = {}, houseKey = key }
		db.liveScanByHouse[key] = ls
	end
	ls.houseKey = key
	if type(ls.prices) ~= "table" then ls.prices = {} end
	if type(ls.qty) ~= "table" then ls.qty = {} end
	db.liveScan = ls
	return ls
end

function US:GetLastScan()
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	local ls = ReadLiveScan(db)
	return (type(ls) == "table" and tonumber(ls.ts)) or 0
end

function US:GetItemCount()
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	local ls = ReadLiveScan(db)
	if type(ls) ~= "table" or type(ls.prices) ~= "table" then return 0 end
	local n = 0
	for _ in pairs(ls.prices) do n = n + 1 end
	return n
end

function US:GetItemKey(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil end
	if self.keysByItem and self.keysByItem[itemID] then
		return self.keysByItem[itemID]
	end
	if C_AuctionHouse and type(C_AuctionHouse.MakeItemKey) == "function" then
		local ok, key = pcall(C_AuctionHouse.MakeItemKey, itemID)
		if ok and key then return key end
	end
	return nil
end

function US:RegisterListener(fn)
	if type(fn) == "function" then
		self.listeners[#self.listeners + 1] = fn
	end
end

function US:NotifyUpdated(count, partial)
	for _, fn in ipairs(self.listeners) do
		pcall(fn, count, partial)
	end
	if NS.CraftsTab and NS.CraftsTab.frame and NS.CraftsTab.Refresh then
		pcall(NS.CraftsTab.Refresh, NS.CraftsTab, true)
	end
	if NS.OverviewTab and NS.OverviewTab.frame and NS.OverviewTab.frame.IsShown and NS.OverviewTab.frame:IsShown() then
		if NS.OverviewTab.RenderVisibleRows then pcall(NS.OverviewTab.RenderVisibleRows, NS.OverviewTab) end
		if NS.OverviewTab.UpdateDetail then pcall(NS.OverviewTab.UpdateDetail, NS.OverviewTab) end
	end
	if NS.CraftQueue and NS.CraftQueue.RefreshAll then
		pcall(NS.CraftQueue.RefreshAll, NS.CraftQueue)
	end
end

-- ---------------------------------------------------------------------------
-- Shared live-price overlay: NS.GetLivePrice(itemID)
-- Returns: price, qty, ageSec, isLive (or nil when no fresher live scan price exists)
-- ---------------------------------------------------------------------------
function NS.GetLivePrice(itemID)
	itemID = tonumber(itemID)
	if not itemID then return nil end
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	local ls = ReadLiveScan(db)
	if type(ls) ~= "table" or type(ls.prices) ~= "table" then return nil end
	local ts = tonumber(ls.ts) or 0
	if ts <= 0 then return nil end
	local now = Now()
	local ageSec = max(0, now - ts)
	if ageSec > US.MAX_AGE_SEC then return nil end
	local snapTs = SnapshotTimestamp()
	if snapTs > 0 and ts < snapTs then return nil end
	local price = tonumber(ls.prices[itemID])
	if not price or price <= 0 then return nil end
	local qty = (type(ls.qty) == "table" and tonumber(ls.qty[itemID])) or 0
	return price, qty, ageSec, true
end

function US:FormatLiveAge(ageSec)
	ageSec = tonumber(ageSec) or 0
	if ageSec < 60 then return "Live just now" end
	if ageSec < 3600 then return string.format("Live %dm ago", floor(ageSec / 60)) end
	return string.format("Live %dh ago", floor(ageSec / 3600))
end

-- ---------------------------------------------------------------------------
-- Neutral Blackwater Auction House guard
-- Booty Bay, Gadgetzan, and Everlook use the shared neutral AH (25% deposit rate);
-- never store neutral AH prices under a faction auction house.
-- ---------------------------------------------------------------------------
local NEUTRAL_AH_ZONES = {
	["booty bay"] = true,
	["gadgetzan"] = true,
	["everlook"] = true,
}

function US:IsNeutralAuctionHouse()
	if type(GetAuctionHouseDepositRate) == "function" then
		local ok, rate = pcall(GetAuctionHouseDepositRate)
		if ok and type(rate) == "number" and rate >= 20 then
			return true
		end
	end
	for _, fn in ipairs({ GetSubZoneText, GetMinimapZoneText, GetZoneText }) do
		if type(fn) == "function" then
			local ok, z = pcall(fn)
			if ok and type(z) == "string" and NEUTRAL_AH_ZONES[z:lower():gsub("^%s+", ""):gsub("%s+$", "")] then
				return true
			end
		end
	end
	return false
end

local function ShouldPreserveExistingFullScan(ls, nowTs, isPartial, newCount)
	if not isPartial then return false end
	if type(ls) ~= "table" or ls.partial == true then return false end
	local prevTs = tonumber(ls.ts) or 0
	if prevTs <= 0 then return false end
	local age = max(0, (nowTs or Now()) - prevTs)
	if age > US.MAX_AGE_SEC then return false end
	local prevCount = 0
	if type(ls.prices) == "table" then
		for _ in pairs(ls.prices) do prevCount = prevCount + 1 end
	end
	return prevCount > newCount
end

-- ---------------------------------------------------------------------------
-- Storage: modern C_AuctionHouse browse results & Classic auction rows
-- ---------------------------------------------------------------------------
function US:StoreBrowseResults(results, nowTs, isPartial)
	if self:IsNeutralAuctionHouse() then
		if NS.Print then NS.Print("Neutral Blackwater AH scan skipped (not stored as faction house prices).") end
		return 0
	end
	if type(results) ~= "table" or #results == 0 then return 0 end
	local prices, qty, keys = {}, {}, {}
	local count = 0
	for i = 1, #results do
		local r = results[i]
		local key = type(r) == "table" and r.itemKey or nil
		local itemID = key and tonumber(key.itemID) or (type(r) == "table" and tonumber(r.itemID))
		local p = type(r) == "table" and tonumber(r.minPrice) or nil
		local q = type(r) == "table" and tonumber(r.totalQuantity) or 0
		if itemID and p and p > 0 then
			if not prices[itemID] then
				prices[itemID] = p
				qty[itemID] = q
				if key then keys[itemID] = key end
				count = count + 1
			else
				if p < prices[itemID] then
					prices[itemID] = p
					if key then keys[itemID] = key end
				end
				qty[itemID] = (qty[itemID] or 0) + q
			end
		end
	end
	if count == 0 then return 0 end
	local ts = nowTs or Now()
	local ls = EnsureLiveDB()
	if ShouldPreserveExistingFullScan(ls, ts, isPartial, count) then
		-- Merge partial updates into the recent full scan without wiping untouched items
		for id, p in pairs(prices) do ls.prices[id] = p end
		for id, q in pairs(qty) do ls.qty[id] = q end
		for id, k in pairs(keys) do self.keysByItem[id] = k end
		return count
	end
	ls.ts = ts
	ls.partial = isPartial and true or false
	ls.prices = prices
	ls.qty = qty
	self.keysByItem = keys
	return count
end

-- Classic fallback storage from a list of { itemID, unitBuyout, count } entries
function US:CommitAggregated(prices, qty, nowTs, isPartial)
	if self:IsNeutralAuctionHouse() then
		if NS.Print then NS.Print("Neutral Blackwater AH scan skipped (not stored as faction house prices).") end
		return 0
	end
	local count = 0
	for _ in pairs(prices) do count = count + 1 end
	if count == 0 then return 0 end
	local ts = nowTs or Now()
	local ls = EnsureLiveDB()
	if ShouldPreserveExistingFullScan(ls, ts, isPartial, count) then
		for id, p in pairs(prices) do ls.prices[id] = p end
		for id, q in pairs(qty) do ls.qty[id] = q end
		return count
	end
	ls.ts = ts
	ls.partial = isPartial and true or false
	ls.prices = prices
	ls.qty = qty
	return count
end

-- ---------------------------------------------------------------------------
-- Button text / state
-- ---------------------------------------------------------------------------
function US:UpdateButton()
	local b = self.button
	if not b then return end
	if self.running then
		if self.processing then
			local pct = self.procTotal and self.procTotal > 0
				and floor((self.procIndex or 0) * 100 / self.procTotal) or 0
			b:SetText(string.format("Indexing %d%%", pct))
		elseif self.mode == "retail" then
			b:SetText(string.format("Stop (%d)", self.pages or 0))
		else
			b:SetText("Scanning...")
		end
	else
		b:SetText("Tradewind Scan")
	end
end

-- ---------------------------------------------------------------------------
-- Chunked processor frame (keeps FPS smooth during huge scans)
-- ---------------------------------------------------------------------------
local driver = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
US.driver = driver

local RETAIL_EVENTS = {
	"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
	"AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
}

local function UnregisterScanEvents()
	if not driver then return end
	for _, ev in ipairs(RETAIL_EVENTS) do pcall(driver.UnregisterEvent, driver, ev) end
	pcall(driver.UnregisterEvent, driver, "AUCTION_ITEM_LIST_UPDATE")
end

function US:FinishCommit(prices, qty, keys, partial)
	local count = self:CommitAggregated(prices, qty, Now(), partial)
	if keys then self.keysByItem = keys end
	local elapsed = max(0, Clock() - (self.startTime or Clock()))
	self.running = false
	self.processing = false
	self.mode = nil
	self.procState = nil
	if driver then driver:SetScript("OnUpdate", nil) end
	UnregisterScanEvents()
	self:UpdateButton()
	if NS.Print then
		NS.Print(string.format("Tradewind Scan %s: %d items priced in %.1fs.",
			partial and "stopped early" or "complete", count, elapsed))
	end
	self:NotifyUpdated(count, partial)
	return count
end

function US:BeginChunkedBrowseStore(results, partial)
	if type(results) ~= "table" or #results == 0 then
		self.running = false
		self.processing = false
		self.mode = nil
		if driver then driver:SetScript("OnUpdate", nil) end
		UnregisterScanEvents()
		self:UpdateButton()
		if NS.Print then NS.Print("Tradewind Scan: no auction results returned.") end
		return 0
	end
	-- Small result sets (or headless tests without OnUpdate) store immediately
	if #results <= self.CHUNK_SIZE or not driver then
		local count = self:StoreBrowseResults(results, Now(), partial)
		local elapsed = max(0, Clock() - (self.startTime or Clock()))
		self.running = false
		self.processing = false
		self.mode = nil
		if driver then driver:SetScript("OnUpdate", nil) end
		UnregisterScanEvents()
		self:UpdateButton()
		if NS.Print then
			NS.Print(string.format("Tradewind Scan %s: %d items priced in %.1fs.",
				partial and "stopped early" or "complete", count, elapsed))
		end
		self:NotifyUpdated(count, partial)
		return count
	end
	self.processing = true
	self.procIndex = 0
	self.procTotal = #results
	local state = {
		results = results,
		idx = 1,
		prices = {},
		qty = {},
		keys = {},
		partial = partial,
	}
	self.procState = state
	self:UpdateButton()
	driver:SetScript("OnUpdate", function()
		local st = US.procState
		if not st then driver:SetScript("OnUpdate", nil); return end
		local stop = min(#st.results, st.idx + US.CHUNK_SIZE - 1)
		for i = st.idx, stop do
			local r = st.results[i]
			local key = type(r) == "table" and r.itemKey or nil
			local itemID = key and tonumber(key.itemID) or (type(r) == "table" and tonumber(r.itemID))
			local p = type(r) == "table" and tonumber(r.minPrice) or nil
			local q = type(r) == "table" and tonumber(r.totalQuantity) or 0
			if itemID and p and p > 0 then
				if not st.prices[itemID] then
					st.prices[itemID] = p
					st.qty[itemID] = q
					if key then st.keys[itemID] = key end
				else
					if p < st.prices[itemID] then
						st.prices[itemID] = p
						if key then st.keys[itemID] = key end
					end
					st.qty[itemID] = (st.qty[itemID] or 0) + q
				end
			end
		end
		st.idx = stop + 1
		US.procIndex = stop
		if st.idx > #st.results then
			US:FinishCommit(st.prices, st.qty, st.keys, st.partial)
		else
			US:UpdateButton()
		end
	end)
	return nil
end

function US:BeginChunkedClassicRead()
	local numBatch = (type(GetNumAuctionItems) == "function" and select(1, GetNumAuctionItems("list"))) or 0
	if not numBatch or numBatch <= 0 then
		self:FinishCommit({}, {}, nil, true)
		return 0
	end
	self.processing = true
	self.procIndex = 0
	self.procTotal = numBatch
	local state = { idx = 1, total = numBatch, prices = {}, qty = {} }
	self.procState = state

	local function Step()
		local st = US.procState
		if not st then return true end
		local stop = min(st.total, st.idx + US.CHUNK_SIZE - 1)
		for i = st.idx, stop do
			local ok, _, _, count, _, _, _, _, _, _, buyoutPrice, _, _, _, _, _, _, itemID = pcall(GetAuctionItemInfo, "list", i)
			if ok then
				count = tonumber(count) or 1
				if count < 1 then count = 1 end
				buyoutPrice = tonumber(buyoutPrice) or 0
				itemID = tonumber(itemID)
				if not itemID and type(GetAuctionItemLink) == "function" then
					local okL, link = pcall(GetAuctionItemLink, "list", i)
					if okL and type(link) == "string" then
						itemID = tonumber(link:match("item:(%d+)"))
					end
				end
				if itemID and buyoutPrice > 0 then
					local unit = floor(buyoutPrice / count)
					if unit > 0 then
						if not st.prices[itemID] or unit < st.prices[itemID] then
							st.prices[itemID] = unit
						end
						st.qty[itemID] = (st.qty[itemID] or 0) + count
					end
				end
			end
		end
		st.idx = stop + 1
		US.procIndex = stop
		if st.idx > st.total then
			US:FinishCommit(st.prices, st.qty, nil, false)
			return true
		end
		US:UpdateButton()
		return false
	end

	if numBatch <= self.CHUNK_SIZE or not driver then
		while not Step() do end
		return
	end
	self:UpdateButton()
	driver:SetScript("OnUpdate", function()
		if Step() and driver then driver:SetScript("OnUpdate", nil) end
	end)
end

-- ---------------------------------------------------------------------------
-- Scan flow (Start / Continue / Stop)
-- ---------------------------------------------------------------------------
function US:ContinueRetail()
	if not self.running or self.mode ~= "retail" then return end
	if C_AuctionHouse and type(C_AuctionHouse.HasFullBrowseResults) == "function" and C_AuctionHouse.HasFullBrowseResults() then
		self:Stop(false)
		return
	end
	if C_AuctionHouse and type(C_AuctionHouse.IsThrottledMessageSystemReady) == "function" then
		if C_AuctionHouse.IsThrottledMessageSystemReady() then
			if type(C_AuctionHouse.RequestMoreBrowseResults) == "function" then
				pcall(C_AuctionHouse.RequestMoreBrowseResults)
			end
		else
			self.waitingThrottle = true
		end
	elseif C_AuctionHouse and type(C_AuctionHouse.RequestMoreBrowseResults) == "function" then
		pcall(C_AuctionHouse.RequestMoreBrowseResults)
	end
end

function US:Stop(partial)
	if not self.running then return 0 end
	if self.processing then
		-- finish whatever we already indexed
		local st = self.procState
		if st then return self:FinishCommit(st.prices, st.qty, st.keys, true) end
	end
	UnregisterScanEvents()
	if self.mode == "retail" then
		local results = {}
		if C_AuctionHouse and type(C_AuctionHouse.GetBrowseResults) == "function" then
			local ok, res = pcall(C_AuctionHouse.GetBrowseResults)
			if ok and type(res) == "table" then results = res end
		end
		return self:BeginChunkedBrowseStore(results, partial and true or false)
	else
		self.running = false
		self.mode = nil
		if driver then driver:SetScript("OnUpdate", nil) end
		self:UpdateButton()
		return 0
	end
end

function US:Start()
	local ah = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not self.ahOpen and not (ah and ah.IsShown and ah:IsShown()) then
		if NS.Print then NS.Print("Open the Auction House first to run Tradewind Scan.") end
		return false
	end
	if self.running then
		self:Stop(true)
		return false
	end

	-- Primary path: WoW Forever 1.60.1 C_AuctionHouse browse scan
	if C_AuctionHouse and type(C_AuctionHouse.SendBrowseQuery) == "function" then
		if type(C_AuctionHouse.IsThrottledMessageSystemReady) == "function" and not C_AuctionHouse.IsThrottledMessageSystemReady() then
			if NS.Print then NS.Print("Auction House is busy — try Tradewind Scan again in a moment.") end
			return false
		end
		self.running = true
		self.processing = false
		self.mode = "retail"
		self.startTime = Clock()
		self.lastProgress = Clock()
		self.pages = 0
		self.waitingThrottle = false
		if driver then
			for _, ev in ipairs(RETAIL_EVENTS) do pcall(driver.RegisterEvent, driver, ev) end
			driver:SetScript("OnUpdate", function()
				if US.running and not US.processing and (Clock() - (US.lastProgress or 0)) > US.STALL_TIMEOUT then
					if NS.Print then NS.Print("Tradewind Scan: no response for " .. US.STALL_TIMEOUT .. "s, saving partial scan.") end
					US:Stop(true)
				end
			end)
		end
		local sorts = {}
		if Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price ~= nil then
			sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
		end
		local ok, err = pcall(C_AuctionHouse.SendBrowseQuery, {
			searchString = "",
			minLevel = 0,
			maxLevel = 0,
			filters = {},
			itemClassFilters = {},
			sorts = sorts,
		})
		if not ok then
			if NS.Print then NS.Print("Tradewind Scan failed: " .. tostring(err)) end
			self.running = false
			self.mode = nil
			UnregisterScanEvents()
			if driver then driver:SetScript("OnUpdate", nil) end
			self:UpdateButton()
			return false
		end
		self:UpdateButton()
		if NS.Print then NS.Print("Tradewind Scan started — scanning Auction House...") end
		return true
	end

	-- Fallback path: Classic QueryAuctionItems getAll scan
	if type(QueryAuctionItems) == "function" then
		local canQuery, canQueryAll = true, true
		if type(CanSendAuctionQuery) == "function" then
			local ok, cq, cqa = pcall(CanSendAuctionQuery)
			if ok then canQuery, canQueryAll = cq, cqa end
		end
		if not canQueryAll then
			if NS.Print then NS.Print("Tradewind Scan: fast getAll scan is on cooldown (15 min). Try again shortly.") end
			return false
		end
		if not canQuery then
			if NS.Print then NS.Print("Tradewind Scan: Auction House is busy, try again in a moment.") end
			return false
		end
		self.running = true
		self.processing = false
		self.mode = "classic"
		self.startTime = Clock()
		self.lastProgress = Clock()
		if driver then pcall(driver.RegisterEvent, driver, "AUCTION_ITEM_LIST_UPDATE") end
		local ok, err = pcall(QueryAuctionItems, "", nil, nil, 0, nil, nil, true)
		if not ok then
			if NS.Print then NS.Print("Tradewind Scan failed: " .. tostring(err)) end
			self.running = false
			self.mode = nil
			UnregisterScanEvents()
			self:UpdateButton()
			return false
		end
		self:UpdateButton()
		if NS.Print then NS.Print("Tradewind Scan started (getAll fast scan)...") end
		return true
	end

	if NS.Print then NS.Print("Tradewind Scan: no supported Auction House API on this client.") end
	return false
end

if driver then
	driver:SetScript("OnEvent", function(_, event)
		if not US.running or US.processing then return end
		if US.mode == "retail" then
			if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
				US.lastProgress = Clock()
				US.pages = (US.pages or 0) + 1
				US:UpdateButton()
				US:ContinueRetail()
			elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
				if US.waitingThrottle then
					US.waitingThrottle = false
					US:ContinueRetail()
				end
			end
		elseif US.mode == "classic" and event == "AUCTION_ITEM_LIST_UPDATE" then
			UnregisterScanEvents()
			US:BeginChunkedClassicRead()
		end
	end)
end

-- ---------------------------------------------------------------------------
-- Auction House button (gold-bordered UmbralMarket style, collision-safe)
-- ---------------------------------------------------------------------------
local function StartsRightOf(child, anchor)
	local ok, hit = pcall(function()
		if child.IsForbidden and child:IsForbidden() then return false end
		if not child:IsShown() or child:GetNumPoints() < 1 then return false end
		local point, rel, relPoint = child:GetPoint(1)
		return point == "LEFT" and rel == anchor and relPoint == "RIGHT"
	end)
	return ok and hit or false
end

function US:PlaceButton()
	local b = self.button
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if not (b and house) then return end
	b:ClearAllPoints()
	local anchor = house.MoneyFrameBorder
	if not anchor then
		b:SetPoint("BOTTOMLEFT", house, "BOTTOMLEFT", 200, 6)
		return
	end
	local ok, children = pcall(function() return { house:GetChildren() } end)
	if ok and type(children) == "table" then
		for _ = 1, 5 do
			local nextAnchor
			for _, child in ipairs(children) do
				if child ~= b and child ~= anchor and StartsRightOf(child, anchor) then
					nextAnchor = child
					break
				end
			end
			if not nextAnchor then break end
			anchor = nextAnchor
		end
	end
	b:SetPoint("LEFT", anchor, "RIGHT", 8, 0)
end

function US:ApplyVisibility()
	if self.button then
		local show = Setting("showUmbralScanButton") ~= false
		self.button:SetShown(show)
		if show then self:PlaceButton() end
	end
	if NS.CraftQueue and NS.CraftQueue.PlaceAHToggle then
		pcall(NS.CraftQueue.PlaceAHToggle, NS.CraftQueue)
	end
end

function US:CreateButton()
	local house = rawget(_G, "AuctionHouseFrame") or rawget(_G, "AuctionFrame")
	if self.button or not house or type(CreateFrame) ~= "function" then return self.button end
	local b = T and T.CreateFrame and T.CreateFrame("Button", "UmbralMarketScanButton", house)
		or CreateFrame("Button", "UmbralMarketScanButton", house)
	b:SetSize(104, 22)
	if b.SetBackdrop then
		b:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false,
			edgeSize = 10,
			insets = { left = 2, right = 2, top = 2, bottom = 2 },
		})
		b:SetBackdropColor(0.11, 0.09, 0.07, 0.96)
		b:SetBackdropBorderColor(0.95, 0.79, 0.37, 0.92)
	end
	local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs:SetPoint("CENTER", 0, 0)
	fs:SetTextColor(0.95, 0.79, 0.37)
	fs:SetText("Tradewind Scan")
	b.text = fs
	function b:SetText(txt) if self.text then self.text:SetText(txt) end end
	function b:GetText() return self.text and self.text:GetText() or "" end

	b:SetScript("OnClick", function()
		if US.running then
			US:Stop(true)
		else
			US:Start()
		end
	end)
	b:SetScript("OnEnter", function(self)
		if self.SetBackdropColor then self:SetBackdropColor(0.22, 0.17, 0.11, 0.98) end
		if GameTooltip then
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Tradewind Scan", 0.95, 0.79, 0.37)
			local last = US:GetLastScan()
			if last > 0 then
				GameTooltip:AddLine("Last scan: " .. US:FormatLiveAge(max(0, Now() - last)), 0.31, 0.82, 0.55)
				GameTooltip:AddLine(tostring(US:GetItemCount()) .. " items priced", 0.92, 0.89, 0.82)
			else
				GameTooltip:AddLine("No live scan yet.", 0.75, 0.70, 0.60)
			end
			GameTooltip:AddLine("Scans live AH buyouts and overlays fresh prices onto Tradewind tooltips, Crafts, and Craft Queue.", 0.65, 0.60, 0.50, true)
			if US.running then
				GameTooltip:AddLine("Click to stop early and save scanned items.", 1, 0.82, 0)
			end
			GameTooltip:Show()
		end
	end)
	b:SetScript("OnLeave", function(self)
		if self.SetBackdropColor then self:SetBackdropColor(0.11, 0.09, 0.07, 0.96) end
		if GameTooltip then GameTooltip:Hide() end
	end)

	self.button = b
	self:ApplyVisibility()
	self:PlaceButton()
	return b
end

-- Event watcher for Auction House open/close & load-on-demand
if type(CreateFrame) == "function" then
	local watcher = CreateFrame("Frame")
	pcall(watcher.RegisterEvent, watcher, "AUCTION_HOUSE_SHOW")
	pcall(watcher.RegisterEvent, watcher, "AUCTION_HOUSE_CLOSED")
	pcall(watcher.RegisterEvent, watcher, "ADDON_LOADED")
	watcher:SetScript("OnEvent", function(_, event, arg1)
		if event == "AUCTION_HOUSE_SHOW" then
			US.ahOpen = true
			US:CreateButton()
			US:ApplyVisibility()
			US:PlaceButton()
			if C_Timer and C_Timer.After then
				C_Timer.After(0, function() US:PlaceButton() end)
			end
		elseif event == "AUCTION_HOUSE_CLOSED" then
			US.ahOpen = false
			if US.running then US:Stop(true) end
		elseif event == "ADDON_LOADED" and (arg1 == "Blizzard_AuctionHouseUI" or arg1 == "Blizzard_AuctionUI") then
			US:CreateButton()
		end
	end)
	US.watcher = watcher
end
