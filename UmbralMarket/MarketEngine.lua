-- MarketEngine: computes 7-day week-mark medians, cheap/dear rankings, gold/day,
-- selling-out urgency, cooldown/craft profits, highlight tiles, and raid consumable costs.
local _, NS = ...
local E = {}
NS.Engine = E

local floor, abs, max, min = math.floor, math.abs, math.max, math.min

local function Median(arr)
	local n = #arr
	if n == 0 then return nil end
	table.sort(arr)
	local mid = floor(n / 2)
	if n % 2 == 1 then
		return arr[mid + 1]
	else
		return (arr[mid] + arr[mid + 1]) / 2
	end
end

local function ExtractWindow(h, daysBack)
	local prices, qtys = {}, {}
	if not h or #h == 0 then return prices, qtys end
	local total = #h
	local startIdx = max(1, total - daysBack + 1)
	for i = startIdx, total do
		local pt = h[i]
		if pt and type(pt) == "table" then
			if pt[1] and pt[1] > 0 then prices[#prices + 1] = pt[1] end
			if pt[2] and pt[2] >= 0 then qtys[#qtys + 1] = pt[2] end
		end
	end
	return prices, qtys
end

local function ComputeTrendTag(series7, nowPrice, weekMed, pct)
	if not pct or abs(pct) < 0.12 then return nil end
	local n = #series7
	if n < 3 then
		return pct < 0 and "dip" or "jump"
	end
	local prev = series7[n - 1]
	local prev2 = series7[n - 2]
	if pct <= -0.12 then
		if prev and prev2 and prev2 > prev and prev >= nowPrice then
			return "sliding"
		end
		return "dip"
	elseif pct >= 0.12 then
		if prev and prev2 and prev2 < prev and prev <= nowPrice then
			return "climbing"
		end
		return "jump"
	end
	return nil
end

function E:Build()
	local raw = NS.GetMarketData()
	-- v1.0.8: keep an hourly price snapshot history for the 24h / 3d charts (scoped per house)
	if self.RecordHourlySnapshot then pcall(self.RecordHourlySnapshot, self, raw) end
	if not raw or not raw.items then
		self.ready = false
		-- Drop the previous snapshot's meta so the header, tooltips and freshness labels
		-- describe the selected house instead of a stale or other-house snapshot.
		self.meta = nil
		self.allItems = {}
		self.byId = {}
		self.cheap = {}
		self.dear = {}
		self.biggest = {}
		self.sellingOut = {}
		self.cooldowns = {}
		self.crafts = {}
		self.tiles = {}
		-- Also drop every other field a previous build filled from its snapshot, so raid
		-- prices, chart day stamps and gold/day scaling never carry over from another house.
		self.raidCost = nil
		self.days = {}
		self.maxGpd = 1
		return
	end

	self.meta = raw.meta or {}
	self.days = raw.days or {}
	self.raidCost = raw.raidCost
	self.allItems = {}
	self.byId = {}

	local maxGpd = 1

	local useFallback = NS.GetPreferredPrice and ((NS.UsesCustomOrStalePriceSource and NS.UsesCustomOrStalePriceSource()) or (NS.IsDefaultPriceSources and not NS.IsDefaultPriceSources()))
	local totalDays = #self.days
	for id, r in pairs(raw.items) do
		local mkt = r.mkt or 0
		local priceSource = "umbral"
		if useFallback then
			local ok, p, src = pcall(NS.GetPreferredPrice, id, mkt)
			if ok and type(p) == "number" and p > 0 then
				mkt = p
				priceSource = src or priceSource
			end
		end
		local avg = r.avg or 0
		local spd = r.spd or 0
		local qty = r.qty or 0
		local nListings = r.n or 0

		-- Guard against single-listing troll spikes (e.g., 10,000g recipe or 20x avg_sale outlier)
		local isOutlier = (nListings < 5) or (avg > 0 and mkt > avg * 8)
		local effectivePrice = mkt
		if avg > 0 and mkt > avg * 8 then
			effectivePrice = avg
		end
		local gpd = effectivePrice * spd

		local p7, q7
		if NS.ExtractRecentHistory then
			p7, q7 = NS.ExtractRecentHistory(r, totalDays, 7)
		else
			p7, q7 = ExtractWindow(r.h, 7)
		end

		local spark7 = {}
		for i = 1, #p7 do spark7[i] = p7[i] end
		if mkt > 0 then spark7[#spark7 + 1] = mkt end

		local p7Copy, q7Copy = {}, {}
		for i = 1, #p7 do p7Copy[i] = p7[i] end
		for i = 1, #q7 do q7Copy[i] = q7[i] end

		local weekMed = Median(p7Copy) or r.med or mkt
		local usualQty = Median(q7Copy) or qty

		local pct = nil
		if weekMed and weekMed > 0 and mkt > 0 then
			pct = (mkt / weekMed) - 1
		end

		local impact = 0
		if weekMed and mkt > 0 and spd > 0 then
			impact = abs(weekMed - mkt) * spd
		end

		local hoursLeft = nil
		local isSellingOut = false
		local isUrgent = false
		local stockRatio = 1
		if spd > 0.1 and qty >= 0 then
			hoursLeft = (qty / spd) * 24
			if usualQty and usualQty > 0 then
				stockRatio = qty / usualQty
			end
			if hoursLeft < 12 and usualQty and usualQty > 0 and qty < (0.5 * usualQty) and nListings >= 5 and gpd >= 100000 then
				isSellingOut = true
				if hoursLeft <= 4.5 then isUrgent = true end
			end
		end

		local catId, catLabel = NS.ClassifyItem(r.cls, r.sub)
		local trendTag = ComputeTrendTag(spark7, mkt, weekMed, pct)

		local item = {
			id = id,
			name = r.name or ("Item " .. tostring(id)),
			nameLower = (r.name or ""):lower(),
			q = r.q or 1,
			icon = r.icon or "",
			cls = r.cls or 0,
			sub = r.sub or 0,
			catId = catId,
			catLabel = catLabel,
			minp = r.minp or 0,
			mkt = mkt,
			snapMkt = r.mkt or 0,
			med = r.med or 0,
			qty = qty,
			n = nListings,
			chg24 = r.chg24 or 0,
			spd = spd,
			sr = r.sr or 0,
			avg = avg,
			gpd = gpd,
			isOutlier = isOutlier,
			weekMed = weekMed,
			pct = pct,
			impact = impact,
			trendTag = trendTag,
			usualQty = usualQty,
			hoursLeft = hoursLeft,
			stockRatio = stockRatio,
			isSellingOut = isSellingOut,
			isUrgent = isUrgent,
			priceSource = priceSource,
			spark7 = spark7,
		}

		-- Chart history (item.daily / item.hourly) is built lazily in GetRangeSeries() to keep login memory low.
		self.allItems[#self.allItems + 1] = item
		self.byId[id] = item
		if not isOutlier and gpd > maxGpd then maxGpd = gpd end
	end

	self.maxGpd = maxGpd
	for i = 1, #self.allItems do
		local it = self.allItems[i]
		it.gpdBar = min(1, it.gpd / maxGpd)
	end

	-- Biggest markets: liquid markets (not spoofed outliers), sorted by gold/day desc
	self.biggest = {}
	for i = 1, #self.allItems do
		local it = self.allItems[i]
		if it.gpd > 0 and not it.isOutlier then
			self.biggest[#self.biggest + 1] = it
		end
	end
	table.sort(self.biggest, function(a, b) return a.gpd > b.gpd end)

	-- Cheap today / Goin' Up (dear today): >= 20g/day, >= 5 listings, |pct| >= 12%, sorted by gold impact/day
	self.cheap = {}
	self.dear = {}
	for i = 1, #self.allItems do
		local it = self.allItems[i]
		if not it.isOutlier and it.gpd >= 200000 and it.pct then
			if it.pct <= -0.12 then
				self.cheap[#self.cheap + 1] = it
			elseif it.pct >= 0.12 then
				self.dear[#self.dear + 1] = it
			end
		end
	end
	table.sort(self.cheap, function(a, b) return a.impact > b.impact end)
	table.sort(self.dear, function(a, b) return a.impact > b.impact end)

	-- Selling out: hoursLeft < 12 AND qty < 0.5 * usualQty, sorted by hoursLeft ascending
	self.sellingOut = {}
	for i = 1, #self.allItems do
		local it = self.allItems[i]
		if it.isSellingOut then
			self.sellingOut[#self.sellingOut + 1] = it
		end
	end
	table.sort(self.sellingOut, function(a, b) return (a.hoursLeft or 999) < (b.hoursLeft or 999) end)

	-- Cooldowns & profitable crafts (profit = sell * qty * 0.95 - sum(reagents))
	self.cooldowns = {}
	self.crafts = {}
	for _, rec in ipairs(raw.recipes or {}) do
		local prodItem = self.byId[rec.prod]
		local sellUnit = prodItem and prodItem.mkt or 0
		local sellTotal = sellUnit * (rec.qty or 1)
		local matsCost = 0
		local matsOk = true
		local matsDetail = {}
		for _, rg in ipairs(rec.reagents or {}) do
			local ri = self.byId[rg[1]]
			local rp = ri and ri.mkt or 0
			if rp <= 0 then matsOk = false end
			matsCost = matsCost + rp * rg[2]
			matsDetail[#matsDetail + 1] = {
				id = rg[1],
				name = ri and ri.name or ("Item " .. tostring(rg[1])),
				q = ri and ri.q or 1,
				qty = rg[2],
				unit = rp,
				total = rp * rg[2],
			}
		end
		-- v1.0.5: never hide a recipe because a price is missing; unknown values stay nil (shown as "-").
		do
			local sellKnown = sellTotal > 0
			local profit, profitPerDay = nil, nil
			if sellKnown and matsOk then
				profit = floor(sellTotal * 0.95 - matsCost + 0.5)
			end
			local cdDays = rec.cd or 0
			if profit then profitPerDay = cdDays > 0 and floor(profit / cdDays + 0.5) or profit end
			local row = {
				id = (rec.prod and rec.prod > 0) and rec.prod or nil,
				recipeId = rec.id,
				name = rec.name,
				prodName = prodItem and prodItem.name or rec.name,
				prof = rec.prof or "",
				q = prodItem and prodItem.q or 1,
				icon = prodItem and prodItem.icon or "",
				catId = prodItem and prodItem.catId or "other",
				catLabel = rec.prof or "Craft",
				cdDays = cdDays,
				matsCost = matsOk and matsCost or nil,
				sellTotal = sellKnown and sellTotal or nil,
				mkt = sellUnit,
				profit = profit,
				priceMissing = not (sellKnown and matsOk) or nil,
				spell = rec.spell,
				profitPerDay = profitPerDay,
				matsDetail = matsDetail,
				weekMed = prodItem and prodItem.weekMed or sellUnit,
				pct = prodItem and prodItem.pct or 0,
				spark7 = prodItem and prodItem.spark7 or {},
				hist43 = prodItem and prodItem.hist43 or {},
				gpd = prodItem and prodItem.gpd or 0,
				gpdBar = prodItem and prodItem.gpdBar or 0,
				spd = prodItem and prodItem.spd or 0,
				sr = prodItem and prodItem.sr or 0,
				qty = prodItem and prodItem.qty or 0,
				usualQty = prodItem and prodItem.usualQty or 0,
				hoursLeft = prodItem and prodItem.hoursLeft or nil,
				isSellingOut = prodItem and prodItem.isSellingOut or false,
				isUrgent = prodItem and prodItem.isUrgent or false,
				isCooldownRow = true,
				nameLower = (rec.name or ""):lower(),
			}
			if cdDays > 0 then
				self.cooldowns[#self.cooldowns + 1] = row
			else
				self.crafts[#self.crafts + 1] = row
			end
		end
	end
	local function ByProfitDesc(a, b)
		local pa, pb = a.profit, b.profit
		if pa == nil and pb == nil then return (a.recipeId or 0) < (b.recipeId or 0) end
		if pa == nil then return false end
		if pb == nil then return true end
		if pa ~= pb then return pa > pb end
		return (a.recipeId or 0) < (b.recipeId or 0)
	end
	table.sort(self.cooldowns, ByProfitDesc)
	table.sort(self.crafts, ByProfitDesc)

	self.tiles = {
		biggest = self.biggest[1],
		bestCooldown = self.cooldowns[1],
		cheapToday = self.cheap[1],
		dearToday = self.dear[1],
		sellingOut = self.sellingOut[1],
	}

	self.ready = true
end

-- Timestamped price history for the detail chart ranges (24h / 3d / 7d / 30d / 1y).
-- Daily points: days[i] is the UTC day stamp for h[i] = {price, qty} (false = no data that day).
-- The latest Umbral scan (meta.ts) is appended as the "Now" point.
-- If a future data file carries hourly points (item.hh / item.hourly, or raw.hourly[itemID]), they are
-- merged in and preferred for the short 24h / 3d windows.
-- v1.0.8: compact hourly snapshots written by update_umbral_data.ps1 (one price per item per hourly
-- refresh, kept for 8 days): raw.hourly = { ts = {t1, t2, ...}, items = { [itemID] = {v1, v2, ...} } }
-- (false = not listed at that snapshot). Plus hourly snapshots the addon records itself in
-- UmbralMarketDB.hourlySnap while you play (same layout).
-- v1.1.0: an hourly value is a plain price (legacy), a "price:listed" string, or {price, listed}.
local function SplitHourlyValue(v)
	if type(v) == "number" then return v, nil end
	if type(v) == "string" then
		local p, q = v:match("^%s*([%d%.]+)%s*:%s*(%d+)")
		return tonumber(p), tonumber(q)
	end
	if type(v) == "table" then
		local p = tonumber(v[1] or v.p or v.v or v.price)
		local q = tonumber(v[2] or v.q or v.listed or v.qty)
		return p, q
	end
	return nil, nil
end

local function CompactHourly(h, id, add)
	if type(h) ~= "table" or type(h.ts) ~= "table" or type(h.items) ~= "table" then return end
	local series = h.items[id]
	if type(series) ~= "table" then return end
	-- optional parallel listed arrays (hourly.listed[id] or hourly.qty[id])
	local par = nil
	if type(h.listed) == "table" and type(h.listed[id]) == "table" then par = h.listed[id]
	elseif type(h.qty) == "table" and type(h.qty[id]) == "table" then par = h.qty[id] end
	for i = 1, #h.ts do
		local t = h.ts[i]
		local v, q = SplitHourlyValue(series[i])
		if q == nil and par then q = tonumber(par[i]) end
		if type(t) == "number" and type(v) == "number" and v > 0 then add(t, v, q) end
	end
end

local function CollectHourly(raw, r)
	local src = r.hh or r.hourly
	if not src and type(raw.hourly) == "table" and type(raw.hourly.ts) ~= "table" then src = raw.hourly[r.id] end
	local out, seen = {}, {}
	local function add(t, v, q)
		if seen[t] then
			-- same hour from two sources: keep a listed count if the stored one lacks it
			if q ~= nil then
				for _, e in ipairs(out) do
					if e.t == t and e.q == nil then e.q = q end
				end
			end
			return
		end
		seen[t] = true
		out[#out + 1] = { t = t, v = v, q = q, hourly = true }
	end
	if type(src) == "table" then
	for k, pt in pairs(src) do
		local t, v, q
		if type(pt) == "table" then
			t = pt.t or pt.ts or pt[1]
			if pt.t or pt.ts or pt.p or pt.price or (type(pt[1]) == "number" and pt[1] > 1e9) then
				v = pt.p or pt.v or pt.price or pt[2]
				q = tonumber(pt.q or pt.listed or pt.qty or ((pt.t or pt.ts) and pt[3] or nil))
			else
				-- {price, listed}
				v = pt[1]
				q = tonumber(pt[2])
			end
			v = tonumber(v)
		elseif type(pt) == "number" and type(k) == "number" and k > 1e9 then
			t, v = k, pt
		end
		if type(t) == "number" and type(v) == "number" and v > 0 then add(t, v, q) end
	end
	end
	CompactHourly(raw.hourly, r.id, add)
	local activeKey = (raw and NS.HouseKeyFromMeta and NS.HouseKeyFromMeta(raw.meta)) or (NS.GetSelectedHouseKey and NS.GetSelectedHouseKey()) or nil
	local hStore
	if NS.db then
		if activeKey and type(NS.db.hourlySnapByHouse) == "table" and type(NS.db.hourlySnapByHouse[activeKey]) == "table" then
			hStore = NS.db.hourlySnapByHouse[activeKey]
		elseif type(NS.db.hourlySnap) == "table" then
			local legacyKey = NS.db.hourlySnap.houseKey or NS.DEFAULT_HOUSE_KEY or "us:E:alliance"
			if (not activeKey) or legacyKey == activeKey then
				hStore = NS.db.hourlySnap
			end
		end
	end
	CompactHourly(hStore, r.id, add)
	if #out == 0 then return nil end
	table.sort(out, function(a, b) return a.t < b.t end)
	return out
end

-- v1.0.8: remember this hourly scan's market price of every tracked item in SavedVariables, so the
-- 24h / 3d charts get hourly points even before the updater has written its own hourly history.
local HOURLY_KEEP = 3 * 86400 -- 72h covers 24h & 3d charts while keeping SavedVariables compact
local HOURLY_MAX_SNAPS = 72
function E:RecordHourlySnapshot(raw)
	local db = NS.db
	if type(db) ~= "table" or type(raw) ~= "table" or type(raw.items) ~= "table" then return false end
	local ts = raw.meta and (raw.meta.ts or raw.meta.scanned)
	if type(ts) ~= "number" or ts <= 0 then return false end
	local houseKey = (NS.HouseKeyFromMeta and NS.HouseKeyFromMeta(raw.meta)) or (NS.GetSelectedHouseKey and NS.GetSelectedHouseKey()) or "us:E:alliance"
	if type(db.hourlySnapByHouse) ~= "table" then db.hourlySnapByHouse = {} end
	-- One-time migration of legacy single-house db.hourlySnap into its own house bucket
	if type(db.hourlySnap) == "table" and type(db.hourlySnap.ts) == "table" and #db.hourlySnap.ts > 0 then
		local legacyKey = db.hourlySnap.houseKey or NS.DEFAULT_HOUSE_KEY or "us:E:alliance"
		if not db.hourlySnapByHouse[legacyKey] then
			db.hourlySnapByHouse[legacyKey] = db.hourlySnap
			db.hourlySnapByHouse[legacyKey].houseKey = legacyKey
		end
	end
	local h = db.hourlySnapByHouse[houseKey]
	if type(h) ~= "table" or type(h.ts) ~= "table" or type(h.items) ~= "table" then
		h = { ts = {}, items = {}, houseKey = houseKey }
		db.hourlySnapByHouse[houseKey] = h
	end
	-- Keep db.hourlySnap synced to the active house for backward-compatible callers/tests
	db.hourlySnap = h
	-- Skip duplicating into SavedVariables when the updater already provides raw.hourly for this timestamp
	if type(raw.hourly) == "table" and type(raw.hourly.ts) == "table" and #raw.hourly.ts > 0 then
		if raw.hourly.ts[#raw.hourly.ts] == ts then return false end
	end
	for _, t in ipairs(h.ts) do if t == ts then return false end end
	local n = #h.ts
	if n > 0 and ts < h.ts[n] then return false end -- older data than what is stored
	local favs = type(db.favorites) == "table" and db.favorites or nil
	h.ts[n + 1] = ts
	for id, r in pairs(raw.items) do
		if type(id) == "number" and type(r) == "table" then
			local mkt = type(r.mkt) == "number" and r.mkt or 0
			local active = mkt > 0 and ((r.spd or 0) > 0 or (r.qty or 0) >= 3 or (favs and favs[id]))
			local series = h.items[id]
			if active or type(series) == "table" then
				if type(series) ~= "table" then series = {}; h.items[id] = series end
				for i = #series + 1, n do series[i] = false end
				if mkt > 0 then
					if type(r.qty) == "number" and r.qty > 0 then
						series[n + 1] = { mkt, r.qty }
					else
						series[n + 1] = mkt
					end
				else
					series[n + 1] = false
				end
			end
		end
	end
	for id, series in pairs(h.items) do
		if type(series) ~= "table" then h.items[id] = nil
		else for i = #series + 1, n + 1 do series[i] = false end end
	end
	-- drop snapshots older than 3 days or exceeding HOURLY_MAX_SNAPS (and prune vanished items)
	local drop = 0
	while drop < #h.ts and (h.ts[drop + 1] < ts - HOURLY_KEEP or (#h.ts - drop) > HOURLY_MAX_SNAPS) do drop = drop + 1 end
	if drop > 0 then
		for i = 1, #h.ts - drop do h.ts[i] = h.ts[i + drop] end
		for i = #h.ts, #h.ts - drop + 1, -1 do h.ts[i] = nil end
		for id, series in pairs(h.items) do
			local m = #series
			local hasAny = false
			for i = 1, m - drop do
				series[i] = series[i + drop]
				if series[i] then hasAny = true end
			end
			for i = m, m - drop + 1, -1 do series[i] = nil end
			if not hasAny then h.items[id] = nil end
		end
	end
	return true
end

function E:BuildHistory(item, r, raw)
	raw = raw or {}
	local pts = {}
	local days = self.days or {}
	local h = r and ((type(r.h) == "table" and r.h) or (NS.DecodeItemHistory and NS.DecodeItemHistory(r)))
	if type(h) == "table" then
		for i = 1, #days do
			local pt = h[i]
			if type(pt) == "table" and type(pt[1]) == "number" and pt[1] > 0 then
				pts[#pts + 1] = { t = days[i], v = pt[1], q = pt[2] }
			elseif type(pt) == "number" and pt > 0 then
				pts[#pts + 1] = { t = days[i], v = pt }
			end
		end
	end
	local nowT = (self.meta and (self.meta.ts or self.meta.scanned)) or (days[#days] and days[#days] + 86400) or 0
	item.hourly = r and CollectHourly(raw, r) or nil
	item.daily = pts
	item.nowT = nowT
	item.nowPoint = nil
	if item.mkt and item.mkt > 0 and nowT > 0 then
		-- v1.1.0: "Now" carries the live listed count so 24h / 3d hovers show "Listed: N"
		item.nowPoint = { t = nowT, v = item.mkt, q = item.qty, now = true }
	end
end

E.RANGES = {
	["24h"] = { secs = 86400,      label = "24-hour", short = true },
	["3d"]  = { secs = 3 * 86400,  label = "3-day",   short = true },
	["7d"]  = { secs = 7 * 86400,  label = "7-day" },
	["30d"] = { secs = 30 * 86400, label = "30-day" },
	["1y"]  = { secs = 365 * 86400, label = "1-year" },
}
E.RANGE_ORDER = { "24h", "3d", "7d", "30d", "1y" }

-- v1.0.8: every timeframe builds its own bucketed timeline for that window instead of zooming the
-- full daily chart:
--   24h: hourly buckets (up to 24)      3d: 6-hour buckets (up to 12)
--   7d:  daily buckets (up to 7)       30d: daily buckets (up to 30)
--   1y:  daily points (unchanged)
-- Each bucket holds the last price seen inside it; the latest scan ("Now") ends the line.
-- Hourly buckets use hourly snapshots when the data has them (raw.hourly from the updater, or
-- UmbralMarketDB.hourlySnap recorded in game). Buckets without data stay empty (no invented prices).
local function LocalOffset(t)
	if type(date) ~= "function" or not t then return 0 end
	local ok, l = pcall(date, "*t", t)
	local ok2, u = pcall(date, "!*t", t)
	if not ok or not ok2 or type(l) ~= "table" or type(u) ~= "table" then return 0 end
	local d = ((l.hour or 0) * 3600 + (l.min or 0) * 60 + (l.sec or 0))
		- ((u.hour or 0) * 3600 + (u.min or 0) * 60 + (u.sec or 0))
	local dd = (l.yday or 0) - (u.yday or 0)
	if dd > 1 then dd = -1 elseif dd < -1 then dd = 1 end
	return d + dd * 86400
end
E.LocalOffset = LocalOffset

local function BucketStart(t, size, off)
	return floor((t + off) / size) * size - off
end

E.BUCKETS = {
	["24h"] = { size = 3600,     tick = 3600,  label = 3 * 3600,  kind = "hour" },
	["3d"]  = { size = 6 * 3600,  tick = 6 * 3600, label = 86400, kind = "6h" },
	["7d"]  = { size = 86400,     tick = 86400, label = 86400,    kind = "day" },
	["30d"] = { size = 86400,     tick = 86400, label = 5 * 86400, kind = "day" },
}

-- X-axis ticks across [t0, t1]: { { t=, label=, major= } }
local function BuildTicks(rangeId, t0, t1, off)
	local B = E.BUCKETS[rangeId]
	local ticks = {}
	if not B then
		-- 1y: one tick per month (1st of each month, local time)
		if type(date) == "function" then
			local ok, d = pcall(date, "*t", t0)
			if ok and type(d) == "table" then
				local y, m = d.year, d.month
				for _ = 1, 14 do
					m = m + 1
					if m > 12 then m = 1; y = y + 1 end
					-- os.time reads the table as local time = local midnight of the 1st
					local ok2, ts = pcall(os.time, { year = y, month = m, day = 1, hour = 0, min = 0, sec = 0 })
					if not ok2 or type(ts) ~= "number" or ts > t1 then break end
					ticks[#ticks + 1] = { t = ts, label = date("%b", ts), major = true }
				end
			end
		end
		return ticks
	end
	local t = BucketStart(t0, B.tick, off)
	if t < t0 then t = t + B.tick end
	while t <= t1 do
		local major, label
		if B.kind == "hour" then
			local lh = floor((t + off) / 3600) % 24
			major = (lh % 3 == 0)
			if major then label = date("%H:%M", t) end
		elseif B.kind == "6h" then
			local lh = floor((t + off) / 3600) % 24
			major = (lh == 0)
			label = major and date("%a %d", t) or date("%H:%M", t)
		else
			major = true
			label = date("%b %d", t + 43200) -- daily buckets are stamped at their start; label by that day
		end
		ticks[#ticks + 1] = { t = t, label = label, major = major }
		t = t + B.tick
	end
	return ticks
end
E.BuildTicks = BuildTicks

-- Returns points ({t=, v=, q=, now=, b0=, b1=}), stats { lo, hi, avg, first, last, change, n },
-- info { hourly=, label=, id=, t0=, t1=, bucket=, ticks=, hourlyData=, partial= }
function E:GetRangeSeries(item, rangeId)
	rangeId = (rangeId and self.RANGES[rangeId]) and rangeId or "7d"
	local R = self.RANGES[rangeId]
	if not item then return {}, {}, { label = R.label, id = rangeId } end
	if not item.daily then
		local base = item.isCooldownRow and self.byId and self.byId[item.id] or nil
		if base and base.daily then
			item.daily, item.hourly, item.nowT, item.nowPoint = base.daily, base.hourly, base.nowT, base.nowPoint
		else
			local raw = NS.GetMarketData() or {}
			self:BuildHistory(item, raw.items and raw.items[item.id], raw)
		end
	end
	local nowT = item.nowT or 0
	local np = item.nowPoint
	local B = E.BUCKETS[rangeId]
	local src, useHourly, hourlyData, partial = {}, false, false, false

	if not B then
		-- 1y / anything unbucketed: daily points inside the window (previous behaviour)
		local cutoff = nowT - R.secs
		for _, p in ipairs(item.daily or {}) do
			if p.t >= cutoff - 43200 then src[#src + 1] = p end
		end
		if np and (not src[#src] or np.t > src[#src].t) then src[#src + 1] = np end
	else
		local off = LocalOffset(nowT)
		local t1 = nowT
		local t0 = nowT - R.secs
		local size = B.size
		local samples = {}
		local hs = {}
		if size < 86400 then
			-- hourly / 6-hour buckets from hourly snapshots
			for _, p in ipairs(item.hourly or {}) do
				if p.t >= t0 and p.t <= t1 then hs[#hs + 1] = p end
			end
			-- a single snapshot (the latest scan, same as "Now") is not an hourly history yet
			if #hs >= 2 then
				useHourly, hourlyData = true, true
				for _, p in ipairs(hs) do samples[#samples + 1] = p end
			end
		end
		-- daily points: the bucket source for 7d / 30d, and a stand-in for 24h / 3d buckets that have
		-- no hourly snapshot yet (a daily point sits at 00:00 UTC, the start of its UTC day).
		-- Stand-in daily points are only used before the first hourly snapshot.
		local firstHourly = hourlyData and hs[1].t or nil
		for _, p in ipairs(item.daily or {}) do
			if size >= 86400 then
				-- days whose day-start lies inside the window (7 daily points for 7d, 30 for 30d)
				if p.t >= t0 and p.t <= t1 then samples[#samples + 1] = p end
			elseif (not hourlyData) or (p.t + 86400 <= firstHourly) then
				if p.t + 86400 > t0 and p.t <= t1 then
					samples[#samples + 1] = { t = max(p.t, t0), v = p.v, q = p.q, daily = true, dayT = p.t }
				end
			end
		end
		table.sort(samples, function(a, b) return a.t < b.t end)
		local byBucket, order = {}, {}
		for _, p in ipairs(samples) do
			local bs
			if size >= 86400 then
				bs = p.t -- daily history stamps are day starts (00:00 UTC)
			else
				bs = BucketStart(p.t, size, off)
			end
			local cur = byBucket[bs]
			if not cur then
				cur = { t = p.t, v = p.v, q = p.q, b0 = bs, b1 = bs + size, daily = p.daily }
				byBucket[bs] = cur
				order[#order + 1] = bs
			else
				cur.t, cur.v, cur.q = p.t, p.v, p.q -- last sample in the bucket
			end
		end
		table.sort(order)
		for _, bs in ipairs(order) do src[#src + 1] = byBucket[bs] end
		if np then
			local bs = (size >= 86400) and BucketStart(np.t, 86400, 0) or BucketStart(np.t, size, off)
			local last = src[#src]
			-- hourly buckets: "Now" replaces the last hourly sample of the current bucket; daily buckets
			-- keep the day's history point and add "Now" after it (as before)
			if size < 86400 and last and last.b0 == bs and not last.daily then
				last.t, last.v, last.now = np.t, np.v, true
				if np.q ~= nil then last.q = np.q end
			elseif not last or np.t > last.t then
				src[#src + 1] = { t = np.t, v = np.v, q = np.q, now = true, b0 = bs, b1 = bs + size }
			else
				-- now is older than the last daily stamp? keep it as the end point anyway
				src[#src + 1] = { t = np.t, v = np.v, q = np.q, now = true, b0 = bs, b1 = bs + size }
			end
		end
		if size < 86400 and not hourlyData then partial = true end
		if size < 86400 and hourlyData then
			local first = src[1]
			if first and first.t > t0 + size then partial = true end
		end
	end

	local st = { n = #src }
	if #src > 0 then
		local lo, hi, sum = src[1].v, src[1].v, 0
		for _, p in ipairs(src) do
			if p.v < lo then lo = p.v end
			if p.v > hi then hi = p.v end
			sum = sum + p.v
		end
		st.lo, st.hi, st.avg = lo, hi, sum / #src
		st.first, st.last = src[1].v, src[#src].v
		if st.first > 0 then st.change = (st.last / st.first) - 1 end
	end
	local info = { hourly = useHourly, label = R.label, id = rangeId, hourlyData = hourlyData, partial = partial }
	if nowT > 0 and B then
		info.t1 = nowT
		info.t0 = nowT - R.secs
		info.bucket = B and B.size or 86400
		info.ticks = BuildTicks(rangeId, info.t0, info.t1, LocalOffset(nowT))
	end
	return src, st, info
end

function E:GetRaidItemPrice(itemId)
	-- v1.1.0: follows the Settings > Price Sources priority (default: live UmbralScan, then snapshot)
	if NS.GetPreferredPrice then
		local ok, p = pcall(NS.GetPreferredPrice, itemId)
		if ok then
			if type(p) == "number" and p > 0 then return p end
			if NS.IsDefaultPriceSources and not NS.IsDefaultPriceSources() then return nil end
		end
	end
	-- v1.1.0: fresh UmbralScan live price wins over the snapshot
	if NS.GetLivePrice then
		local ok, lp = pcall(NS.GetLivePrice, itemId)
		if ok and type(lp) == "number" and lp > 0 then return lp end
	end
	local it = self.byId and self.byId[itemId]
	if it and it.mkt and it.mkt > 0 then return it.mkt end
	if self.raidCost and self.raidCost.prices and self.raidCost.prices[itemId] then
		return self.raidCost.prices[itemId]
	end
	return nil
end

function E:ComputeRaidRole(roleId, nightMode, optFlags)
	if not self.raidCost or not self.raidCost.roles then return nil end
	local role = nil
	for _, r in ipairs(self.raidCost.roles) do
		if r.id == roleId then role = r; break end
	end
	if not role then role = self.raidCost.roles[1] end
	if not role then return nil end

	local isProg = (nightMode == "progress")
	local raidItems = self.raidCost.items or {}
	local outLines = {}
	local total = 0
	local listedCount = 0
	local neededCount = 0

	local function EvalLine(ln, isOptional, enabled)
		local qty = isProg and (ln.progress or ln.qty or 0) or (ln.qty or 0)
		local bestId, bestPrice = nil, nil
		local alts = {}
		for _, iid in ipairs(ln.items or {}) do
			local p = self:GetRaidItemPrice(iid)
			local meta = raidItems[iid] or self.byId[iid] or {}
			alts[#alts + 1] = {
				id = iid,
				name = meta.name or ("Item " .. tostring(iid)),
				q = meta.q or 1,
				icon = meta.icon or "",
				effect = meta.effect or "",
				price = p,
			}
			if p and p > 0 and (not bestPrice or p < bestPrice) then
				bestId = iid
				bestPrice = p
			end
		end
		if not bestId and alts[1] then bestId = alts[1].id end
		local chosen = alts[1]
		for _, a in ipairs(alts) do
			if a.id == bestId then chosen = a; break end
		end

		local lineCost = (bestPrice and qty > 0) and (bestPrice * qty) or 0
		if enabled and qty > 0 then
			neededCount = neededCount + 1
			if bestPrice and bestPrice > 0 then
				listedCount = listedCount + 1
				total = total + lineCost
			end
		end

		outLines[#outLines + 1] = {
			chosen = chosen,
			alts = alts,
			qty = qty,
			unit = bestPrice,
			subtotal = enabled and lineCost or 0,
			isOptional = isOptional,
			isFlask = ln.flask and true or false,
			enabled = enabled,
		}
	end

	for _, ln in ipairs(role.lines or {}) do
		EvalLine(ln, false, true)
	end

	optFlags = optFlags or {}
	for _, ln in ipairs(role.optional or {}) do
		local enabled = false
		local firstId = ln.items and ln.items[1]
		if ln.flask then
			enabled = optFlags.flask and true or false
		elseif firstId == 20520 or firstId == 12662 then
			enabled = optFlags.rune and true or false
		elseif firstId == 13446 then
			enabled = optFlags.hpot and true or false
		else
			enabled = optFlags.other and true or false
		end
		EvalLine(ln, true, enabled)
	end

	return {
		role = role,
		lines = outLines,
		total = total,
		listedCount = listedCount,
		neededCount = neededCount,
	}
end
