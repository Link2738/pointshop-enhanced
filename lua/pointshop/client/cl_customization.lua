--[[
	pointshop/client/cl_customization.lua
	Item customization, client side: asking the server for an item's saved settings, and
	sending new ones on Apply. The panel itself is vgui/DPointShopItemCustomization.lua.

	Was the client half of lua/autorun/ps_backend_unified.lua.
]]

-- ============================================================================
-- CLIENT WRAPPER FUNCTIONS
-- ============================================================================

-- Request customization data from server
function PS_RequestItemCustomization(itemID, itemType)
    if not itemID or not itemType then return end
    
    net.Start("PS_ItemCustomization_Request")
    PS_WriteItemID(itemID)
    net.WriteUInt(PS_ITEMTYPE[itemType] or 0, 2)
    net.SendToServer()
    
    if PS and PS.Config and PS.Config.Debug then
        print(string.format("[PS UNIFIED CLIENT] Requested customization: type=%s id=%s", 
            itemType, itemID))
    end
end

-- PS_SendPreviewUpdate is gone with the server preview handler. The panel applies a
-- preview to the local player and sends nothing; see the note on the server side.

-- Apply customization (send to server)
function PS_ApplyItemCustomization(itemID, itemType, mods)
    if not itemID or not itemType or not mods then return end
    
    net.Start("PS_ItemCustomization_Update")
    PS_WriteItemID(itemID)
    net.WriteUInt(PS_ITEMTYPE[itemType] or 0, 2)
    net.WriteTable(mods)
    net.SendToServer()
    
    if PS and PS.Config and PS.Config.Debug then
        print(string.format("[PS UNIFIED CLIENT] Applying customization: type=%s id=%s", 
            itemType, itemID))
        PrintTable(mods)
    end
end

-- ============================================================================
-- UNIFIED NETWORK RECEIVERS
-- ============================================================================

-- NOTE: Client-side net.Receive for PS_ItemCustomization_Update is handled by
-- DPointShopItemCustomization.lua to load saved data into the panel UI.
-- Previously had HolsterAndReequip logic here, but removed since customizations
-- now apply immediately without re-equipping.
