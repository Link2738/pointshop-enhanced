--[[
	pointshop/client/vgui/DPointShopItemCustomization_Net.lua
	Saved settings from the server, routed to the open panel or held until one opens.
	Part of PSItemCustomizationPanel; moved out of DPointShopItemCustomization.lua (refactor stage 6).
]]

-- ============================================================================
-- NET RECEIVER FOR LOADING SAVED DATA
-- ============================================================================

if CLIENT then
    net.Receive("PS_ItemCustomization_Update", function()
        local itemID = PS_ReadItemID()
        local itemType = PS_ITEMTYPE_REV[net.ReadUInt(2)]
        local mods = net.ReadTable()
        
        if PS and PS.Config and PS.Config.Debug then
            print("[PS Unified Panel] Received saved data:", itemID, itemType)
            PrintTable(mods)
        end
        
        -- Find the panel instance that matches this item
        local foundPanel = false
        
        if PS and PS.Config and PS.Config.Debug then
            print(string.format("[PS PANEL DEBUG] Looking for panel: itemID='%s' itemType='%s'", itemID, itemType))
            print("[PS PANEL DEBUG] Active panels:", PS_ActiveCustomizationPanels and #PS_ActiveCustomizationPanels or 0)
        end
        
        -- Check our tracked panels first
        if PS_ActiveCustomizationPanels then
            for _, v in ipairs(PS_ActiveCustomizationPanels) do
                if IsValid(v) and v.itemID == itemID and v.itemType == itemType then
                    foundPanel = true
                    -- Apply data to controls based on type
                    if itemType == "accessory" then
                        -- Apply accessory slider values
                        if mods then
                            if mods.offset then
                                if v.offsetXSlider then v.offsetXSlider:SetValue(mods.offset.x or mods.offset[1] or 0) end
                                if v.offsetYSlider then v.offsetYSlider:SetValue(mods.offset.y or mods.offset[2] or 0) end
                                if v.offsetZSlider then v.offsetZSlider:SetValue(mods.offset.z or mods.offset[3] or 0) end
                            end
                            
                            -- Handle rotation/angle data — load all three independently
                            if mods.ang then
                                if v.pitchSlider then v.pitchSlider:SetValue(mods.ang[1] or 0) end
                                if v.yawSlider then v.yawSlider:SetValue(mods.ang[2] or 0) end
                                if v.rollSlider then v.rollSlider:SetValue(mods.ang[3] or 0) end
                            end
                            
                            if mods.scale and v.scaleSlider then
                                v.scaleSlider:SetValue(mods.scale or 1)
                            end
                            
                            -- Load color if present
                            if mods.color and v.accessoryColorMixer then
                                local col = mods.color
                                local r = col.r or col[1] or 255
                                local g = col.g or col[2] or 255
                                local b = col.b or col[3] or 255
                                local a = col.a or col[4] or 255
                                v.accessoryColorMixer:SetColor(Color(r, g, b, a))
                            end
                            
                            if PS and PS.Config and PS.Config.Debug then
                                print("[PS PANEL DEBUG] Applied accessory saved data to sliders")
                            end
                        end
                        
                        -- Update _originalModifiers to match server-confirmed state
                        -- so closing without applying reverts to server data, not pre-panel state
                        timer.Simple(0, function()
                            if IsValid(v) then
                                v._originalModifiers = v:GetSliderValues()
                                if PS and PS.Config and PS.Config.Debug then
                                    print("[PS PANEL DEBUG] Updated _originalModifiers to server-saved state")
                                end
                            end
                        end)
                        
                        -- Enable controls now that data has arrived
                        v:SetControlsEnabled(true)
                    elseif itemType == "playermodel" then
                        -- Apply playermodel values
                        if mods then
                            if PS and PS.Config and PS.Config.Debug then
                                print("[PS PANEL DEBUG] Applying playermodel saved data...")
                                print("  skinSlider exists:", v.skinSlider ~= nil)
                                print("  colorMixer exists:", v.colorMixer ~= nil)
                                print("  _bodygroupValues exists:", v._bodygroupValues ~= nil)
                                print("  bodygroupButtons exists:", v.bodygroupButtons ~= nil)
                                print("  bodygroupButtons count:", v.bodygroupButtons and table.Count(v.bodygroupButtons) or 0)
                            end
                            
                            -- Apply skin through the button system
                            if mods.skin and v.skinButtons then
                                v._skinValue = mods.skin
                                local ply = LocalPlayer()
                                if IsValid(ply) then
                                    ply:SetSkin(mods.skin)
                                end
                                v:UpdateSkinButtonVisuals()
                                if PS and PS.Config and PS.Config.Debug then
                                    print("[PS PANEL DEBUG] Applied skin:", mods.skin)
                                end
                            end
                            
                            -- Apply bodygroups (or store as pending if buttons don't exist yet)
                            if mods.bodygroups then
                                if v._bodygroupValues and v.bodygroupButtons and table.Count(v.bodygroupButtons) > 0 then
                                    -- Buttons exist, apply now
                                    for bgID, bgValue in pairs(mods.bodygroups) do
                                        v._bodygroupValues[bgID] = bgValue
                                        local ply = LocalPlayer()
                                        if IsValid(ply) then
                                            ply:SetBodygroup(bgID, bgValue)
                                            
                                            -- Force visual refresh
                                            ply:InvalidateBoneCache()
                                            ply:SetupBones()
                                            
                                        end
                                        v:UpdateBodygroupButtonVisuals(bgID)
                                    end
                                    
                                    if PS and PS.Config and PS.Config.Debug then
                                        print("[PS PANEL DEBUG] Applied bodygroups to existing buttons")
                                    end
                                else
                                    -- Buttons don't exist yet, store for later
                                    v._pendingSavedData = mods
                                    if PS and PS.Config and PS.Config.Debug then
                                        print("[PS PANEL DEBUG] Buttons not ready yet, storing saved data as pending")
                                    end
                                end
                            end
                            
                            -- Apply player color
                            if mods.playercolor and v.colorMixer then
                                local pc = mods.playercolor
                                v:SetMixerColorQuiet(Color(
                                    pc[1] or pc.r or 255,
                                    pc[2] or pc.g or 255,
                                    pc[3] or pc.b or 255
                                ))
                                local ply = LocalPlayer()
                                if IsValid(ply) then
                                    -- Same fix as the pending-data path above: this was an
                                    -- unconditional SetPlayerColor with no path branch.
                                    PS:ApplyColorToPlayer(ply, pc, v:UsesColor2())
                                    if PS and PS.Config and PS.Config.Debug then
                                        print("[PS PANEL DEBUG] Applied playercolor:", pc[1], pc[2], pc[3])
                                    end
                                end
                            else
                                -- No saved colour for this item. Show what the player is
                                -- actually wearing rather than the mixer's default white.
                                v:SeedColorMixerFromPlayer()
                            end
                        end
                        
                        -- Enable controls now that data has arrived
                        v:SetControlsEnabled(true)
                    elseif itemType == "trail" then
                        -- Apply saved trail color to mixer
                        if mods and mods.color and v.trailColorMixer then
                            local col = mods.color
                            v.trailColorMixer:SetColor(Color(
                                col.r or col[1] or 255,
                                col.g or col[2] or 255,
                                col.b or col[3] or 255
                            ))
                        end
                        -- Enable controls now that data has arrived
                        v:SetControlsEnabled(true)
                    end
                    
                    -- Apply live preview after loading data
                    timer.Simple(0.1, function()
                        if IsValid(v) then
                            v:ApplyLivePreview()
                        end
                    end)
                    
                    break
                end
            end
        end
        
        if not foundPanel then
            local key = itemType .. "_" .. itemID
            if table.Count(PS_PendingCustomizationData) > 32 then
                PS_PendingCustomizationData = {}
            end
            PS_PendingCustomizationData[key] = mods
            
            if PS and PS.Config and PS.Config.Debug then
                print("[PS PANEL DEBUG] Panel not found yet - storing data globally for:", itemID, itemType)
            end
        end
    end)
end
