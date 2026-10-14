if SERVER then
    AddCSLuaFile()
    -- Network strings are registered by ps_backend_accessory.lua
    -- No need to duplicate util.AddNetworkString here
end

local BASE = {}

function BASE:ApplyAccessorySettings(ply, modifications)
    if modifications then
        ply._AccessoryModifications = ply._AccessoryModifications or {}
        ply._AccessoryModifications[self.Model] = modifications
        -- Also populate player's PS_Items modifiers cache on the client so
        -- clientside recreation (PS_AddClientsideModel) can read the item data
        -- immediately when re-equipping after a holster+reequip cycle.
        if CLIENT then
            ply.PS_Items = ply.PS_Items or {}
            local key = self.ID or self.Model
            ply.PS_Items[key] = ply.PS_Items[key] or {}
            ply.PS_Items[key].Modifiers = modifications
        end
    end
end

if CLIENT then
    PS_AccessoryCustomizations = PS_AccessoryCustomizations or {}

    -- PS_RequestApplyAccessoryCustomization lived here too, with PS_SendAccessoryCustomization in
    -- what is now cl_accessory_sync.lua. Both sent PS_AccessoryCustomization_Update to the server, which
    -- has no receiver for it -- that message only runs server to client -- and nothing called
    -- either. Customization is sent with PS_ItemCustomization_Update (sv_customization.lua).

    -- PS_RequestAccessoryCustomization lived here and was dead in three ways at once: the
    -- net message it sent, PS_AccessoryCustomization_Request, was never registered with
    -- util.AddNetworkString; no server handler ever received it; and nothing anywhere called
    -- the function. It could only have errored on the net.Start.
    --
    -- Removed rather than registered. Adding the string would have made a message with no
    -- receiver look supported, and the next person to call this would get silence instead of
    -- an error, which is the worse failure.

    concommand.Add("ps_dump_local_accessories", function()
        print("[ps_dump_local_accessories] PS_AccessoryCustomizations:")
        PS_AccessoryCustomizations = PS_AccessoryCustomizations or {}
        PrintTable(PS_AccessoryCustomizations)
    end)

    -- Client-side lookup keyed by itemID (matches the broadcast key post-migration).
    --
    -- What the server last sent for this player's item, else the item's defaults -- the owner's
    -- override, else the item file (PS_GetItemDefault) -- the same order the server resolves in.
    -- Without the fallback an item nobody had synced (the shop's hover preview of something not
    -- worn) had no settings at all and drew at the bone's origin.
    function PS_GetCustomization(ply, itemID)
        PS_AccessoryCustomizations = PS_AccessoryCustomizations or {}
        if not ply or not itemID then return nil end
        local synced = PS_AccessoryCustomizations[ply] and PS_AccessoryCustomizations[ply][itemID]
        if synced then return synced end
        return PS_GetItemDefault and PS_GetItemDefault(itemID) or nil
    end

    function BASE:Modify(ply, modifications)
        if CLIENT then
            local panel = PS.UI.Open("PSItemCustomizationPanel")
            panel:SetItem(self)  -- Pass entire item so panel can detect TYPE and load saved data
            if PS and PS.ToggleMenu then PS:ToggleMenu() end
        end
    end
end

-- OnEquip and OnHolster PERSIST. They no longer create or remove the clientside model.
--
-- See the matching note on the playermodel base: welding "apply" to "persist" is what made
-- the loadout system need a second copy of the apply half. The model is put on and taken off
-- by PS:ApplyAppearance, which is the only thing that knows the whole set.

-- Nothing to do: equipping an accessory saves nothing and shows nothing by itself.
--
-- It used to look the item's settings up and write them into the player's row. For an item the
-- player never customized, the lookup returns the item's defaults -- the owner's override at that
-- moment -- so the first equip froze those defaults into the player's own settings, and an
-- owner's later tuning never reached anyone who had already equipped the item. A player's row
-- now only ever holds settings they chose (Apply in the customization panel, or settings staged
-- before buying); everything else resolves to the current defaults when it is drawn.
--
-- Showing it is PS:ApplyAppearance's, which the equip path calls afterwards.
function BASE:OnEquip(ply, modifications)
end

function BASE:OnHolster(ply)
end

-- A finite number, or `default`. The second line of defence behind the server's sanitizer:
-- this is where customization values actually reach the engine, on every client, every frame
-- an accessory is drawn. A NaN or inf that got past the sanitizer -- a row saved before it
-- checked, or a path that skips it -- falls back to the neutral value instead of reaching
-- SetModelScale or the position maths.
local function Safe(v, default)
    local n = tonumber(v)
    if not n or n ~= n or n == math.huge or n == -math.huge then return default end
    return n
end

function BASE:ModifyClientsideModel(ply, model, pos, ang, modifications)
    if not modifications and PS_GetCustomization then
        modifications = PS_GetCustomization(ply, self.ID)
    end
    local scale = Safe(modifications and modifications.scale, 1)
    model:SetModelScale(scale, 0)

    -- Apply offset and angle modifications if present
    if modifications then
        -- offset is a table {x,y,z} or a Vector. The legacy offsetX/offsetY/offsetZ
        -- triple is no longer supported — item files and stored data are all on the
        -- table form.
        local off = modifications.offset
        local ox, oy, oz = 0, 0, 0
        if off then
            if type(off) == "table" then
                ox = Safe(off[1], 0)
                oy = Safe(off[2], 0)
                oz = Safe(off[3], 0)
            elseif isvector(off) then
                ox, oy, oz = Safe(off.x, 0), Safe(off.y, 0), Safe(off.z, 0)
            end
        end

        -- Rotation is an `ang` table {pitch, yaw, roll} or an Angle. The old
        -- axis + axisDeg pair and the scalar `rotation` yaw are gone.
        local ap, ay, ar = 0, 0, 0
        if modifications.ang then
            local aang = modifications.ang
            if type(aang) == "table" then
                ap = Safe(aang[1], 0)
                ay = Safe(aang[2], 0)
                ar = Safe(aang[3], 0)
            elseif isangle(aang) then
                ap, ay, ar = Safe(aang.p, 0), Safe(aang.y, 0), Safe(aang.r, 0)
            end
        end

        -- apply ang offsets
        ang:RotateAroundAxis(ang:Right(), ap)
        ang:RotateAroundAxis(ang:Up(), ay)
        ang:RotateAroundAxis(ang:Forward(), ar)

        -- compute final position using transformed ang
        local finalPos = pos + ang:Forward() * ox + ang:Right() * oy + ang:Up() * oz
        pos = finalPos
        
        -- Apply color from modifications using PS:ApplyColorToModel
        if CLIENT and modifications.color then
            local col = modifications.color
            local r = Safe(col.r or col[1], 255)
            local g = Safe(col.g or col[2], 255)
            local b = Safe(col.b or col[3], 255)
            local a = Safe(col.a or col[4], 255)
            local useColor2 = self.UseColor2Proxy or false
            PS:ApplyColorToModel(model, Color(r, g, b, a), useColor2)
        end
    end

    return model, pos, ang
end

function BASE:OnModify(ply, modifications)
    -- Nothing saved here on the server. PS_ModifyItem, the only caller, has already saved the
    -- merged settings before calling this, and applies the appearance afterwards. This used to
    -- save again, from a lookup that falls back to the item's defaults -- the same freeze as the
    -- old OnEquip (see above).
    if CLIENT then
        if IsValid(ply) then self:ApplyAccessorySettings(ply, modifications) end
    end
end

if CLIENT then
    -- Refresh the clientsided model for this accessory on the given player by
    -- performing the minimal remove+recreate sequence the equip/holster flow uses.
    -- This intentionally calls the client's PS_Add/Remove helpers to keep behavior
    -- consistent with the rest of the system while allowing callers to trigger
    -- a local refresh without invoking full equip/holster logic.
    function BASE:RefreshClientsideModel(ply)
        if not IsValid(ply) then return end
        pcall(function()
            if ply.PS_RemoveClientsideModel then
                pcall(function() ply:PS_RemoveClientsideModel(self.ID) end)
            end
            timer.Simple(0.15, function()
                if not IsValid(ply) then return end
                if ply.PS_AddClientsideModel then
                    pcall(function() ply:PS_AddClientsideModel(self.ID) end)
                end
            end)
        end)
    end
end

-- Holster the accessory then re-equip it after a short delay. This is useful for
-- forcing a full clientsided-model refresh that uses server-authoritative data.
function BASE:HolsterAndReequip(ply)
    pcall(function()
        if not IsValid(ply) then return end
        -- Call holster immediately
        pcall(function() self:OnHolster(ply) end)
        -- Re-equip after a short delay so server updates and clientside model recreation happen
        timer.Simple(1, function()
            if not IsValid(ply) then return end
            -- Try to obtain server-authoritative modifications to pass into OnEquip so
            -- the client recreates the clientsided model using authoritative data.
            local mods = nil
            if PS_GetCustomization then
                pcall(function() mods = PS_GetCustomization(ply, self.ID) end)
            end
            -- Fallback to player's PS_Items if net.Receive populated it
            if not mods and ply and ply.PS_Items and self.ID and ply.PS_Items[self.ID] and ply.PS_Items[self.ID].Modifiers then
                mods = ply.PS_Items[self.ID].Modifiers
            end
            pcall(function() self:OnEquip(ply, mods) end)
        end)
    end)
end

return BASE
