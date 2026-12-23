-- Theme: Umbral Market bronze-and-gold rounded frames, Excel gridlines, badges, bars, icons, and pills.
local _, NS = ...
local T = {}
NS.Theme = T

local C = NS.C
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ROUND_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border"

local function HasBackdrop()
	return BackdropTemplateMixin and "BackdropTemplate" or nil
end
T.BackdropTemplate = HasBackdrop

function T.CreateFrame(frameType, name, parent, extraTemplate)
	local tmpl = HasBackdrop()
	if extraTemplate then
		tmpl = tmpl and (tmpl .. ", " .. extraTemplate) or extraTemplate
	end
	return CreateFrame(frameType or "Frame", name, parent, tmpl)
end


-- BetterBags "Default" theme chrome: Blizzard's DefaultPanelTemplate, exactly as BetterBags' sonata/themes/default.lua
-- draws its bags and bank. On WoW Forever that is the UI-Frame-Metal gold nine-slice border (layout
-- ButtonFrameTemplateNoPortrait), the tiled UI-Background-Rock fill with the top streaks, and the centered
-- GameFontNormal title in the metal title band. The chrome sits behind the window's own art; its border and title
-- band are raised above the content like BetterBags does (NineSlice +500, TitleContainer +501).
local CHROME_FILL_ALPHA = 1 -- opaque fill so windows behind never bleed through

local function RaiseChrome(f)
	local c = rawget(f, "bbChrome")
	if not c then return end
	local lvl = (f.GetFrameLevel and f:GetFrameLevel()) or 1
	-- Keep the chrome inside the window's own level band so SetToplevel keeps overlapping windows apart.
	-- (The template's NineSlice is level 500 and TitleContainer 510 by default, which draws over other windows.)
	if c.SetFrameStrata and f.GetFrameStrata then c:SetFrameStrata(f:GetFrameStrata()) end
	-- Chrome background one level BELOW the window: a child frame at the window's own level can draw over the
	-- window's content (the Overview table went blank), while lvl-1 keeps the rock/fill behind every child frame.
	if c.SetFrameLevel then c:SetFrameLevel(math.max(0, lvl - 1)) end
	if type(c.NineSlice) == "table" and c.NineSlice.SetFrameLevel then c.NineSlice:SetFrameLevel(lvl + 1) end
	if type(c.TitleContainer) == "table" and c.TitleContainer.SetFrameLevel then c.TitleContainer:SetFrameLevel(lvl + 3) end
end

-- opts.title: text for the centered title band (nil = no title text)
-- opts.close: the window's close button, moved to BetterBags' UIPanelCloseButtonDefaultAnchors spot (28x28, TOPRIGHT 0, 3)
function T.SkinBetterBags(f, opts)
	opts = opts or {}
	if not f or rawget(f, "bbChrome") then return f and rawget(f, "bbChrome") end
	if type(CreateFrame) ~= "function" then return end
	local chrome
	local ok, c = pcall(CreateFrame, "Frame", nil, f, "DefaultPanelTemplate")
	if ok and type(c) == "table" and type(c.NineSlice) == "table" then
		chrome = c
		chrome:ClearAllPoints()
		chrome:SetAllPoints(f)
		if chrome.EnableMouse then chrome:EnableMouse(false) end
		if chrome.SetFrameStrata and f.GetFrameStrata then chrome:SetFrameStrata(f:GetFrameStrata()) end
		f.bbChrome = chrome
		-- drop the old custom border/fill so only BetterBags' frame shows
		if f.SetBackdrop then pcall(f.SetBackdrop, f, nil) end
		local shade = rawget(f, "shade"); if shade and shade.Hide then shade:Hide() end
		local tl = rawget(f, "titleLine"); if tl and tl.Hide then tl:Hide() end
		if opts.hide then for _, r in ipairs(opts.hide) do if r and r.Hide then r:Hide() end end end
		if type(chrome.Bg) == "table" and chrome.Bg.SetAlpha then chrome.Bg:SetAlpha(CHROME_FILL_ALPHA) end
		local tt = type(chrome.TitleContainer) == "table" and chrome.TitleContainer.TitleText or nil
		if tt then
			if UnitFrame12Yellow then tt:SetFontObject(UnitFrame12Yellow) end
			tt:SetText(opts.title or "")
		end
		if not rawget(f, "bbFill") and f.CreateTexture then
			-- on the window's own BACKGROUND layer (always behind the window's child frames: cards, table, charts)
			local fill = f:CreateTexture(nil, "BACKGROUND", nil, 2)
			fill:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -21)
			fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
			fill:SetColorTexture(0.043, 0.035, 0.031, 0.97)
			f.bbFill = fill
		end
		RaiseChrome(f)
		if f.HookScript then f:HookScript("OnShow", RaiseChrome) end
	else
		-- Fallback (client without DefaultPanelTemplate): Blizzard's gold dialog border on a dark fill
		if type(c) == "table" and c.Hide then c:Hide() end
		if f.SetBackdrop then
			f:SetBackdrop({
				bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
				edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
				tile = true, tileSize = 32, edgeSize = 26,
				insets = { left = 8, right = 8, top = 8, bottom = 8 },
			})
			f:SetBackdropColor(1, 1, 1, CHROME_FILL_ALPHA)
			f:SetBackdropBorderColor(1, 1, 1, 1)
		end
	end
	local close = opts.close
	if close then
		close:SetSize(28, 28)
		close:ClearAllPoints()
		close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 3)
		if close.SetFrameLevel and f.GetFrameLevel then close:SetFrameLevel((f:GetFrameLevel() or 1) + 4) end
	end
	return chrome
end

-- Title text inside the DefaultPanelTemplate title band (centered, gold). True when the band exists.
function T.SetChromeTitle(f, text)
	local c = f and rawget(f, "bbChrome")
	local tc = c and rawget(c, "TitleContainer")
	local tt = type(tc) == "table" and rawget(tc, "TitleText") or nil
	if not tt then return false end
	if UnitFrame12Yellow and tt.SetFontObject then tt:SetFontObject(UnitFrame12Yellow) end
	tt:SetText(text or "")
	return true
end

-- BetterBags Classic gold frame (DefaultPanelTemplate); falls back to the old bronze skin without it
function T.SkinWindow(f, opts)
	if T.SkinBetterBags then
		T.SkinBetterBags(f, opts)
		return
	end
	T.SkinWindowLegacy(f)
end

function T.SkinWindowLegacy(f)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = WHITE,
			edgeFile = ROUND_BORDER,
			tile = false,
			edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		f:SetBackdropColor(unpack(C.bg))
		f:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.52)
	end
	local grad = f:CreateTexture(nil, "BACKGROUND", nil, 1)
	grad:SetPoint("TOPLEFT", 3, -3)
	grad:SetPoint("BOTTOMRIGHT", -3, 3)
	grad:SetTexture(WHITE)
	if grad.SetGradient and CreateColor then
		grad:SetGradient("VERTICAL",
			CreateColor(C.bg[1], C.bg[2], C.bg[3], 0.96),
			CreateColor(C.panel2[1], C.panel2[2], C.panel2[3], 0.55)
		)
	else
		grad:SetVertexColor(C.panel[1], C.panel[2], C.panel[3], 0.35)
	end
end

-- Rounded card / panel with subtle bronze edge and vertical gradient
function T.SkinPanel(f, raised)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = WHITE,
			edgeFile = ROUND_BORDER,
			tile = false,
			edgeSize = 11,
			insets = { left = 2, right = 2, top = 2, bottom = 2 },
		})
		local bg = raised and C.panel2 or C.panel
		f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
		f:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], raised and 0.42 or 0.28)
	end
end

-- Sharp inset box (Excel table container / search box / chart plot)
function T.SkinInset(f)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = WHITE,
			edgeFile = WHITE,
			tile = false,
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
		f:SetBackdropColor(unpack(C.inset))
		f:SetBackdropBorderColor(unpack(C.lineMed))
	end
end

-- Rounded pill button (tabs, filter pills, category chips)
function T.CreatePill(parent, label, h, onClick)
	local b = T.CreateFrame("Button", nil, parent)
	b:SetHeight(h or 24)
	T.SkinPanel(b, false)

	local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("CENTER", 0, 0)
	fs:SetText(label or "")
	fs:SetTextColor(unpack(C.textDim))
	b.text = fs

	local w = math.max(52, (fs:GetStringWidth() or 40) + 20)
	b:SetWidth(w)

	function b:SetActive(active)
		self.active = active and true or false
		if self.active then
			self:SetBackdropColor(0.22, 0.17, 0.10, 0.96)
			self:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 0.85)
			self.text:SetTextColor(unpack(C.gold))
		else
			self:SetBackdropColor(C.panel[1], C.panel[2], C.panel[3], 0.94)
			self:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.26)
			self.text:SetTextColor(unpack(C.textDim))
		end
	end

	b:SetScript("OnEnter", function(self)
		if not self.active then
			self:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.65)
			self.text:SetTextColor(unpack(C.text))
		end
	end)
	b:SetScript("OnLeave", function(self)
		self:SetActive(self.active)
	end)
	if onClick then
		b:SetScript("OnClick", function(self) onClick(self) end)
	end
	b:SetActive(false)
	return b
end

-- Item icon with 1px quality-colored border (matches Umbral .fv-ico)
function T.CreateItemIcon(parent, size)
	local sz = size or 26
	local f = T.CreateFrame("Frame", nil, parent)
	f:SetSize(sz, sz)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = WHITE,
			edgeFile = WHITE,
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
		f:SetBackdropColor(0, 0, 0, 1)
		f:SetBackdropBorderColor(0.6, 0.5, 0.35, 0.8)
	end
	local tex = f:CreateTexture(nil, "ARTWORK")
	tex:SetPoint("TOPLEFT", 1, -1)
	tex:SetPoint("BOTTOMRIGHT", -1, 1)
	tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	f.tex = tex

	function f:SetItem(iconName, quality)
		self.tex:SetTexture(NS.IconPath(iconName))
		local qc = NS.QUALITY_COLORS[quality or 1] or NS.QUALITY_COLORS[1]
		if self.SetBackdropBorderColor then
			self:SetBackdropBorderColor(qc[1], qc[2], qc[3], 0.92)
		end
	end
	return f
end

-- Rounded badge pill for % vs week mark or selling-out urgent tag
function T.CreateBadge(parent, w, h)
	local f = T.CreateFrame("Frame", nil, parent)
	f:SetSize(w or 68, h or 18)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = WHITE,
			edgeFile = WHITE,
			edgeSize = 1,
			insets = { left = 1, right = 1, top = 1, bottom = 1 },
		})
		f:SetBackdropColor(0.1, 0.08, 0.06, 0.6)
		f:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.2)
	end
	local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("CENTER", 0, 0)
	f.text = fs

	function f:SetPct(pct)
		if not pct then
			self.text:SetText("|cff6e6354--|r")
			self:SetBackdropColor(0.08, 0.07, 0.06, 0.5)
			self:SetBackdropBorderColor(0.3, 0.25, 0.2, 0.2)
			return
		end
		local p = pct * 100
		if math.abs(p) < 0.5 then
			self.text:SetText("|cff978a730.0%|r")
			self:SetBackdropColor(0.12, 0.10, 0.08, 0.6)
			self:SetBackdropBorderColor(C.bronze[1], C.bronze[2], C.bronze[3], 0.25)
		elseif p < 0 then
			self.text:SetText(string.format("|cff4fd18bv -%.1f%%|r", math.abs(p)))
			self:SetBackdropColor(C.cheapBg[1], C.cheapBg[2], C.cheapBg[3], 0.16)
			self:SetBackdropBorderColor(C.cheap[1], C.cheap[2], C.cheap[3], 0.45)
		else
			self.text:SetText(string.format("|cfff07a62^ +%.1f%%|r", p))
			self:SetBackdropColor(C.dearBg[1], C.dearBg[2], C.dearBg[3], 0.16)
			self:SetBackdropBorderColor(C.dear[1], C.dear[2], C.dear[3], 0.45)
		end
	end

	function f:SetUrgent(text, urgent)
		self.text:SetText(text)
		if urgent then
			self:SetBackdropColor(0.94, 0.30, 0.24, 0.24)
			self:SetBackdropBorderColor(0.94, 0.40, 0.32, 0.75)
		else
			self:SetBackdropColor(0.95, 0.79, 0.37, 0.14)
			self:SetBackdropBorderColor(0.95, 0.79, 0.37, 0.45)
		end
	end
	return f
end

-- Horizontal progress bar (gold/day or stock meter)
function T.CreateBar(parent, w, h)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(w or 80, h or 6)
	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(C.bronze[1], C.bronze[2], C.bronze[3], 0.14)
	f.bg = bg

	local fill = f:CreateTexture(nil, "ARTWORK")
	fill:SetPoint("TOPLEFT", 0, 0)
	fill:SetPoint("BOTTOMLEFT", 0, 0)
	fill:SetWidth(1)
	fill:SetTexture(WHITE)
	f.fill = fill

	function f:SetValue(frac, mode)
		frac = math.max(0, math.min(1, frac or 0))
		local tw = self:GetWidth() or w or 80
		if tw < 4 then tw = w or 80 end
		local fw = math.max(1, math.floor(tw * frac + 0.5))
		self.fill:SetWidth(fw)
		if frac <= 0.001 then
			self.fill:Hide()
		else
			self.fill:Show()
		end
		if mode == "urgent" then
			if self.fill.SetGradient and CreateColor then
				self.fill:SetGradient("HORIZONTAL", CreateColor(0.79, 0.33, 0.24, 1), CreateColor(0.94, 0.48, 0.38, 1))
			else
				self.fill:SetVertexColor(0.94, 0.42, 0.32, 1)
			end
		elseif mode == "cheap" then
			if self.fill.SetGradient and CreateColor then
				self.fill:SetGradient("HORIZONTAL", CreateColor(0.18, 0.55, 0.38, 1), CreateColor(0.31, 0.82, 0.55, 1))
			else
				self.fill:SetVertexColor(0.31, 0.82, 0.55, 1)
			end
		else
			if self.fill.SetGradient and CreateColor then
				self.fill:SetGradient("HORIZONTAL", CreateColor(0.72, 0.54, 0.29, 1), CreateColor(0.95, 0.79, 0.37, 1))
			else
				self.fill:SetVertexColor(0.95, 0.79, 0.37, 1)
			end
		end
	end
	return f
end

-- Clean dark inset search box
function T.CreateSearchBox(parent, w, h, onChange)
	local box = T.CreateFrame("EditBox", nil, parent)
	box:SetSize(w or 190, h or 24)
	box:SetAutoFocus(false)
	box:SetFontObject(GameFontHighlightSmall)
	box:SetTextInsets(8, 22, 0, 0)
	box:SetTextColor(unpack(C.text))
	T.SkinInset(box)

	local ph = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	ph:SetPoint("LEFT", 8, 0)
	ph:SetText("Search items...")
	ph:SetTextColor(unpack(C.textDark))
	box.placeholder = ph

	local clr = CreateFrame("Button", nil, box)
	clr:SetSize(18, 18)
	clr:SetPoint("RIGHT", -3, 0)
	local clrTxt = clr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	clrTxt:SetPoint("CENTER")
	clrTxt:SetText("x")
	clrTxt:SetTextColor(unpack(C.textMuted))
	clr:Hide()
	clr:SetScript("OnClick", function()
		box:SetText("")
		box:ClearFocus()
	end)

	box:SetScript("OnTextChanged", function(self)
		local txt = self:GetText() or ""
		ph:SetShown(txt == "")
		clr:SetShown(txt ~= "")
		if onChange then onChange(txt) end
	end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	return box
end

-- Circular bubble texture (uses WoW's built-in circular portrait mask for crisp round bubbles!)
function T.CreateCircleTexture(parent, layer, size)
	local tex = parent:CreateTexture(nil, layer or "ARTWORK")
	tex:SetSize(size or 10, size or 10)
	tex:SetTexture(WHITE)
	if parent.CreateMaskTexture and tex.AddMaskTexture then
		local mask = parent:CreateMaskTexture()
		mask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(tex)
		tex:AddMaskTexture(mask)
		tex.circleMask = mask
	end
	return tex
end
