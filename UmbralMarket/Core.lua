-- Core namespace, Umbral Market bronze-and-gold palette, formatters, SavedVariables, and slash commands.
local ADDON_NAME, NS = ...
NS.name = ADDON_NAME
NS.version = "1.2.3"

local floor, abs, max, min = math.floor, math.abs, math.max, math.min

NS.C = {
	bg        = { 0.043, 0.035, 0.031, 0.97 }, -- #0b0908
	panel     = { 0.078, 0.063, 0.051, 0.98 }, -- #14100d
	panel2    = { 0.106, 0.086, 0.071, 0.98 }, -- #1b1612
	inset     = { 0.051, 0.043, 0.035, 0.98 }, -- #0d0b09
	raised    = { 0.137, 0.110, 0.086, 0.98 }, -- #231c16
	headerBg  = { 0.067, 0.055, 0.043, 1.00 }, -- #110e0b
	rowAlt    = { 0.090, 0.073, 0.059, 0.65 },
	rowHover  = { 0.953, 0.788, 0.373, 0.09 },
	rowSelect = { 0.953, 0.788, 0.373, 0.16 },

	line      = { 0.839, 0.694, 0.471, 0.18 },
	lineMed   = { 0.839, 0.694, 0.471, 0.32 },
	lineHi    = { 0.839, 0.694, 0.471, 0.55 },
	gridLine  = { 0.839, 0.694, 0.471, 0.10 },

	text      = { 0.953, 0.914, 0.843, 1.00 }, -- #f3e9d7
	textDim   = { 0.804, 0.749, 0.655, 1.00 }, -- #cdbfa7
	textMuted = { 0.592, 0.541, 0.451, 1.00 }, -- #978a73
	textDark  = { 0.431, 0.388, 0.329, 1.00 }, -- #6e6354

	bronze    = { 0.788, 0.639, 0.420, 1.00 }, -- #c9a36b
	gold      = { 0.953, 0.788, 0.373, 1.00 }, -- #f3c95f
	gold2     = { 1.000, 0.875, 0.557, 1.00 }, -- #ffdf8e
	silver    = { 0.788, 0.816, 0.847, 1.00 }, -- #c9d0d8
	copper    = { 0.867, 0.561, 0.353, 1.00 }, -- #dd8f5a

	cheap     = { 0.941, 0.478, 0.384, 1.00 }, -- #f07a62 red: price DOWN / below week mark (stock colors: down = red)
	cheapBg   = { 0.941, 0.478, 0.384, 0.14 },
	fallBlue  = { 0.373, 0.725, 0.933, 1.00 }, -- #5fb9ee
	dear      = { 0.310, 0.820, 0.545, 1.00 }, -- #4fd18b green: price UP / above week mark (stock colors: up = green)
	dearBg    = { 0.310, 0.820, 0.545, 0.14 },
	urgent    = { 0.941, 0.350, 0.280, 1.00 },
	flat      = { 0.592, 0.541, 0.451, 1.00 },
}

NS.QUALITY_COLORS = {
	[0] = { 0.616, 0.616, 0.616 },
	[1] = { 0.945, 0.918, 0.863 },
	[2] = { 0.118, 1.000, 0.000 },
	[3] = { 0.165, 0.525, 0.933 },
	[4] = { 0.710, 0.294, 0.969 },
	[5] = { 1.000, 0.502, 0.000 },
	[6] = { 0.902, 0.800, 0.502 },
	[7] = { 0.000, 0.800, 1.000 },
}

NS.QUALITY_HEX = {
	[0] = "9d9d9d",
	[1] = "f1eadc",
	[2] = "1eff00",
	[3] = "2a86ee",
	[4] = "b54bf7",
	[5] = "ff8000",
	[6] = "e6cc80",
	[7] = "00ccff",
}

NS.CATEGORIES = {
	{ id = "all",         label = "All" },
	{ id = "herbs",       label = "Herbs" },
	{ id = "metal",       label = "Metal & Stone" },
	{ id = "leather",     label = "Leather" },
	{ id = "cloth",       label = "Cloth" },
	{ id = "elemental",   label = "Elemental" },
	{ id = "enchanting",  label = "Enchanting" },
	{ id = "consumables", label = "Consumables" },
	{ id = "gear",        label = "Armor & Weapons" },
	{ id = "recipes",     label = "Recipes" },
	{ id = "other",       label = "Other" },
}

function NS.ClassifyItem(cls, sub)
	if cls == 7 then
		if sub == 9 then return "herbs", "Herbs" end
		if sub == 7 then return "metal", "Metal & Stone" end
		if sub == 6 then return "leather", "Leather" end
		if sub == 5 then return "cloth", "Cloth" end
		if sub == 10 then return "elemental", "Elemental" end
		if sub == 12 then return "enchanting", "Enchanting" end
		return "other", "Trade Goods"
	elseif cls == 0 then
		return "consumables", "Consumables"
	elseif cls == 2 or cls == 4 then
		return "gear", "Armor & Weapons"
	elseif cls == 9 then
		return "recipes", "Recipes"
	end
	return "other", "Other"
end

function NS.IconPath(iconName)
	if not iconName or iconName == "" then
		return "Interface\\Icons\\INV_Misc_QuestionMark"
	end
	if iconName:find("\\") then return iconName end
	return "Interface\\Icons\\" .. iconName
end

function NS.FormatInt(n)
	n = floor((n or 0) + 0.5)
	local s = tostring(abs(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return (n < 0 and "-" or "") .. out
end

-- Coin emblems (CraftProfit style): Blizzard's gold / silver / copper icons instead of g / s / c letters.
-- Size 0 = the font's own height, 2:0 offset, exactly as CraftProfit draws them.
NS.COIN_ICON = {
	g = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
	s = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
	c = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
local COIN_G, COIN_S, COIN_C = NS.COIN_ICON.g, NS.COIN_ICON.s, NS.COIN_ICON.c

-- Removes color codes AND coin textures: for width estimates, plain-text logs and comparisons.
function NS.StripMoneyMarkup(t)
	t = tostring(t or "")
	t = t:gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return t
end

-- v1.1.0: full gold / silver / copper readout (shows 0[g] 00[s] 00[c] for an empty purse).
function NS.FormatGold(copper)
	copper = tonumber(copper) or 0
	local neg = copper < 0
	local v = floor(math.abs(copper) + 0.5)
	local g = floor(v / 10000)
	local sv = floor((v % 10000) / 100)
	local c = v % 100
	return string.format("%s|cfff3c95f%s|r%s |cffc9d0d8%02d|r%s |cffdd8f5a%02d|r%s",
		neg and "|cfff07a62-|r" or "", NS.FormatInt(g), COIN_G, sv, COIN_S, c, COIN_C)
end

-- Letter form of FormatGold ("182g 21s 98c"), for plain-text output.
function NS.FormatGoldText(copper)
	copper = tonumber(copper) or 0
	local neg = copper < 0
	local v = floor(math.abs(copper) + 0.5)
	local g = floor(v / 10000)
	local sv = floor((v % 10000) / 100)
	local c = v % 100
	return string.format("%s|cfff3c95f%s|r|cffc9a36bg|r |cffc9d0d8%02d|r|cff978a73s|r |cffdd8f5a%02d|r|cff978a73c|r",
		neg and "|cfff07a62-|r" or "", NS.FormatInt(g), sv, c)
end

function NS.FormatMoney(copper, compact)
	if not copper or copper == 0 then
		return "|cff6e6354--|r"
	end
	local neg = copper < 0
	local v = floor(abs(copper) + 0.5)
	local g = floor(v / 10000)
	local s = floor((v % 10000) / 100)
	local c = v % 100
	local sign = neg and "|cfff07a62-|r" or ""
	if compact then
		if g >= 1000 then
			return string.format("%s|cfff3c95f%.1fk|r%s", sign, g / 1000, COIN_G)
		elseif g >= 100 then
			return string.format("%s|cfff3c95f%d|r%s", sign, g, COIN_G)
		elseif g >= 1 then
			if s > 0 then
				return string.format("%s|cfff3c95f%d|r%s |cffc9d0d8%02d|r%s", sign, g, COIN_G, s, COIN_S)
			end
			return string.format("%s|cfff3c95f%d|r%s", sign, g, COIN_G)
		elseif s >= 1 then
			if c > 0 then
				return string.format("%s|cffc9d0d8%d|r%s |cffdd8f5a%02d|r%s", sign, s, COIN_S, c, COIN_C)
			end
			return string.format("%s|cffc9d0d8%d|r%s", sign, s, COIN_S)
		else
			return string.format("%s|cffdd8f5a%d|r%s", sign, c, COIN_C)
		end
	end
	if g >= 10 then
		return string.format("%s|cfff3c95f%s|r%s |cffc9d0d8%02d|r%s", sign, NS.FormatInt(g), COIN_G, s, COIN_S)
	elseif g >= 1 then
		return string.format("%s|cfff3c95f%d|r%s |cffc9d0d8%02d|r%s", sign, g, COIN_G, s, COIN_S)
	elseif s >= 1 then
		return string.format("%s|cffc9d0d8%d|r%s |cffdd8f5a%02d|r%s", sign, s, COIN_S, c, COIN_C)
	else
		return string.format("%s|cffdd8f5a%d|r%s", sign, c, COIN_C)
	end
end

-- Letter form of FormatMoney (same rounding, padding and "--" for nil/0), without coin textures.
function NS.FormatMoneyText(copper, compact)
	if not copper or copper == 0 then
		return "|cff6e6354--|r"
	end
	local neg = copper < 0
	local v = floor(abs(copper) + 0.5)
	local g = floor(v / 10000)
	local s = floor((v % 10000) / 100)
	local c = v % 100
	local sign = neg and "|cfff07a62-|r" or ""
	if compact then
		if g >= 1000 then
			return string.format("%s|cfff3c95f%.1fk|r|cffc9a36bg|r", sign, g / 1000)
		elseif g >= 100 then
			return string.format("%s|cfff3c95f%d|r|cffc9a36bg|r", sign, g)
		elseif g >= 1 then
			if s > 0 then
				return string.format("%s|cfff3c95f%d|r|cffc9a36bg|r |cffc9d0d8%02d|r|cff978a73s|r", sign, g, s)
			end
			return string.format("%s|cfff3c95f%d|r|cffc9a36bg|r", sign, g)
		elseif s >= 1 then
			if c > 0 then
				return string.format("%s|cffc9d0d8%d|r|cff978a73s|r |cffdd8f5a%02d|r|cff978a73c|r", sign, s, c)
			end
			return string.format("%s|cffc9d0d8%d|r|cff978a73s|r", sign, s)
		else
			return string.format("%s|cffdd8f5a%d|r|cff978a73c|r", sign, c)
		end
	end
	if g >= 10 then
		return string.format("%s|cfff3c95f%s|r|cffc9a36bg|r |cffc9d0d8%02d|r|cff978a73s|r", sign, NS.FormatInt(g), s)
	elseif g >= 1 then
		return string.format("%s|cfff3c95f%d|r|cffc9a36bg|r |cffc9d0d8%02d|r|cff978a73s|r", sign, g, s)
	elseif s >= 1 then
		return string.format("%s|cffc9d0d8%d|r|cff978a73s|r |cffdd8f5a%02d|r|cff978a73c|r", sign, s, c)
	else
		return string.format("%s|cffdd8f5a%d|r|cff978a73c|r", sign, c)
	end
end

function NS.FormatPct(pct, withArrow)
	if not pct then return "|cff6e6354--|r" end
	local p = pct * 100
	if abs(p) < 0.5 then
		return "|cff978a730%|r"
	elseif p < 0 then
		local arrow = withArrow and "v " or ""
		return string.format("|cfff07a62%s-%.1f%%|r", arrow, abs(p))
	else
		local arrow = withArrow and "^ " or ""
		return string.format("|cff4fd18b%s+%.1f%%|r", arrow, p)
	end
end

function NS.FormatAgo(ts)
	if not ts or ts <= 0 then return "unknown" end
	local now = time and time() or 0
	if now <= 0 then return "synced" end
	local diff = now - ts
	if diff < 0 then diff = 0 end
	if diff < 60 then return "just now" end
	if diff < 3600 then return floor(diff / 60) .. "m ago" end
	if diff < 86400 then return floor(diff / 3600) .. "h ago" end
	return floor(diff / 86400) .. "d ago"
end

function NS.QualityName(name, q)
	local hex = NS.QUALITY_HEX[q or 1] or "f1eadc"
	return "|cff" .. hex .. (name or "Unknown") .. "|r"
end

-- Favorites: account-wide set of pinned items, keyed by numeric itemID (value true).
-- Craft / cooldown rows share the product item's id, so starring a recipe pins its product everywhere.
NS.STAR_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1"

local function FavKey(itemID)
	local n = tonumber(itemID)
	if not n or n <= 0 then return nil end
	return floor(n)
end

local function FavTable()
	local db = NS.db
	if type(db) ~= "table" then
		if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
		db = UmbralMarketDB
		NS.db = db
	end
	if type(db.favorites) ~= "table" then db.favorites = {} end
	return db.favorites
end
NS.GetFavoritesTable = FavTable

-- Coerce string / odd keys to numbers and drop anything that isn't truthy.
function NS.NormalizeFavorites()
	local fav = FavTable()
	local fixed = {}
	for k, v in pairs(fav) do
		local n = FavKey(k)
		if n and v then fixed[n] = true end
	end
	for k in pairs(fav) do fav[k] = nil end
	for k, v in pairs(fixed) do fav[k] = v end
	return fav
end

function NS.IsFavorite(itemID)
	local n = FavKey(itemID)
	if not n then return false end
	return FavTable()[n] == true
end

-- Sets (or clears) a favorite. Returns the new state (true = favorited).
function NS.SetFavorite(itemID, on)
	local n = FavKey(itemID)
	if not n then return false end
	FavTable()[n] = on and true or nil
	NS.NotifyFavoritesChanged(n)
	return on and true or false
end

-- Flips a favorite. Returns the new state (true = now favorited).
function NS.ToggleFavorite(itemID)
	local n = FavKey(itemID)
	if not n then return false end
	return NS.SetFavorite(n, not NS.IsFavorite(n))
end

function NS.GetFavoriteCount()
	local c = 0
	for _, v in pairs(FavTable()) do
		if v then c = c + 1 end
	end
	return c
end

-- Views register here so row stars, detail stars and the Favorites count refresh right after a toggle.
NS.favListeners = NS.favListeners or {}
function NS.RegisterFavoritesListener(fn)
	if type(fn) == "function" then NS.favListeners[#NS.favListeners + 1] = fn end
end

function NS.NotifyFavoritesChanged(itemID)
	for _, fn in ipairs(NS.favListeners) do
		pcall(fn, itemID)
	end
end

-- Shared star look: gold star when favorited, dim grey star otherwise, brighter on hover.
function NS.PaintStar(tex, fav, hover)
	if not tex then return end
	if fav then
		if tex.SetDesaturated then tex:SetDesaturated(false) end
		tex:SetVertexColor(1, 0.85, 0.10, hover and 1 or 0.95)
	else
		if tex.SetDesaturated then tex:SetDesaturated(true) end
		if hover then
			tex:SetVertexColor(0.95, 0.82, 0.45, 0.85)
		else
			tex:SetVertexColor(0.45, 0.45, 0.45, 0.35)
		end
	end
end

local DEFAULTS = {
	windowSize = { 1080, 700 },
	windowPos = nil,
	activeTab = "dashboard",
	dashChar = "ALL",
	dashTimeframe = "ALL",
	dashActFilter = "all",
	goldTracker = {},
	subView = "all",
	category = "all",
	sortKey = "gpd",
	sortAsc = false,
	colWidths = {
		rank  = 34,
		item  = 230,
		price = 92,
		week  = 96,
		spark = 112,
		gpd   = 136,
		spd   = 74,
		sr    = 58,
		stock = 118,
	},
	minimap = { angle = 240, hide = false },
	settings = {},
	raidRole = "caster",
	raidNight = "relaxed",
	raidGroup = "hyjal",
	raidOpt = { flask = false, rune = false, hpot = false },
	bubbleMinGpd = 200000,
	bubbleCat = "all",
	chartRange = "7d",
	favorites = {},
	favOnly = false,
	craftProf = "all",
	craftKind = "all",
	craftSortKey = "profit",
	craftSortAsc = false,
	-- v1.0.1: Market Grid column order + visibility (Item is always visible)
	marketColumns = {
		order = { "rank", "item", "price", "week", "spark", "gpd", "spd", "sr", "stock" },
		hidden = {},
	},
}

local function ApplyDefaults(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" then
			if type(dst[k]) ~= "table" then dst[k] = {} end
			ApplyDefaults(dst[k], v)
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end

-- ---------------------------------------------------------------------------
-- Market Grid column layout: order + visibility, saved in UmbralMarketDB.marketColumns.
-- ---------------------------------------------------------------------------
NS.MARKET_COL_DEFAULT_ORDER = { "rank", "item", "price", "week", "spark", "gpd", "spd", "sr", "stock" }
NS.MARKET_COL_LOCKED = { item = true } -- Item can be moved but never hidden

local MARKET_COL_KNOWN = {}
for _, k in ipairs(NS.MARKET_COL_DEFAULT_ORDER) do MARKET_COL_KNOWN[k] = true end

-- Repairs saved settings: drops unknown/duplicate keys, appends missing columns in default order,
-- and makes sure Item is visible.
function NS.NormalizeMarketColumns()
	local db = NS.db
	if type(db) ~= "table" then return end
	if type(db.marketColumns) ~= "table" then db.marketColumns = {} end
	local mc = db.marketColumns
	local order, seen = {}, {}
	if type(mc.order) == "table" then
		for i = 1, #mc.order do
			local k = mc.order[i]
			if type(k) == "string" and MARKET_COL_KNOWN[k] and not seen[k] then
				seen[k] = true
				order[#order + 1] = k
			end
		end
	end
	for _, k in ipairs(NS.MARKET_COL_DEFAULT_ORDER) do
		if not seen[k] then order[#order + 1] = k end
	end
	mc.order = order
	local hidden = {}
	if type(mc.hidden) == "table" then
		for k, v in pairs(mc.hidden) do
			if MARKET_COL_KNOWN[k] and v and not NS.MARKET_COL_LOCKED[k] then hidden[k] = true end
		end
	end
	mc.hidden = hidden
	return mc
end

local function MC()
	local db = NS.db
	if type(db) ~= "table" then return nil end
	local mc = db.marketColumns
	if type(mc) ~= "table" or type(mc.order) ~= "table" or type(mc.hidden) ~= "table" or #mc.order ~= #NS.MARKET_COL_DEFAULT_ORDER then
		mc = NS.NormalizeMarketColumns()
	end
	return mc
end

function NS.GetMarketColumnOrder()
	local mc = MC()
	return mc and mc.order or NS.MARKET_COL_DEFAULT_ORDER
end

function NS.IsMarketColumnVisible(key)
	local mc = MC()
	if not mc then return true end
	return not mc.hidden[key]
end

function NS.GetVisibleMarketColumns()
	local out = {}
	for _, k in ipairs(NS.GetMarketColumnOrder()) do
		if NS.IsMarketColumnVisible(k) then out[#out + 1] = k end
	end
	return out
end

function NS.SetMarketColumnVisible(key, visible)
	local mc = MC()
	if not mc or not MARKET_COL_KNOWN[key] then return false end
	if NS.MARKET_COL_LOCKED[key] then visible = true end
	mc.hidden[key] = (not visible) and true or nil
	return true
end

local function IndexOf(order, key)
	for i, k in ipairs(order) do if k == key then return i end end
	return nil
end

-- Moves a column one slot left (-1) or right (+1) in the full order.
function NS.MoveMarketColumn(key, dir)
	local mc = MC()
	if not mc then return false end
	local order = mc.order
	local i = IndexOf(order, key)
	local j = i and (i + (dir < 0 and -1 or 1))
	if not i or not j or j < 1 or j > #order then return false end
	order[i], order[j] = order[j], order[i]
	return true
end

-- Moves a column so it sits right before `beforeKey` (or at the end when beforeKey is nil).
function NS.MoveMarketColumnBefore(key, beforeKey)
	local mc = MC()
	if not mc or not MARKET_COL_KNOWN[key] or key == beforeKey then return false end
	local order = mc.order
	local i = IndexOf(order, key)
	if not i then return false end
	if beforeKey ~= nil and not IndexOf(order, beforeKey) then return false end
	table.remove(order, i)
	local pos = beforeKey and IndexOf(order, beforeKey) or (#order + 1)
	table.insert(order, pos, key)
	return true
end

function NS.ResetMarketColumns()
	local db = NS.db
	if type(db) ~= "table" then return end
	local order = {}
	for i, k in ipairs(NS.MARKET_COL_DEFAULT_ORDER) do order[i] = k end
	db.marketColumns = { order = order, hidden = {} }
end

NS.CRAFTS_COL_DEFAULT_ORDER = { "recipe", "prof", "cd", "mats", "sell", "profit", "margin", "ppd", "spd" }
NS.CRAFTS_COL_DEFAULT_WIDTHS = {
	recipe = 210, prof = 104, cd = 156, mats = 90, sell = 90, profit = 92, margin = 60, ppd = 88, spd = 66,
}

function NS.NormalizeCraftsColOrder(list)
	local def = NS.CRAFTS_COL_DEFAULT_ORDER
	local known = {}
	for _, k in ipairs(def) do known[k] = true end
	local out, seen = {}, {}
	if type(list) == "table" then
		for i = 1, #list do
			local k = list[i]
			if type(k) == "string" and known[k] and not seen[k] then
				seen[k] = true
				out[#out + 1] = k
			end
		end
	end
	for _, k in ipairs(def) do
		if not seen[k] then out[#out + 1] = k end
	end
	return out
end

function NS.ResetCraftsColumns()
	local db = NS.db
	if type(db) ~= "table" then return end
	local order = {}
	for i, k in ipairs(NS.CRAFTS_COL_DEFAULT_ORDER) do order[i] = k end
	db.craftsColOrder = order
	db.craftsColWidths = {}
	for k, v in pairs(NS.CRAFTS_COL_DEFAULT_WIDTHS) do db.craftsColWidths[k] = v end
	db.craftsHiddenCols = {}
	if NS.CraftsTab and NS.CraftsTab.frame then
		if NS.CraftsTab.LayoutColumns then pcall(NS.CraftsTab.LayoutColumns, NS.CraftsTab) end
		if NS.CraftsTab.RenderVisibleRows then pcall(NS.CraftsTab.RenderVisibleRows, NS.CraftsTab) end
	end
end

-- Repair the saved window size automatically; keep valid sizes chosen by the player.
function NS.NormalizeSavedLayout()
	local db = NS.db
	if type(db) ~= "table" then return end
	local function finite(v)
		local n = tonumber(v)
		if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then return n end
		return nil
	end
	local sz = db.windowSize
	if type(sz) ~= "table" then
		sz = { DEFAULTS.windowSize[1], DEFAULTS.windowSize[2] }
		db.windowSize = sz
	end
	local limits = { { 880, 1640 }, { 580, 1080 } }
	for i = 1, 2 do
		local n = finite(sz[i])
		if not n then
			n = DEFAULTS.windowSize[i]
		else
			n = max(limits[i][1], min(limits[i][2], floor(n + 0.5)))
		end
		if sz[i] ~= n then sz[i] = n end
	end

end

function NS.ResetLayout()
	NS.db.windowSize = { DEFAULTS.windowSize[1], DEFAULTS.windowSize[2] }
	NS.db.windowPos = nil
	NS.db.colWidths = {}
	for k, v in pairs(DEFAULTS.colWidths) do NS.db.colWidths[k] = v end
	NS.ResetMarketColumns()
	NS.ResetCraftsColumns()
	if NS.OverviewTab and NS.OverviewTab.RefreshColumnsMenu then NS.OverviewTab:RefreshColumnsMenu() end
	if NS.UI and NS.UI.ApplyResetLayout then
		NS.UI:ApplyResetLayout()
	end
end

-- ---------------------------------------------------------------------------
-- v1.1.0 Settings (UmbralMarketDB.settings): item tooltips + Dashboard / QoL toggles.
-- ---------------------------------------------------------------------------
NS.SETTING_DEFAULTS = {
	tooltipEnabled = true,
	tooltipShiftOnly = false,
	tooltipShowPrice = true,
	tooltipShow7d = true,
	tooltipShowPct = true,
	tooltipShowSold = true,
	tooltipShowMyAvgSale = true,
	tooltipShowMyAvgBuy = true,
	tooltipShowOnHand = true,
	tooltipShowCraftProfit = true,
	tooltipShowVendorBuy = true,
	openToDashboard = true,
	showMinimap = true,
	autoImportTSM = true,
	showHeaderGold = true,
	showUmbralScanButton = true,
	showAHQueuePanel = true,
	showProfessionQueuePanel = true,
	showProfessionOverlay = true,
	promptVendorBuy = true,
	includeAlts = true,
	promptAltMail = true,
	showProfitMarginPct = true,
	-- v1.1.0: order of the Umbral Market lines in item tooltips (drag to reorder in Settings)
	tooltipOrder = { "price", "avg7d", "sold", "myAvgSale", "myAvgBuy", "onHand", "craftProfit", "vendorBuy" },
	-- v1.1.0: price source priority (drag to reorder in Settings) + per-source on/off toggles
	priceSourceOrder = { "live", "umbral", "tsm", "auctionator" },
	priceSourceEnabled = { live = true, umbral = true, tsm = true, auctionator = true },
}
NS.DEFAULT_SETTINGS = NS.SETTING_DEFAULTS

local function SettingsTable()
	if type(NS.db) ~= "table" then
		if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
		NS.db = UmbralMarketDB
	end
	if type(NS.db.settings) ~= "table" then NS.db.settings = {} end
	return NS.db.settings
end


local function CopyDefault(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in pairs(v) do
		if type(x) == "table" then out[k] = CopyDefault(x) else out[k] = x end
	end
	return out
end

-- Clean copy of a tooltip order: keeps the user's order, drops unknown / duplicate keys,
-- and appends any known keys that are missing (in default order).
function NS.NormalizeTooltipOrder(list)
	local def = NS.SETTING_DEFAULTS.tooltipOrder
	local known = {}
	for _, k in ipairs(def) do known[k] = true end
	local out, seen = {}, {}
	if type(list) == "table" then
		for i = 1, #list do
			local k = list[i]
			if type(k) == "string" and known[k] and not seen[k] then
				seen[k] = true
				out[#out + 1] = k
			end
		end
	end
	for _, k in ipairs(def) do
		if not seen[k] then out[#out + 1] = k end
	end
	return out
end

-- Clean copy of the price source order (same rules as NormalizeTooltipOrder).
function NS.NormalizePriceSourceOrder(list)
	local def = NS.SETTING_DEFAULTS.priceSourceOrder
	local known = {}
	for _, k in ipairs(def) do known[k] = true end
	local out, seen = {}, {}
	if type(list) == "table" then
		for i = 1, #list do
			local k = list[i]
			if type(k) == "string" and known[k] and not seen[k] then
				seen[k] = true
				out[#out + 1] = k
			end
		end
	end
	for _, k in ipairs(def) do
		if not seen[k] then out[#out + 1] = k end
	end
	return out
end

function NS.GetPriceSourceOrder()
	return NS.NormalizePriceSourceOrder(SettingsTable().priceSourceOrder)
end

-- Clean copy of the per-source enabled map (missing keys default to enabled).
function NS.NormalizePriceSourceEnabled(map)
	local out = {}
	for _, k in ipairs(NS.SETTING_DEFAULTS.priceSourceOrder) do
		local v = nil
		if type(map) == "table" then v = map[k] end
		out[k] = (v == nil) and true or (v and true or false)
	end
	return out
end

function NS.GetPriceSourceEnabled(key)
	if type(key) ~= "string" then return false end
	local def = NS.SETTING_DEFAULTS.priceSourceEnabled[key]
	if def == nil then return false end
	local en = SettingsTable().priceSourceEnabled
	if type(en) == "table" and en[key] ~= nil then return en[key] and true or false end
	return def and true or false
end

function NS.SetPriceSourceEnabled(key, on)
	if NS.SETTING_DEFAULTS.priceSourceEnabled[key] == nil then return end
	local st = SettingsTable()
	st.priceSourceEnabled = NS.NormalizePriceSourceEnabled(st.priceSourceEnabled)
	st.priceSourceEnabled[key] = on and true or false
end

NS.PRICE_SOURCE_LABELS = { live = "Live Scan", umbral = "Umbral Market", tsm = "TSM", auctionator = "Auctionator" }

-- True when the source's addon API is available right now (live/umbral are always available).
function NS.IsPriceSourceAvailable(key)
	if key == "tsm" then
		local api = rawget(_G, "TSM_API")
		return type(api) == "table" and type(api.GetCustomPriceValue) == "function"
	end
	if key == "auctionator" then
		local a = rawget(_G, "Auctionator")
		return type(a) == "table" and type(a.API) == "table" and type(a.API.v1) == "table"
			and type(a.API.v1.GetAuctionPriceByItemID) == "function"
	end
	return key == "live" or key == "umbral"
end

local function Positive(v)
	v = tonumber(v)
	if v and v > 0 then return v end
	return nil
end

local function SourcePrice(key, itemId, fallbackUmbralPrice)
	if key == "live" then
		if not NS.GetLivePrice then return nil end
		local ok, lp, qty, age = pcall(NS.GetLivePrice, itemId)
		lp = ok and Positive(lp) or nil
		if lp then return lp, { age = age, qty = qty, label = NS.PRICE_SOURCE_LABELS.live } end
	elseif key == "umbral" then
		local p = Positive(fallbackUmbralPrice)
		local E = NS.Engine
		if not p and E then
			local it = E.byId and E.byId[itemId]
			p = it and Positive(it.snapMkt or it.mkt) or nil
			if not p and E.raidCost and type(E.raidCost.prices) == "table" then
				p = Positive(E.raidCost.prices[itemId])
			end
		end
		if p then return p, { label = NS.PRICE_SOURCE_LABELS.umbral } end
	elseif key == "tsm" then
		if not NS.IsPriceSourceAvailable("tsm") then return nil end
		local api = TSM_API
		local itemString = "i:" .. tostring(itemId)
		for _, src in ipairs({ "dbminbuyout", "dbmarket" }) do
			local ok, v = pcall(api.GetCustomPriceValue, src, itemString)
			v = ok and Positive(v) or nil
			if v then return v, { tsmSource = src, label = "TSM" } end
		end
	elseif key == "auctionator" then
		if not NS.IsPriceSourceAvailable("auctionator") then return nil end
		local ok, v = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, "UmbralMarket", itemId)
		v = ok and Positive(v) or nil
		if v then return v, { label = "Auctionator" } end
	end
	return nil
end

-- Stale Umbral Market snapshot threshold (6 hours). Under the default price-source order,
-- once the snapshot is older than this, try TSM then Auctionator before falling back to
-- the stale Umbral Market snapshot so stale snapshots never block fresher addon scans.
NS.UMBRAL_STALE_SEC = 6 * 3600
local STALE_DEFAULT_ORDER = { "live", "tsm", "auctionator", "umbral" }

-- Single accessor for the selected house's snapshot data. Every price consumer uses this
-- instead of falling back to the UmbralMarketData global, so a snapshot written for a
-- different house is never shown for the selected house. Returns nil when there is no
-- usable snapshot (same as having no data at all).
function NS.GetMarketData()
	if NS.GetActiveMarketData then return NS.GetActiveMarketData() end
	-- Realms.lua not loaded (partial test harness): legacy single-house global
	return UmbralMarketData
end

function NS.IsUmbralSnapshotStale(nowSec)
	local E = NS.Engine
	local raw = NS.GetMarketData()
	local meta = (E and E.meta) or (type(raw) == "table" and raw.meta)
	if type(meta) ~= "table" then return false end
	local ts = tonumber(meta.scanned or meta.ts or meta.generatedAt) or 0
	if ts <= 0 then return false end
	local now = tonumber(nowSec) or (type(time) == "function" and time()) or 0
	if now <= 0 then return false end
	return (now - ts) > (NS.UMBRAL_STALE_SEC or 21600)
end

-- True when callers should invoke GetPreferredPrice instead of taking the live+snapshot fast path
-- (either the user customized price sources, or default order is active with a stale snapshot
-- and TSM or Auctionator is available).
function NS.UsesCustomOrStalePriceSource()
	if not NS.IsDefaultPriceSources() then return true end
	if NS.IsUmbralSnapshotStale() and (NS.IsPriceSourceAvailable("tsm") or NS.IsPriceSourceAvailable("auctionator")) then
		return true
	end
	return false
end

-- Walks the user's price source priority, skipping disabled sources.
-- With the default order and a stale Umbral snapshot (>6h), tries TSM then Auctionator
-- before falling back to the stale Umbral price.
-- Returns price, sourceKey, sourceMeta (or nil when no enabled source has a price).
function NS.GetPreferredPrice(itemId, fallbackUmbralPrice)
	itemId = tonumber(itemId)
	if not itemId then return nil end
	if NS.IsDefaultPriceSources() and NS.IsUmbralSnapshotStale() then
		for _, key in ipairs(STALE_DEFAULT_ORDER) do
			local p, meta = SourcePrice(key, itemId, fallbackUmbralPrice)
			if p then return p, key, meta end
		end
		return nil
	end
	for _, key in ipairs(NS.GetPriceSourceOrder()) do
		if NS.GetPriceSourceEnabled(key) then
			local p, meta = SourcePrice(key, itemId, fallbackUmbralPrice)
			if p then return p, key, meta end
		end
	end
	return nil
end
-- Display helper for "Price Now" cells: the preferred price. With a custom priority and no
-- price from any enabled source, returns 0 (shown as "-") instead of silently using the snapshot.
function NS.DisplayPrice(itemId, snapshotPrice)
	if not NS.GetPreferredPrice then return snapshotPrice end
	local ok, p = pcall(NS.GetPreferredPrice, itemId, snapshotPrice)
	if ok and type(p) == "number" and p > 0 then return p end
	if NS.IsDefaultPriceSources() then return snapshotPrice end
	return 0
end

NS.GetItemPrice = NS.GetPreferredPrice

-- True when the default priority + all sources on are active (existing behaviour, fast path).
function NS.IsDefaultPriceSources()
	local order = NS.GetPriceSourceOrder()
	local def = NS.SETTING_DEFAULTS.priceSourceOrder
	for i = 1, #def do
		if order[i] ~= def[i] then return false end
		if not NS.GetPriceSourceEnabled(def[i]) then return false end
	end
	return true
end

function NS.GetTooltipOrder()
	return NS.NormalizeTooltipOrder(SettingsTable().tooltipOrder)
end

function NS.GetSetting(key)
	local st = SettingsTable()
	local v = st[key]
	if v == nil then return CopyDefault(NS.SETTING_DEFAULTS[key]) end
	if key == "tooltipOrder" then return NS.NormalizeTooltipOrder(v) end
	if key == "priceSourceOrder" then return NS.NormalizePriceSourceOrder(v) end
	if key == "priceSourceEnabled" then return NS.NormalizePriceSourceEnabled(v) end
	return v
end

function NS.SetSetting(key, val)
	if NS.SETTING_DEFAULTS[key] == nil then return end
	if val == nil then val = NS.SETTING_DEFAULTS[key] end
	if key == "tooltipOrder" then
		SettingsTable()[key] = NS.NormalizeTooltipOrder(val)
		return
	end
	if key == "priceSourceOrder" then
		SettingsTable()[key] = NS.NormalizePriceSourceOrder(val)
		return
	end
	if key == "priceSourceEnabled" then
		SettingsTable()[key] = NS.NormalizePriceSourceEnabled(val)
		return
	end
	SettingsTable()[key] = val and true or false
end

function NS.ResetSettings()
	local st = SettingsTable()
	for k in pairs(NS.SETTING_DEFAULTS) do st[k] = nil end
	for k, v in pairs(NS.SETTING_DEFAULTS) do st[k] = CopyDefault(v) end
	if NS.db then
		NS.db.dashChartMode = "clean"
		if type(NS.db.minimap) == "table" then NS.db.minimap.hide = false end
	end
	if NS.Minimap and NS.Minimap.ApplyVisibility then pcall(NS.Minimap.ApplyVisibility, NS.Minimap) end
	if NS.UmbralScan and NS.UmbralScan.ApplyVisibility then pcall(NS.UmbralScan.ApplyVisibility, NS.UmbralScan) end
	if NS.CraftQueue and NS.CraftQueue.ApplyVisibility then pcall(NS.CraftQueue.ApplyVisibility, NS.CraftQueue) end
end

function NS.Print(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cfff3c95f[Tradewind]|r " .. tostring(msg))
	end
end

-- ---------------------------------------------------------------------------
-- v1.0.3/v1.0.4: Known recipes per character (Cooldowns & Crafts "Known / Not Known" toggle).
-- UmbralMarketDB.knownCrafts[charKey] = {
--   scannedProfs = { [prof] = true }, profs = { [prof] = { ids = {}, names = {} } },
--   spells = { [recipeSpellId] = true }, noProf = { [prof] = true }, healVer = 104 }
--
-- WoW Forever (Interface 16001) uses the modern profession window (C_TradeSkillUI), the same API
-- AlchemyStocks / CraftProfit use there, and the Classic GetNumTradeSkills() API may be missing or empty.
-- Sources:
--   1. C_TradeSkillUI recipe list (learned flag) when a profession window is open. Authoritative.
--   2. Classic GetNumTradeSkills / GetNumCrafts windows (fallback). Authoritative.
--   3. IsPlayerSpell / IsSpellKnown on each recipe's spell id: on WoW Forever these return false for
--      almost every crafting recipe, so a TRUE answer counts as known, a false answer means nothing.
--   4. CraftProfit's saved learned recipes for this character (supplement, only adds known recipes).
--   5. GetProfessions(): a profession the character does not have means its recipes are Not Known.
-- A profession counts as scanned only when a real scan recorded at least one learned recipe.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- Shared character realm / ruleset / TSM realm resolver.
-- WoW Forever's client often returns "" from GetRealmName() or an internal server
-- name like "CAMWOWUS2Realm10RPPvP", while TSM stores realms by ruleset display
-- name ("Roleplay PvP", "PvE", "PvP", "Roleplay") and full character name.
-- Never consults the selected price house's snapshot.
-- ---------------------------------------------------------------------------
local function NormRealmKey(name)
	if type(name) ~= "string" then return nil end
	local n = name:lower():gsub("%s+", ""):gsub("'", ""):gsub("%-", "")
	if n == "" then return nil end
	return n
end

local function StripRealmSuffix(name)
	if type(name) ~= "string" then return nil end
	local n = name:match("^([^%-]+)") or name
	n = n:gsub("^%s+", ""):gsub("%s+$", "")
	if n == "" then return nil end
	return n
end

function NS.GetRawCharacterRealm()
	if type(GetRealmName) == "function" then
		local ok, r = pcall(GetRealmName)
		if ok and type(r) == "string" and r ~= "" then return r end
	end
	if type(GetNormalizedRealmName) == "function" then
		local ok, r = pcall(GetNormalizedRealmName)
		if ok and type(r) == "string" and r ~= "" then return r end
	end
	return nil
end

function NS.RulesetFromRealmName(rname)
	if type(rname) ~= "string" or rname == "" then return nil end
	local lo = rname:lower()
	if lo:find("hardcore") then return "Hardcore" end
	if lo:find("roleplay%s*pvp") or lo:find("rp%-?pvp") then return "RPPvP" end
	if lo:find("roleplay") or lo:find("%(rp%)") or lo:match("^rp$") or lo:find("realm%d+rp$") or lo:find("[^a-z]rp$") then
		return "RP"
	end
	if lo:find("pvp") then return "PvP" end
	if lo:find("pve") or lo:find("normal") then return "Normal" end
	return nil
end

function NS.DetectCharacterRuleset()
	local R = Enum and Enum.GameRule
	local active = C_GameRules and C_GameRules.IsGameRuleActive
	if R and type(active) == "function"
		and (R.HardcoreRuleset ~= nil or R.PvPRuleset ~= nil or R.RPRuleset ~= nil) then
		local function On(rule)
			if rule == nil then return false end
			local ok, v = pcall(active, rule)
			return ok and v and true or false
		end
		if On(R.HardcoreRuleset) then return "Hardcore" end
		local pvp, rp = On(R.PvPRuleset), On(R.RPRuleset)
		if pvp and rp then return "RPPvP" end
		if pvp then return "PvP" end
		if rp then return "RP" end
		return "Normal"
	end
	local raw = NS.GetRawCharacterRealm()
	if raw then return NS.RulesetFromRealmName(raw) end
	return nil
end

local RULESET_TO_SET = { RPPvP = "E", RP = "D", PvP = "A", Normal = "B" }
local RULESET_TO_DISPLAY = {
	RPPvP = "Roleplay PvP",
	RP = "Roleplay",
	PvP = "PvP",
	Normal = "PvE",
	Hardcore = "Hardcore",
}

function NS.RulesetToSet(ruleset)
	return ruleset and RULESET_TO_SET[ruleset] or nil
end

function NS.RulesetToDisplayName(ruleset)
	return ruleset and RULESET_TO_DISPLAY[ruleset] or nil
end

-- Returns shortName, fullName, surname for the logged-in character.
function NS.GetCharacterNames()
	local shortName, surname, fullName
	local nameFns = { UnitNameUnmodified, UnitName }
	for i = 1, 2 do
		local fn = nameFns[i]
		if type(fn) == "function" then
			local ok, f, s = pcall(fn, "player")
			if ok then
				if type(f) == "string" and f ~= "" and f ~= "Unknown" and not shortName then shortName = f end
				if type(s) == "string" and s ~= "" and not surname then surname = s end
			end
		end
	end
	if shortName and surname then
		local sep = (shortName:sub(-1) == "'" or surname:sub(1, 1) == "'") and "" or " "
		fullName = StripRealmSuffix(shortName .. sep .. surname)
	end
	if not fullName and type(GetUnitName) == "function" then
		for _, showServer in ipairs({ true, false }) do
			local ok, n = pcall(GetUnitName, "player", showServer)
			n = ok and StripRealmSuffix(n) or nil
			if n and n:find(" ") then fullName = n; break end
		end
	end
	if not fullName and type(UnitFullName) == "function" then
		local ok, n = pcall(UnitFullName, "player")
		n = ok and StripRealmSuffix(n) or nil
		if n and n:find(" ") then fullName = n end
	end
	if not shortName and fullName then
		shortName = fullName:match("^([^%s]+)") or fullName
	end
	if not surname and shortName and fullName and fullName:lower():sub(1, #shortName + 1) == shortName:lower() .. " " then
		surname = fullName:sub(#shortName + 2)
	end
	return shortName, fullName, surname
end

-- Collect TSM realms, factions per realm, and s@ character entries.
local function CollectTSMIndex(tsm)
	local realms = {}      -- [realm] = firstFaction or false
	local factions = {}    -- [realm] = { [faction] = true }
	local chars = {}       -- list of { who, whoL, faction, realm }
	local charSeen = {}
	local function note(realm, faction)
		if not realm then return end
		if realms[realm] == nil then realms[realm] = false end
		if type(faction) == "string" and faction ~= "" then
			realms[realm] = realms[realm] or faction
			factions[realm] = factions[realm] or {}
			factions[realm][faction] = true
		end
	end
	for k in pairs(tsm) do
		if type(k) == "string" then
			local r = k:match("^r@([^@]+)@internalData@")
			if r then note(r, nil) end
			local who, f, r2 = k:match("^s@([^@]+) %- ([^@]+) %- ([^@]+)@internalData@")
			if r2 then
				note(r2, f)
				local ck = who:lower() .. "\0" .. (f or ""):lower() .. "\0" .. r2:lower()
				if not charSeen[ck] then
					charSeen[ck] = true
					chars[#chars + 1] = { who = who, whoL = who:lower(), faction = f, realm = r2 }
				end
			end
			local f3, r3 = k:match("^f@([^@]+) %- ([^@]+)@internalData@")
			if r3 then note(r3, f3) end
		end
	end
	return realms, factions, chars
end

local function SoleFactionForRealm(factions, realm)
	local set = realm and factions and factions[realm]
	if type(set) ~= "table" then return nil end
	local only, n = nil, 0
	for f in pairs(set) do only = f; n = n + 1 end
	if n == 1 then return only end
	return nil
end

local function UniqueCharMatchRealm(chars, faction, allowedRealms, matchFn)
	local facL = type(faction) == "string" and faction ~= "" and faction:lower() or nil
	local foundRealm, count = nil, 0
	local seen = {}
	for _, c in ipairs(chars) do
		if (not allowedRealms or allowedRealms[c.realm])
			and (not facL or (c.faction and c.faction:lower() == facL))
			and matchFn(c.whoL) then
			if not seen[c.realm] then
				seen[c.realm] = true
				foundRealm = c.realm
				count = count + 1
			end
		end
	end
	if count == 1 then return foundRealm end
	return nil
end

local tsmRealmCache = nil

function NS.InvalidateTSMRealmCache()
	tsmRealmCache = nil
end

-- Resolve the logged-in character's realm & faction against TradeSkillMasterDB.
-- Returns: realm (string or nil), faction (string or nil), matchedInTSM (boolean).
function NS.ResolveCharacterTSMRealm(tsm)
	local rawRealm = NS.GetRawCharacterRealm()
	local faction
	if type(UnitFactionGroup) == "function" then
		local ok, f = pcall(UnitFactionGroup, "player")
		if ok and type(f) == "string" and f ~= "" then faction = f end
	end
	local ruleset = NS.DetectCharacterRuleset()
	local shortName, fullName = NS.GetCharacterNames()
	local houseKey = NS.GetSelectedHouseKey and NS.GetSelectedHouseKey() or nil

	local c = tsmRealmCache
	if c and c.tsm == tsm and c.rawRealm == rawRealm and c.inFaction == faction
		and c.ruleset == ruleset and c.shortName == shortName and c.fullName == fullName
		and c.houseKey == houseKey then
		return c.outRealm, c.outFaction, c.matched
	end

	local function storeAndReturn(outRealm, outFaction, matched)
		-- Don't cache a miss while TSM's saved data is still empty: TradeSkillMaster can fill the
		-- same table in place later, and a cached miss would stick until the next invalidation.
		if not matched and (type(tsm) ~= "table" or next(tsm) == nil) then
			tsmRealmCache = nil
			return outRealm, outFaction, matched
		end
		tsmRealmCache = {
			tsm = tsm,
			rawRealm = rawRealm,
			inFaction = faction,
			ruleset = ruleset,
			shortName = shortName,
			fullName = fullName,
			houseKey = houseKey,
			outRealm = outRealm,
			outFaction = outFaction,
			matched = matched,
		}
		return outRealm, outFaction, matched
	end

	if type(tsm) == "table" then
		local realms, factions, chars = CollectTSMIndex(tsm)
		local matched

		-- 1. Exact raw realm match
		if rawRealm and realms[rawRealm] ~= nil then
			matched = rawRealm
		end

		-- 2. Normalized raw realm match
		if not matched and rawRealm then
			local want = NormRealmKey(rawRealm)
			if want then
				for r in pairs(realms) do
					if NormRealmKey(r) == want then matched = r; break end
				end
			end
		end

		-- 3. Ruleset match (handles empty GetRealmName + C_GameRules, and internal names like CAMWOWUS2Realm10RPPvP)
		if not matched and ruleset then
			local cands, candSet = {}, {}
			for r in pairs(realms) do
				if NS.RulesetFromRealmName(r) == ruleset then
					cands[#cands + 1] = r
					candSet[r] = true
				end
			end
			if #cands == 1 then
				matched = cands[1]
			elseif #cands > 1 then
				-- Narrow by current character name in TSM s@ keys
				if fullName then
					local fl = fullName:lower()
					matched = UniqueCharMatchRealm(chars, faction, candSet, function(w) return w == fl end)
				end
				if not matched and shortName then
					local sl = shortName:lower()
					matched = UniqueCharMatchRealm(chars, faction, candSet, function(w)
						return w == sl or w:sub(1, #sl + 1) == sl .. " "
					end)
				end
			end
		end

		-- 4. Current character name match in TSM s@ keys (only when no realm name AND no ruleset were detected;
		-- when ruleset is known, step 3 already searched all realms of that ruleset, so falling back here
		-- could pick a same-named character on a different ruleset).
		local allowCharFallback = (not rawRealm) and (ruleset == nil)
		if not matched and allowCharFallback and #chars > 0 then
			if fullName then
				local fl = fullName:lower()
				matched = UniqueCharMatchRealm(chars, faction, nil, function(w) return w == fl end)
			end
			if not matched and shortName then
				local sl = shortName:lower()
				matched = UniqueCharMatchRealm(chars, faction, nil, function(w)
					return w == sl or w:sub(1, #sl + 1) == sl .. " "
				end)
			end
		end

		-- 5. Sole TSM realm fallback (only when no realm name and no ruleset were detected)
		if not matched and not rawRealm and not ruleset then
			local only, n = nil, 0
			for r in pairs(realms) do only = r; n = n + 1 end
			if n == 1 then matched = only end
		end

		if matched then
			if not faction then
				local sole = SoleFactionForRealm(factions, matched)
				if sole then faction = sole end
			elseif factions[matched] then
				local fl = faction:lower()
				for f in pairs(factions[matched]) do
					if f:lower() == fl then faction = f; break end
				end
			end
			return storeAndReturn(matched, faction, true)
		end
	end

	return storeAndReturn(rawRealm or NS.RulesetToDisplayName(ruleset), faction, false)
end


local function CharKey()
	local n = (UnitName and UnitName("player")) or "Player"
	local realm = (GetRealmName and GetRealmName()) or ""
	return tostring(n) .. "-" .. tostring(realm)
end
NS.KnownCharKey = CharKey

local KNOWN_HEAL_VER = 104

local CANON_PROFS = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Leatherworking", "Tailoring",
	"Cooking", "First Aid", "Fishing", "Mining", "Herbalism", "Skinning" }

-- "Classic Alchemy", "Alchemy (Classic)", "alchemy" -> "Alchemy". nil when no canonical name is inside.
function NS.NormalizeProfName(raw)
	if type(raw) ~= "string" or raw == "" then return nil end
	local low = raw:lower()
	for _, p in ipairs(CANON_PROFS) do
		if low == p:lower() then return p end
	end
	for _, p in ipairs(CANON_PROFS) do
		if low:find(p:lower(), 1, true) then return p end
	end
	return nil
end
local NormalizeProfName = NS.NormalizeProfName

local function ProfHasData(e)
	if type(e) ~= "table" then return false end
	for _ in pairs(type(e.ids) == "table" and e.ids or {}) do return true end
	for _ in pairs(type(e.names) == "table" and e.names or {}) do return true end
	return false
end

-- One-time repair of v1.0.3 saved data: drop every recorded "false" spell (IsPlayerSpell false answers),
-- drop professions marked scanned without any recorded learned recipe, merge non-canonical profession
-- keys ("Classic Alchemy") into the canonical one, and reset noProf (recomputed on the next scan).
local function HealKnownStore(st)
	if st.healVer == KNOWN_HEAL_VER then return end
	for id, v in pairs(st.spells) do
		if v ~= true then st.spells[id] = nil end
	end
	local function MergeKey(tbl, from, to)
		local src = tbl[from]
		if type(src) ~= "table" then return end
		local dst = tbl[to]
		if type(dst) ~= "table" then dst = { ids = {}, names = {} }; tbl[to] = dst end
		dst.ids = type(dst.ids) == "table" and dst.ids or {}
		dst.names = type(dst.names) == "table" and dst.names or {}
		for k in pairs(type(src.ids) == "table" and src.ids or {}) do dst.ids[k] = true end
		for k in pairs(type(src.names) == "table" and src.names or {}) do dst.names[k] = true end
	end
	for prof in pairs(st.profs) do
		local canon = NormalizeProfName(prof)
		if canon and canon ~= prof then
			MergeKey(st.profs, prof, canon)
			st.profs[prof] = nil
			if st.scannedProfs[prof] then st.scannedProfs[canon] = true end
			st.scannedProfs[prof] = nil
		end
	end
	for prof in pairs(st.scannedProfs) do
		local canon = NormalizeProfName(prof)
		if canon and canon ~= prof then
			if ProfHasData(st.profs[canon]) then st.scannedProfs[canon] = true end
			st.scannedProfs[prof] = nil
		end
	end
	for prof in pairs(st.scannedProfs) do
		if not ProfHasData(st.profs[prof]) then
			-- scanned with nothing recorded: a v1.0.3 spell-API false positive or an empty scan
			st.scannedProfs[prof] = nil
		end
	end
	st.noProf = {}
	st.healVer = KNOWN_HEAL_VER
end

local MigrateKnownIds, MarkRecipeLearned, ResolveRecipeId, PurgeUnownedKnown, OwnedProfessions
local purging = false
local function KnownStore(create)
	local db = NS.db
	if type(db) ~= "table" then return nil end
	if type(db.knownCrafts) ~= "table" then
		if not create then return nil end
		db.knownCrafts = {}
	end
	local key = CharKey()
	local st = db.knownCrafts[key]
	if type(st) ~= "table" then
		if not create then return nil end
		st = {}
		db.knownCrafts[key] = st
	end
	if type(st.scannedProfs) ~= "table" then st.scannedProfs = {} end
	if type(st.profs) ~= "table" then st.profs = {} end
	if type(st.spells) ~= "table" then st.spells = {} end
	if type(st.noProf) ~= "table" then st.noProf = {} end
	if type(st.learnedSpells) ~= "table" then st.learnedSpells = {} end
	if type(st.learnedRecipes) ~= "table" then st.learnedRecipes = {} end
	HealKnownStore(st)
	MigrateKnownIds(st)
	if not purging and PurgeUnownedKnown then
		purging = true
		PurgeUnownedKnown(st)
		purging = false
	end
	return st
end
NS.GetKnownStore = KnownStore

local function ItemIDFromLink(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("item:(%d+)"))
end
local function SpellIDFromLink(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("enchant:(%d+)")) or tonumber(link:match("spell:(%d+)"))
end

-- "Transmute: Arcanite" -> "arcanite"; strips recipe prefixes so names compare across sources.
local function NormName(s)
	if type(s) ~= "string" then return nil end
	s = s:lower():gsub("^%s+", ""):gsub("%s+$", "")
	s = s:gsub("^transmute:%s*", "")
	return s
end

local function AddName(names, s)
	if type(s) ~= "string" or s == "" then return end
	names[s:lower()] = true
	local n = NormName(s)
	if n and n ~= "" then names["~" .. n] = true end
end

local function RecipeList()
	local raw = NS.GetMarketData()
	if type(raw) == "table" and type(raw.recipes) == "table" then return raw.recipes end
	return nil
end

-- Only stores when the scan found at least one learned recipe, so a profession is never
-- overwritten (or marked scanned) with an empty result.
local function StoreProf(prof, ids, names, spells, found)
	local st = KnownStore(true)
	if not st or not prof or prof == "" then return false end
	prof = NormalizeProfName(prof) or prof
	if not found or found <= 0 then return false end
	-- v1.0.6: never record a window scan under a profession this character does not have
	local owned = OwnedProfessions and OwnedProfessions(st)
	if owned and not owned[prof] then return false end
	st.profs[prof] = { ids = ids, names = names }
	st.scannedProfs[prof] = true
	st.noProf[prof] = nil
	if spells then
		for id, v in pairs(spells) do
			local rec = ResolveRecipeId(id, prof)
			if v == true then
				st.spells[id] = true
				if rec then MarkRecipeLearned(st, rec) end
			elseif v == false then
				-- the open window says this recipe is not learned: drop the stale true
				if st.spells[id] == true then st.spells[id] = nil end
				if rec then
					-- remember the explicit "not learned" so name/product matching cannot override it
					if rec.spell then st.learnedSpells[rec.spell] = false end
					if rec.id then st.learnedRecipes[rec.id] = false end
				end
			end
		end
	end
	return true
end

-- Spellbook checks: IsPlayerSpell / IsSpellKnown. Only a TRUE answer is trusted (see header).
local function SpellKnownTrue(spell)
	if not spell then return false end
	if type(IsPlayerSpell) == "function" then
		local ok, v = pcall(IsPlayerSpell, spell)
		if ok and v then return true end
	end
	if type(IsSpellKnown) == "function" then
		local ok, v = pcall(IsSpellKnown, spell)
		if ok and v then return true end
	end
	if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function" then
		local ok, v = pcall(C_SpellBook.IsSpellKnown, spell)
		if ok and v then return true end
	end
	return false
end

-- Professions the character has, from GetProfessions / GetProfessionInfo (canonical names). nil if unknown.
-- v1.0.8: the profession / skill-line scan is cached. It used to run again for every known-recipe
-- check, and the recipe-row tooltip ran thousands of those checks on every mouseover (about 150,000
-- GetSkillLineInfo calls per hover), which froze the game while moving between recipes.
local profCache, profCacheSet, profCacheAt = false, nil, nil
local PROF_CACHE_SECS = 2
function NS.InvalidateKnownCache()
	profCache = false
	NS.knownEpoch = (NS.knownEpoch or 0) + 1
end

local function ComputePlayerProfessions()
	local set, any = {}, false
	local function Add(name)
		if type(name) ~= "string" or name == "" then return end
		local canon = NormalizeProfName(name)
		if canon then set[canon] = true; any = true end
	end
	if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
		local ok, a, b, c, d, e, f = pcall(GetProfessions)
		if ok then
			for _, idx in ipairs({ a or false, b or false, c or false, d or false, e or false, f or false }) do
				if idx then
					local ok2, name = pcall(GetProfessionInfo, idx)
					if ok2 and type(name) == "string" and name ~= "" then
						set[NormalizeProfName(name) or name] = true
						any = true
					end
				end
			end
		end
	end
	-- v1.0.6: some clients leave secondary professions (Cooking, First Aid, Fishing) out of GetProfessions.
	-- Add any profession the skill list says this character has. Only adds; never removes.
	if type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
		local okN, n = pcall(GetNumSkillLines)
		if okN and type(n) == "number" then
			for i = 1, n do
				local ok, name, isHeader, _, rank, _, _, maxRank = pcall(GetSkillLineInfo, i)
				if ok and not isHeader and ((tonumber(rank) or 0) > 0 or (tonumber(maxRank) or 0) > 0) then Add(name) end
			end
		end
	end
	local SI = C_SkillInfo
	if type(SI) == "table" and type(SI.GetNumSkillLines) == "function" and type(SI.GetSkillLineInfo) == "function" then
		local okN, n = pcall(SI.GetNumSkillLines)
		if okN and type(n) == "number" then
			for i = 1, n do
				local ok, info = pcall(SI.GetSkillLineInfo, i)
				if ok and type(info) == "table" and not info.isHeader then
					local rank = tonumber(info.rank) or tonumber(info.skillRank) or 0
					local maxRank = tonumber(info.maxRank) or 0
					if rank > 0 or maxRank > 0 then Add(info.name) end
				end
			end
		end
	end
	if not any then return nil end
	return set
end

function NS.GetPlayerProfessions()
	local now = (GetTime and GetTime()) or 0
	if profCache and profCacheAt and now >= profCacheAt and (now - profCacheAt) < PROF_CACHE_SECS then
		return profCacheSet
	end
	local set = ComputePlayerProfessions()
	-- only cache a real answer; nil means the APIs were not ready yet
	if set then profCache, profCacheSet, profCacheAt = true, set, now else profCache = false end
	return set
end

-- v1.0.5: recipe ids and crafting spell ids share one number space (e.g. recipe 11480 = Arcanite Rod,
-- spell 11480 = Transmute: Mithril to Truesilver). Resolve an id seen in a profession window / learned
-- list to the recipe it belongs to, preferring a recipe of the profession being scanned.
local idIndex, idIndexFor
local function IdIndex()
	local list = RecipeList()
	if idIndex and idIndexFor == list then return idIndex end
	local idx = { spell = {}, recipe = {} }
	for _, rec in ipairs(list or {}) do
		local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
		if rec.spell and rec.spell > 0 then
			idx.spell[rec.spell] = idx.spell[rec.spell] or {}
			table.insert(idx.spell[rec.spell], rec)
		end
		if rec.id and rec.id > 0 then
			idx.recipe[rec.id] = idx.recipe[rec.id] or {}
			table.insert(idx.recipe[rec.id], rec)
		end
		rec._prof = prof
	end
	idIndex, idIndexFor = idx, list
	return idx
end

-- Returns recipe, kind ("spell" or "recipe") or nil.
ResolveRecipeId = function(id, prof)
	if not id then return nil end
	local idx = IdIndex()
	local cs, cr = idx.spell[id], idx.recipe[id]
	if prof then
		if cs then for _, rec in ipairs(cs) do if rec._prof == prof then return rec, "spell" end end end
		if cr then for _, rec in ipairs(cr) do if rec._prof == prof then return rec, "recipe" end end end
		if cs or cr then return nil end
	end
	if cs and not cr then return cs[1], "spell" end
	if cr and not cs then return cr[1], "recipe" end
	if cs and cr then return nil end -- ambiguous without a profession
	return nil
end

-- Record a learned recipe under both of its ids (spell + recipe) so lookups are exact.
MarkRecipeLearned = function(st, rec)
	local changed = false
	if rec.spell and rec.spell > 0 and st.learnedSpells[rec.spell] ~= true then st.learnedSpells[rec.spell] = true; changed = true end
	if rec.id and st.learnedRecipes[rec.id] ~= true then st.learnedRecipes[rec.id] = true; changed = true end
	return changed
end

-- v1.0.5: legacy st.spells mixes spell ids (CraftProfit learned list, spellbook) and window ids.
-- Classify each legacy entry with the recipe data: a spell id marks that recipe; a window id is
-- resolved with the professions that were scanned. Ambiguous ids are left to name/product matching.
MigrateKnownIds = function(st)
	if st.idsVer == 105 or not RecipeList() then return end
	local idx = IdIndex()
	for id, v in pairs(st.spells) do
		if v == true then
			local cs, cr = idx.spell[id], idx.recipe[id]
			if cs then
				for _, rec in ipairs(cs) do MarkRecipeLearned(st, rec) end
			elseif cr then
				local hit = false
				for _, rec in ipairs(cr) do
					if st.scannedProfs[rec._prof] then MarkRecipeLearned(st, rec); hit = true end
				end
				if not hit and #cr == 1 then MarkRecipeLearned(st, cr[1]) end
			end
		end
	end
	st.idsVer = 105
end


-- v1.0.6: professions this character actually has.
-- GetProfessions() is authoritative when it answers. When it does not (nil), fall back to the saved
-- noProf flags from the last successful check. Returns a set, or nil when ownership is unknown.
local function OwnedProfessions(st)
	local profs = NS.GetPlayerProfessions()
	if profs then return profs, true end
	if st and type(st.noProf) == "table" then
		local any = false
		for _, v in pairs(st.noProf) do if v then any = true; break end end
		if any then
			local set = {}
			for _, p in ipairs(CANON_PROFS) do if not st.noProf[p] then set[p] = true end end
			return set, false
		end
	end
	return nil, false
end

-- v1.0.6: a profession the character does not have can never have Known recipes. Removes every saved
-- Known record that belongs only to such professions (saved window scans, spellbook hits, CraftProfit
-- learned list, migrated v1.0.3/v1.0.4 data). Ids shared with a recipe of an owned profession stay.
local purgeOwnerFor, purgeProdOwner, purgeNameOwner
local purgeIdsFor, purgeIdsSig, purgeOwnedIds, purgeForeignIds
local function GetPurgeOwnerMaps(list)
	if purgeOwnerFor == list and purgeProdOwner and purgeNameOwner then
		return purgeProdOwner, purgeNameOwner
	end
	local prodOwner, nameOwner = {}, {}
	for _, rec in ipairs(list) do
		local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
		if rec.prod and rec.prod > 0 then
			local po = prodOwner[rec.prod]
			if not po then po = {}; prodOwner[rec.prod] = po end
			po[prof] = true
		end
		if rec.name then
			local low = rec.name:lower()
			local lo = nameOwner[low]
			if not lo then lo = {}; nameOwner[low] = lo end
			lo[prof] = true
			local n = NormName(rec.name)
			if n then
				local nk = "~" .. n
				local no = nameOwner[nk]
				if not no then no = {}; nameOwner[nk] = no end
				no[prof] = true
			end
		end
	end
	purgeOwnerFor, purgeProdOwner, purgeNameOwner = list, prodOwner, nameOwner
	return prodOwner, nameOwner
end

local function GetPurgeIdSets(list, owned)
	local sigParts = {}
	for p, v in pairs(owned) do
		if v then sigParts[#sigParts + 1] = tostring(p) end
	end
	table.sort(sigParts)
	local sig = table.concat(sigParts, "|")
	if purgeIdsFor == list and purgeIdsSig == sig and purgeOwnedIds and purgeForeignIds then
		return purgeOwnedIds, purgeForeignIds
	end
	local ownedIds, foreignIds = {}, {}
	for _, rec in ipairs(list) do
		local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
		local dst = owned[prof] and ownedIds or foreignIds
		if rec.spell and rec.spell > 0 then dst[rec.spell] = true end
		if rec.id and rec.id > 0 then dst[rec.id] = true end
	end
	purgeIdsFor, purgeIdsSig, purgeOwnedIds, purgeForeignIds = list, sig, ownedIds, foreignIds
	return ownedIds, foreignIds
end

local function PurgeUnownedKnown(st)
	local list = RecipeList()
	if not st or not list then return false end
	local owned = OwnedProfessions(st)
	if not owned then return false end
	local changed = false
	local ownedIds, foreignIds = GetPurgeIdSets(list, owned)
	local function IsForeign(id) return id and foreignIds[id] and not ownedIds[id] end
	for _, key in ipairs({ "learnedSpells", "learnedRecipes", "spells" }) do
		local t = st[key]
		if type(t) == "table" then
			for id in pairs(t) do
				if IsForeign(id) then t[id] = nil; changed = true end
			end
		end
	end
	-- products / names recorded under a profession the character does not have, or recorded under the
	-- wrong profession (a scan saved under another profession's name)
	local prodOwner, nameOwner = GetPurgeOwnerMaps(list)
	for prof, e in pairs(st.profs) do
		local canon = NormalizeProfName(prof) or prof
		if not owned[canon] then
			st.profs[prof] = nil; changed = true
		elseif type(e) == "table" then
			for id in pairs(type(e.ids) == "table" and e.ids or {}) do
				local o = prodOwner[id]
				if o and not o[canon] then e.ids[id] = nil; changed = true end
			end
			for nm in pairs(type(e.names) == "table" and e.names or {}) do
				local o = nameOwner[nm]
				if o and not o[canon] then e.names[nm] = nil; changed = true end
			end
		end
	end
	for prof in pairs(st.scannedProfs) do
		local canon = NormalizeProfName(prof) or prof
		if not owned[canon] then st.scannedProfs[prof] = nil; changed = true end
	end
	for _, p in ipairs(CANON_PROFS) do
		if not owned[p] and not st.noProf[p] then st.noProf[p] = true; changed = true end
		if owned[p] and st.noProf[p] then st.noProf[p] = nil; changed = true end
	end
	return changed
end
NS.PurgeUnownedKnown = function() local st = KnownStore(false); return st and PurgeUnownedKnown(st) or false end

function NS.ScanKnownSpells()
	local list = RecipeList()
	if not list then return false end
	local st = KnownStore(true)
	if not st then return false end
	local changed = false
	local profs = NS.GetPlayerProfessions()
	local idx = IdIndex()
	local spellIdx = idx and idx.spell
	for _, rec in ipairs(list) do
		local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
		if profs and not profs[prof] then
			if not st.noProf[prof] then st.noProf[prof] = true; changed = true end
		elseif profs and profs[prof] and st.noProf[prof] then
			st.noProf[prof] = nil; changed = true
		end
		-- v1.0.6: a profession the character does not have never records Known recipes
		local skip = profs and not profs[prof]
		-- v1.0.4: only record positives; never write false and never mark a profession scanned here
		if not skip then
			local spellKnown
			if rec.spell and (st.spells[rec.spell] ~= true or st.learnedSpells[rec.spell] ~= true) then
				spellKnown = SpellKnownTrue(rec.spell)
				if spellKnown then
					if st.spells[rec.spell] ~= true then st.spells[rec.spell] = true; changed = true end
					if st.learnedSpells[rec.spell] ~= true then MarkRecipeLearned(st, rec); changed = true end
				end
			end
			local needIdSpell = rec.id and st.spells[rec.id] ~= true
			local needIdRecipe = rec.id and st.learnedRecipes[rec.id] ~= true and not (spellIdx and spellIdx[rec.id])
			if needIdSpell or needIdRecipe then
				local idKnown = (rec.id == rec.spell and spellKnown ~= nil) and spellKnown or SpellKnownTrue(rec.id)
				if idKnown then
					if needIdSpell then st.spells[rec.id] = true; changed = true end
					if needIdRecipe then MarkRecipeLearned(st, rec); changed = true end
				end
			end
		end
	end
	return changed
end

-- Output item of a modern recipe: item link first, then the schematic's outputItemID
-- (GetRecipeItemLink is often nil for uncached items on WoW Forever; CraftProfit reads
-- C_TradeSkillUI.GetRecipeSchematic(recipeID, false).outputItemID the same way).
local function ModernOutputItemID(T, id)
	if type(T.GetRecipeItemLink) == "function" then
		local okL, link = pcall(T.GetRecipeItemLink, id)
		local iid = okL and ItemIDFromLink(link) or nil
		if iid and iid > 0 then return iid end
	end
	if type(T.GetRecipeSchematic) == "function" then
		local okS, sch = pcall(T.GetRecipeSchematic, id, false)
		if okS and type(sch) == "table" and type(sch.outputItemID) == "number" and sch.outputItemID > 0 then
			return sch.outputItemID
		end
	end
	return nil
end

-- 2) Modern profession window (WoW Forever / retail-style C_TradeSkillUI).
function NS.ScanTradeSkillUI()
	local T = C_TradeSkillUI
	if type(T) ~= "table" or type(T.GetAllRecipeIDs) ~= "function" or type(T.GetRecipeInfo) ~= "function" then return false end
	if T.IsTradeSkillLinked then local ok, v = pcall(T.IsTradeSkillLinked); if ok and v then return false end end
	if T.IsTradeSkillGuild then local ok, v = pcall(T.IsTradeSkillGuild); if ok and v then return false end end
	if T.IsNPCCrafting then local ok, v = pcall(T.IsNPCCrafting); if ok and v then return false end end
	local ok, ids = pcall(T.GetAllRecipeIDs)
	if not ok or type(ids) ~= "table" or #ids == 0 then return false end
	local profNames = {}
	if type(T.GetBaseProfessionInfo) == "function" then
		local okP, info = pcall(T.GetBaseProfessionInfo)
		if okP and type(info) == "table" then
			profNames[#profNames + 1] = info.parentProfessionName
			profNames[#profNames + 1] = info.professionName
		end
	end
	if type(T.GetChildProfessionInfo) == "function" then
		local okP, info = pcall(T.GetChildProfessionInfo)
		if okP and type(info) == "table" then
			profNames[#profNames + 1] = info.parentProfessionName
			profNames[#profNames + 1] = info.professionName
		end
	end
	local prof
	for _, nm in ipairs(profNames) do
		prof = NormalizeProfName(nm)
		if prof then break end
	end
	local ids_, names, spells = {}, {}, {}
	local found = 0
	local profVotes = {}
	for _, id in ipairs(ids) do
		local ok2, info = pcall(T.GetRecipeInfo, id)
		if ok2 and type(info) == "table" then
			local vrec = ResolveRecipeId(id, nil)
			if vrec then profVotes[vrec._prof] = (profVotes[vrec._prof] or 0) + 1 end
			-- CraftProfit treats a truthy info.learned as learned
			if info.learned then
				found = found + 1
				spells[id] = true
				AddName(names, info.name)
				local iid = ModernOutputItemID(T, id)
				if iid then ids_[iid] = true end
			else
				spells[id] = false
			end
		end
	end
	if not prof then
		local best, bn = nil, 0
		for p, n in pairs(profVotes) do if n > bn then best, bn = p, n end end
		prof = best
	end
	if not prof then
		for _, nm in ipairs(profNames) do if type(nm) == "string" and nm ~= "" then prof = nm; break end end
	end
	if type(prof) ~= "string" or prof == "" then return false end
	return StoreProf(prof, ids_, names, spells, found)
end

-- 3a) Classic trade-skill window (Alchemy, Tailoring, ...).
function NS.ScanTradeSkills()
	if type(GetNumTradeSkills) ~= "function" or type(GetTradeSkillInfo) ~= "function" then return false end
	local okN, n = pcall(GetNumTradeSkills)
	if not okN or type(n) ~= "number" or n <= 0 then return false end
	local prof
	if type(GetTradeSkillLine) == "function" then
		local ok, line = pcall(GetTradeSkillLine)
		if ok then prof = line end
	end
	if type(prof) ~= "string" or prof == "" or prof == "UNKNOWN" then return false end
	prof = NormalizeProfName(prof) or prof
	local ids, names, spells = {}, {}, {}
	local found = 0
	for i = 1, n do
		local ok, skillName, skillType = pcall(GetTradeSkillInfo, i)
		if ok and skillType and skillType ~= "header" then
			found = found + 1
			AddName(names, skillName)
			if type(GetTradeSkillItemLink) == "function" then
				local okL, link = pcall(GetTradeSkillItemLink, i)
				local id = okL and ItemIDFromLink(link) or nil
				if id then ids[id] = true end
			end
			if type(GetTradeSkillRecipeLink) == "function" then
				local okL, link = pcall(GetTradeSkillRecipeLink, i)
				local sid = okL and SpellIDFromLink(link) or nil
				if sid then spells[sid] = true end
			end
		end
	end
	return StoreProf(prof, ids, names, spells, found)
end

-- 3b) Classic Craft window (Classic Enchanting uses the Craft API).
function NS.ScanCrafts()
	if type(GetNumCrafts) ~= "function" or type(GetCraftInfo) ~= "function" then return false end
	local okN, n = pcall(GetNumCrafts)
	if not okN or type(n) ~= "number" or n <= 0 then return false end
	local prof
	if type(GetCraftDisplaySkillLine) == "function" then
		local ok, line = pcall(GetCraftDisplaySkillLine)
		if ok then prof = line end
	end
	if type(prof) ~= "string" or prof == "" or prof == "UNKNOWN" then return false end
	prof = NormalizeProfName(prof) or prof
	local ids, names = {}, {}
	local found = 0
	for i = 1, n do
		local ok, craftName, _, craftType = pcall(GetCraftInfo, i)
		if ok and craftType and craftType ~= "header" then
			found = found + 1
			AddName(names, craftName)
			if type(GetCraftItemLink) == "function" then
				local okL, link = pcall(GetCraftItemLink, i)
				local id = okL and ItemIDFromLink(link) or nil
				if id then ids[id] = true end
			end
		end
	end
	return StoreProf(prof, ids, names, nil, found)
end

-- 4) CraftProfit supplement: CraftProfitDB.learned[charKey] = { [recipeID] = true } (runtime form) or a
-- comma list of base-36 recipe ids (packed form on disk). Read-only; only ever adds known recipes.
local function CraftProfitLearnedForChar()
	local cp = CraftProfitDB
	if type(cp) ~= "table" or type(cp.learned) ~= "table" then return nil end
	local first, full, surname
	if NS.GetCharacterNames then
		first, full, surname = NS.GetCharacterNames()
	elseif UnitName then
		first, surname = UnitName("player")
		if type(first) == "string" and first ~= "" and type(surname) == "string" and surname ~= "" then
			full = first .. " " .. surname
		end
	end
	if type(first) ~= "string" or first == "" then return nil end
	full = full or first
	local realms = {}
	local function addRealm(r)
		if type(r) == "string" and r ~= "" then
			realms[(r:gsub("[%s%-']", "")):lower()] = true
			realms[r:lower()] = true
		end
	end
	if GetNormalizedRealmName then
		local ok, r = pcall(GetNormalizedRealmName)
		if ok then addRealm(r) end
	end
	if GetRealmName then
		local ok, r = pcall(GetRealmName)
		if ok then addRealm(r) end
	end
	if NS.DetectCharacterRuleset then
		local rs = NS.DetectCharacterRuleset()
		if rs then
			addRealm(rs)
			if NS.RulesetToDisplayName then addRealm(NS.RulesetToDisplayName(rs)) end
		end
	end
	local function RealmOK(r)
		if not r then return false end
		r = r:lower()
		return realms[r] == true or r == "unknown"
	end
	local out, n = {}, 0
	local function AddSet(set)
		if type(set) == "table" then
			for id, v in pairs(set) do
				id = tonumber(id)
				if id and v then out[id] = true; n = n + 1 end
			end
		elseif type(set) == "string" then
			for tok in set:gmatch("[^,%s]+") do
				local id = tonumber(tok, 36)
				if id and id > 0 then out[id] = true; n = n + 1 end
			end
		end
	end
	-- prefer the full "First Surname-Realm" key
	local gotFull = false
	for key, set in pairs(cp.learned) do
		if type(key) == "string" then
			local nm, r = key:match("^(.-)%-(.*)$")
			if nm == full and RealmOK(r) then AddSet(set); gotFull = true end
		end
	end
	-- fall back to the legacy "First-Realm" key (only when no full-name entry exists)
	if not gotFull then
		for key, set in pairs(cp.learned) do
			if type(key) == "string" then
				local nm, r = key:match("^(.-)%-(.*)$")
				if nm == first and RealmOK(r) then AddSet(set) end
			end
		end
	end
	if n == 0 then return nil end
	return out
end

function NS.ScanCraftProfitLearned()
	local learned = CraftProfitLearnedForChar()
	if not learned then return false end
	local st = KnownStore(true)
	if not st then return false end
	local changed = false
	local bySpell = {}
	for _, rec in ipairs(RecipeList() or {}) do
		if rec.id then bySpell[rec.id] = rec end
	end
	-- v1.0.5: CraftProfit stores the crafting spell id, which differs from the recipe id for every recipe.
	local byCast = {}
	for _, rec in ipairs(RecipeList() or {}) do
		if rec.spell then byCast[rec.spell] = rec end
	end
	local owned = OwnedProfessions and OwnedProfessions(st)
	for id in pairs(learned) do
		-- CraftProfit stores crafting spell ids; only fall back to a recipe id when no spell has this id
		local rec = byCast[id]
		if not rec and not IdIndex().spell[id] then rec = bySpell[id] end
		-- v1.0.6: ignore learned recipes of professions this character does not have
		if rec and owned and not owned[(rec.prof and rec.prof ~= "") and rec.prof or "Other"] then rec = nil end
		if rec then
			if MarkRecipeLearned(st, rec) then changed = true end
			if rec.spell and st.spells[rec.spell] ~= true then st.spells[rec.spell] = true; changed = true end
			local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
			local e = st.profs[prof]
			if type(e) ~= "table" then e = { ids = {}, names = {} }; st.profs[prof] = e end
			e.ids = type(e.ids) == "table" and e.ids or {}
			e.names = type(e.names) == "table" and e.names or {}
			if rec.prod and not e.ids[rec.prod] then e.ids[rec.prod] = true; changed = true end
			local had = rec.name and e.names[rec.name:lower()]
			AddName(e.names, rec.name)
			if rec.name and not had then changed = true end
			if not st.scannedProfs[prof] then st.scannedProfs[prof] = true; changed = true end
		end
	end
	return changed
end

-- Runs every available scan. Returns true if anything changed.
function NS.ScanAllKnown()
	if not NS.db then return false end
	if NS.InvalidateKnownCache then NS.InvalidateKnownCache() end -- v1.0.8: fresh profession + known lookups
	if NS.UpdateCurrentCharMeta then pcall(NS.UpdateCurrentCharMeta) end
	local a = NS.ScanKnownSpells()
	local b = NS.ScanTradeSkillUI()
	local c = NS.ScanTradeSkills()
	local d = NS.ScanCrafts()
	local e = NS.ScanCraftProfitLearned()
	local st = KnownStore(false)
	local f = st and PurgeUnownedKnown and PurgeUnownedKnown(st)
	return (a or b or c or d or e or f) and true or false
end

local prodCount, prodCountFor
local function ProductUnique(prof, prod)
	local list = RecipeList()
	if not list then return true end
	if prodCountFor ~= list then
		prodCount = {}
		for _, rec in ipairs(list) do
			if rec.prod and rec.prod > 0 then
				local k = ((rec.prof and rec.prof ~= "") and rec.prof or "Other") .. ":" .. rec.prod
				prodCount[k] = (prodCount[k] or 0) + 1
			end
		end
		prodCountFor = list
	end
	return (prodCount[prof .. ":" .. prod] or 0) <= 1
end

local function ProfEntry(prof)
	local st = KnownStore(false)
	if not st or not prof then return nil end
	if not st.scannedProfs[prof] then return nil end
	return st.profs[prof] or { ids = {}, names = {} }
end

function NS.IsProfScanned(prof)
	local st = KnownStore(false)
	if st and prof and st.noProf[prof] then return true end
	return ProfEntry(prof) ~= nil
end

-- True when this profession has at least one recorded learned recipe on this character.
function NS.ProfHasKnownRecipes(prof)
	local st = KnownStore(false)
	if not st or not prof then return false end
	return ProfHasData(st.profs[prof])
end

-- True / false when GetProfessions can tell; nil when unknown.
function NS.PlayerHasProfession(prof)
	local profs = NS.GetPlayerProfessions()
	if not profs or not prof then return nil end
	return profs[prof] == true
end

function NS.HasAnyScannedProf()
	local st = KnownStore(false)
	if not st then return false end
	for _, v in pairs(st.scannedProfs) do if v then return true end end
	for _, v in pairs(st.noProf) do if v then return true end end
	for _, v in pairs(st.spells) do if v == true then return true end end
	return false
end

-- true = known, false = not known, nil = unknown (profession not scanned on this character yet).
-- row: a Cooldowns & Crafts row (id = product itemID, recipeId = recipe spell id, name, prodName, prof).
function NS.IsCraftKnownCurrent(row)
	if not row then return nil end
	local prof = (row.prof and row.prof ~= "") and row.prof or "Other"
	local st = KnownStore(false)
	-- v1.0.6: a profession this character does not have is never Known, whatever any source recorded
	local owned = OwnedProfessions and OwnedProfessions(st)
	if owned and not owned[prof] then return false end
	if st and row.spell and st.learnedSpells[row.spell] == true then return true end
	if st and row.recipeId and st.learnedRecipes[row.recipeId] == true then return true end
	if st and ((row.spell and st.learnedSpells[row.spell] == false) or (row.recipeId and st.learnedRecipes[row.recipeId] == false)) then
		return false
	end
	local e = ProfEntry(prof)
	if e then
		local ids, names = e.ids or {}, e.names or {}
		-- product item ids only identify a recipe when no other recipe of this profession makes the same item
		if row.id and ids[row.id] and ProductUnique(prof, row.id) then return true end
		if row.name and names[row.name:lower()] then return true end
		if row.prodName and names[row.prodName:lower()] then return true end
		if row.name and names["~" .. (NormName(row.name) or "")] then return true end
		if row.prodName and names["~" .. (NormName(row.prodName) or "")] then return true end
	end
	if st and st.noProf[prof] then return false end
	if e and ProfHasData(e) then return false end
	return nil
end

-- ---------------------------------------------------------------------------
-- v1.0.7: alt characters in Cooldowns & Crafts.
-- Every character that logs in saves its known recipes under its own key in
-- UmbralMarketDB.knownCrafts[charKey], plus metadata (name, realm, class, lastSeen,
-- ownedProfs snapshot, cooldowns = { [cooldownKey] = expiresAtUnix }).
-- The player picks which characters' known recipes count with the "Toons" dropdown.
-- Selection: NS.db.craftsAltMode = "current" (default: only this character),
--   "all" (every saved character, including ones added later), or "custom"
--   (NS.db.craftsSelectedChars[charKey] = true for each checked character).
-- Characters that only CraftProfit knows about (CraftProfitDB.learned) are listed too,
-- read-only, and evaluated from a transient store that is never saved.
-- ---------------------------------------------------------------------------
local function SplitCharKey(key)
	key = tostring(key or "")
	local name, realm = key:match("^(.-)%-(.*)$")
	if not name then name, realm = key, "" end
	return name, realm or ""
end
NS.SplitCharKey = SplitCharKey

local function RealmNorm(r)
	r = tostring(r or ""):lower():gsub("[%s%-']", "")
	if r == "unknown" then return "" end
	return r
end

local function CurrentRealmNorm()
	local r = ""
	if GetNormalizedRealmName then
		local ok, v = pcall(GetNormalizedRealmName)
		if ok and type(v) == "string" and v ~= "" then r = v end
	end
	if r == "" and GetRealmName then
		local ok, v = pcall(GetRealmName)
		if ok and type(v) == "string" then r = v end
	end
	if r == "" and NS.DetectCharacterRuleset then
		local rs = NS.DetectCharacterRuleset()
		if type(rs) == "string" and rs ~= "" then r = rs end
	end
	return RealmNorm(r)
end

local function EnsureStoreTables(st)
	if type(st.scannedProfs) ~= "table" then st.scannedProfs = {} end
	if type(st.profs) ~= "table" then st.profs = {} end
	if type(st.spells) ~= "table" then st.spells = {} end
	if type(st.noProf) ~= "table" then st.noProf = {} end
	if type(st.learnedSpells) ~= "table" then st.learnedSpells = {} end
	if type(st.learnedRecipes) ~= "table" then st.learnedRecipes = {} end
end

-- Save this character's identity and owned professions (called on login and after scans).
function NS.UpdateCurrentCharMeta()
	local st = KnownStore(true)
	if not st then return end
	local first, surname
	if UnitName then first, surname = UnitName("player") end
	if type(first) == "string" and first ~= "" then
		st.name = first
		if type(surname) == "string" and surname ~= "" then st.fullName = first .. " " .. surname else st.fullName = first end
	end
	if GetRealmName then
		local ok, r = pcall(GetRealmName)
		if ok and type(r) == "string" then st.realm = r end
	end
	if UnitClass then
		local ok, _, cls = pcall(UnitClass, "player")
		if ok and type(cls) == "string" and cls ~= "" then st.class = cls end
	end
	st.lastSeen = (time and time()) or st.lastSeen
	local profs = NS.GetPlayerProfessions()
	if profs then
		local snap = {}
		for p, v in pairs(profs) do if v then snap[p] = true end end
		st.ownedProfs = snap
	end
end

local function CooldownKey(row)
	if not row then return nil end
	if row.recipeId and row.recipeId > 0 then return row.recipeId end
	if row.spell and row.spell > 0 then return row.spell end
	return row.id
end

-- Remember a cooldown remaining time read on this character so other characters can see it.
function NS.RecordCooldown(row, rem)
	if type(rem) ~= "number" or not NS.db then return end
	local key = CooldownKey(row)
	if not key then return end
	local st = KnownStore(false) or KnownStore(true)
	if not st then return end
	if type(st.cooldowns) ~= "table" then st.cooldowns = {} end
	if rem <= 0 then
		st.cooldowns[key] = 0
	else
		st.cooldowns[key] = ((time and time()) or 0) + rem
	end
end

-- CraftProfit learned list of one saved key -> set of numeric ids, or nil when empty.
local function CPDecode(set)
	local out, n = {}, 0
	if type(set) == "table" then
		for id, v in pairs(set) do
			id = tonumber(id)
			if id and v then out[id] = true; n = n + 1 end
		end
	elseif type(set) == "string" then
		for tok in set:gmatch("[^,%s]+") do
			local id = tonumber(tok, 36)
			if id and id > 0 then out[id] = true; n = n + 1 end
		end
	end
	if n == 0 then return nil end
	return out
end

-- Transient store for a CraftProfit-only character (same shape as knownCrafts entries).
local cpVirtual, cpVirtualFor = {}, nil
local function CPVirtualStore(cpKey, learned)
	local list = RecipeList()
	if not list then return nil end
	if cpVirtualFor ~= list then cpVirtual, cpVirtualFor = {}, list end
	if cpVirtual[cpKey] then return cpVirtual[cpKey] end
	local st = { scannedProfs = {}, profs = {}, spells = {}, noProf = {}, learnedSpells = {}, learnedRecipes = {}, cpOnly = true }
	local bySpell, byCast = {}, {}
	for _, rec in ipairs(list) do
		if rec.id then bySpell[rec.id] = bySpell[rec.id] or rec end
		if rec.spell then byCast[rec.spell] = byCast[rec.spell] or rec end
	end
	local idx = IdIndex()
	for id in pairs(learned) do
		local rec = byCast[id]
		if not rec and not idx.spell[id] then rec = bySpell[id] end
		if rec then
			MarkRecipeLearned(st, rec)
			if rec.spell then st.spells[rec.spell] = true end
			local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
			local e = st.profs[prof]
			if type(e) ~= "table" then e = { ids = {}, names = {} }; st.profs[prof] = e end
			if rec.prod then e.ids[rec.prod] = true end
			AddName(e.names, rec.name)
			st.scannedProfs[prof] = true
		end
	end
	cpVirtual[cpKey] = st
	return st
end

local function StoreHasData(st)
	if type(st) ~= "table" then return false end
	for _, k in ipairs({ "learnedSpells", "learnedRecipes", "spells", "scannedProfs", "noProf", "ownedProfs" }) do
		if type(st[k]) == "table" then for _, v in pairs(st[k]) do if v then return true end end end
	end
	for _, e in pairs(type(st.profs) == "table" and st.profs or {}) do if ProfHasData(e) then return true end end
	return false
end

-- All known characters: { [key] = { key, store, cpKey } }. Current character always included.
local function CharIndex()
	local db = NS.db
	local cur = CharKey()
	local out = {}
	if type(db) ~= "table" then return out, cur end
	if type(db.knownCrafts) ~= "table" then db.knownCrafts = {} end
	local curSt = KnownStore(true)
	out[cur] = { key = cur, store = curSt }
	for key, st in pairs(db.knownCrafts) do
		if type(key) == "string" and type(st) == "table" and not out[key] and StoreHasData(st) then
			EnsureStoreTables(st)
			out[key] = { key = key, store = st }
		end
	end
	-- CraftProfit characters (read-only)
	local cp = CraftProfitDB
	if type(cp) == "table" and type(cp.learned) == "table" then
		local curName = SplitCharKey(cur)
		local curFull = (curSt and curSt.fullName) or curName
		for cpKey, set in pairs(cp.learned) do
			local learned = (type(cpKey) == "string") and CPDecode(set) or nil
			if learned then
				local nm, realm = SplitCharKey(cpKey)
				local rn = RealmNorm(realm)
				local match
				for key, c in pairs(out) do
					local kn, kr = SplitCharKey(key)
					local krn = RealmNorm((c.store and c.store.realm) or kr)
					local realmOK = (krn == rn) or (key == cur and (rn == "" or CurrentRealmNorm() == rn))
					local full = c.store and c.store.fullName
					if key == cur then full = curFull end
					if realmOK and (nm == kn or (full and nm == full)) then match = c; break end
				end
				if match then
					match.cpKey = match.cpKey or cpKey
				else
					local st = CPVirtualStore(cpKey, learned)
					if st and StoreHasData(st) then
						st.name = nm
						st.realm = realm
						out[cpKey] = { key = cpKey, store = st, cpKey = cpKey }
					end
				end
			end
		end
	end
	return out, cur
end
NS.GetCharIndex = CharIndex

local function MultiRealm(index)
	local seen, n = {}, 0
	for key, c in pairs(index) do
		local _, kr = SplitCharKey(key)
		local rn = RealmNorm((c.store and c.store.realm) or kr)
		if rn ~= "" and not seen[rn] then seen[rn] = true; n = n + 1 end
	end
	return n > 1
end

-- RP full names ("First Surname"): look for a known "First ..." name in the saved gold data.
local function FullNameFromGoldData(first)
	if type(first) ~= "string" or first == "" or first:find(" ") then return nil end
	local prefix = first .. " "
	local found
	local function Scan(tbl)
		if type(tbl) ~= "table" then return end
		for k in pairs(tbl) do
			if type(k) == "string" then
				local kn = k:match("^([^%-]+)") or k
				if kn:sub(1, #prefix) == prefix and (not found or kn < found) then found = kn end
			end
		end
	end
	local db = NS.db
	local gt = type(db) == "table" and db.goldTracker or nil
	if type(gt) == "table" then Scan(gt.charGold); Scan(gt.goldLog); Scan(gt.charClass) end
	if type(db) == "table" and type(db.goldTrackerByRealm) == "table" then
		for _, b in pairs(db.goldTrackerByRealm) do
			if type(b) == "table" and b ~= gt then Scan(b.charGold); Scan(b.goldLog); Scan(b.charClass) end
		end
	end
	local tsm = rawget(_G, "TradeSkillMasterDB")
	if type(tsm) == "table" then
		for realmKey, rd in pairs(tsm) do
			if type(rd) == "table" and (realmKey == "r" or tostring(realmKey):sub(1, 2) == "r@") then
				Scan(rd.goldLog)
			end
		end
		local pf = tsm.p
		if type(pf) == "table" then
			for k, pd in pairs(pf) do
				if type(pd) == "table" and type(k) == "string" and k:sub(1, 2) == "p@" then
					local nm = k:match("^p@.-@(.+)$")
					if nm and nm:sub(1, #prefix) == prefix and (not found or nm < found) then found = nm end
				end
			end
		end
	end
	return found
end

-- Full "First Surname" for a character when known: stored fullName, the live client surname
-- (current character only), or a matching full name from saved gold / TSM data.
local function FullCharName(charKey, c, index, cur)
	local st = c and c.store
	if st and type(st.fullName) == "string" and st.fullName:find(" ") then return st.fullName end
	local first = (st and type(st.name) == "string" and st.name ~= "" and st.name) or (SplitCharKey(charKey))
	first = tostring(first or ""):gsub("%-+$", "")
	if charKey == cur then
		for _, fn in ipairs({ UnitNameUnmodified, UnitName }) do
			if type(fn) == "function" then
				local ok, f, surname = pcall(fn, "player")
				if ok and type(f) == "string" and f ~= "" and type(surname) == "string" and surname ~= "" then
					return f .. " " .. surname
				end
			end
		end
	end
	return FullNameFromGoldData(first)
end

-- "First-" -> "First Last" when the surname is known; "Name - Realm" only when saved characters span several realms.
function NS.FormatCharName(charKey, multiRealm)
	local index, cur = CharIndex()
	if multiRealm == nil then multiRealm = MultiRealm(index) end
	local c = index[charKey]
	local name, realm = SplitCharKey(charKey)
	if c and c.store and type(c.store.name) == "string" and c.store.name ~= "" then name = c.store.name end
	if c and c.store and type(c.store.realm) == "string" and c.store.realm ~= "" then realm = c.store.realm end
	name = name:gsub("%-+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
	if not name:find(" ") then
		local full = FullCharName(charKey, c, index, cur)
		if full and full ~= "" then name = full end
	end
	if name == "" then name = tostring(charKey or "") end
	if multiRealm and realm ~= "" and RealmNorm(realm) ~= "" then
		return name .. " - " .. realm
	end
	return name
end

-- Professions a stored character owns: ownedProfs snapshot, else noProf flags. nil when unknown.
local function StoreOwned(st)
	if st and type(st.ownedProfs) == "table" then
		local any = false
		for _, v in pairs(st.ownedProfs) do if v then any = true; break end end
		if any then return st.ownedProfs end
	end
	if st and type(st.noProf) == "table" then
		local any = false
		for _, v in pairs(st.noProf) do if v then any = true; break end end
		if any then
			local set = {}
			for _, p in ipairs(CANON_PROFS) do if not st.noProf[p] then set[p] = true end end
			return set
		end
	end
	return nil
end

-- Same decision as the v1.0.6 single-character check, evaluated against any character's store.
local function KnownInStore(row, st, owned)
	if not row then return nil end
	local prof = (row.prof and row.prof ~= "") and row.prof or "Other"
	if owned and not owned[prof] then return false end
	if st and row.spell and st.learnedSpells[row.spell] == true then return true end
	if st and row.recipeId and st.learnedRecipes[row.recipeId] == true then return true end
	if st and ((row.spell and st.learnedSpells[row.spell] == false) or (row.recipeId and st.learnedRecipes[row.recipeId] == false)) then
		return false
	end
	local e
	if st and st.scannedProfs[prof] then e = st.profs[prof] or { ids = {}, names = {} } end
	if e then
		local ids, names = e.ids or {}, e.names or {}
		if row.id and ids[row.id] and ProductUnique(prof, row.id) then return true end
		if row.name and names[row.name:lower()] then return true end
		if row.prodName and names[row.prodName:lower()] then return true end
		if row.name and names["~" .. (NormName(row.name) or "")] then return true end
		if row.prodName and names["~" .. (NormName(row.prodName) or "")] then return true end
	end
	if st and st.noProf[prof] then return false end
	if e and ProfHasData(e) then return false end
	return nil
end

local function CharKnown(row, c, cur)
	if not c then return nil end
	if c.key == cur then return NS.IsCraftKnownCurrent(row) end
	local st = c.store
	if st and not st.cpOnly then EnsureStoreTables(st) end
	return KnownInStore(row, st, StoreOwned(st))
end

function NS.IsCraftKnownForChar(row, charKey)
	local index, cur = CharIndex()
	return CharKnown(row, index[charKey or cur], cur)
end

-- Selection -----------------------------------------------------------------
local function SelMode()
	local db = NS.db or {}
	local m = db.craftsAltMode
	if m == "all" or m == "custom" then return m end
	return "current"
end
NS.GetCraftCharMode = SelMode

function NS.IsCharSelectedForCrafts(charKey)
	local _, cur = CharIndex()
	charKey = charKey or cur
	local m = SelMode()
	if m == "all" then return true end
	if m == "custom" then
		local t = NS.db and NS.db.craftsSelectedChars
		return type(t) == "table" and t[charKey] == true
	end
	return charKey == cur
end

local function MaterializeSelection()
	local db = NS.db
	if not db then return {} end
	if SelMode() ~= "custom" or type(db.craftsSelectedChars) ~= "table" then
		local t = {}
		local index = CharIndex()
		for key in pairs(index) do if NS.IsCharSelectedForCrafts(key) then t[key] = true end end
		db.craftsSelectedChars = t
	end
	db.craftsAltMode = "custom"
	return db.craftsSelectedChars
end

function NS.SetCharSelectedForCrafts(charKey, enabled)
	NS.knownEpoch = (NS.knownEpoch or 0) + 1 -- v1.0.8
	if not charKey or not NS.db then return end
	local t = MaterializeSelection()
	t[charKey] = enabled and true or nil
end

function NS.ToggleCharSelectedForCrafts(charKey)
	NS.SetCharSelectedForCrafts(charKey, not NS.IsCharSelectedForCrafts(charKey))
end

function NS.SelectAllCraftChars()
	NS.knownEpoch = (NS.knownEpoch or 0) + 1 -- v1.0.8
	if NS.db then NS.db.craftsAltMode = "all" end
end

function NS.SelectCurrentCraftCharOnly()
	NS.knownEpoch = (NS.knownEpoch or 0) + 1 -- v1.0.8
	if NS.db then NS.db.craftsAltMode = "current" end
end

-- v1.0.8: cache of derived per-character lookups (selected characters, known status per recipe,
-- known-by lists, character list). Invalidated by NS.InvalidateKnownCache (every known-recipe scan)
-- and by any Toons selection change. Time-limited as a safety net for anything else that edits the
-- saved known data (e.g. CraftProfit rewriting its learned list).
NS.knownEpoch = NS.knownEpoch or 0
local KC_TTL = 5
local kc = { epoch = -1, at = nil }
local function KC()
	local now = (GetTime and GetTime()) or 0
	if kc.epoch ~= NS.knownEpoch or not kc.at or now < kc.at or (now - kc.at) >= KC_TTL then
		kc = { epoch = NS.knownEpoch, at = now }
	end
	return kc
end

local function SelectedChars()
	local cc = KC()
	if cc.sel then return cc.sel[1], cc.sel[2], cc.sel[3] end
	local index, cur = CharIndex()
	local list = {}
	for key, c in pairs(index) do
		if NS.IsCharSelectedForCrafts(key) then list[#list + 1] = c end
	end
	table.sort(list, function(a, b)
		if (a.key == cur) ~= (b.key == cur) then return a.key == cur end
		return tostring(a.key) < tostring(b.key)
	end)
	cc.sel = { list, index, cur }
	return list, index, cur
end

-- Known by ANY selected character; false when none know it and at least one selected
-- character can tell; nil otherwise.
local NILK = {}
function NS.IsCraftKnown(row)
	if not row then return nil end
	local cc = KC()
	local memo = cc.known
	if not memo then memo = {}; cc.known = memo end
	local hit = memo[row]
	if hit ~= nil then
		if hit == NILK then return nil end
		return hit
	end
	local list, _, cur = SelectedChars()
	local anyInfo = false
	for _, c in ipairs(list) do
		local k = CharKnown(row, c, cur)
		if k == true then memo[row] = true; return true end
		if k == false then anyInfo = true end
	end
	local res
	if anyInfo then res = false end
	memo[row] = (res == nil) and NILK or res
	return res
end

-- Characters that know "row" ({ key, displayName, class, isCurrent }); selectedOnly limits to checked ones.
function NS.GetCraftKnownBy(row, selectedOnly)
	local out = {}
	if not row then return out end
	local cc = KC()
	local mk = selectedOnly and "bySel" or "byAll"
	local memo = cc[mk]
	if not memo then memo = {}; cc[mk] = memo end
	if memo[row] then return memo[row] end
	local index, cur = CharIndex()
	local multi = MultiRealm(index)
	local list = {}
	for key, c in pairs(index) do
		if (not selectedOnly) or NS.IsCharSelectedForCrafts(key) then list[#list + 1] = c end
	end
	table.sort(list, function(a, b)
		if (a.key == cur) ~= (b.key == cur) then return a.key == cur end
		return NS.FormatCharName(a.key, multi):lower() < NS.FormatCharName(b.key, multi):lower()
	end)
	for _, c in ipairs(list) do
		if CharKnown(row, c, cur) == true then
			out[#out + 1] = { key = c.key, displayName = NS.FormatCharName(c.key, multi),
				class = c.store and c.store.class, isCurrent = c.key == cur }
		end
	end
	memo[row] = out
	return out
end

-- Saved cooldown of one character: seconds remaining, 0 when ready, nil when never recorded.
function NS.GetSavedCooldownRemaining(row, charKey)
	local index, cur = CharIndex()
	local c = index[charKey or cur]
	local st = c and c.store
	local key = CooldownKey(row)
	if not st or not key or type(st.cooldowns) ~= "table" then return nil end
	local exp = st.cooldowns[key]
	if exp == nil and row.spell then exp = st.cooldowns[row.spell] end
	if type(exp) ~= "number" then return nil end
	if exp <= 0 then return 0 end
	return max(0, exp - ((time and time()) or 0))
end

-- Per-character cooldown status for the selected characters that know "row":
-- { { key, displayName, class, isCurrent, rem } } (rem nil = unknown).
-- liveRem: the live remaining time of the current character (nil when the API cannot tell).
function NS.GetCraftCooldownStatus(row, liveRem)
	local out = {}
	if not row then return out end
	local index, cur = CharIndex()
	local multi = MultiRealm(index)
	for _, c in ipairs((SelectedChars())) do
		if CharKnown(row, c, cur) == true then
			local rem
			if c.key == cur and liveRem ~= nil then rem = liveRem else rem = NS.GetSavedCooldownRemaining(row, c.key) end
			out[#out + 1] = { key = c.key, displayName = NS.FormatCharName(c.key, multi),
				class = c.store and c.store.class, isCurrent = c.key == cur, rem = rem }
		end
	end
	return out
end

-- Remaining cooldown to show for "row" across the selected characters.
function NS.GetCraftCooldownRemaining(row, liveRem)
	if not row then return nil end
	local _, cur = CharIndex()
	if NS.IsCharSelectedForCrafts(cur) and liveRem ~= nil and NS.IsCraftKnownCurrent(row) == true then
		return liveRem
	end
	local best
	for _, s in ipairs(NS.GetCraftCooldownStatus(row, liveRem)) do
		if s.rem ~= nil then
			if s.isCurrent then return s.rem end
			if best == nil or s.rem < best then best = s.rem end
		end
	end
	if best == nil and liveRem ~= nil and #NS.GetCraftKnownBy(row, true) == 0 and NS.IsCharSelectedForCrafts(cur) then
		-- nobody selected knows it: keep the v1.0.6 behaviour of showing the live timer
		best = liveRem
	end
	return best
end

local function AllCraftRows()
	local CT = NS.CraftsTab
	if CT and CT.GetAllRows and NS.Engine and NS.Engine.ready then
		local ok, rows = pcall(CT.GetAllRows, CT)
		if ok and type(rows) == "table" then return rows end
	end
	return {}
end

-- Sorted list of characters: current first, then alts alphabetically.
function NS.GetKnownCharacters()
	local ccm = KC()
	if ccm.chars then return ccm.chars end
	local index, cur = CharIndex()
	local multi = MultiRealm(index)
	local rows = AllCraftRows()
	local out = {}
	for key, c in pairs(index) do
		local st = c.store or {}
		local owned
		if key == cur then owned = OwnedProfessions and OwnedProfessions(st) else owned = StoreOwned(st) end
		local profsList = {}
		if owned then
			for _, p in ipairs(CANON_PROFS) do if owned[p] then profsList[#profsList + 1] = p end end
		else
			for _, p in ipairs(CANON_PROFS) do if ProfHasData(st.profs and st.profs[p]) then profsList[#profsList + 1] = p end end
		end
		local known = 0
		for _, r in ipairs(rows) do if CharKnown(r, c, cur) == true then known = known + 1 end end
		out[#out + 1] = {
			key = key,
			name = st.name or (SplitCharKey(key)),
			displayName = NS.FormatCharName(key, multi),
			class = st.class,
			isCurrent = key == cur,
			profsList = profsList,
			knownCount = known,
			cpOnly = st.cpOnly and true or false,
			selected = NS.IsCharSelectedForCrafts(key),
		}
	end
	table.sort(out, function(a, b)
		if a.isCurrent ~= b.isCurrent then return a.isCurrent end
		local an, bn = a.displayName:lower(), b.displayName:lower()
		if an ~= bn then return an < bn end
		return a.key < b.key
	end)
	ccm.chars = out
	return out
end

-- True when any selected character has scanned known-recipe data.
function NS.AnySelectedCharHasKnownData()
	for _, c in ipairs((SelectedChars())) do
		local st = c.store
		if st then
			for _, k in ipairs({ "scannedProfs", "noProf", "ownedProfs" }) do
				if type(st[k]) == "table" then for _, v in pairs(st[k]) do if v then return true end end end
			end
		end
	end
	return false
end

-- True when any selected character has at least one known recipe of this profession.
function NS.SelectedCharsHaveKnownInProf(prof)
	if not prof then return false end
	local rows = AllCraftRows()
	for _, r in ipairs(rows) do
		local rp = (r.prof and r.prof ~= "") and r.prof or "Other"
		if rp == prof and NS.IsCraftKnown(r) == true then return true end
	end
	return false
end

local function AfterKnownScan(changed)
	if not changed then return end
	local CT = NS.CraftsTab
	if CT and CT.frame and CT.frame.IsShown and CT.frame:IsShown() and CT.Refresh then
		CT:Refresh(true)
	end
end
NS.AfterKnownScan = AfterKnownScan

-- Scan now and again after "delay" seconds (profession data can arrive a moment after the event).
function NS.ScheduleKnownScan(delay)
	AfterKnownScan(NS.ScanAllKnown())
	if delay and C_Timer and type(C_Timer.After) == "function" then
		C_Timer.After(delay, function() AfterKnownScan(NS.ScanAllKnown()) end)
	end
end

-- Profession-window events (TRADE_SKILL_LIST_UPDATE fires after EVERY craft) used to run the full
-- known-recipe scan (GetAllRecipeIDs + GetRecipeInfo/schematic for every recipe, plus the spell
-- scan) immediately and again 0.25s later, i.e. twice per potion. Coalesce the burst into one
-- scan, and while the player is mid-cast wait until the cast finishes so the scan never lands
-- between two potions.
NS.KNOWN_SCAN_COALESCE_SEC = 0.5
local function PlayerMidCast()
	if type(UnitCastingInfo) == "function" then
		local ok, name = pcall(UnitCastingInfo, "player")
		if ok and name then return true end
	end
	return false
end

function NS.ScheduleKnownScanCoalesced(delay)
	if not (C_Timer and type(C_Timer.After) == "function") then
		NS.ScheduleKnownScan(delay)
		return
	end
	if NS.knownScanPending then return end
	NS.knownScanPending = true
	local function run()
		if PlayerMidCast() then
			C_Timer.After(NS.KNOWN_SCAN_COALESCE_SEC, run)
			return
		end
		NS.knownScanPending = false
		NS.knownScanRuns = (NS.knownScanRuns or 0) + 1
		NS.ScheduleKnownScan(delay)
	end
	C_Timer.After(NS.KNOWN_SCAN_COALESCE_SEC, run)
end

-- ---------------------------------------------------------------------------
-- v1.0.3: Shift-click an item anywhere in UmbralMarket to put it into chat, the Blizzard
-- Auction House search box, or a focused search box from TSM / Auctionator / bag search.
-- Every WoW global is checked before use, so nothing errors if it is missing.
-- ---------------------------------------------------------------------------
local function DataItemName(itemId)
	local raw = NS.GetMarketData()
	if type(raw) ~= "table" or not itemId then return nil end
	local it = type(raw.items) == "table" and raw.items[itemId] or nil
	if type(it) == "table" and it.name then return it.name end
	local rc = type(raw.raidCost) == "table" and raw.raidCost.items or nil
	it = type(rc) == "table" and rc[itemId] or nil
	if type(it) == "table" and it.name then return it.name end
	return nil
end

local function IsVisible(f)
	if not f then return false end
	if f.IsVisible then return f:IsVisible() and true or false end
	if f.IsShown then return f:IsShown() and true or false end
	return false
end

local function EditText(eb)
	if eb and eb.GetText then
		local ok, t = pcall(eb.GetText, eb)
		if ok then return t or "" end
	end
	return ""
end

-- Puts the plain item name into an edit box (replacing its contents) and focuses it.
local function PutName(eb, name)
	if not eb or not name then return false end
	if eb.SetText then pcall(eb.SetText, eb, name) end
	if eb.SetFocus then pcall(eb.SetFocus, eb) end
	if eb.HighlightText then pcall(eb.HighlightText, eb) end
	return EditText(eb) == name
end

-- Returns "chat", "browse", "focus", "ah", "modified" or nil (where the item went).
function NS.LinkItem(selfOrId, idOrName, maybeName)
	local itemId, fallbackName = selfOrId, idOrName
	if selfOrId == NS then itemId, fallbackName = idOrName, maybeName end
	if not itemId and not fallbackName then return nil end

	local itemName, itemLink
	if itemId and type(GetItemInfo) == "function" then
		local ok, n, l = pcall(GetItemInfo, itemId)
		if ok then itemName, itemLink = n, l end
	end
	local name = itemName or fallbackName or DataItemName(itemId)
	if type(itemLink) ~= "string" or itemLink == "" then itemLink = nil end
	if not name and not itemLink then return nil end
	local linkOrName = itemLink or name

	-- a) chat edit box open: insert the link (or the name)
	if type(ChatEdit_GetActiveWindow) == "function" and type(ChatEdit_InsertLink) == "function" then
		local ok, eb = pcall(ChatEdit_GetActiveWindow)
		if ok and eb then
			pcall(ChatEdit_InsertLink, linkOrName)
			return "chat"
		end
	end

	-- b) a focused edit box (TSM / Auctionator / bag search, or BrowseName itself)
	local focus
	if type(GetCurrentKeyBoardFocus) == "function" then
		local ok, f = pcall(GetCurrentKeyBoardFocus)
		if ok then focus = f end
	end
	if focus and IsVisible(focus) and type(focus.Insert) == "function" then
		if BrowseName and focus == BrowseName then
			if name then PutName(BrowseName, name) end
			return "browse"
		end
		local before = EditText(focus)
		if itemLink and type(ChatEdit_InsertLink) == "function" then
			-- TSM / Auctionator hook ChatEdit_InsertLink to fill their active search box
			pcall(ChatEdit_InsertLink, itemLink)
			if EditText(focus) ~= before then return "focus" end
		end
		if name then
			if focus.SetText then pcall(focus.SetText, focus, name) else pcall(focus.Insert, focus, name) end
			return "focus"
		end
	end

	-- c) Blizzard Auction House browse tab open: fill BrowseName with the plain name
	if BrowseName and AuctionFrameBrowse and IsVisible(AuctionFrameBrowse) then
		if itemLink and type(HandleModifiedItemClick) == "function" then
			pcall(HandleModifiedItemClick, itemLink)
		end
		if name and EditText(BrowseName) ~= name then PutName(BrowseName, name)
		elseif BrowseName.SetFocus then pcall(BrowseName.SetFocus, BrowseName) end
		return "ah"
	end

	-- d) fallback: Blizzard's modified-click handling, else chat
	if itemLink and type(HandleModifiedItemClick) == "function" then
		local ok, handled = pcall(HandleModifiedItemClick, itemLink)
		if ok and handled then return "modified" end
	end
	if type(ChatEdit_InsertLink) == "function" then
		local ok, handled = pcall(ChatEdit_InsertLink, linkOrName)
		if ok and handled then return "chat" end
	end
	return nil
end

-- True if Shift is held on a left click; performs the link and returns true so the caller
-- can skip its normal click behavior (select / navigate).
function NS.HandleShiftClick(itemId, name, button)
	if not itemId then return false end
	if button ~= nil and button ~= "LeftButton" then return false end
	if type(IsShiftKeyDown) ~= "function" or not IsShiftKeyDown() then return false end
	NS.LinkItem(itemId, name)
	return true
end

-- SavedVariables writes every table reference separately, so a top-level alias of the active
-- per-house / per-realm bucket (db.hourlySnap, db.liveScan, db.goldTracker) would be stored twice.
-- Runtime code keeps the alias for backward-compatible readers; right before SavedVariables are
-- written (PLAYER_LOGOUT, also fired on /reload and exit) drop any top-level table that is the
-- same table as a bucket. Distinct legacy tables that were never migrated are kept.
function NS.StripSavedVariableAliases(db)
	db = db or NS.db or rawget(_G, "UmbralMarketDB")
	if type(db) ~= "table" then return end
	local function IsBucket(top, store)
		if type(top) ~= "table" or type(store) ~= "table" then return false end
		for _, b in pairs(store) do
			if b == top then return true end
		end
		return false
	end
	if IsBucket(db.hourlySnap, db.hourlySnapByHouse) then db.hourlySnap = nil end
	if IsBucket(db.liveScan, db.liveScanByHouse) then db.liveScan = nil end
	if IsBucket(db.goldTracker, db.goldTrackerByRealm) then db.goldTracker = nil end
end

if CreateFrame then
	local boot = CreateFrame("Frame")
	boot:RegisterEvent("ADDON_LOADED")
	boot:RegisterEvent("PLAYER_LOGIN")
	pcall(boot.RegisterEvent, boot, "PLAYER_LOGOUT")
	-- pcall: Classic clients without a given modern event never error
	for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED",
		"CRAFT_SHOW", "CRAFT_UPDATE", "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "SKILL_LINES_CHANGED",
		"NEW_RECIPE_LEARNED", "LEARNED_SPELL_IN_TAB" }) do
		pcall(boot.RegisterEvent, boot, ev)
	end
	boot:SetScript("OnEvent", function(_, event, arg1)
		if event == "TRADE_SKILL_SHOW" or event == "CRAFT_SHOW" or event == "TRADE_SKILL_LIST_UPDATE"
			or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
			-- scan now and again 0.25s later (profession data can arrive a moment after the event)
			if NS.db then
				if event == "TRADE_SKILL_SHOW" or event == "CRAFT_SHOW" then
					NS.ScheduleKnownScan(0.25)
				else
					NS.ScheduleKnownScanCoalesced(0.25)
				end
			end
			return
		elseif event == "TRADE_SKILL_UPDATE" or event == "CRAFT_UPDATE"
			or event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED" or event == "SKILL_LINES_CHANGED"
			or event == "NEW_RECIPE_LEARNED" or event == "LEARNED_SPELL_IN_TAB" then
			if event == "PLAYER_ENTERING_WORLD" and NS.InvalidateTSMRealmCache then
				NS.InvalidateTSMRealmCache()
			end
			if NS.db then
				if event == "PLAYER_ENTERING_WORLD" then
					NS.ScheduleKnownScan(1.0)
				elseif event == "TRADE_SKILL_UPDATE" or event == "CRAFT_UPDATE"
					or event == "SPELLS_CHANGED" or event == "SKILL_LINES_CHANGED" then
					NS.ScheduleKnownScanCoalesced(nil)
				else
					NS.ScheduleKnownScan(nil)
				end
			end
			return
		end
		if event == "PLAYER_LOGOUT" then
			pcall(NS.StripSavedVariableAliases)
			return
		end
		if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
			if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
			ApplyDefaults(UmbralMarketDB, DEFAULTS)
			NS.db = UmbralMarketDB
			NS.NormalizeSavedLayout()
			NS.NormalizeFavorites()
			NS.NormalizeMarketColumns()
			-- v1.0.1: Cooldowns & Crafts moved from an Overview pill to its own tab
			if UmbralMarketDB.subView == "cooldowns" then
				UmbralMarketDB.subView = "all"
				UmbralMarketDB.activeTab = "crafts"
			end
			-- v1.0.4: the per-tab Favorites filters are gone (Favorites is a top-level tab); clear any saved ones
			UmbralMarketDB.favOnly = false
			if UmbralMarketDB.craftKind == "favorites" then UmbralMarketDB.craftKind = "all" end
			-- v1.1.0: make the new Dashboard the default front page on upgrade
			if not UmbralMarketDB.v110DashboardDefaulted then
				UmbralMarketDB.v110DashboardDefaulted = true
				UmbralMarketDB.activeTab = "dashboard"
			end
		elseif event == "PLAYER_LOGIN" then
			-- Build after PLAYER_LOGIN so character GUID, name, realm, and faction are available for per-character house selection.
			if NS.Engine and NS.Engine.Build then
				NS.Engine:Build()
			end
			if NS.db then NS.ScheduleKnownScan(1.0) end
			if NS.Minimap and NS.Minimap.Init then
				NS.Minimap:Init()
			end
			if NS.NeedsRealmPicker and NS.NeedsRealmPicker() and NS.RealmPicker and NS.RealmPicker.Open then
				NS.RealmPicker:Open({ firstLaunch = true })
			end
		end
	end)

	SLASH_UMBRALMARKET1 = "/tradewind"
	SLASH_UMBRALMARKET2 = "/um"
	SLASH_UMBRALMARKET3 = "/umbral"
	SlashCmdList["UMBRALMARKET"] = function(msg)
		local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
		if cmd == "assignqueue" then
			-- Alt mats mailing: queued crafts saved before owners were recorded have no owner.
			local AM = NS.AltMail
			if AM and AM.AssignUnownedToMe then
				local ok, why = AM:AssignUnownedToMe()
				if ok then
					NS.Print("Queued crafts with no recorded owner are now assigned to this character.")
				elseif why then
					NS.Print(tostring(why))
				else
					NS.Print("No queued crafts are missing an owner.")
				end
			end
			return
		end
		if cmd == "reset" then
			NS.ResetLayout()
			NS.Print("Window size, position, and column widths reset.")
			return
		elseif cmd == "dash" or cmd == "dashboard" or cmd == "gold" then
			if NS.UI then NS.UI:ShowTab("dashboard") end
			return
		elseif cmd == "raid" then
			if NS.UI then NS.UI:ShowTab("raid") end
			return
		elseif cmd == "bubble" or cmd == "bubbles" then
			if NS.UI then NS.UI:ShowTab("bubble") end
			return
		elseif cmd == "cheap" then
			if NS.UI then
				NS.db.subView = "cheap"
				NS.UI:ShowTab("overview")
			end
			return
		elseif cmd == "dear" then
			if NS.UI then
				NS.db.subView = "dear"
				NS.UI:ShowTab("overview")
			end
			return
		elseif cmd == "low" or cmd == "selling" then
			if NS.UI then
				NS.db.subView = "selling"
				NS.UI:ShowTab("overview")
			end
			return
		elseif cmd == "cd" or cmd == "cooldowns" or cmd == "crafts" then
			if NS.UI then NS.UI:ShowTab("crafts") end
			return
		elseif cmd == "favorites" or cmd == "fav" or cmd == "favs" then
			-- v1.0.4: Favorites is its own top-level tab
			if NS.UI then NS.UI:ShowTab("favorites") end
			return
		elseif cmd == "realm" or cmd == "house" then
			if NS.RealmPicker and NS.RealmPicker.Open then
				NS.RealmPicker:Open({ firstLaunch = false })
			end
			return
		elseif cmd == "help" then
			NS.Print("Commands: /tradewind or /um (toggle), /um dash | cheap | dear | low | cd | crafts | favorites | bubble | raid | realm | reset")
			return
		end
		if NS.UI then NS.UI:Toggle() end
	end
else
	NS.db = {}
	ApplyDefaults(NS.db, DEFAULTS)
	NS.NormalizeFavorites()
	NS.NormalizeMarketColumns()
end
