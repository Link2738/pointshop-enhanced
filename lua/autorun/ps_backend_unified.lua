-- Unified Item Customization Backend
-- Net handlers, sanitization, and rate limiting for all item customization.
-- Storage is handled by ps_backend_storage.lua (PS_GetCustomization / PS_SetCustomization).

if SERVER then
    -- Unified customization messages
    util.AddNetworkString("PS_ItemCustomization_Update")
    util.AddNetworkString("PS_ItemCustomization_Request")
    util.AddNetworkString("PS_ItemCustomization_Closed")
    -- Accessory broadcast (consumed by ps_client_accessory.lua)
    util.AddNetworkString("PS_AccessoryCustomization_Update")
    -- Playermodel color broadcast (consumed by ps_backend_playermodel.lua client section → now inline)
    util.AddNetworkString("PS_PlayerModelColor_Broadcast")
    
    -- Rate limiting tracking
    local PS_CustomizationRateLimits = {}
    local RATE_LIMIT_DELAY = 0.5  -- seconds between customization updates per player
    local RATE_LIMIT_VIOLATIONS = {}
    local MAX_VIOLATIONS = 10  -- kick after this many violations
    
    -- Server-side sanitization function (mirrors client-side for security)
    -- Global so other server code (e.g. PS_BuyItem's initial-mods path) can reuse it.
    -- A real, finite number or nil.
    --
    -- tonumber accepts "1e400", and the arithmetic below does not reject what comes back.
    -- math.Clamp on a NaN returns NaN, because every comparison against NaN is false, and a
    -- NaN reaching SetBodygroup or SetSkin is undefined behaviour in the engine rather than a
    -- clamped value. inf survives Clamp only when it is the bound, which is its own surprise.
    --
    -- v ~= v is the NaN test: it is the only value that is not equal to itself.
    local function Finite(v)
        local n = tonumber(v)
        if not n then return nil end
        if n ~= n then return nil end
        if n == math.huge or n == -math.huge then return nil end
        return n
    end

    -- A finite number clamped into [lo, hi], or `default` when the input is missing or not
    -- finite. Every numeric customization field goes through this.
    --
    -- Only skin and bodygroups used Finite before. Accessory scale, offset, angle and colour,
    -- trail colour and playermodel colour used tonumber and math.Clamp, which passes NaN
    -- straight through -- so a modified client could save NaN positions that were stored and
    -- broadcast to every player's accessory rendering.
    local function Num(v, default, lo, hi)
        local n = Finite(v)
        if not n then return default end
        return math.Clamp(n, lo, hi)
    end

    -- How many entries the bodygroup loop will look at, whatever the table's size.
    --
    -- The accepted-count cap did not bound the work: an entry that fails validation does not
    -- increment it, so a table of ten thousand invalid keys was walked in full and returned
    -- nothing. The payload cap upstream is on bytes, and a lot of short numeric keys fit in
    -- eight kilobytes.
    local MAX_BODYGROUP_ENTRIES = 128

    -- ITEM is optional and is what turns a type-shaped check into an item-shaped one. Pass it
    -- wherever the item is known, which is everywhere that has an itemID.
    function PS_SanitizeCustomizationData(mods, itemType, ITEM)
        if not mods or type(mods) ~= "table" then return {} end

        -- Upgrade legacy shapes before sanitizing. This addon is distributed, so a
        -- client running an older build can still send offsetX/axis/axisDeg — without
        -- this they'd be dropped by the sanitizer and the player would silently lose
        -- their positioning on save.
        if PS_NormalizeMods then mods = PS_NormalizeMods(mods) end

        local sanitized = {}
        
        if itemType == "accessory" then
            -- Sanitize accessory data
            if mods.scale then
                sanitized.scale = Num(mods.scale, 1, 0.1, 2)
            end

            if mods.offset and type(mods.offset) == "table" then
                sanitized.offset = {
                    Num(mods.offset[1] or mods.offset.x, 0, -30, 30),
                    Num(mods.offset[2] or mods.offset.y, 0, -30, 30),
                    Num(mods.offset[3] or mods.offset.z, 0, -30, 30)
                }
            end

            -- Legacy `rotation`, `axis` and `axisDeg` are deliberately not sanitized
            -- through: nothing reads them any more, so letting them past would just
            -- persist dead keys into new SQL rows.

            if mods.ang and type(mods.ang) == "table" then
                sanitized.ang = {
                    Num(mods.ang[1], 0, -180, 180),
                    Num(mods.ang[2], 0, -180, 180),
                    Num(mods.ang[3], 0, -180, 180)
                }
            end

            if mods.color and type(mods.color) == "table" then
                sanitized.color = {
                    r = Num(mods.color.r or mods.color[1], 255, 0, 255),
                    g = Num(mods.color.g or mods.color[2], 255, 0, 255),
                    b = Num(mods.color.b or mods.color[3], 255, 0, 255),
                    a = Num(mods.color.a or mods.color[4], 255, 0, 255)
                }
            end

            -- Bone override: whitelist known ValveBiped bones only
            if mods.bone and type(mods.bone) == "string" then
                local validBones = {
                    ["ValveBiped.Bip01_Head1"]  = true,
                    ["ValveBiped.Bip01_Spine4"] = true,
                    ["ValveBiped.Bip01_Spine2"] = true,
                    ["ValveBiped.Bip01_Spine"]  = true,
                    ["ValveBiped.Bip01_Pelvis"] = true,
                    ["ValveBiped.Bip01_R_Hand"] = true,
                    ["ValveBiped.Bip01_L_Hand"] = true,
                    ["ValveBiped.Bip01_R_Forearm"] = true,
                    ["ValveBiped.Bip01_L_Forearm"] = true,
                    ["ValveBiped.Bip01_R_UpperArm"] = true,
                    ["ValveBiped.Bip01_L_UpperArm"] = true,
                    ["ValveBiped.Bip01_R_Foot"]  = true,
                    ["ValveBiped.Bip01_L_Foot"]  = true,
                }
                if validBones[mods.bone] then
                    sanitized.bone = mods.bone
                end
            end

        elseif itemType == "playermodel" then
            -- Narrowed by the ITEM where it says something, not just clamped to a type range.
            --
            -- These bounds used to be the item-independent ones below: skin 0-255, bodygroup
            -- id 0-31, value 0-15. Every one of those passes values the model does not have.
            -- A model declaring SkinCount = 2 accepted skin 200; one declaring
            -- ["hair"] = { id = 5, values = { 0 } } accepted hair = 9. The generic range says
            -- what a bodygroup COULD be; the item says what this one may be, and only the item
            -- knows.
            --
            -- The wide bounds stay as the outer limit for an item that declares nothing.
            local skinIn = Finite(mods.skin)
            if skinIn then
                local skin = math.Clamp(math.Round(skinIn), 0, 255)

                local count = ITEM and Finite(ITEM.SkinCount)
                if count then
                    skin = math.Clamp(skin, 0, math.max(0, math.floor(count) - 1))
                end

                sanitized.skin = skin
            end

            if mods.bodygroups and type(mods.bodygroups) == "table" then
                sanitized.bodygroups = {}

                -- What this model actually offers, by id: { [id] = { [value] = true } }.
                -- Absent when the item declares none, and then only the generic range applies.
                local allowed
                if ITEM and type(ITEM.Bodygroups) == "table" then
                    allowed = {}
                    for _, def in pairs(ITEM.Bodygroups) do
                        if type(def) == "table" and def.id and type(def.values) == "table" then
                            local set = {}
                            for _, v in ipairs(def.values) do set[tonumber(v) or -1] = true end
                            allowed[tonumber(def.id)] = set
                        end
                    end
                end

                local count, seen = 0, 0

                for bgID, bgValue in pairs(mods.bodygroups) do
                    -- Bounded on entries LOOKED AT, not entries accepted. An invalid entry
                    -- never incremented the accepted count, so junk was free.
                    seen = seen + 1
                    if seen > MAX_BODYGROUP_ENTRIES then break end
                    if count >= 32 then break end  -- Max 32 bodygroups

                    local id  = Finite(bgID)
                    local val = Finite(bgValue)

                    if id and val and id >= 0 and id < 32 and val >= 0 and val < 16
                        and (not allowed or (allowed[id] and allowed[id][math.floor(val)])) then

                        sanitized.bodygroups[math.floor(id)] = math.floor(val)
                        count = count + 1
                    end
                end
            end
            
            if mods.playercolor and type(mods.playercolor) == "table" then
                sanitized.playercolor = {
                    Num(mods.playercolor[1] or mods.playercolor.r, 255, 0, 255),
                    Num(mods.playercolor[2] or mods.playercolor.g, 255, 0, 255),
                    Num(mods.playercolor[3] or mods.playercolor.b, 255, 0, 255)
                }
            end
        elseif itemType == "trail" then
            -- Sanitize trail data (color only)
            if mods.color and type(mods.color) == "table" then
                sanitized.color = {
                    r = Num(mods.color.r or mods.color[1], 255, 0, 255),
                    g = Num(mods.color.g or mods.color[2], 255, 0, 255),
                    b = Num(mods.color.b or mods.color[3], 255, 0, 255),
                    a = Num(mods.color.a or mods.color[4], 255, 0, 255)
                }
            end
        end
        
        return sanitized
    end
    
    -- Check if player owns the item
    local function PlayerOwnsItem(ply, itemID)
        if not IsValid(ply) or not itemID then return false end
        
        -- Check PS_Items table (PointShop ownership)
        if ply.PS_Items and ply.PS_Items[itemID] then
            return true
        end
        
        -- Check if item exists in global items table
        if PS and PS.Items and PS.Items[itemID] then
            local item = PS.Items[itemID]
            -- Free items can be customized before they are owned, on purpose: a player sets
            -- one up first, and it is ready to use the moment they buy and equip it.
            -- Admin-only items likewise for admins, by the same check the admin tab uses.
            if item.Price == 0 or (item.AdminOnly and PS.Config.CanAccessAdminTab(ply)) then
                return true
            end
        end
        
        return false
    end
    
    -- Check rate limit for player
    local function CheckRateLimit(ply)
        if not IsValid(ply) then return false end
        
        local steamid = ply:SteamID()
        local now = CurTime()
        
        -- Check last update time
        if PS_CustomizationRateLimits[steamid] then
            local timeSince = now - PS_CustomizationRateLimits[steamid]
            if timeSince < RATE_LIMIT_DELAY then
                -- Rate limit violation
                RATE_LIMIT_VIOLATIONS[steamid] = (RATE_LIMIT_VIOLATIONS[steamid] or 0) + 1
                
                if RATE_LIMIT_VIOLATIONS[steamid] >= MAX_VIOLATIONS then
                    print(string.format("[PS SECURITY] Kicking %s for customization spam (%d violations)", 
                        ply:Nick(), RATE_LIMIT_VIOLATIONS[steamid]))
                    ply:Kick("Excessive customization updates. Please don't spam.")
                end
                
                return false
            end
        end
        
        -- Update last update time
        PS_CustomizationRateLimits[steamid] = now
        return true
    end
    
    -- Clean up rate limit data when player disconnects
    hook.Add("PlayerDisconnected", "PS_CleanupRateLimits", function(ply)
        local steamid = ply:SteamID()
        PS_CustomizationRateLimits[steamid] = nil
        -- The request limiter writes under a separate "<steamid>_request" key; clearing
        -- only the bare steamid left that one behind on every disconnect.
        PS_CustomizationRateLimits[steamid .. "_request"] = nil
        RATE_LIMIT_VIOLATIONS[steamid] = nil
    end)
    
    -- ============================================================================
    -- SERVER WRAPPER FUNCTIONS
    -- ============================================================================
    
    -- ============================================================================
    -- UNIFIED NETWORK RECEIVERS
    -- ============================================================================

    -- Receive: Request customization data
    net.Receive("PS_ItemCustomization_Request", function(len, ply)
        if not IsValid(ply) then return end

        -- Light rate limit for requests (less strict than updates)
        local steamid = ply:SteamID()
        local now = CurTime()
        if PS_CustomizationRateLimits[steamid .. "_request"] and
           (now - PS_CustomizationRateLimits[steamid .. "_request"]) < 0.1 then
            return
        end
        PS_CustomizationRateLimits[steamid .. "_request"] = now

        local itemID   = PS_ReadItemID()
        local itemType = PS_ITEMTYPE_REV[net.ReadUInt(2)]
        if not itemID then return end

        local mods = PS_GetCustomization and PS_GetCustomization(ply, itemID) or {}

        net.Start("PS_ItemCustomization_Update")
            PS_WriteItemID(itemID)
            net.WriteUInt(PS_ITEMTYPE[itemType] or 0, 2)
            net.WriteTable(mods or {})
        net.Send(ply)

        if PS and PS.Config and PS.Config.Debug then
            print(string.format("[PS UNIFIED] Sent customization to %s: type=%s id=%s",
                ply:Nick(), itemType, itemID))
        end
    end)

    -- Receive: Apply customization
    net.Receive("PS_ItemCustomization_Update", function(len, ply)
        if not IsValid(ply) then return end

        if len > 65536 then
            print(string.format("[PS SECURITY] Blocked oversized customization packet from %s (%d bytes)",
                ply:Nick(), len))
            return
        end

        if not CheckRateLimit(ply) then
            if PS and PS.Config and PS.Config.Debug then
                print(string.format("[PS SECURITY] Rate limited customization from %s", ply:Nick()))
            end
            return
        end

        local itemID   = PS_ReadItemID()
        local itemType = PS_ITEMTYPE_REV[net.ReadUInt(2)]
        local rawMods  = net.ReadTable()

        if not itemID or not itemType then
            print(string.format("[PS SECURITY] Invalid item type from %s", ply:Nick()))
            return
        end

        if not PlayerOwnsItem(ply, itemID) then
            print(string.format("[PS SECURITY] Player %s tried to customize item they don't own: %s",
                ply:Nick(), itemID))
            return
        end

        local mods = PS_SanitizeCustomizationData(rawMods, itemType, PS.Items and PS.Items[itemID])

        if next(rawMods) ~= nil and next(mods) == nil then
            print(string.format("[PS SECURITY] All customization data was invalid from %s", ply:Nick()))
            return
        end

        -- Save, then re-derive. Both appearance types take the same two steps now.
        --
        -- The playermodel branch used to be a second hand-rolled copy of ApplyModelSettings --
        -- its own SetModel, its own skin and bodygroup loop, and its own three-shape colour
        -- parsing that PS:ReadColorRGB already exists to do. The item base had the original,
        -- this had a transcription of it, and they did not agree.
        --
        -- The preview handler below is a third partial copy -- skin, bodygroup and colour with
        -- no model. It is left alone deliberately: it is transient, it writes nothing, and the
        -- next PS:ApplyAppearance overwrites whatever it did.
        --
        -- One store. The ps_customization table is the only saved copy of an item's modifiers,
        -- and PS_SetCustomization updates PS_Items[id].Modifiers alongside it. Both used to be
        -- written by hand here, and letting them drift is what made a stale row the loadout's
        -- problem.
        if itemType == "accessory" or itemType == "playermodel" then
            PS_SetCustomization(ply, itemID, mods)

            PS:ApplyAppearance(ply)

            if PS and PS.Notify then
                PS:Notify(ply, itemType == "accessory"
                    and "Accessory customization saved and applied."
                    or "Player model customization saved.")
            end

        elseif itemType == "trail" then
            -- PS_ModifyItem calls OnModify and persists via the provider
            if ply.PS_Items and ply.PS_Items[itemID] then
                ply:PS_ModifyItem(itemID, mods)
            end
            if PS and PS.Notify then PS:Notify(ply, "Trail color saved.") end
        end

        if PS and PS.Config and PS.Config.Debug then
            print(string.format("[PS UNIFIED] Saved customization from %s: type=%s id=%s",
                ply:Nick(), itemType, itemID))
            PrintTable(mods)
        end
    end)
    
    -- No preview handler. Customizing is private: the panel previews on the player's own
    -- character on their own client, and the server sees nothing until Apply
    -- (PS_ItemCustomization_Update above). The panel restores the player's original look
    -- itself when it closes without applying.
    --
    -- There used to be a PS_ItemCustomization_PreviewUpdate handler here that applied every
    -- slider move to the player on the SERVER, so everyone watched you try things on -- and
    -- it had no server-side throttle and accepted bodygroups from any owned item, not just
    -- the model being worn.

    -- Receive: Panel closed
    net.Receive("PS_ItemCustomization_Closed", function(len, ply)
        local itemType = PS_ITEMTYPE_REV[net.ReadUInt(2)]
        -- Panel closed - customizations already applied, no action needed
    end)
end

if CLIENT then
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
    
    -- Notify server that panel closed
    function PS_NotifyItemCustomizationClosed(itemType)
        if not itemType then return end
        
        net.Start("PS_ItemCustomization_Closed")
        net.WriteUInt(PS_ITEMTYPE[itemType] or 0, 2)
        net.SendToServer()
    end
    
    -- ============================================================================
    -- UNIFIED NETWORK RECEIVERS
    -- ============================================================================
    
    -- NOTE: Client-side net.Receive for PS_ItemCustomization_Update is handled by
    -- DPointShopItemCustomization.lua to load saved data into the panel UI.
    -- Previously had HolsterAndReequip logic here, but removed since customizations
    -- now apply immediately without re-equipping.
end

if PS and PS.Config and PS.Config.Debug then
    print("[PointShop] Unified customization backend loaded")
end
