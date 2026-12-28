-- Minimap: Draggable gold-coin minimap button to open UmbralMarket.
local _, NS = ...
local MM = {}
NS.Minimap = MM

local function UpdatePos(btn)
	local angle = math.rad((NS.db and NS.db.minimap and NS.db.minimap.angle) or 240)
	local r = ((Minimap and Minimap:GetWidth()) or 140) / 2 + 6
	btn:ClearAllPoints()
	btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

function MM:Init()
	if self.button or not Minimap then return end
	local b = CreateFrame("Button", "UmbralMarketMinimapButton", Minimap)
	self.button = b
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local overlay = b:CreateTexture(nil, "OVERLAY")
	overlay:SetSize(53, 53)
	overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	overlay:SetPoint("TOPLEFT")

	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(20, 20)
	bg:SetPoint("CENTER")
	bg:SetColorTexture(0.08, 0.06, 0.04, 0.95)

	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(18, 18)
	icon:SetPoint("CENTER")
	icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	b:SetScript("OnClick", function(_, btn)
		if btn == "RightButton" then
			NS.UI:ShowTab("raid")
		else
			NS.UI:Toggle()
		end
	end)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			cx, cy = cx / scale, cy / scale
			local deg = math.deg(math.atan2(cy - my, cx - mx))
			NS.db.minimap.angle = deg
			UpdatePos(self)
		end)
	end)
	b:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("|cfff3c95fTradewind|r")
		GameTooltip:AddLine("Unofficial WoW Forever market dashboard", 0.85, 0.80, 0.70)
		GameTooltip:AddLine("Left-click: toggle Tradewind (/tradewind)", 1, 1, 1)
		GameTooltip:AddLine("Right-click: open Raid Guide", 0.9, 0.85, 0.7)
		GameTooltip:AddLine("Drag: move button", 0.7, 0.7, 0.7)
		local meta = NS.Engine and NS.Engine.meta
		if meta and (meta.scanned or meta.ts) then
			GameTooltip:AddLine("Data synced " .. NS.FormatAgo(meta.scanned or meta.ts), 0.4, 0.85, 0.55)
		end
		GameTooltip:AddLine("Data by Umbral Market", 0.78, 0.64, 0.42)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)

	UpdatePos(b)
	self:ApplyVisibility()
end

-- v1.1.0 setting: showMinimap (Settings tab) shows / hides the minimap button immediately.
function MM:ApplyVisibility()
	local b = self.button
	if not b then return end
	local show = true
	if NS.GetSetting and NS.GetSetting("showMinimap") == false then show = false end
	if NS.db and NS.db.minimap and NS.db.minimap.hide then show = false end
	if show then b:Show() else b:Hide() end
end
