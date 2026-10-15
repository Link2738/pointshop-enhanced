--[[
	pointshop/client/vgui/DPointShopItemCustomization_Preview.lua
	The live preview on the local player: enable, apply, disable.
	Part of PSItemCustomizationPanel; moved out of DPointShopItemCustomization.lua (refactor stage 6).
]]

local PANEL = PS._internal.CustomizationPanel
local ClearPreviewOverride = PS._internal.ClearPreviewOverride

-- ============================================================================
-- PREVIEW SYSTEM
-- ============================================================================

function PANEL:EnablePreview()
    if self.previewEnabled then return end
    
    self.previewEnabled = true
    
    local ply = LocalPlayer()
    if not IsValid(ply) then return end
    
    -- Freeze player animations to prevent bone movement (for both types)
    self._originalSequence = ply:GetSequence()
    self._originalCycle = ply:GetCycle()
    self._originalPlaybackRate = ply:GetPlaybackRate()
    
    ply:SetSequence(ply:LookupSequence("idle_all_01") or 0)
    ply:SetCycle(0)
    ply:SetPlaybackRate(0)
    
    if self.itemType == "accessory" then
        -- For accessories: store original modifiers from the customization table
        PS_AccessoryCustomizations = PS_AccessoryCustomizations or {}
        PS_AccessoryCustomizations[ply] = PS_AccessoryCustomizations[ply] or {}
        if self.itemID then
            self._originalModifiers = table.Copy(PS_AccessoryCustomizations[ply][self.itemID] or {})
        end
    elseif self.itemType == "playermodel" then
        -- For playermodels: store original values
        self._originalSkin = ply:GetSkin()
        self._originalBodygroups = {}
        for i = 0, ply:GetNumBodyGroups() - 1 do
            self._originalBodygroups[i] = ply:GetBodygroup(i)
        end
        -- Both channels are captured, because which one holds the player's actual colour
        -- depends on the item. Only the proxy was saved before, so cancelling a preview on
        -- a modulation item restored the proxy's value *as* modulation — a colour the
        -- player had never had.
        self._originalPlayerColor = ply:GetPlayerColor()   -- proxy, normalised Vector
        self._originalRenderColor = ply:GetColor()         -- modulation, Color
    elseif self.itemType == "trail" then
        -- Trails are server-side entities; nothing to preview locally
    end
    
    -- Apply initial preview state
    timer.Simple(0.05, function()
        if IsValid(self) then self:ApplyLivePreview() end
    end)
end

-- Gizmo rendering disabled — using sliders instead
function PANEL:RenderGizmo()
    -- Gizmos removed in favor of intuitive pitch/yaw/roll sliders
end


-- Removed: No longer using dummy models, preview applies directly to real clientside models

function PANEL:ApplyLivePreview()
    if not self.previewEnabled then return end

    -- Don't push preview state out before the server's saved data has landed.
    --
    -- EnablePreview schedules this ~0.25s after the panel opens. If the round trip hasn't
    -- finished by then the controls still hold the values they were constructed with, and
    -- the accessory branch below writes them straight into PS_AccessoryCustomizations and
    -- onto the clientside model — replacing the player's real colour and offsets with the
    -- defaults. _dataReceived is set by SetControlsEnabled, which runs both when the
    -- response arrives and on the 2s timeout, so a silent server still unblocks.
    if not self._dataReceived then return end

    local ply = LocalPlayer()
    if not IsValid(ply) then return end

    if self.itemType == "accessory" then
        -- Accessories: update real accessory modifiers in the customization table (real-time preview)
        local mods = self:GetSliderValues()

        -- Bail if nothing actually changed. Setting a DNumSlider's value makes it and its
        -- DSlider child settle over several frames, and each settle step re-fires
        -- OnValueChanged — loading saved data produced ~65 identical ApplyLivePreview
        -- calls in one second. Deduping here covers every caller rather than trying to
        -- suppress each one individually.
        local sig = string.format("%.4f|%.4f,%.4f,%.4f|%.4f,%.4f,%.4f|%s",
            mods.scale or 1,
            mods.offset[1] or 0, mods.offset[2] or 0, mods.offset[3] or 0,
            mods.ang[1] or 0, mods.ang[2] or 0, mods.ang[3] or 0,
            mods.color and string.format("%d,%d,%d,%d", mods.color.r, mods.color.g, mods.color.b, mods.color.a) or "-")

        if self._lastPreviewSig == sig then return end
        self._lastPreviewSig = sig

        if PS and PS.Config and PS.Config.Debug then
            print("[PS PREVIEW] ApplyLivePreview: ang=" .. tostring(mods.ang[1]) .. "/" .. tostring(mods.ang[2]) .. "/" .. tostring(mods.ang[3]) .. " scale=" .. tostring(mods.scale))
        end
        PS_AccessoryCustomizations = PS_AccessoryCustomizations or {}
        PS_AccessoryCustomizations[ply] = PS_AccessoryCustomizations[ply] or {}
        if self.itemID then
            PS_AccessoryCustomizations[ply][self.itemID] = mods
            
            -- Apply color to the clientside model immediately if it exists
            if mods.color and PS and PS.ClientsideModels and PS.ClientsideModels[ply] then
                local useColor2 = self:UsesColor2()
                
                for k, mdl in pairs(PS.ClientsideModels[ply]) do
                    if IsValid(mdl) and mdl.GetModel and mdl:GetModel() == self.itemModelPath then
                        -- Use PS:ApplyColorToModel for proper color handling
                        local col = mods.color
                        local r = col.r or col[1] or 255
                        local g = col.g or col[2] or 255
                        local b = col.b or col[3] or 255
                        local a = col.a or col[4] or 255
                        PS:ApplyColorToModel(mdl, Color(r, g, b, a), useColor2)
                        break
                    end
                end
            end
        end
    elseif self.itemType == "playermodel" then
        -- Playermodels: apply directly (individual controls do this in callbacks)
        self:ApplyPlayermodelPreview()
    elseif self.itemType == "trail" then
        -- Trails are server-side entities; no live preview possible
    end
end

function PANEL:ApplyPlayermodelPreview()
    -- Individual controls now apply directly to player in their callbacks
    -- This function is mainly for debug logging now
    if PS and PS.Config and PS.Config.Debug then
        local ply = LocalPlayer()
        if IsValid(ply) then
            print("[PS PANEL DEBUG] Current player state:")
            print("  Skin:", ply:GetSkin())
            print("  Bodygroups:", table.Count(self._bodygroupValues or {}))
            if self.colorMixer then
                local col = self.colorMixer:GetColor()
                print("  Color:", col)
            end
        end
    end
end

-- Removed: No longer manually positioning dummy models

function PANEL:DisablePreview(restoreAccessories)
    if restoreAccessories == nil then restoreAccessories = true end
    if not self.previewEnabled then return end
    
    self.previewEnabled = false

    -- Applying: hold the previewed values until the server's arrive. Cancelling: drop them now,
    -- and the originals are put back below.
    ClearPreviewOverride(self._applyingChanges and 2 or 0)

    local ply = LocalPlayer()
    if not IsValid(ply) then return end
    
    if self.itemType == "accessory" then
        -- Restore original accessory modifiers (unless we're applying changes)
        if not self._applyingChanges and self.itemID and self._originalModifiers then
            PS_AccessoryCustomizations = PS_AccessoryCustomizations or {}
            PS_AccessoryCustomizations[ply] = PS_AccessoryCustomizations[ply] or {}
            PS_AccessoryCustomizations[ply][self.itemID] = self._originalModifiers
        end
    elseif self.itemType == "playermodel" then
        -- Restore original player state (unless we're applying changes)
        if not self._applyingChanges and self._originalSkin then
            ply:SetSkin(self._originalSkin)
            
            if self._originalBodygroups then
                for bgID, bgValue in pairs(self._originalBodygroups) do
                    ply:SetBodygroup(bgID, bgValue)
                end
            end
            
            -- Restore from whichever channel actually held this item's colour, through the
            -- same entry point that applied the preview — so the channel that is not being
            -- restored gets cleared rather than being left as the preview left it.
            local useColor2 = self:UsesColor2()
            local original = useColor2 and self._originalPlayerColor or self._originalRenderColor
            if original then
                PS:ApplyColorToPlayer(ply, original, useColor2)
            end
        end
    elseif self.itemType == "trail" then
        -- Nothing to restore for trails (server-side entities)
    end
    
    -- Restore player animations (for both types)
    if self._originalSequence then
        ply:SetSequence(self._originalSequence)
        ply:SetCycle(self._originalCycle or 0)
        ply:SetPlaybackRate(self._originalPlaybackRate or 1)
    end
end

-- Removed: No longer hiding clientside models, we preview on real models now

