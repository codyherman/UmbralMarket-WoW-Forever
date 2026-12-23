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
	local raw = UmbralMarketData
	if not raw or not raw.items then
		self.ready = false
		self.allItems = {}
		self.byId = {}
		self.cheap = {}
		self.dear = {}
		self.biggest = {}
		self.sellingOut = {}
		self.cooldowns = {}
		self.crafts = {}
		self.tiles = {}
		return
	end

	self.meta = raw.meta or {}
	self.days = raw.days or {}
	self.raidCost = raw.raidCost
	self.allItems = {}
	self.byId = {}

	local maxGpd = 1

	for id, r in pairs(raw.items) do
		local mkt = r.mkt or 0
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

		local p7, q7 = ExtractWindow(r.h, 7)
		local p43, _ = ExtractWindow(r.h, 43)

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
			spark7 = spark7,
			hist43 = p43,
			rawH = r.h,
		}

		self:BuildHistory(item, r, raw)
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
local function CollectHourly(raw, r)
	local src = r.hh or r.hourly
	if not src and type(raw.hourly) == "table" then src = raw.hourly[r.id] end
	if type(src) ~= "table" then return nil end
	local out = {}
	for k, pt in pairs(src) do
		local t, v
		if type(pt) == "table" then
			t = pt.t or pt.ts or pt[1]
			v = pt.p or pt.v or pt.price or pt[2]
		elseif type(pt) == "number" and type(k) == "number" and k > 1e9 then
			t, v = k, pt
		end
		if type(t) == "number" and type(v) == "number" and v > 0 then
			out[#out + 1] = { t = t, v = v, hourly = true }
		end
	end
	if #out == 0 then return nil end
	table.sort(out, function(a, b) return a.t < b.t end)
	return out
end

function E:BuildHistory(item, r, raw)
	raw = raw or {}
	local pts = {}
	local days = self.days or {}
	local h = r and r.h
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
		item.nowPoint = { t = nowT, v = item.mkt, now = true }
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

-- Returns points ({t=, v=, q=, now=}), stats { lo, hi, avg, first, last, change, n }, info { hourly=, label= }
function E:GetRangeSeries(item, rangeId)
	rangeId = (rangeId and self.RANGES[rangeId]) and rangeId or "7d"
	local R = self.RANGES[rangeId]
	if not item then return {}, {}, { label = R.label, id = rangeId } end
	if not item.daily then
		local base = item.isCooldownRow and self.byId and self.byId[item.id] or nil
		if base and base.daily then
			item.daily, item.hourly, item.nowT, item.nowPoint = base.daily, base.hourly, base.nowT, base.nowPoint
		else
			local raw = UmbralMarketData or {}
			self:BuildHistory(item, raw.items and raw.items[item.id], raw)
		end
	end
	local nowT = item.nowT or 0
	local cutoff = nowT - R.secs
	local useHourly = (R.short and item.hourly and #item.hourly > 0) and true or false
	local src = {}
	if useHourly then
		for _, p in ipairs(item.hourly) do
			if p.t >= cutoff and p.t <= nowT + 3600 then src[#src + 1] = p end
		end
	end
	if #src < 2 then
		useHourly = false
		src = {}
		for _, p in ipairs(item.daily or {}) do
			-- daily stamps are day starts; allow the day that overlaps the cutoff
			if p.t >= cutoff - 43200 then src[#src + 1] = p end
		end
	end
	local np = item.nowPoint
	if np then
		local last = src[#src]
		if not last or np.t > last.t then src[#src + 1] = np end
	end
	-- guarantee at least 2 points so a line renders: fall back to the most recent available points
	if #src < 2 then
		local all = {}
		for _, p in ipairs(item.daily or {}) do all[#all + 1] = p end
		if np and (not all[#all] or np.t > all[#all].t) then all[#all + 1] = np end
		local want = (rangeId == "3d") and 4 or 2
		src = {}
		for i = max(1, #all - want + 1), #all do src[#src + 1] = all[i] end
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
	return src, st, { hourly = useHourly, label = R.label, id = rangeId }
end

function E:GetRaidItemPrice(itemId)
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
