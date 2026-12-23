-- Core namespace, Umbral Market bronze-and-gold palette, formatters, SavedVariables, and slash commands.
local ADDON_NAME, NS = ...
NS.name = ADDON_NAME
NS.version = "1.0.0"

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

	cheap     = { 0.310, 0.820, 0.545, 1.00 }, -- #4fd18b green below week mark
	cheapBg   = { 0.310, 0.820, 0.545, 0.14 },
	fallBlue  = { 0.373, 0.725, 0.933, 1.00 }, -- #5fb9ee
	dear      = { 0.941, 0.478, 0.384, 1.00 }, -- #f07a62 coral/red above week mark
	dearBg    = { 0.941, 0.478, 0.384, 0.14 },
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
		return string.format("|cff4fd18b%s-%.1f%%|r", arrow, abs(p))
	else
		local arrow = withArrow and "^ " or ""
		return string.format("|cfff07a62%s+%.1f%%|r", arrow, p)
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

function NS.ResetLayout()
	NS.db.windowSize = { DEFAULTS.windowSize[1], DEFAULTS.windowSize[2] }
	NS.db.windowPos = nil
	NS.db.colWidths = {}
	for k, v in pairs(DEFAULTS.colWidths) do NS.db.colWidths[k] = v end
	if NS.UI and NS.UI.ApplyResetLayout then
		NS.UI:ApplyResetLayout()
	end
end

function NS.Print(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cfff3c95f[UmbralMarket]|r " .. tostring(msg))
	end
end

if CreateFrame then
	local boot = CreateFrame("Frame")
	boot:RegisterEvent("ADDON_LOADED")
	boot:RegisterEvent("PLAYER_LOGIN")
	boot:SetScript("OnEvent", function(_, event, arg1)
		if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
			if type(UmbralMarketDB) ~= "table" then UmbralMarketDB = {} end
			ApplyDefaults(UmbralMarketDB, DEFAULTS)
			NS.db = UmbralMarketDB
			if NS.Engine and NS.Engine.Build then
				NS.Engine:Build()
			end
		elseif event == "PLAYER_LOGIN" then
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
		elseif cmd == "cd" or cmd == "cooldowns" then
			if NS.UI then
				NS.db.subView = "cooldowns"
				NS.UI:ShowTab("overview")
			end
			return
		elseif cmd == "help" then
			NS.Print("Commands: /um (toggle), /um cheap | dear | low | cd | bubble | raid | reset")
			return
		end
		if NS.UI then NS.UI:Toggle() end
	end
else
	NS.db = {}
	ApplyDefaults(NS.db, DEFAULTS)
end
