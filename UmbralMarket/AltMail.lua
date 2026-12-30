-- AltMail: alt mats mailing prompts for the Craft Queue, plus the "Include alts" switch.
--
-- Queue ownership: every queued craft remembers which character queued it (full RP name, e.g.
-- "First Last"), stored beside the account-wide queue in UmbralMarketDB.craftQueueOwners.
-- When you open the bank on a different character that holds reagents the queue still needs,
-- a prompt lists item, quantity and recipient. One click moves those mats from the bank into
-- the bags. At the mailbox a second prompt fills the outgoing mail (attachments + recipient);
-- the player always clicks Send. Nothing is ever sent automatically.
local _, NS = ...
local AM = {}
NS.AltMail = AM

local floor, max, min = math.floor, math.max, math.min
local GOLD  = "|cfff3c95f"
local MUTED = "|cff8f8472"
local WHITE = "|cffeae2d3"
local EMERALD = "|cff4fd18b"
local CORAL = "|cfff06458"

AM.MAX_ATTACHMENTS = 12      -- ATTACHMENTS_MAX_SEND on retail-family clients
AM.TRANSIT_TTL = 3 * 86400   -- forget unconfirmed in-transit records after 3 days
AM.ROWS = 8

-- ---------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------
local function Setting(key)
	if NS.GetSetting then return NS.GetSetting(key) end
	return true
end

function AM:IncludeAlts()
	return Setting("includeAlts") ~= false
end

function AM:MailPromptEnabled()
	return self:IncludeAlts() and Setting("promptAltMail") ~= false
end

local function RootDB()
	local db = rawget(_G, "UmbralMarketDB") or NS.db
	if type(db) ~= "table" then db = {}; NS.db = db end
	return db
end

local function Queue()
	local q = RootDB().craftQueue
	if type(q) ~= "table" then return {} end
	return q
end

local function Now()
	return (type(time) == "function" and time()) or 0
end

local function InCombat()
	if type(InCombatLockdown) == "function" then
		local ok, v = pcall(InCombatLockdown)
		if ok and v then return true end
	end
	return false
end

local function Lower(s) return type(s) == "string" and s:lower() or nil end

local function StripRealm(n)
	if type(n) ~= "string" then return nil end
	n = n:match("^([^%-]+)") or n
	n = n:gsub("^%s+", ""):gsub("%s+$", "")
	if n == "" then return nil end
	return n
end

local function MyShortName()
	if type(UnitName) == "function" then
		local ok, n = pcall(UnitName, "player")
		if ok and type(n) == "string" and n ~= "" then return StripRealm(n) end
	end
	return nil
end

local function MyFaction()
	if type(UnitFactionGroup) == "function" then
		local ok, f = pcall(UnitFactionGroup, "player")
		if ok and type(f) == "string" and f ~= "" then return f end
	end
	return nil
end

-- TSM characters on this realm: { { name=, faction= }, ... }. TSM keys carry the full RP name.
local function TSMCharacters()
	local tsm = rawget(_G, "TradeSkillMasterDB")
	local out = {}
	if type(tsm) ~= "table" then return out end
	local realm
	if NS.ResolveCharacterTSMRealm then
		local ok, r = pcall(NS.ResolveCharacterTSMRealm, tsm)
		if ok then realm = r end
	end
	local seen = {}
	for k in pairs(tsm) do
		if type(k) == "string" then
			local who, fac, rl = k:match("^s@(.-) %- (.-) %- (.-)@internalData@")
			if who and (not realm or realm == "" or rl:lower() == tostring(realm):lower()) then
				local key = who:lower() .. "\0" .. tostring(fac):lower()
				if not seen[key] then
					seen[key] = true
					out[#out + 1] = { name = who, faction = fac }
				end
			end
		end
	end
	return out
end

-- Full name of the logged-in character. Uses the addon's own resolver (NS.GetCharacterNames:
-- surname from UnitName/UnitNameUnmodified, else GetUnitName / UnitFullName). When the client
-- only gives the first name, a single TSM character "<first> ..." on this realm & faction is
-- used; otherwise nil (never a bare first name, which is not a safe mail recipient).
function AM:CurrentFullName()
	local short, full
	if NS.GetCharacterNames then
		local ok, s, f = pcall(NS.GetCharacterNames)
		if ok then short, full = s, f end
	end
	short = short or MyShortName()
	if type(full) == "string" and full ~= "" then return StripRealm(full), short end
	if type(short) ~= "string" or short == "" then return nil, short end
	if short:find(" ") then return short, short end
	local fac = Lower(MyFaction())
	local prefix, hits, exact = short:lower() .. " ", {}, false
	for _, c in ipairs(TSMCharacters()) do
		if not fac or Lower(c.faction) == fac then
			local w = c.name:lower()
			if w == short:lower() then exact = true end
			if w:sub(1, #prefix) == prefix then hits[w] = c.name end
		end
	end
	local only, n = nil, 0
	for _, name in pairs(hits) do only = name; n = n + 1 end
	if n == 1 and not exact then return only, short end
	if exact and n == 0 then return short, short end
	return nil, short
end

-- Same character? Full names compare exactly; a bare first name only matches the same first name.
local function SameChar(a, b, bShort)
	if type(a) ~= "string" or a == "" then return false end
	local al = a:lower()
	if type(b) == "string" and al == b:lower() then return true end
	if (type(b) ~= "string" or not b:find(" ")) and type(bShort) == "string" then
		if al == bShort:lower() then return true end
		if not a:find(" ") and al .. " " == bShort:lower() .. " " then return true end
	end
	return false
end

-- Recipient must be on this realm & faction (TSM lists characters per realm/faction).
-- Returns ok, reason.
function AM:RecipientAllowed(name)
	if type(name) ~= "string" or name == "" then return false, "no recipient" end
	local full, short = self:CurrentFullName()
	if SameChar(name, full, short) then return false, "yourself" end
	local fac = Lower(MyFaction())
	local chars = TSMCharacters()
	if #chars == 0 or not fac then return true end
	local found, sameFac = false, false
	for _, c in ipairs(chars) do
		if c.name:lower() == name:lower() then
			found = true
			if Lower(c.faction) == fac then sameFac = true end
		end
	end
	if found and not sameFac then return false, "other faction" end
	return true
end

-- ---------------------------------------------------------------------------
-- Queue ownership
-- ---------------------------------------------------------------------------
-- UmbralMarketDB.craftQueueOwners = { [queueKey] = { [fullName] = qty, [""] = unownedQty } }
-- Kept beside the queue so queue entries themselves keep their old shape.
local function OwnersDB()
	local db = RootDB()
	if type(db.craftQueueOwners) ~= "table" then db.craftQueueOwners = {} end
	return db.craftQueueOwners
end

local function EntryKey(entry)
	local CQ = NS.CraftQueue
	if CQ and CQ.QueueKey then
		local ok, k = pcall(CQ.QueueKey, CQ, entry)
		if ok and k then return k end
	end
	return entry and entry.id and ("i:" .. tostring(entry.id)) or nil
end

local function SumOwners(t)
	local n = 0
	for _, v in pairs(t) do n = n + (tonumber(v) or 0) end
	return n
end

-- Drop owner records for queue entries that no longer exist, and keep each record's total
-- equal to the entry count (untracked quantity counts as unowned).
function AM:SyncOwners()
	local owners = OwnersDB()
	local live = {}
	for _, entry in ipairs(Queue()) do
		local k = EntryKey(entry)
		if k then
			live[k] = true
			local count = max(0, floor(tonumber(entry.count) or 0))
			local t = owners[k]
			if type(t) ~= "table" then
				t = {}
				owners[k] = t
			end
			for who, v in pairs(t) do
				if type(v) ~= "number" or v <= 0 then t[who] = nil end
			end
			local total = SumOwners(t)
			if total < count then
				t[""] = (t[""] or 0) + (count - total)
			elseif total > count then
				-- Trim: this character's share first, then unowned, then other characters.
				local excess = total - count
				local full = self:CurrentFullName()
				local order = {}
				if full and t[full] then order[#order + 1] = full end
				if t[""] then order[#order + 1] = "" end
				for who in pairs(t) do
					if who ~= full and who ~= "" then order[#order + 1] = who end
				end
				for _, who in ipairs(order) do
					if excess <= 0 then break end
					local take = min(excess, t[who] or 0)
					t[who] = (t[who] or 0) - take
					if t[who] <= 0 then t[who] = nil end
					excess = excess - take
				end
			end
		end
	end
	for k in pairs(owners) do
		if not live[k] then owners[k] = nil end
	end
	return owners
end

local function SnapshotCounts()
	local snap = {}
	for _, entry in ipairs(Queue()) do
		local k = EntryKey(entry)
		if k then snap[k] = (snap[k] or 0) + max(0, floor(tonumber(entry.count) or 0)) end
	end
	return snap
end

function AM:BeforeAdd(r)
	self:SyncOwners()
	return { counts = SnapshotCounts() }
end

function AM:AfterAdd(before, entry, qty)
	if type(entry) ~= "table" then return end
	local k = EntryKey(entry)
	if not k then return end
	local owners = OwnersDB()
	local t = owners[k]
	if type(t) ~= "table" then t = {}; owners[k] = t end
	local who = self:CurrentFullName() or ""
	t[who] = (t[who] or 0) + qty
	self:SyncOwners()
	self:OnQueueChanged()
end

function AM:BeforeSetQty(ref)
	self:SyncOwners()
	return { counts = SnapshotCounts() }
end

-- Quantity edits: an increase belongs to the character making it; a decrease (minus button,
-- typed quantity, or a finished craft) comes off this character's share first, then unowned.
function AM:AfterSetQty(before)
	local owners = OwnersDB()
	local full = self:CurrentFullName()
	local after = SnapshotCounts()
	for k, newCount in pairs(after) do
		local old = before.counts[k] or 0
		local t = owners[k]
		if type(t) ~= "table" then t = {}; owners[k] = t end
		if newCount > old then
			local who = full or ""
			t[who] = (t[who] or 0) + (newCount - old)
		elseif newCount < old then
			local dec = old - newCount
			local order = {}
			if full and t[full] then order[#order + 1] = full end
			if t[""] then order[#order + 1] = "" end
			for who in pairs(t) do if who ~= full and who ~= "" then order[#order + 1] = who end end
			for _, who in ipairs(order) do
				if dec <= 0 then break end
				local take = min(dec, t[who] or 0)
				t[who] = t[who] - take
				if t[who] <= 0 then t[who] = nil end
				dec = dec - take
			end
		end
	end
	self:SyncOwners()
	self:OnQueueChanged()
end

function AM:NoteClear()
	local db = RootDB()
	if type(db.craftQueueOwners) == "table" then
		for k in pairs(db.craftQueueOwners) do db.craftQueueOwners[k] = nil end
	end
	self:OnQueueChanged()
end

-- Explicit claim: the logged-in character takes ownership of every unowned queued craft.
function AM:AssignUnownedToMe()
	local full = self:CurrentFullName()
	if not full then return false, "Could not read this character's full name." end
	local owners = self:SyncOwners()
	local moved = 0
	for _, t in pairs(owners) do
		if (t[""] or 0) > 0 then
			t[full] = (t[full] or 0) + t[""]
			t[""] = nil
			moved = moved + 1
		end
	end
	self:OnQueueChanged()
	return moved > 0
end

function AM:HasUnowned()
	for _, t in pairs(self:SyncOwners()) do
		if (t[""] or 0) > 0 then return true end
	end
	return false
end

-- Queue signature: detects a changed queue so a dismissed prompt may show again.
function AM:QueueSignature()
	local parts = {}
	for _, entry in ipairs(Queue()) do
		parts[#parts + 1] = tostring(EntryKey(entry)) .. "=" .. tostring(entry.count)
	end
	for k, t in pairs(self:SyncOwners()) do
		for who, v in pairs(t) do parts[#parts + 1] = tostring(k) .. ":" .. tostring(who) .. "=" .. tostring(v) end
	end
	table.sort(parts)
	return table.concat(parts, ";")
end

function AM:OnQueueChanged()
	local sig = self:QueueSignature()
	if self.dismissedSig and self.dismissedSig ~= sig then self.dismissedSig = nil end
	if self.mailDismissedSig and self.mailDismissedSig ~= sig then self.mailDismissedSig = nil end
end

-- ---------------------------------------------------------------------------
-- Inventory reads
-- ---------------------------------------------------------------------------
local function SlotInfo(bag, slot)
	local CC = rawget(_G, "C_Container")
	if type(CC) == "table" and type(CC.GetContainerItemInfo) == "function" then
		local ok, info = pcall(CC.GetContainerItemInfo, bag, slot)
		if ok and type(info) == "table" and tonumber(info.itemID) then
			return {
				id = tonumber(info.itemID), count = tonumber(info.stackCount) or 1,
				bound = info.isBound and true or false, locked = info.isLocked and true or false,
			}
		end
		if ok then return nil end
	end
	if type(GetContainerItemInfo) == "function" then
		local ok, _, count, locked, _, _, _, link, _, _, itemID = pcall(GetContainerItemInfo, bag, slot)
		if ok and (itemID or link) then
			itemID = tonumber(itemID) or (type(link) == "string" and tonumber(link:match("item:(%d+)")))
			if itemID then return { id = itemID, count = tonumber(count) or 1, bound = false, locked = locked and true or false, legacy = true } end
		end
	end
	return nil
end

local function NumSlots(bag)
	local CC = rawget(_G, "C_Container")
	local fn = (type(CC) == "table" and CC.GetContainerNumSlots) or rawget(_G, "GetContainerNumSlots")
	if type(fn) ~= "function" then return 0 end
	local ok, n = pcall(fn, bag)
	return (ok and tonumber(n)) or 0
end

function AM:PlayerBags()
	local bags = { 0, 1, 2, 3, 4 }
	local E = rawget(_G, "Enum")
	local rb = type(E) == "table" and type(E.BagIndex) == "table" and E.BagIndex.ReagentBag
	bags[#bags + 1] = tonumber(rb) or 5
	return bags
end

-- Character bank containers: retail-style bank tabs (WoW Forever is a retail fork), plus the
-- classic bank (-1) and classic bank bags when the client uses those. Never the account bank.
function AM:BankBags()
	local out, seen = {}, {}
	local function add(id)
		id = tonumber(id)
		if id and not seen[id] then seen[id] = true; out[#out + 1] = id end
	end
	local E = rawget(_G, "Enum")
	local BI = type(E) == "table" and type(E.BagIndex) == "table" and E.BagIndex or nil
	if BI then
		-- WoW Forever 1.60.1 character bank tabs are bag indexes 6-14.
	for i = 1, 12 do add(BI["CharacterBankTab_" .. i]) end
	for i = 6, 14 do add(i) end
		add(BI.Bank)
		for i = 1, 7 do add(BI["BankBag_" .. i]) end
	end
	add(-1)
	for b = 5, 11 do
		-- classic bank bags only: on retail 5 is the reagent bag, already a player bag
		if not (BI and tonumber(BI.ReagentBag) == b) then add(b) end
	end
	return out
end

-- Slots holding itemID in the given containers: { { bag, slot, count, bound, locked } }
local function ScanContainers(bags, itemID)
	local out = {}
	for _, bag in ipairs(bags) do
		for slot = 1, NumSlots(bag) do
			local info = SlotInfo(bag, slot)
			if info and info.id == itemID then
				info.bag, info.slot = bag, slot
				out[#out + 1] = info
			end
		end
	end
	return out
end

local function CountIn(bags, itemID, skipBound)
	local n, bound = 0, 0
	for _, s in ipairs(ScanContainers(bags, itemID)) do
		if skipBound and s.bound then bound = bound + s.count else n = n + s.count end
	end
	return n, bound
end

-- Live bank contents readable? (bank slots report 0 until the bank is opened)
function AM:BankReadable()
	for _, bag in ipairs(self:BankBags()) do
		if NumSlots(bag) > 0 then return true end
	end
	return false
end

local function FreeBagSlots()
	local CC = rawget(_G, "C_Container")
	local fn = (type(CC) == "table" and CC.GetContainerNumFreeSlots) or rawget(_G, "GetContainerNumFreeSlots")
	if type(fn) ~= "function" then return nil end
	local free = 0
	for _, bag in ipairs(AM:PlayerBags()) do
		if bag ~= 0 or true then
			local ok, n = pcall(fn, bag)
			if ok and type(n) == "number" then free = free + n end
		end
	end
	return free
end

-- Per-character saved inventory from the tooltip module (same TSM rules as the queue).
local function Locations(itemID)
	local TT = NS.ItemTooltip
	if TT and TT.GetOnHandLocations then
		local ok, v = pcall(TT.GetOnHandLocations, TT, itemID)
		if ok and type(v) == "table" then return v.chars or {} end
	end
	return {}
end

-- Holdings of a named character (TSM saved counts; live counts when it is the current one).
local function CharHoldings(itemID, name)
	local total, found = 0, false
	for _, c in ipairs(Locations(itemID)) do
		if type(c.name) == "string" and type(name) == "string" and c.name:lower() == name:lower() then
			total = total + (c.bags or 0) + (c.bank or 0) + (c.mail or 0) + (c.ah or 0)
			found = true
		end
	end
	return total, found
end

-- Bank stock of this alt, remembered while the bank is open (live bank slots read 0 once it closes).
function AM:RememberBank()
	if not self:BankReadable() then return end
	local cache = {}
	for _, bag in ipairs(self:BankBags()) do
		for slot = 1, NumSlots(bag) do
			local info = SlotInfo(bag, slot)
			if info and info.id and not info.bound then cache[info.id] = (cache[info.id] or 0) + info.count end
		end
	end
	self.bankCache = cache
end

-- Known bank stock of itemID for this alt: live bank, else this session's remembered bank,
-- else the TSM saved bank count. nil when none of those is available.
function AM:KnownBankStock(itemID, bankOpen, liveBank)
	if bankOpen then return liveBank or 0 end
	if self.bankCache then return self.bankCache[itemID] or 0 end
	-- Saved count, only if TSM actually saved this character's bank (the tooltip module lists
	-- the current character with bank 0 even when nothing was saved).
	local tsm = rawget(_G, "TradeSkillMasterDB")
	if type(tsm) ~= "table" then return nil end
	local full, short = self:CurrentFullName()
	local saved = false
	for k in pairs(tsm) do
		if type(k) == "string" and k:find("@internalData@bankQuantity", 1, true) then
			local who = k:match("^s@(.-) %- .- %- .-@internalData@")
			if who and SameChar(who, full, short) then saved = true; break end
		end
	end
	if not saved then return nil end
	for _, c in ipairs(Locations(itemID)) do
		if type(c.name) == "string" and (c.isMe or SameChar(c.name, full, short)) then
			return tonumber(c.bank) or 0
		end
	end
	return 0
end

-- ---------------------------------------------------------------------------
-- In transit: mats this account mailed for the queue that the recipient's saved data
-- does not show yet. db.altMailTransit = { { from=, to=, itemID=, qty=, base=, at= }, ... }
-- base = recipient's holdings of the item when the mail was sent.
-- ---------------------------------------------------------------------------
local function TransitDB()
	local db = RootDB()
	if type(db.altMailTransit) ~= "table" then db.altMailTransit = {} end
	return db.altMailTransit
end

function AM:TransitCredit(recipient, itemID)
	local list = TransitDB()
	local credit = 0
	local now = Now()
	for i = #list, 1, -1 do
		local r = list[i]
		if type(r) ~= "table" or (r.at and now > 0 and now - r.at > self.TRANSIT_TTL) then
			table.remove(list, i)
		elseif type(recipient) == "string" and tostring(r.to):lower() == recipient:lower() and tonumber(r.itemID) == itemID then
			local cur = CharHoldings(itemID, recipient)
			local arrived = max(0, cur - (tonumber(r.base) or 0))
			local left = max(0, (tonumber(r.qty) or 0) - arrived)
			if left <= 0 then table.remove(list, i) else credit = credit + left end
		end
	end
	return credit
end

function AM:RecordSent(from, to, items)
	local list = TransitDB()
	for itemID, qty in pairs(items or {}) do
		if qty > 0 then
			local base = CharHoldings(itemID, to)
			-- add to an existing open record for the same sender/recipient/item
			local merged = false
			for _, r in ipairs(list) do
				if r.to == to and r.from == from and r.itemID == itemID then
					local cur = CharHoldings(itemID, to)
					if cur <= (r.base or 0) then r.qty = (r.qty or 0) + qty; r.at = Now(); merged = true end
				end
			end
			if not merged then
				list[#list + 1] = { from = from, to = to, itemID = itemID, qty = qty, base = base, at = Now() }
			end
		end
	end
end

-- ---------------------------------------------------------------------------
-- What should this alt mail, and to whom?
-- ---------------------------------------------------------------------------
-- Reagent needs per queue owner: { [owner] = { [itemID] = needed } }, owner "" = unowned.
function AM:NeedsByOwner()
	local CQ = NS.CraftQueue
	local owners = self:SyncOwners()
	local out = {}
	if not CQ or not CQ.ResolveRecipe then return out end
	for _, entry in ipairs(Queue()) do
		local k = EntryKey(entry)
		local t = k and owners[k]
		local ok, r = pcall(CQ.ResolveRecipe, CQ, entry)
		if type(t) == "table" and ok and type(r) == "table" and type(r.mats) == "table" then
			for who, qn in pairs(t) do
				local dst = out[who]
				if not dst then dst = {}; out[who] = dst end
				for _, m in ipairs(r.mats) do
					local mid = tonumber(m.id or m.itemID or m[1])
					local mq = tonumber(m.qty or m[2]) or 1
					if mid and mq > 0 then dst[mid] = (dst[mid] or 0) + mq * qn end
				end
			end
		end
	end
	return out
end

-- Plan for the current character as an alt.
-- Returns { groups = { { to=, lines={ {itemID, name, icon, qty, inBank, inBags} } } }, unowned = {...}, notes = {...} }
function AM:BuildPlan()
	local plan = { groups = {}, unowned = {}, notes = {} }
	if not self:MailPromptEnabled() then return plan end
	local full, short = self:CurrentFullName()
	local byOwner = self:NeedsByOwner()
	local myBags = self:PlayerBags()
	local bankBags = self:BankBags()
	local bankOpen = self.bankOpen and self:BankReadable()
	if bankOpen then self:RememberBank() end
	local needs = {}
	for who, mats in pairs(byOwner) do
		if who == "" then
			for mid, need in pairs(mats) do needs[#needs + 1] = { owner = "", mid = mid, need = need } end
		elseif not SameChar(who, full, short) then
			local ok, why = self:RecipientAllowed(who)
			if ok then
				for mid, need in pairs(mats) do needs[#needs + 1] = { owner = who, mid = mid, need = need } end
			elseif why == "other faction" then
				plan.notes.faction = true
			end
		end
	end
	table.sort(needs, function(a, b)
		if a.owner ~= b.owner then return a.owner < b.owner end
		return a.mid < b.mid
	end)
	-- Remaining need per owner, and what this alt can offer (shared across owners).
	local offer = {}
	local groups, gorder = {}, {}
	-- Keep back what this alt's own queued crafts still need before offering mats to others.
	local ownNeeds = nil
	for who, mats in pairs(byOwner) do
		if who ~= "" and SameChar(who, full, short) then ownNeeds = mats end
	end
	for _, n in ipairs(needs) do
		local mid = n.mid
		local ownerHas
		if n.owner ~= "" then
			ownerHas = CharHoldings(mid, n.owner)
		end
		local missing = n.need
		if ownerHas then missing = missing - ownerHas end
		if n.owner ~= "" then missing = missing - self:TransitCredit(n.owner, mid) end
		missing = max(0, missing)
		if missing > 0 then
			local o = offer[mid]
			if not o then
				local bags = CountIn(myBags, mid, true)
				local bank, bankBound = 0, 0
				if bankOpen then bank, bankBound = CountIn(bankBags, mid, true) end
				-- The alt's own queued need is covered from its bank first; only the part the bank
				-- cannot cover is held back from the bags. Otherwise mats moved from the bank for
				-- another character would be held back again at the mailbox.
				local reserve = ownNeeds and tonumber(ownNeeds[mid]) or 0
				if reserve > 0 then
					local bankStock = self:KnownBankStock(mid, bankOpen, bank)
					-- Bank stock unknown (bank never opened this session, no saved count): assume the
					-- bank can cover the alt's own need, so bags headed for the mailbox are offered.
					if bankStock == nil then bankStock = reserve end
					local bankCover = min(reserve, bankStock)
					if bankOpen then bank = max(0, bank - bankCover) end
					bags = max(0, bags - (reserve - bankCover))
				end
				o = { bags = bags, bank = bank, bound = bankBound }
				offer[mid] = o
			end
			local take = min(missing, o.bags + o.bank)
			if take > 0 then
				local fromBags = min(take, o.bags)
				local fromBank = take - fromBags
				o.bags = o.bags - fromBags
				o.bank = o.bank - fromBank
				local g = groups[n.owner]
				if not g then g = { to = n.owner, lines = {} }; groups[n.owner] = g; gorder[#gorder + 1] = g end
				local name, icon = self:ItemNameAndIcon(mid)
				g.lines[#g.lines + 1] = { itemID = mid, name = name, icon = icon, qty = take, inBags = fromBags, inBank = fromBank }
			end
		end
	end
	for _, g in ipairs(gorder) do
		if g.to == "" then plan.unowned = g.lines else plan.groups[#plan.groups + 1] = g end
	end
	return plan
end

function AM:ItemNameAndIcon(itemID)
	local name, icon
	local CI = rawget(_G, "C_Item")
	if type(CI) == "table" and type(CI.GetItemInfo) == "function" then
		local ok, n, _, _, _, _, _, _, _, _, tex = pcall(CI.GetItemInfo, itemID)
		if ok then name, icon = n, tex end
	end
	if not name and type(GetItemInfo) == "function" then
		local ok, n, _, _, _, _, _, _, _, _, tex = pcall(GetItemInfo, itemID)
		if ok then name, icon = n, tex end
	end
	local E = NS.Engine
	if (not name or not icon) and E and E.byId and E.byId[itemID] then
		name = name or E.byId[itemID].name
		icon = icon or E.byId[itemID].icon
	end
	return name or ("Item " .. tostring(itemID)), icon
end


-- ---------------------------------------------------------------------------
-- Item movement (only from a click on our prompt buttons)
-- ---------------------------------------------------------------------------
local function CursorHasItem()
	local fn = rawget(_G, "CursorHasItem")
	if type(fn) == "function" then
		local ok, v = pcall(fn)
		if ok and v then return true end
	end
	return false
end

local function ClearCursorSafe()
	if type(rawget(_G, "ClearCursor")) == "function" then pcall(ClearCursor) end
end

local function Pickup(bag, slot)
	local CC = rawget(_G, "C_Container")
	local fn = (type(CC) == "table" and CC.PickupContainerItem) or rawget(_G, "PickupContainerItem")
	if type(fn) ~= "function" then return false end
	return pcall(fn, bag, slot)
end

local function Split(bag, slot, amount)
	local CC = rawget(_G, "C_Container")
	local fn = (type(CC) == "table" and CC.SplitContainerItem) or rawget(_G, "SplitContainerItem")
	if type(fn) ~= "function" then return false end
	return pcall(fn, bag, slot, amount)
end

local function UseItem(bag, slot)
	local CC = rawget(_G, "C_Container")
	local fn = (type(CC) == "table" and CC.UseContainerItem) or rawget(_G, "UseContainerItem")
	if type(fn) ~= "function" then return false end
	return pcall(fn, bag, slot)
end

-- First empty, unlocked slot in the player bags. nil when bags are full.
-- reserved: slots already used earlier in the same click. Bag contents can update a moment
-- late, so a slot just filled may still read as empty; never hand the same slot out twice.
local function FindFreeBagSlot(reserved)
	for _, bag in ipairs(AM:PlayerBags()) do
		for slot = 1, NumSlots(bag) do
			local key = bag .. ":" .. slot
			if not SlotInfo(bag, slot) and not (reserved and reserved[key]) then return bag, slot end
		end
	end
	return nil
end

local function Reserve(reserved, bag, slot)
	if reserved and bag and slot then reserved[bag .. ":" .. slot] = true end
end

-- Move up to `qty` of itemID from the bank into the bags.
-- Returns moved, problem ("full" | "cursor" | "combat" | "split" | nil)
function AM:WithdrawFromBank(itemID, qty, reserved)
	reserved = reserved or {}
	if InCombat() then return 0, "combat" end
	if CursorHasItem() then return 0, "cursor" end
	local moved = 0
	local slots = ScanContainers(self:BankBags(), itemID)
	-- whole stacks first, then a partial stack
	table.sort(slots, function(a, b) return a.count < b.count end)
	for _, s in ipairs(slots) do
		if moved >= qty then break end
		if not s.bound and not s.locked then
			local want = qty - moved
			if s.count <= want then
				local free = FreeBagSlots()
				-- a whole stack needs a free slot unless it can merge; let the client try when unknown
				if free ~= nil and free <= 0 then
					local merge = false
					for _, b in ipairs(ScanContainers(self:PlayerBags(), itemID)) do merge = true; break end
					if not merge then return moved, "full" end
				end
				Pickup(s.bag, s.slot)
				if CursorHasItem() then
					local fb, fs = FindFreeBagSlot(reserved)
					-- merge into an existing partial stack if bags are full
					if not fb then
						for _, b in ipairs(ScanContainers(self:PlayerBags(), itemID)) do fb, fs = b.bag, b.slot; break end
					end
					Reserve(reserved, fb, fs)
					if fb then
						Pickup(fb, fs)
						if CursorHasItem() then
							-- could not place: put it back
							Pickup(s.bag, s.slot)
							if CursorHasItem() then ClearCursorSafe() end
							return moved, "full"
						end
						moved = moved + s.count
					else
						Pickup(s.bag, s.slot)
						if CursorHasItem() then ClearCursorSafe() end
						return moved, "full"
					end
				end
			else
				local fb, fs = FindFreeBagSlot(reserved)
				if not fb then return moved, "full" end
				Reserve(reserved, fb, fs)
				if not Split(s.bag, s.slot, want) then return moved, "split" end
				if not CursorHasItem() then return moved, "split" end
				Pickup(fb, fs)
				if CursorHasItem() then
					Pickup(s.bag, s.slot)
					if CursorHasItem() then ClearCursorSafe() end
					return moved, "full"
				end
				moved = moved + want
			end
		end
	end
	return moved
end

-- Bank prompt button: move every planned bank quantity into the bags.
function AM:MovePlannedFromBank(plan)
	plan = plan or self.bankPlan
	if not plan then return 0 end
	local moved, problem = 0, nil
	local want, order = {}, {}
	for _, g in ipairs(plan.groups or {}) do
		for _, l in ipairs(g.lines) do
			if (l.inBank or 0) > 0 then
				if not want[l.itemID] then order[#order + 1] = l.itemID end
				want[l.itemID] = (want[l.itemID] or 0) + l.inBank
			end
		end
	end
	local reserved = {}   -- bag slots used by this click (bag contents may update late)
	for _, itemID in ipairs(order) do
		local qty = want[itemID]
		local m, why = self:WithdrawFromBank(itemID, qty, reserved)
		moved = moved + m
		if why and not problem then problem = why end
	end
	self.lastMoveProblem = problem
	return moved, problem
end

-- ---------------------------------------------------------------------------
-- Mail
-- ---------------------------------------------------------------------------
-- Only the Send Mail tab counts. UseContainerItem outside it can use, equip, sell or deposit,
-- and MAIL_SHOW (mailOpen) is also true on the Inbox tab. No fallback.
local function SendMailShown()
	local f = rawget(_G, "SendMailFrame")
	if type(f) == "table" and type(f.IsVisible) == "function" then
		local ok, v = pcall(f.IsVisible, f)
		if ok then return v and true or false end
	end
	return false
end
AM.SendMailShown = SendMailShown

local function AttachedItems()
	local out, used = {}, 0
	local fn = rawget(_G, "GetSendMailItem")
	if type(fn) ~= "function" then return out, used, false end
	for i = 1, AM.MAX_ATTACHMENTS do
		local ok, name, itemID, _, count = pcall(fn, i)
		if ok and (name or itemID) then
			used = used + 1
			itemID = tonumber(itemID)
			if itemID then out[itemID] = (out[itemID] or 0) + (tonumber(count) or 1) end
		end
	end
	return out, used, true
end

local function SetRecipient(name)
	local box = rawget(_G, "SendMailNameEditBox")
	if type(box) == "table" and type(box.SetText) == "function" then
		return pcall(box.SetText, box, name)
	end
	return false
end

local function GetRecipientText()
	local box = rawget(_G, "SendMailNameEditBox")
	if type(box) == "table" and type(box.GetText) == "function" then
		local ok, t = pcall(box.GetText, box)
		if ok and type(t) == "string" then return (t:gsub("^%s+", ""):gsub("%s+$", "")) end
	end
	return nil
end

-- Attachment slots as a list { [slot] = { id=, count= } } (slot kept so changes can be compared).
local function AttachmentSlots()
	local slots, used = {}, 0
	local fn = rawget(_G, "GetSendMailItem")
	if type(fn) ~= "function" then return slots, used, false end
	for i = 1, AM.MAX_ATTACHMENTS do
		local ok, name, itemID, _, count = pcall(fn, i)
		if ok and (name or itemID) then
			used = used + 1
			slots[i] = { id = tonumber(itemID), count = tonumber(count) or 1, name = name }
		end
	end
	return slots, used, true
end

local function SlotsSignature(slots)
	local parts = {}
	for i = 1, AM.MAX_ATTACHMENTS do
		local a = slots[i]
		parts[#parts + 1] = a and (tostring(a.id or a.name) .. "x" .. tostring(a.count)) or "-"
	end
	return table.concat(parts, ",")
end

local function SlotsTotals(slots)
	local out = {}
	for _, a in pairs(slots) do
		if a.id then out[a.id] = (out[a.id] or 0) + a.count end
	end
	return out
end

local function After(delay, fn)
	local timer = rawget(_G, "C_Timer")
	if type(timer) == "table" and type(timer.After) == "function" then
		timer.After(delay, fn)
		return true
	end
	return false
end

-- Items this prompt attached, per recipient: AM.filled = { to=, slots = { [slot] = {id, count} } }
-- Anything attached that is not in this record was attached by the player (or for someone else).
local function ForeignAttachments(slots)
	local filled = AM.filled
	for i, a in pairs(slots) do
		local mine = filled and filled.slots and filled.slots[i]
		if not mine or mine.id ~= a.id or mine.count ~= a.count then return true end
	end
	return false
end

-- One attach step. Returns "done" | "waiting" | problem
local function AttachOne(itemID, want, reservedAttach)
	local slots = ScanContainers(AM:PlayerBags(), itemID)
	table.sort(slots, function(a, b) return a.count < b.count end)
	for _, s in ipairs(slots) do
		-- On retail-family clients an attached item stays in its bag slot, locked.
		if not s.bound and not s.locked and not reservedAttach[s.bag .. ":" .. s.slot] then
			if s.count <= want then
				if not SendMailShown() then return "nosend" end
				reservedAttach[s.bag .. ":" .. s.slot] = true
				UseItem(s.bag, s.slot)
				return "attached", s.count, false
			else
				if not Split(s.bag, s.slot, want) or not CursorHasItem() then return "split" end
				local click = rawget(_G, "ClickSendMailItemButton")
				local placed, target = false, nil
				if type(click) == "function" and type(GetSendMailItem) == "function" then
					local cur = AttachmentSlots()
					for i = 1, AM.MAX_ATTACHMENTS do
						if not cur[i] then
							target = i
							pcall(click, i)
							if not CursorHasItem() then placed = true end
							break
						end
					end
				end
				if not placed then
					if CursorHasItem() then ClearCursorSafe() end
					return "split"
				end
				reservedAttach[s.bag .. ":" .. s.slot] = true
				return "attached", want, true, target
			end
		end
	end
	return "none"
end

-- Continue the fill job: attach the next stack, then wait until the attachment list shows it
-- (MAIL_SEND_INFO_UPDATE or a short bounded recheck) before doing anything else.
-- Every step re-checks that the mail is still the one this job started on (Send tab shown,
-- same recipient typed, nothing sent, no money/COD, attachments only as expected).

-- Stop a running fill without finishing it. Pending recheck timers see a different job and do nothing.
function AM:CancelFillJob(problem)
	local job = self.fillJob
	if not job then return false end
	self.fillJob = nil
	job.cancelled = true
	self.filledOnce = nil
	if problem then self.lastMailProblem = problem end
	return true
end

-- Money or COD already put on the outgoing mail? nil when the client has no way to tell.
local function MailHasMoneyOrCOD()
	local known = false
	for _, name in ipairs({ "GetSendMailMoney", "GetSendMailCOD" }) do
		local fn = rawget(_G, name)
		if type(fn) == "function" then
			local ok, v = pcall(fn)
			if ok then
				known = true
				if (tonumber(v) or 0) > 0 then return true end
			end
		end
	end
	if not known then
		-- Fallback: the money / COD edit boxes, if the mail frame exposes them.
		for _, prefix in ipairs({ "SendMailMoney", "SendMailCOD" }) do
			for _, part in ipairs({ "Gold", "Silver", "Copper" }) do
				local box = rawget(_G, prefix .. part)
				if type(box) == "table" and type(box.GetText) == "function" then
					local ok, t = pcall(box.GetText, box)
					if ok then
						known = true
						if (tonumber(t) or 0) > 0 then return true end
					end
				end
			end
		end
	end
	return false
end

local function SlotCount(slots)
	local n = 0
	for _ in pairs(slots) do n = n + 1 end
	return n
end

-- Attachments changed by someone other than this job since it last looked?
-- Our own confirmed attachment adds exactly one slot. Anything removed, or changed while we
-- were not waiting on our own attachment, was done by hand.
local function AttachmentsDisturbed(job, slots)
	local sig = SlotsSignature(slots)
	if sig == job.lastSig then return false end
	if job.pending then
		local before = job.pending.beforeSlots
		-- every slot that was attached before our step must still be there unchanged
		for i, a in pairs(before) do
			local b = slots[i]
			if not b or b.id ~= a.id or b.count ~= a.count then return true end
		end
		if SlotCount(slots) > SlotCount(before) + 1 then return true end
		return false
	end
	return true
end

-- Returns nil when the job may continue, else a problem key.
local function FillJobBlocked(self, job)
	if not self.mailOpen then return "closed" end
	if not self:MailPromptEnabled() then return "disabled" end
	if not SendMailShown() then return "nosend" end
	local typed = GetRecipientText()
	if typed == nil or typed:lower() ~= job.to:lower() then return "namechanged" end
	if MailHasMoneyOrCOD() then return "money" end
	if job.queueSig and self:QueueSignature() ~= job.queueSig then return "changed" end
	local slots = AttachmentSlots()
	if AttachmentsDisturbed(job, slots) then return "removed" end
	return nil
end

function AM:RunFillJob()
	local job = self.fillJob
	if not job then return end
	if job.waiting then return end
	while job.idx <= #job.lines do
		local blocked = FillJobBlocked(self, job)
		if blocked then
			if blocked == "closed" or blocked == "disabled" then self:CancelFillJob(nil) else self:CancelFillJob(blocked) end
			if self.mailOpen then self:ShowMailPrompt() end
			return
		end
		local l = job.lines[job.idx]
		local slots = AttachmentSlots()
		local attachedNow = SlotsTotals(slots)
		local remaining = l.qty - (attachedNow[l.itemID] or 0)
		if remaining <= 0 then
			job.idx = job.idx + 1
		else
			local used = SlotCount(slots)
			if used >= self.MAX_ATTACHMENTS then
				job.problem = "attachments"
				break
			end
			if InCombat() then job.problem = "combat"; break end
			if CursorHasItem() then job.problem = "cursor"; break end
			local before = SlotsSignature(slots)
			local beforeCopy = {}
			for i, a in pairs(slots) do beforeCopy[i] = { id = a.id, count = a.count } end
			local res, n = AttachOne(l.itemID, remaining, job.reserved)
			if res == "attached" then
				job.pending = { before = before, beforeSlots = beforeCopy, itemID = l.itemID, count = n, tries = 0 }
				job.waiting = true
				self:ScheduleFillRecheck()
				return
			elseif res == "none" then
				job.idx = job.idx + 1
			else
				job.problem = res
				break
			end
		end
	end
	self:FinishFillJob()
end

AM.FILL_RECHECK = { 0.15, 0.35, 0.7, 1.2 }

function AM:ScheduleFillRecheck()
	local job = self.fillJob
	if not job or not job.pending then return end
	job.pending.tries = job.pending.tries + 1
	local d = self.FILL_RECHECK[job.pending.tries]
	if not d then
		-- Never confirmed: stop rather than attach again (a retry could double the amount).
		job.waiting = false
		job.pending = nil
		job.problem = "unconfirmed"
		self:FinishFillJob()
		return
	end
	local token = job
	After(d, function()
		if AM.fillJob == token then AM:CheckFillPending() end
	end)
end

function AM:CheckFillPending()
	local job = self.fillJob
	if not job or not job.pending then return end
	local slots = AttachmentSlots()
	local now = SlotsSignature(slots)
	if now ~= job.pending.before then
		local blocked = FillJobBlocked(self, job)
		if blocked then
			if blocked == "closed" or blocked == "disabled" then self:CancelFillJob(nil) else self:CancelFillJob(blocked) end
			if self.mailOpen then self:ShowMailPrompt() end
			return
		end
		job.waiting = false
		job.pending = nil
		job.lastSig = now
		self:RememberFilled(job.to)
		self:RunFillJob()
	else
		local blocked = FillJobBlocked(self, job)
		if blocked then
			if blocked == "closed" or blocked == "disabled" then self:CancelFillJob(nil) else self:CancelFillJob(blocked) end
			if self.mailOpen then self:ShowMailPrompt() end
			return
		end
		self:ScheduleFillRecheck()
	end
end

-- Record which attachment slots hold what after our fill, so later fills can tell our
-- attachments apart from the player's.
function AM:RememberFilled(to)
	local slots = AttachmentSlots()
	local copy = {}
	for i, a in pairs(slots) do copy[i] = { id = a.id, count = a.count } end
	self.filled = { to = to, slots = copy }
end

function AM:FinishFillJob()
	local job = self.fillJob
	self.fillJob = nil
	if not job then return end
	self:RememberFilled(job.to)
	self:SnapshotOutgoing()
	self.filledOnce = job.problem == nil
	self.filledFor = job.to
	self.lastMailProblem = job.problem
	-- Hand-attached mats beyond what this recipient needs stay on the mail; say so.
	self.extraNote = nil
	local totals = SlotsTotals((AttachmentSlots()))
	local extra = {}
	for _, l in ipairs(job.lines) do
		local have = totals[l.itemID] or 0
		if have > l.qty then extra[#extra + 1] = (have - l.qty) .. " extra" end
	end
	if #extra > 0 then
		self.extraNote = "The mail has more of a needed mat attached than " .. job.to .. " needs (" .. table.concat(extra, ", ") .. "). Remove the extra before sending if you want."
	end
	self:ShowMailPrompt()
end

-- Mail prompt button: fill recipient + attachments for one recipient group. Never sends.
function AM:FillMail(group)
	if self.fillJob then return false, "busy" end
	if not group or not group.to or group.to == "" then return false, "no recipient" end
	local ok, why = self:RecipientAllowed(group.to)
	if not ok then return false, why end
	if not SendMailShown() then return false, "Open the Send Mail tab first." end
	if MailHasMoneyOrCOD() then return false, "money" end
	local slots, _, canRead = AttachmentSlots()
	if not canRead then return false, "Can't read the mail attachments on this client." end
	if next(slots) ~= nil then
		local filled = self.filled
		if filled then
			-- Attachments from an earlier fill only carry over for the same recipient.
			if filled.to ~= group.to or ForeignAttachments(slots) then return false, "foreign" end
		else
			-- The player attached items by hand: fine only if they are mats this recipient needs
			-- (they count toward the need); anything else is refused.
			local wanted = {}
			for _, l in ipairs(group.lines) do wanted[l.itemID] = true end
			for _, a in pairs(slots) do
				if not a.id or not wanted[a.id] then return false, "foreign" end
			end
		end
	end
	local typed = GetRecipientText()
	if typed and typed ~= "" and typed:lower() ~= group.to:lower() then
		return false, "typed"
	end
	SetRecipient(group.to)
	local lines = {}
	for _, l in ipairs(group.lines) do lines[#lines + 1] = { itemID = l.itemID, qty = l.qty } end
	self.extraNote = nil
	self.fillJob = { to = group.to, lines = lines, idx = 1, reserved = {}, lastSig = SlotsSignature(slots), queueSig = self:QueueSignature() }
	self:RunFillJob()
	return true, nil
end

-- ---------------------------------------------------------------------------
-- Send tracking: snapshot the real recipient and attachments when the player sends.
-- ---------------------------------------------------------------------------
function AM:SnapshotOutgoing()
	if not SendMailShown() and not self.mailOpen then return end
	local to = GetRecipientText()
	local slots, used, canRead = AttachmentSlots()
	if not canRead then return end
	self.sendSnapshot = { to = to, items = SlotsTotals(slots), used = used, at = Now() }
end

-- The player is sending (or tried to): no fill may keep attaching afterwards.
function AM:OnSendAttempt()
	self:CancelFillJob(nil)
	if self.lastMailProblem == "busy" then self.lastMailProblem = nil end
	self.filledOnce = nil
	self.extraNote = nil
end

function AM:InstallSendHook()
	if self.sendHookInstalled then return end
	if type(hooksecurefunc) ~= "function" or type(rawget(_G, "SendMail")) ~= "function" then return end
	-- hooksecurefunc observes the call; it does not replace or call SendMail.
	local ok = pcall(hooksecurefunc, "SendMail", function(recipient)
		local snap = AM.sendSnapshot
		local slots, used, canRead = AttachmentSlots()
		local items = canRead and SlotsTotals(slots) or (snap and snap.items) or {}
		if canRead and used == 0 and snap and snap.used and snap.used > 0 then items = snap.items end
		AM.sentCapture = { to = StripRealm(recipient) or (snap and snap.to), items = items }
		AM:OnSendAttempt()
	end)
	self.sendHookInstalled = ok and true or false
	local btn = rawget(_G, "SendMailMailButton")
	if type(btn) == "table" and type(btn.HookScript) == "function" then
		-- PreClick runs before the button sends, so the recipient and attachments are still there.
		pcall(btn.HookScript, btn, "PreClick", function() AM:SnapshotOutgoing(); AM:OnSendAttempt() end)
	end
end

function AM:OnMailSent()
	self:CancelFillJob(nil)
	if self.lastMailProblem == "busy" then self.lastMailProblem = nil end
	local cap = self.sentCapture
	local snap = self.sendSnapshot
	self.sentCapture = nil
	self.sendSnapshot = nil
	self.filled = nil
	self.pendingMail = nil
	self.filledOnce = nil
	self.extraNote = nil
	local to = (cap and cap.to) or (snap and snap.to)
	local items = (cap and cap.items) or (snap and snap.items)
	if type(to) ~= "string" or to == "" or type(items) ~= "table" or next(items) == nil then return end
	-- Only record mats that a queued craft of that recipient still needs.
	local byOwner = self:NeedsByOwner()
	local wants
	for who, mats in pairs(byOwner) do
		if who ~= "" and who:lower() == to:lower() then wants = mats; to = who end
	end
	if not wants then return end
	local rec = {}
	for itemID, qty in pairs(items) do
		if wants[itemID] and qty > 0 then rec[itemID] = qty end
	end
	if next(rec) == nil then return end
	local from = self:CurrentFullName() or ""
	self:RecordSent(from, to, rec)
end

-- ---------------------------------------------------------------------------
-- Prompt windows (BetterBags Classic gold beveled styling via Theme)
-- ---------------------------------------------------------------------------
local W = 330
local ROW_H = 20

local function StyleButton(btn, label, w, h, onClick)
	btn:SetSize(w, h)
	if btn.SetBackdrop then
		btn:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 10,
			insets = { left = 2, right = 2, top = 2, bottom = 2 },
		})
		btn:SetBackdropColor(0.14, 0.11, 0.08, 0.96)
		btn:SetBackdropBorderColor(0.95, 0.79, 0.37, 0.90)
	end
	local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	fs:SetPoint("CENTER", 0, 0)
	fs:SetTextColor(0.95, 0.79, 0.37)
	fs:SetText(label)
	btn.text = fs
	function btn:SetText(t) if self.text then self.text:SetText(t) end end
	btn:SetScript("OnClick", onClick)
	return btn
end

local function SetIcon(tex, icon)
	if not tex then return end
	if not icon or icon == "" then
		tex:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
	elseif type(icon) == "number" or tostring(icon):find("\\", 1, true) then
		tex:SetTexture(icon)
	else
		tex:SetTexture("Interface\\Icons\\" .. tostring(icon))
	end
end

local function MakePrompt(name, title, anchorFrame)
	local T = NS.Theme
	local parent = rawget(_G, "UIParent")
	if not parent or type(CreateFrame) ~= "function" then return nil end
	local f = (T and T.CreateFrame) and T.CreateFrame("Frame", name, parent) or CreateFrame("Frame", name, parent)
	f:SetSize(W, 160)
	if anchorFrame and type(anchorFrame) == "table" then
		f:SetPoint("TOPLEFT", anchorFrame, "TOPRIGHT", 6, 0)
	else
		f:SetPoint("CENTER", parent, "CENTER", 320, 80)
	end
	if f.SetFrameStrata then f:SetFrameStrata("DIALOG") end
	if f.SetToplevel then f:SetToplevel(true) end
	if f.EnableMouse then f:EnableMouse(true) end
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetSize(24, 24)
	close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 2)
	f.close = close
	if T and T.SkinBetterBags then
		T.SkinBetterBags(f, { title = title, close = close })
	elseif f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\Buttons\\WHITE8X8",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = false, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(0.05, 0.04, 0.03, 0.96)
		f:SetBackdropBorderColor(0.79, 0.64, 0.42, 0.92)
	end
	local head = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	head:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -32)
	head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -32)
	head:SetJustifyH("LEFT")
	f.head = head
	f.rows = {}
	for i = 1, AM.ROWS + 4 do
		local row = CreateFrame("Frame", nil, f)
		row:SetSize(W - 28, ROW_H)
		local ic = row:CreateTexture(nil, "ARTWORK")
		ic:SetSize(16, 16)
		ic:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.icon = ic
		local nm = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		nm:SetPoint("LEFT", ic, "RIGHT", 6, 0)
		nm:SetPoint("RIGHT", row, "RIGHT", -70, 0)
		nm:SetJustifyH("LEFT")
		if nm.SetWordWrap then nm:SetWordWrap(false) end
		row.nameFs = nm
		local rt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		rt:SetPoint("RIGHT", row, "RIGHT", 0, 0)
		rt:SetJustifyH("RIGHT")
		row.rightFs = rt
		row:Hide()
		f.rows[i] = row
	end
	local note = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	note:SetJustifyH("LEFT")
	if note.SetWordWrap then note:SetWordWrap(true) end
	f.note = note
	f:Hide()
	return f
end

-- Flatten plan groups into display rows: header per recipient, then item lines.
local function DisplayRows(plan, mode)
	local rows = {}
	for _, g in ipairs(plan.groups or {}) do
		rows[#rows + 1] = { header = "To " .. g.to }
		for _, l in ipairs(g.lines) do
			local right
			if mode == "bank" then
				local bits = {}
				if (l.inBank or 0) > 0 then bits[#bits + 1] = l.inBank .. " bank" end
				if (l.inBags or 0) > 0 then bits[#bits + 1] = l.inBags .. " bags" end
				right = MUTED .. table.concat(bits, ", ") .. "|r"
			else
				right = MUTED .. "x" .. l.qty .. "|r"
			end
			rows[#rows + 1] = { icon = l.icon, text = WHITE .. l.qty .. "x|r " .. GOLD .. tostring(l.name) .. "|r", right = right }
		end
	end
	if plan.unowned and #plan.unowned > 0 then
		rows[#rows + 1] = { header = "Owner not recorded" }
		for _, l in ipairs(plan.unowned) do
			rows[#rows + 1] = { icon = l.icon, text = WHITE .. l.qty .. "x|r " .. tostring(l.name) .. "|r", right = MUTED .. "no recipient|r" }
		end
	end
	return rows
end

local function LayoutRows(f, rows, noteText)
	local y = -50
	local shown = 0
	for i = 1, #f.rows do
		local row = f.rows[i]
		local d = rows[i]
		if d and shown < AM.ROWS + 4 then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", f, "TOPLEFT", 14, y)
			if d.header then
				row.icon:Hide()
				row.nameFs:ClearAllPoints()
				row.nameFs:SetPoint("LEFT", row, "LEFT", 0, 0)
				row.nameFs:SetText(GOLD .. d.header .. "|r")
				row.rightFs:SetText("")
			else
				row.icon:Show()
				SetIcon(row.icon, d.icon)
				row.nameFs:ClearAllPoints()
				row.nameFs:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
				row.nameFs:SetPoint("RIGHT", row, "RIGHT", -80, 0)
				row.nameFs:SetText(d.text)
				row.rightFs:SetText(d.right or "")
			end
			row:Show()
			y = y - ROW_H
			shown = shown + 1
		else
			row:Hide()
		end
	end
	local extra = 0
	if #rows > AM.ROWS + 4 then extra = 1 end
	f.note:ClearAllPoints()
	f.note:SetPoint("TOPLEFT", f, "TOPLEFT", 14, y - 4)
	f.note:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, y - 4)
	local note = noteText or ""
	if extra == 1 then note = "+" .. (#rows - AM.ROWS - 4) .. " more. " .. note end
	f.note:SetText(MUTED .. note .. "|r")
	local noteH = (note ~= "") and 30 or 4
	f:SetHeight(-y + noteH + 40)
end

function AM:CreateBankPrompt()
	if self.bankFrame then return self.bankFrame end
	local f = MakePrompt("UmbralMarketAltMailBankFrame", "Tradewind - Alt Mats", rawget(_G, "BankFrame") or rawget(_G, "BankPanel"))
	if not f then return nil end
	f.close:SetScript("OnClick", function() AM:DismissBank() end)
	local move = StyleButton(CreateFrame("Button", nil, f), "Move from Bank", 140, 22, function() AM:OnMoveClick() end)
	move:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
	f.btnMove = move
	local later = StyleButton(CreateFrame("Button", nil, f), "Dismiss", 90, 22, function() AM:DismissBank() end)
	later:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
	f.btnDismiss = later
	self.bankFrame = f
	return f
end

function AM:CreateMailPrompt()
	if self.mailFrame then return self.mailFrame end
	local f = MakePrompt("UmbralMarketAltMailSendFrame", "Tradewind - Mail Mats", rawget(_G, "MailFrame"))
	if not f then return nil end
	f.close:SetScript("OnClick", function() AM:DismissMail() end)
	local fill = StyleButton(CreateFrame("Button", nil, f), "Fill Mail", 110, 22, function() AM:OnFillClick() end)
	fill:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
	f.btnFill = fill
	local nextBtn = StyleButton(CreateFrame("Button", nil, f), "Next Recipient", 120, 22, function() AM:NextRecipient() end)
	nextBtn:SetPoint("LEFT", fill, "RIGHT", 6, 0)
	f.btnNext = nextBtn
	local later = StyleButton(CreateFrame("Button", nil, f), "Dismiss", 70, 22, function() AM:DismissMail() end)
	later:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
	f.btnDismiss = later
	self.mailFrame = f
	return f
end

local function PlanHasSend(plan)
	for _, g in ipairs(plan.groups or {}) do
		if #g.lines > 0 then return true end
	end
	return false
end

local function ProblemText(p)
	if p == "full" then return "Bags are full; some mats stayed in the bank." end
	if p == "cursor" then return "Put down the item on your cursor first." end
	if p == "combat" then return "Can't move items in combat." end
	if p == "split" then return "Couldn't split a stack; move the rest by hand." end
	if p == "attachments" then return "This mail is full (12 attachments). Send it, then click Fill Mail again." end
	if p == "attach" then return "Couldn't attach an item. Open the Send Mail tab and try again." end
	if p == "foreign" then return "The mail already has attachments that Tradewind didn't add for this recipient. Send or clear them first." end
	if p == "typed" then return "A different recipient is typed in the mail. Clear the name to mail this recipient." end
	if p == "busy" then return "Still adding attachments..." end
	if p == "unconfirmed" then return "Couldn't confirm the attachment. Check the mail before trying again." end
	if p == "nosend" then return "Open the Send Mail tab first." end
	if p == "changed" then return "The queue changed; check the list and click Fill Mail again." end
	if p == "money" then return "This mail already has money or COD set. Clear it before filling." end
	if p == "namechanged" then return "The recipient name changed while filling, so filling stopped. Check the mail." end
	if p == "removed" then return "The attachments changed while filling, so filling stopped. Check the mail." end
	if p == "switched" then return "Filling stopped because the recipient was switched. Check the mail." end
	return nil
end

function AM:ShowBankPrompt()
	if not self.bankOpen then return false end
	if not self:MailPromptEnabled() then self:HideBankPrompt(); return false end
	local sig = self:QueueSignature()
	if self.dismissedSig and self.dismissedSig == sig then return false end
	local plan = self:BuildPlan()
	self.bankPlan = plan
	local hasUnowned = plan.unowned and #plan.unowned > 0
	if not PlanHasSend(plan) and not hasUnowned then self:HideBankPrompt(); return false end
	local f = self:CreateBankPrompt()
	if not f then return false end
	local rows = DisplayRows(plan, "bank")
	local note = "Move from Bank puts these in your bags. Then mail them at a mailbox."
	if hasUnowned then
		note = "Some queued crafts have no owner recorded, so they are not mailed. On the character that needs them, open the Craft Queue panel and click \"Assign unowned crafts to me\"."
	end
	if self.lastMoveProblem then note = ProblemText(self.lastMoveProblem) or note end
	if self.movedOnce and not self.lastMoveProblem then note = "Moved. Take them to a mailbox; Tradewind will fill the mail there." end
	LayoutRows(f, rows, note)
	if f.btnMove then
		if f.btnMove.SetShown then f.btnMove:SetShown(PlanHasSend(plan)) elseif PlanHasSend(plan) then f.btnMove:Show() else f.btnMove:Hide() end
	end
	f.head:SetText(WHITE .. "Queued crafts on your other characters need these mats:" .. "|r")
	f:Show()
	return true
end

function AM:HideBankPrompt()
	if self.bankFrame then self.bankFrame:Hide() end
end

function AM:DismissBank()
	self.dismissedSig = self:QueueSignature()
	self:HideBankPrompt()
end

function AM:OnMoveClick()
	local moved, problem = self:MovePlannedFromBank(self.bankPlan)
	self.movedOnce = (moved or 0) > 0
	self.lastMoveProblem = problem
	self:ShowBankPrompt()
end

-- Mail plan: only mats already in the bags can be attached.
function AM:BuildMailPlan()
	local plan = self:BuildPlan()
	local out = { groups = {}, unowned = plan.unowned, notes = plan.notes }
	for _, g in ipairs(plan.groups) do
		local lines = {}
		for _, l in ipairs(g.lines) do
			local inBags = CountIn(self:PlayerBags(), l.itemID, true)
			local q = min(l.qty, inBags)
			if q > 0 then lines[#lines + 1] = { itemID = l.itemID, name = l.name, icon = l.icon, qty = q } end
		end
		if #lines > 0 then out.groups[#out.groups + 1] = { to = g.to, lines = lines } end
	end
	return out
end

function AM:ShowMailPrompt()
	if not self.mailOpen then return false end
	if not self:MailPromptEnabled() then self:HideMailPrompt(); return false end
	local sig = self:QueueSignature()
	if self.mailDismissedSig and self.mailDismissedSig == sig then return false end
	local plan = self:BuildMailPlan()
	self.mailPlan = plan
	if not PlanHasSend(plan) then self:HideMailPrompt(); return false end
	local f = self:CreateMailPrompt()
	if not f then return false end
	self.mailGroupIdx = min(self.mailGroupIdx or 1, #plan.groups)
	if self.mailGroupIdx < 1 then self.mailGroupIdx = 1 end
	local g = plan.groups[self.mailGroupIdx]
	local rows = DisplayRows({ groups = { g } }, "mail")
	local note = "Fill Mail adds the attachments and recipient. Click Send yourself."
	if self.lastMailProblem then note = ProblemText(self.lastMailProblem) or tostring(self.lastMailProblem) end
	if self.filledOnce and not self.lastMailProblem then
		note = "Mail filled for " .. tostring(self.filledFor or g.to) .. ". Check it, then click Send."
		if self.extraNote then note = note .. " " .. self.extraNote end
	end
	LayoutRows(f, rows, note)
	if f.btnNext then
		if #plan.groups > 1 then f.btnNext:Show() else f.btnNext:Hide() end
	end
	f.head:SetText(WHITE .. "Mail these queued mats to " .. GOLD .. g.to .. "|r")
	self.mailShownTo = g.to
	f:Show()
	return true
end

function AM:HideMailPrompt()
	if self.mailFrame then self.mailFrame:Hide() end
end

function AM:DismissMail()
	self:CancelFillJob(nil)
	self.mailDismissedSig = self:QueueSignature()
	self:HideMailPrompt()
end

function AM:NextRecipient()
	local plan = self.mailPlan
	if not plan or #plan.groups == 0 then return end
	if self.fillJob then
		-- Switching recipients mid-fill would leave attachments meant for the other name.
		self:CancelFillJob("switched")
		self:ShowMailPrompt()
		return
	end
	self.mailGroupIdx = (self.mailGroupIdx or 1) % #plan.groups + 1
	self.filledOnce = nil
	self.lastMailProblem = nil
	self:ShowMailPrompt()
end

function AM:OnFillClick()
	-- Rebuild from the current queue and bags; never reuse the plan drawn earlier.
	local shownTo = self.mailShownTo
	local plan = self:BuildMailPlan()
	self.mailPlan = plan
	local g
	if shownTo then
		for _, grp in ipairs(plan.groups) do
			if grp.to == shownTo then g = grp end
		end
	else
		g = plan.groups[self.mailGroupIdx or 1]
	end
	if not g or #g.lines == 0 then
		self.filledOnce = nil
		self.lastMailProblem = "changed"
		self:ShowMailPrompt()
		if not PlanHasSend(plan) then self:HideMailPrompt() end
		return
	end
	local ok, problem = self:FillMail(g)
	if not ok then
		self.filledOnce = nil
		self.lastMailProblem = problem
		self:ShowMailPrompt()
	elseif self.fillJob then
		self.lastMailProblem = "busy"
		self:ShowMailPrompt()
	end
end

-- Settings changed: drop cached queue numbers and redraw, no reload needed.
function AM:OnSettingChanged()
	local CQ = NS.CraftQueue
	if CQ then
		if CQ.InvalidateSummaryCache then pcall(CQ.InvalidateSummaryCache, CQ) end
		if CQ.lastBaseOnHand then for k in pairs(CQ.lastBaseOnHand) do CQ.lastBaseOnHand[k] = nil end end
		if CQ.RefreshAll then pcall(CQ.RefreshAll, CQ) end
	end
	if NS.ItemTooltip then NS.ItemTooltip.cache = nil end
	if NS.FavoritesTab and NS.FavoritesTab.Refresh then pcall(NS.FavoritesTab.Refresh, NS.FavoritesTab) end
	if not self:MailPromptEnabled() then
		self:CancelFillJob(nil)
		self:HideBankPrompt()
		self:HideMailPrompt()
	else
		if self.bankOpen then self:ShowBankPrompt() end
		if self.mailOpen then self:ShowMailPrompt() end
	end
end

-- ---------------------------------------------------------------------------
-- Events: only react while the bank or mailbox is open. No polling.
-- ---------------------------------------------------------------------------
function AM:OnEvent(event, arg1)
	if event == "BANKFRAME_OPENED" then
		self.bankOpen = true
		self.movedOnce = nil
		self.lastMoveProblem = nil
		self:ShowBankPrompt()
		-- Bank contents can arrive a moment after the frame opens; recheck a few times, then stop.
		local timer = rawget(_G, "C_Timer")
		if type(timer) == "table" and type(timer.After) == "function" then
			for _, d in ipairs({ 0.2, 0.6, 1.2 }) do
				timer.After(d, function() if AM.bankOpen then AM:RememberBank(); AM:ShowBankPrompt() end end)
			end
		end
	elseif event == "BANKFRAME_CLOSED" then
		-- No bank read here: the slots may already be blank, which would wipe a good count.
		self.bankOpen = false
		self:HideBankPrompt()
	elseif event == "MAIL_SHOW" then
		self.mailOpen = true
		self:InstallSendHook()
		self.filled = nil
		self.sendSnapshot = nil
		self.sentCapture = nil
		self.filledOnce = nil
		self.lastMailProblem = nil
		self.mailGroupIdx = 1
		self.extraNote = nil
		self:CancelFillJob(nil)
		self:ShowMailPrompt()
	elseif event == "MAIL_CLOSED" then
		self.mailOpen = false
		self:HideMailPrompt()
		self.pendingMail = nil
		self.filled = nil
		self.fillJob = nil
		self.sendSnapshot = nil
		self.sentCapture = nil
	elseif event == "MAIL_SEND_INFO_UPDATE" then
		self:SnapshotOutgoing()
		if self.fillJob and self.fillJob.pending then self:CheckFillPending() end
	elseif event == "MAIL_FAILED" then
		self:CancelFillJob(nil)
		self.sendSnapshot = nil
		self.sentCapture = nil
		self.filled = nil
	elseif event == "MAIL_SEND_SUCCESS" then
		self:OnMailSent()
		if self.mailOpen then self.filledOnce = nil; self:ShowMailPrompt() end
	elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
		if event == "PLAYER_LOGIN" then
			self.dismissedSig = nil
			self.mailDismissedSig = nil
		end
		self:SyncOwners()
	elseif self.bankOpen or self.mailOpen then
		if event == "BAG_UPDATE_DELAYED" or event == "PLAYERBANKSLOTS_CHANGED" or event == "MAIL_SEND_SUCCESS" then
			-- Keep the bank count current even while the prompt is dismissed.
			if self.bankOpen then self:RememberBank(); self:ShowBankPrompt() end
			if self.mailOpen then self:ShowMailPrompt() end
		end
	end
end

if type(CreateFrame) == "function" then
	local ev = CreateFrame("Frame")
	for _, e in ipairs({
		"BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED",
		"MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "BAG_UPDATE_DELAYED",
		"MAIL_SEND_INFO_UPDATE", "MAIL_FAILED",
		"PLAYER_LOGIN", "PLAYER_ENTERING_WORLD",
	}) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function(_, event, arg1) AM:OnEvent(event, arg1) end)
	AM.watcher = ev
end

-- ---------------------------------------------------------------------------
-- Main Craft Queue panel: "Assign unowned crafts to me" (only while unowned crafts exist)
-- ---------------------------------------------------------------------------
function AM:UpdateAssignButton()
	local CQ = NS.CraftQueue
	local f = CQ and CQ.mainFrame
	if not f or type(CreateFrame) ~= "function" then return end
	local show = self:HasUnowned()
	local b = f.btnAssignOwner
	if not b and show then
		local T = NS.Theme
		b = (T and T.CreateFrame) and T.CreateFrame("Button", nil, f) or CreateFrame("Button", nil, f)
		b:SetSize(200, 20)
		b:SetPoint("TOP", f, "TOP", 0, -30)
		if b.SetBackdrop then
			b:SetBackdrop({
				bgFile = "Interface\\Buttons\\WHITE8X8",
				edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				tile = false, edgeSize = 10,
				insets = { left = 2, right = 2, top = 2, bottom = 2 },
			})
			b:SetBackdropColor(0.14, 0.11, 0.08, 0.96)
			b:SetBackdropBorderColor(0.95, 0.79, 0.37, 0.90)
		end
		local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		fs:SetPoint("CENTER", 0, 0)
		fs:SetTextColor(0.95, 0.79, 0.37)
		fs:SetText("Assign unowned crafts to me")
		b:SetScript("OnClick", function()
			AM:AssignUnownedToMe()
			if CQ.RefreshMainQueue then pcall(CQ.RefreshMainQueue, CQ) end
		end)
		b:SetScript("OnEnter", function(self)
			if not GameTooltip then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText("Assign unowned crafts to me", 0.95, 0.79, 0.37)
			GameTooltip:AddLine("Queued crafts saved before owners were recorded have no owner, so alts are not asked to mail their mats. Click to make this character their owner.", 0.92, 0.89, 0.82, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		f.btnAssignOwner = b
	end
	if b then
		if show then b:Show() else b:Hide() end
	end
	-- Make room under the title while the button is shown.
	if f.list and f.list.SetPoint then
		f.list:SetPoint("TOPLEFT", f, "TOPLEFT", 10, show and -54 or -30)
	end
end

if NS.CraftQueue and type(NS.CraftQueue.RefreshMainQueue) == "function" then
	local origRefresh = NS.CraftQueue.RefreshMainQueue
	NS.CraftQueue.RefreshMainQueue = function(self, ...)
		local a, b, c = origRefresh(self, ...)
		pcall(AM.UpdateAssignButton, AM)
		return a, b, c
	end
end
