-- Core namespace, Umbral Market bronze-and-gold palette, formatters, SavedVariables, and slash commands.
local ADDON_NAME, NS = ...
NS.name = ADDON_NAME
NS.version = "1.0.1"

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
	activeTab = "overview",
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

function NS.ResetLayout()
	NS.db.windowSize = { DEFAULTS.windowSize[1], DEFAULTS.windowSize[2] }
	NS.db.windowPos = nil
	NS.db.colWidths = {}
	for k, v in pairs(DEFAULTS.colWidths) do NS.db.colWidths[k] = v end
	NS.ResetMarketColumns()
	if NS.OverviewTab and NS.OverviewTab.RefreshColumnsMenu then NS.OverviewTab:RefreshColumnsMenu() end
	if NS.UI and NS.UI.ApplyResetLayout then
		NS.UI:ApplyResetLayout()
	end
end

function NS.Print(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cfff3c95f[UmbralMarket]|r " .. tostring(msg))
	end
end

-- ---------------------------------------------------------------------------
-- v1.0.3: Known recipes per character (Cooldowns & Crafts "Known / Not Known" toggle).
-- UmbralMarketDB.knownCrafts[charKey] = {
--   scannedProfs = { [prof] = true }, profs = { [prof] = { ids = {}, names = {} } },
--   spells = { [recipeSpellId] = true|false }, noProf = { [prof] = true } }
--
-- WoW Forever (Interface 16001) uses the modern profession window (C_TradeSkillUI), the same API
-- AlchemyStocks / CraftProfit use there, and the Classic GetNumTradeSkills() API may be missing or empty.
-- Sources, in order:
--   1. IsPlayerSpell / IsSpellKnown on each recipe's spell id (works at login, no window needed).
--   2. C_TradeSkillUI recipe list (learned flag) when a profession window is open.
--   3. Classic GetNumTradeSkills / GetNumCrafts windows (fallback).
--   4. GetProfessions(): a profession the character does not have means its recipes are Not Known.
-- A profession's saved window list is only replaced when the scan actually found recipes.
-- ---------------------------------------------------------------------------
local function CharKey()
	local n = (UnitName and UnitName("player")) or "Player"
	local realm = (GetRealmName and GetRealmName()) or ""
	return tostring(n) .. "-" .. tostring(realm)
end
NS.KnownCharKey = CharKey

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
	local raw = UmbralMarketData
	if type(raw) == "table" and type(raw.recipes) == "table" then return raw.recipes end
	return nil
end

local function StoreProf(prof, ids, names, spells, found)
	local st = KnownStore(true)
	if not st or not prof or prof == "" then return false end
	if not found or found <= 0 then return false end -- never wipe a saved list with an empty scan
	st.profs[prof] = { ids = ids, names = names }
	st.scannedProfs[prof] = true
	st.noProf[prof] = nil
	if spells then
		for id, v in pairs(spells) do st.spells[id] = v end
	end
	return true
end

-- 1) Spellbook checks: IsPlayerSpell / IsSpellKnown on the recipe spell id.
local function SpellKnown(spell)
	if not spell then return nil end
	local answered = false
	for _, fn in ipairs({ IsPlayerSpell, IsSpellKnown }) do
		if type(fn) == "function" then
			local ok, v = pcall(fn, spell)
			if ok and v ~= nil then
				answered = true
				if v then return true end
			end
		end
	end
	if C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function" then
		local ok, v = pcall(C_SpellBook.IsSpellKnown, spell)
		if ok and v ~= nil then
			answered = true
			if v then return true end
		end
	end
	if not answered then return nil end
	return false
end

-- Professions the character has, from GetProfessions / GetProfessionInfo. nil if unknown.
function NS.GetPlayerProfessions()
	if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then return nil end
	local ok, a, b, c, d, e, f = pcall(GetProfessions)
	if not ok then return nil end
	local set, any = {}, false
	for _, idx in ipairs({ a or false, b or false, c or false, d or false, e or false, f or false }) do
		if idx then
			local ok2, name = pcall(GetProfessionInfo, idx)
			if ok2 and type(name) == "string" and name ~= "" then set[name] = true; any = true end
		end
	end
	if not any then return nil end
	return set
end

function NS.ScanKnownSpells()
	local list = RecipeList()
	if not list then return false end
	local st = KnownStore(true)
	if not st then return false end
	local changed = false
	local profs = NS.GetPlayerProfessions()
	local spellApi = (type(IsPlayerSpell) == "function") or (type(IsSpellKnown) == "function")
		or (C_SpellBook and type(C_SpellBook.IsSpellKnown) == "function") or false
	for _, rec in ipairs(list) do
		local prof = (rec.prof and rec.prof ~= "") and rec.prof or "Other"
		if profs and not profs[prof] then
			if not st.noProf[prof] then st.noProf[prof] = true; changed = true end
		elseif profs and profs[prof] and st.noProf[prof] then
			st.noProf[prof] = nil; changed = true
		end
		if spellApi and rec.id then
			local k = SpellKnown(rec.id)
			if k ~= nil and st.spells[rec.id] ~= k then
				st.spells[rec.id] = k
				changed = true
			end
			if k ~= nil and profs and profs[prof] and not st.scannedProfs[prof] then
				st.scannedProfs[prof] = true
				changed = true
			end
		end
	end
	return changed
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
	local prof
	if type(T.GetBaseProfessionInfo) == "function" then
		local okP, info = pcall(T.GetBaseProfessionInfo)
		if okP and type(info) == "table" then
			prof = info.parentProfessionName or info.professionName
		end
	end
	if (type(prof) ~= "string" or prof == "") and type(T.GetChildProfessionInfo) == "function" then
		local okP, info = pcall(T.GetChildProfessionInfo)
		if okP and type(info) == "table" then prof = info.parentProfessionName or info.professionName end
	end
	local bySpell = {}
	for _, rec in ipairs(RecipeList() or {}) do bySpell[rec.id] = (rec.prof and rec.prof ~= "") and rec.prof or "Other" end
	local ids_, names, spells = {}, {}, {}
	local found, hits = 0, 0
	local profVotes = {}
	for _, id in ipairs(ids) do
		local ok2, info = pcall(T.GetRecipeInfo, id)
		if ok2 and type(info) == "table" then
			if bySpell[id] then hits = hits + 1; profVotes[bySpell[id]] = (profVotes[bySpell[id]] or 0) + 1 end
			if info.learned ~= false then
				found = found + 1
				spells[id] = true
				AddName(names, info.name)
				if type(T.GetRecipeItemLink) == "function" then
					local okL, link = pcall(T.GetRecipeItemLink, id)
					local iid = okL and ItemIDFromLink(link) or nil
					if iid then ids_[iid] = true end
				end
			else
				spells[id] = false
			end
		end
	end
	if type(prof) ~= "string" or prof == "" then
		local best, bn = nil, 0
		for p, n in pairs(profVotes) do if n > bn then best, bn = p, n end end
		prof = best
	end
	if type(prof) ~= "string" or prof == "" then return false end
	return StoreProf(prof, ids_, names, spells, math.max(found, hits))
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

-- Runs every available scan. Returns true if anything changed.
function NS.ScanAllKnown()
	if not NS.db then return false end
	local a = NS.ScanKnownSpells()
	local b = NS.ScanTradeSkillUI()
	local c = NS.ScanTradeSkills()
	local d = NS.ScanCrafts()
	return (a or b or c or d) and true or false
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

function NS.HasAnyScannedProf()
	local st = KnownStore(false)
	if not st then return false end
	for _, v in pairs(st.scannedProfs) do if v then return true end end
	for _, v in pairs(st.noProf) do if v then return true end end
	for _, v in pairs(st.spells) do if v ~= nil then return true end end
	return false
end

-- true = known, false = not known, nil = unknown (profession not scanned on this character yet).
-- row: a Cooldowns & Crafts row (id = product itemID, recipeId = recipe spell id, name, prodName, prof).
function NS.IsCraftKnown(row)
	if not row then return nil end
	local prof = (row.prof and row.prof ~= "") and row.prof or "Other"
	local st = KnownStore(false)
	if st and row.recipeId and st.spells[row.recipeId] == true then return true end
	local e = ProfEntry(prof)
	if e then
		local ids, names = e.ids or {}, e.names or {}
		if row.id and ids[row.id] then return true end
		if row.recipeId and ids[row.recipeId] then return true end
		if row.name and names[row.name:lower()] then return true end
		if row.prodName and names[row.prodName:lower()] then return true end
		if row.name and names["~" .. (NormName(row.name) or "")] then return true end
		if row.prodName and names["~" .. (NormName(row.prodName) or "")] then return true end
	end
	if st and row.recipeId and st.spells[row.recipeId] == false then return false end
	if st and st.noProf[prof] then return false end
	if e then return false end
	return nil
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

-- ---------------------------------------------------------------------------
-- v1.0.3: Shift-click an item anywhere in UmbralMarket to put it into chat, the Blizzard
-- Auction House search box, or a focused search box from TSM / Auctionator / bag search.
-- Every WoW global is checked before use, so nothing errors if it is missing.
-- ---------------------------------------------------------------------------
local function DataItemName(itemId)
	local raw = UmbralMarketData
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

if CreateFrame then
	local boot = CreateFrame("Frame")
	boot:RegisterEvent("ADDON_LOADED")
	boot:RegisterEvent("PLAYER_LOGIN")
	for _, ev in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "CRAFT_SHOW", "CRAFT_UPDATE",
		"PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "SKILL_LINES_CHANGED", "NEW_RECIPE_LEARNED", "LEARNED_SPELL_IN_TAB" }) do
		pcall(boot.RegisterEvent, boot, ev)
	end
	boot:SetScript("OnEvent", function(_, event, arg1)
		if event == "TRADE_SKILL_SHOW" or event == "CRAFT_SHOW" then
			if NS.db then NS.ScheduleKnownScan(0.25) end
			return
		elseif event == "TRADE_SKILL_UPDATE" or event == "TRADE_SKILL_LIST_UPDATE" or event == "CRAFT_UPDATE"
			or event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED" or event == "SKILL_LINES_CHANGED"
			or event == "NEW_RECIPE_LEARNED" or event == "LEARNED_SPELL_IN_TAB" then
			if NS.db then NS.ScheduleKnownScan(event == "PLAYER_ENTERING_WORLD" and 1.0 or nil) end
			return
		end
		if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
			if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
			ApplyDefaults(UmbralMarketDB, DEFAULTS)
			NS.db = UmbralMarketDB
			NS.NormalizeFavorites()
			NS.NormalizeMarketColumns()
			-- v1.0.1: Cooldowns & Crafts moved from an Overview pill to its own tab
			if UmbralMarketDB.subView == "cooldowns" then
				UmbralMarketDB.subView = "all"
				UmbralMarketDB.activeTab = "crafts"
			end
			if NS.Engine and NS.Engine.Build then
				NS.Engine:Build()
			end
		elseif event == "PLAYER_LOGIN" then
			if NS.db then NS.ScheduleKnownScan(1.0) end
			if NS.Minimap and NS.Minimap.Init then
				NS.Minimap:Init()
			end
		end
	end)

	SLASH_UMBRALMARKET1 = "/umbral"
	SLASH_UMBRALMARKET2 = "/um"
	SlashCmdList["UMBRALMARKET"] = function(msg)
		local cmd = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
		if cmd == "reset" then
			NS.ResetLayout()
			NS.Print("Window size, position, and column widths reset.")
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
			if NS.UI then
				NS.db.favOnly = not NS.db.favOnly
				NS.UI:ShowTab("overview")
			end
			return
		elseif cmd == "help" then
			NS.Print("Commands: /um (toggle), /um cheap | dear | low | cd | crafts | favorites | bubble | raid | reset")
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
