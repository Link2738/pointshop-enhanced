--[[
	pointshop/client/vgui/DPointShopItemCustomization_Playermodel.lua
	Playermodel controls: player colour, skin and bodygroup pickers.
	Part of PSItemCustomizationPanel; moved out of DPointShopItemCustomization.lua (refactor stage 6).
]]

local PANEL = PS._internal.CustomizationPanel
local SetPreviewOverride = PS._internal.SetPreviewOverride

-- ============================================================================
-- PLAYERMODEL-SPECIFIC UI
-- ============================================================================

-- The playermodel colour picker. Returns the y below it.
--
-- Not built at all when the gamemode profile says so (showPlayerColor = false), and the
-- controls below move up into its space. Every other use of self.colorMixer already checks
-- it exists, so with no mixer the saved modifications simply carry no playercolor.
function PANEL:CreatePlayerColorPicker(baseX, w, y)
    if not PS:ShowsPlayerColorPicker() then return y end

    local colorLabel = self:AddLabel(self, "Player Color")
    colorLabel:SetPos(baseX, y)
    colorLabel:SetSize(w, 20)
    y = y + 20

    self.colorMixer = self:Add("DColorMixer")
    self.colorMixer:SetPos(baseX, y)
    self.colorMixer:SetSize(w, 120)
    self.colorMixer:SetPalette(true)
    self.colorMixer:SetAlphaBar(false)
    self.colorMixer:SetWangs(true)

    -- Opened before ValueChanged is assigned below, so this SetColor itself cannot apply —
    -- but the cube's delayed re-fire lands a frame or two later, by which time the callback
    -- exists. Held open until the panel has settled, and every later seed reopens it.
    self._colorSeeding = true
    self.colorMixer:SetColor(Color(255, 255, 255))
    timer.Simple(0.2, function()
        -- Must close on its own. A panel whose saved data never arrives is never seeded
        -- again, and leaving the window open would swallow the user's own input.
        if IsValid(self) then self._colorSeeding = false end
    end)

    self.colorMixer.ValueChanged = function()
        local ply = LocalPlayer()
        if IsValid(ply) then
            -- Seeding the mixer programmatically also fires this, and not only once: the
            -- colour cube re-fires a frame or two later with a value taken from its knob
            -- position rather than from what was set. Applying that would overwrite the
            -- player's real colour with one nobody picked. See SetMixerColorQuiet.
            if self._colorSeeding then return end

            local col = self.colorMixer:GetColor()

            -- DColorMixer fires ValueChanged continuously while the mouse is held, even
            -- when the cursor hasn't moved. A single drag produced ~90 of these, the last
            -- ~25 all carrying the identical colour — each one redoing SetColor,
            -- SetPlayerColor and a net send for no visible change. Bail if nothing moved.
            local last = self._lastPreviewColor
            if last and last.r == col.r and last.g == col.g and last.b == col.b then
                return
            end
            self._lastPreviewColor = { r = col.r, g = col.g, b = col.b }

            -- Check if this item uses Color2Proxy
            local useColor2 = self:UsesColor2()

            if PS and PS.Config and PS.Config.Debug then
                print(string.format("[PS COLOR DEBUG] PREVIEW colorMixer -> R=%d G=%d B=%d useColor2=%s itemID=%s", col.r, col.g, col.b, tostring(useColor2), tostring(self.itemID)))
            end

            -- Both channels written in one place. This block used to carry its own copy of
            -- the branch, which is how the preview could disagree with what Apply produced.
            PS:ApplyColorToPlayer(ply, col, useColor2)


            if PS and PS.Config and PS.Config.Debug then
                print(string.format("[PS PREVIEW] Color changed: R=%d G=%d B=%d UseColor2=%s", 
                    col.r, col.g, col.b, tostring(useColor2)))
            end
            
            -- Local only. The server sees nothing until Apply (see PS_ApplyItemCustomization).
        end
    end
    return y + 130
end

function PANEL:CreatePlayermodelControls()
    local baseX, w = self:GetContentColumn()
    local y = self:CreatePlayerColorPicker(baseX, w, self.ContentY)

    -- Scrollable area for bodygroups and skin
    local scrollPanel = self:Add("DScrollPanel")
    scrollPanel:SetPos(baseX, y)
    scrollPanel:SetSize(w, 200)
    self.bodygroupScroll = scrollPanel
    
    local scrollY = 0
    
    -- Skin slider
    local skinLabel = self:AddLabel(scrollPanel, "Skin")
    skinLabel:SetPos(5, scrollY)
    skinLabel:SetSize(w - 10, 20)
    scrollY = scrollY + 20

    -- Skin buttons will be created dynamically in SetItem()
    self.skinButtons = {}
    self._skinValue = 0

    -- Bodygroup buttons will be created dynamically in SetItem()
    self.bodygroupButtons = {}
    self._bodygroupValues = {}
    self._bodygroupScrollY = scrollY
    
    y = y + 210

    -- Camera controls
    self.cameraRotationSlider = self:Add("DNumSlider")
    self.cameraRotationSlider:SetText("Camera Rotation")
    self.cameraRotationSlider.Label:SetTextColor(PS.Theme.Text)
    self.cameraRotationSlider:SetPos(baseX, y)
    self.cameraRotationSlider:SetSize(w, 24)
    self.cameraRotationSlider:SetMin(0)
    self.cameraRotationSlider:SetMax(360)
    self.cameraRotationSlider:SetDecimals(1)
    self.cameraRotationSlider:SetValue(0)
    y = y + 30

    self.cameraYSlider = self:Add("DNumSlider")
    self.cameraYSlider:SetText("Camera Y")
    self.cameraYSlider.Label:SetTextColor(PS.Theme.Text)
    self.cameraYSlider:SetPos(baseX, y)
    self.cameraYSlider:SetSize(w, 24)
    self.cameraYSlider:SetMin(-100)
    self.cameraYSlider:SetMax(100)
    self.cameraYSlider:SetDecimals(1)
    self.cameraYSlider:SetValue(0)
    y = y + 30

    self.cameraZoomSlider = self:Add("DNumSlider")
    self.cameraZoomSlider:SetText("Camera Zoom")
    self.cameraZoomSlider.Label:SetTextColor(PS.Theme.Text)
    self.cameraZoomSlider:SetPos(baseX, y)
    self.cameraZoomSlider:SetSize(w, 24)
    self.cameraZoomSlider:SetMin(20)
    self.cameraZoomSlider:SetMax(300)
    self.cameraZoomSlider:SetDecimals(0)
    self.cameraZoomSlider:SetValue(self.orbitRadius)
    y = y + 35

    self:BindCameraSliders()

    -- Store Y position for buttons
    self._controlsEndY = y

    -- Disable all controls initially (waiting for server data)
    self:SetControlsEnabled(false)
end

-- The entity whose bodygroups and skins this panel is describing.
--
-- The ITEM's model, not the player's. Reading them off LocalPlayer() only ever worked when
-- the item was already equipped AND the model had finished applying, and the caller was
-- guessing at that second part with a 0.1s timer. Open Modify on a playermodel you are not
-- currently wearing and it found nothing, so the buttons never appeared.
--
-- A no-draw ClientsideModel is the cheapest way to ask a model about itself. It exists only
-- for the length of this function.
function PANEL:WithItemModel(fn)
    local path = self.itemModelPath

    -- Accessories and anything without its own model still describe the player.
    if self.itemType ~= "playermodel" or not path or path == "" then
        local ply = LocalPlayer()
        if not IsValid(ply) then return end
        return fn(ply)
    end

    local probe = ClientsideModel(path, RENDERGROUP_OTHER)
    if not IsValid(probe) then
        -- Bad or unmounted model path. Fall back rather than showing nothing.
        local ply = LocalPlayer()
        if not IsValid(ply) then return end
        return fn(ply)
    end

    probe:SetNoDraw(true)

    local ok, err = pcall(fn, probe)
    probe:Remove()

    if not ok then error(err) end
end

function PANEL:CreateBodygroupButtons()
    if not self.bodygroupScroll then return end

    self:WithItemModel(function(ent) self:_BuildBodygroupButtons(ent) end)
end

function PANEL:_BuildBodygroupButtons(ent)
    if not IsValid(ent) then return end

    -- Clear existing skin buttons
    if self.skinButtons then
        for _, btn in pairs(self.skinButtons) do
            if IsValid(btn) then btn:Remove() end
        end
    end
    self.skinButtons = {}

    -- COUNTS come from `ent`, which is the item's model. The current VALUE comes from the
    -- player, and only when they are actually wearing this model — a probe model's skin is
    -- always 0, so taking it from there would silently reset the selection to 0 every time
    -- the panel opened.
    --
    -- Pending saved data overwrites this a moment later where it exists; this is the value
    -- shown until then.
    local ply = LocalPlayer()
    if IsValid(ply) and ply:GetModel() == ent:GetModel() then
        self._skinValue = ply:GetSkin() or 0
    else
        self._skinValue = self._skinValue or 0
    end

    -- Create skin buttons
    local skinMax = ent:SkinCount() - 1
    if self._itemSkinCount and self._itemSkinCount > 0 then
        skinMax = math.max(skinMax, self._itemSkinCount - 1)
    end
    if skinMax < 0 then skinMax = 0 end

    if skinMax > 0 then
        local skinLabel = self:AddLabel(self.bodygroupScroll, "Skin")
        skinLabel:SetPos(5, 0)
        skinLabel:SetSize(self.bodygroupScroll:GetWide() - 30, 20)

        local w = self.bodygroupScroll:GetWide() - 30
        local count = skinMax + 1
        local buttonWidth = (w - 5 * (count - 1)) / count

        for val = 0, skinMax do
            local btn = self.bodygroupScroll:Add("DButton")
            btn:SetText(tostring(val))
            btn:SetPos(5 + (buttonWidth + 5) * val, 20)
            btn:SetSize(buttonWidth, 25)

            btn.DoClick = function()
                self._skinValue = val
                SetPreviewOverride("skin", nil, val)
                local ply = LocalPlayer()
                if IsValid(ply) then
                    ply:SetSkin(val)
                end
                self:UpdateSkinButtonVisuals()
            end

            btn.Paint = function(panel, pw, ph)
                PS.Theme.PaintSelectable(panel, pw, ph, self._skinValue == val, PS.Theme.Selectable.Value)
            end

            self.skinButtons[val] = btn
        end
    end

    -- Clear existing bodygroup controls
    if self.bodygroupButtons then
        for _, buttonGroup in pairs(self.bodygroupButtons) do
            for _, btn in pairs(buttonGroup) do
                if IsValid(btn) then btn:Remove() end
            end
        end
    end
    self.bodygroupButtons = {}
    self._bodygroupValues = {}

    local scrollY = skinMax > 0 and 50 + ((math.floor(skinMax / 4) + 1) * 30) or self._bodygroupScrollY or 60
    local w = self.bodygroupScroll:GetWide() - 30
    
    -- Create buttons for each bodygroup
    for bgID = 0, ent:GetNumBodyGroups() - 1 do
        local count = ent:GetBodygroupCount(bgID)
        if count > 1 then
            local name = ent:GetBodygroupName(bgID)
            
            local label = self:AddLabel(self.bodygroupScroll, name)
            label:SetPos(5, scrollY)
            label:SetSize(w, 20)
            scrollY = scrollY + 20
            
            self.bodygroupButtons[bgID] = {}
            self._bodygroupValues[bgID] = 0
            
            -- Create a button for each value
            local buttonWidth = (w - 5 * (count - 1)) / count
            for val = 0, count - 1 do
                local btn = self.bodygroupScroll:Add("DButton")
                btn:SetText(tostring(val))
                btn:SetPos(5 + (buttonWidth + 5) * val, scrollY)
                btn:SetSize(buttonWidth, 25)
                
                btn.DoClick = function()
                    -- Update stored value
                    self._bodygroupValues[bgID] = val
                    SetPreviewOverride("bodygroup", bgID, val)

                    -- Apply to player immediately
                    local ply = LocalPlayer()
                    if IsValid(ply) then
                        ply:SetBodygroup(bgID, val)
                        
                        -- Force visual refresh
                        ply:InvalidateBoneCache()
                        ply:SetupBones()
                    end
                    
                    -- Update button visuals
                    self:UpdateBodygroupButtonVisuals(bgID)
                    
                    if PS and PS.Config and PS.Config.Debug then
                        print(string.format("[PS PANEL DEBUG] Button click: Set bodygroup %d to %d (result: %d)", 
                            bgID, val, ply:GetBodygroup(bgID)))
                    end
                end
                
                btn.Paint = function(panel, w, h)
                    PS.Theme.PaintSelectable(panel, w, h, self._bodygroupValues[bgID] == val, PS.Theme.Selectable.Value)
                end
                
                self.bodygroupButtons[bgID][val] = btn
            end
            
            scrollY = scrollY + 30
        end
    end
    
    if PS and PS.Config and PS.Config.Debug then
        print(string.format("[PS PANEL DEBUG] Created button groups for %d bodygroups", table.Count(self.bodygroupButtons)))
    end
    
    -- Check for pending saved data (data that arrived before panel was created)
    local pendingKey = self.itemType .. "_" .. self.itemID
    local mods = self._pendingSavedData or PS_PendingCustomizationData[pendingKey]
    
    if mods then
        if PS and PS.Config and PS.Config.Debug then
            print("[PS PANEL DEBUG] Applying pending saved data to newly created buttons")
            print("  Source:", self._pendingSavedData and "panel-local" or "global")
        end
        
        -- Clear both sources
        self._pendingSavedData = nil
        PS_PendingCustomizationData[pendingKey] = nil
        
        -- Apply skin
        if mods.skin then
            self._skinValue = mods.skin
            local ply = LocalPlayer()
            if IsValid(ply) then
                ply:SetSkin(mods.skin)
            end
            self:UpdateSkinButtonVisuals()
        end
        
        -- Apply bodygroups
        if mods.bodygroups then
            for bgID, bgValue in pairs(mods.bodygroups) do
                self._bodygroupValues[bgID] = bgValue
                local ply = LocalPlayer()
                if IsValid(ply) then
                    ply:SetBodygroup(bgID, bgValue)
                    ply:InvalidateBoneCache()
                    ply:SetupBones()
                end
                self:UpdateBodygroupButtonVisuals(bgID)
            end
        end
        
        -- Apply player color
        if mods.playercolor and self.colorMixer then
            local pc = mods.playercolor
            self:SetMixerColorQuiet(Color(
                pc[1] or pc.r or 255,
                pc[2] or pc.g or 255,
                pc[3] or pc.b or 255
            ))
            local ply = LocalPlayer()
            if IsValid(ply) then
                -- Was an unconditional SetPlayerColor with no path branch at all, so
                -- loading saved data pushed the colour into the proxy channel even for a
                -- modulation item — landing it where that model does not render it while
                -- leaving modulation untouched.
                PS:ApplyColorToPlayer(ply, pc, self:UsesColor2())
            end
        else
            -- No saved colour for this item. Show what the player is actually wearing
            -- rather than the white the mixer was constructed with.
            self:SeedColorMixerFromPlayer()
        end
    end
end

function PANEL:UpdateBodygroupButtonVisuals(bgID)
    if not self.bodygroupButtons or not self.bodygroupButtons[bgID] then return end

    -- Just trigger a repaint - the Paint function checks _bodygroupValues
    for _, btn in pairs(self.bodygroupButtons[bgID]) do
        if IsValid(btn) then
            btn:InvalidateLayout(true)
        end
    end
end

function PANEL:UpdateSkinButtonVisuals()
    if not self.skinButtons then return end

    -- Just trigger a repaint - the Paint function checks _skinValue
    for _, btn in pairs(self.skinButtons) do
        if IsValid(btn) then
            btn:InvalidateLayout(true)
        end
    end
end

