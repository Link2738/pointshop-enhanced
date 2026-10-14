-- Unified customization storage backend.
-- Single SQL table keyed by (steamid, item_id) for all item types.
-- Replaces ps_backend_accessory.lua and ps_backend_playermodel.lua.

if not SERVER then return end

util.AddNetworkString("PS_Customization_PING")
util.AddNetworkString("PS_Customization_PONG")

if not sql.TableExists("ps_customization") then
    sql.Query([[CREATE TABLE ps_customization (
        steamid TEXT NOT NULL,
        item_id TEXT NOT NULL,
        mods    TEXT NOT NULL,
        PRIMARY KEY (steamid, item_id)
    )]])
end

-- Returns the saved mods table for a player+item, resolving through three layers:
--   1. SQL row   (per-player override)
--   2. ITEM.DefaultModifications  (designer default shipped with the item file)
--   3. type-appropriate zero fallback (accessory or playermodel)
-- Per-player row cache, keyed [steamid][itemID].
--
-- sql.QueryRow is synchronous, and the late-join sync reads once per other player per
-- equipped accessory — 30 players with 8 accessories is ~240 blocking queries inside one
-- timer callback, which is a visible hitch on every join. Rows only change through
-- PS_SetCustomization, so the cache is authoritative as long as that invalidates.
local customizationCache = {}

-- Players whose rows were all loaded at once by PS_LoadCustomizations. For them a cache miss
-- means "no row", so it needs no query.
local fullyLoaded = {}

hook.Add("PlayerDisconnected", "PS_ClearCustomizationCache", function(ply)
    if not IsValid(ply) then return end
    customizationCache[ply:SteamID()] = nil
    fullyLoaded[ply:SteamID()] = nil
end)

function PS_GetCustomization(ply, itemID)
    if not IsValid(ply) or not itemID then return nil end
    local steamid = ply:SteamID()

    -- `false` is the cached "no row exists" marker. It used to fall through to the query
    -- anyway, so every absent row was re-queried on every read, which is what the marker
    -- was there to stop.
    local byPlayer = customizationCache[steamid]
    local hit = byPlayer and byPlayer[itemID]
    if hit then return hit end

    local row
    if hit == nil and not fullyLoaded[steamid] then
        row = sql.QueryRow(
            "SELECT mods FROM ps_customization WHERE steamid = " .. sql.SQLStr(steamid) ..
            " AND item_id = " .. sql.SQLStr(itemID)
        )
    end

    customizationCache[steamid] = customizationCache[steamid] or {}

    if row and row.mods and row.mods ~= "" then
        local ok, tbl = pcall(util.JSONToTable, row.mods)
        if ok and tbl then
            -- Upgrade legacy rows (offsetX/Y/Z, axis+axisDeg, scalar rotation) on read.
            -- Written straight back so each row converts once instead of on every read,
            -- and so the stored data ends up in the shape the readers expect.
            local normalized, changed = PS_NormalizeMods(tbl)
            if changed then
                PS_SetCustomization(ply, itemID, normalized)
                if PS and PS.Config and PS.Config.Debug then
                    print(string.format("[PS MIGRATE] upgraded legacy row: %s / %s", steamid, tostring(itemID)))
                end
            end
            customizationCache[steamid][itemID] = normalized
            return normalized
        end
    end

    -- No stored row. Cached as `false` so the miss isn't re-queried on every read.
    customizationCache[steamid][itemID] = false

    -- Layer 2: owner override (data file) or item's Lua DefaultModifications
    if PS_GetItemDefault then
        local d = PS_GetItemDefault(itemID)
        if d then return d end
    end

    local ITEM = PS and PS.Items and PS.Items[itemID]
    if ITEM then
        if ITEM.Attachment or ITEM.Bone or ITEM.TYPE == "accessory" then
            return {
                scale = 1,
                offset = {0, 0, 0},
                ang = {-90, 0, 0},
                color = Color(255, 255, 255, 255)
            }
        end
        -- Deliberately no `playercolor` key here.
        --
        -- For an accessory, white is a genuine neutral: it means "no tint", and applying
        -- it changes nothing. A player's colour is not like that — it is a persistent
        -- property of the player that exists whether or not this item was ever
        -- customised. Returning {255,255,255} made "never customised" indistinguishable
        -- from "deliberately set to white", and every consumer tests `if mods.playercolor
        -- then` and applies whatever it is handed. So opening the customization panel on
        -- an uncustomised playermodel repainted the player white.
        --
        -- Omitting the key lets those same guards skip, which is the correct behaviour:
        -- no saved colour means leave the player's colour alone.
        --
        -- Playermodels only. This used to be the answer for every item that was not an
        -- accessory, so a trail or a weapon read back a skin and bodygroups it has no use for.
        if PS.IsPlayermodelItem(ITEM) then
            return { skin = 0, bodygroups = {} }
        end
    end

    return nil
end

-- Persists mods for a player+item. No-ops on nil/empty to avoid clobbering valid data.
function PS_SetCustomization(ply, itemID, mods)
    if not IsValid(ply) or not itemID then return end
    if not mods or (type(mods) == "table" and not next(mods)) then return end

    -- Normalised on the way IN, not just on the way out.
    --
    -- util.TableToJSON cannot represent a Vector and writes tostring(Vector) instead, so a
    -- `playercolor = Vector(1,1,1)` straight out of an item file became the string "[1 1 1]"
    -- in the database -- which reads back as white and repaints the player. This is the only
    -- function that writes a row, so normalising here is what makes that unrepresentable.
    if PS_NormalizeMods then mods = (PS_NormalizeMods(mods)) end

    local steamid = ply:SteamID()
    local mods_json = util.TableToJSON(mods)
    sql.Query(
        "INSERT OR REPLACE INTO ps_customization (steamid, item_id, mods) VALUES (" ..
        sql.SQLStr(steamid) .. ", " .. sql.SQLStr(itemID) .. ", " .. sql.SQLStr(mods_json) .. ")"
    )

    -- Keep the read cache in step. This is the only path that writes rows, so updating
    -- here is what makes the cache safe to trust.
    customizationCache[steamid] = customizationCache[steamid] or {}
    customizationCache[steamid][itemID] = mods

    -- And the in-memory copy on the player's inventory. This table is the only saved home for
    -- an item's modifiers; PS_Items[id].Modifiers mirrors it for the code and the clients that
    -- read the inventory, and this is the one place it is written on the server.
    local entry = ply.PS_Items and ply.PS_Items[itemID]
    if entry then entry.Modifiers = mods end
end

-- The player's own saved row for an item, or nil when they have none. Unlike
-- PS_GetCustomization this does not fall back to the item's defaults.
function PS_GetSavedCustomization(ply, itemID)
    if not IsValid(ply) or not itemID then return nil end
    PS_GetCustomization(ply, itemID)   -- fills the cache entry if it is cold
    local byPlayer = customizationCache[ply:SteamID()]
    local hit = byPlayer and byPlayer[itemID]
    return hit or nil
end

-- Loads every row a player has in one query, fills the read cache, and returns them as
-- { [itemID] = mods }.
--
-- Called once when their data loads. Reading row by row as items get touched would be one
-- blocking query per owned item; this is one for the lot, and every later read hits the cache.
function PS_LoadCustomizations(ply)
    if not IsValid(ply) then return {} end
    local steamid = ply:SteamID()

    local rows = sql.Query("SELECT item_id, mods FROM ps_customization WHERE steamid = " .. sql.SQLStr(steamid))

    local cache, out, legacy = {}, {}, {}
    for _, row in ipairs(rows or {}) do
        local ok, tbl = pcall(util.JSONToTable, row.mods or "")
        if ok and istable(tbl) then
            local normalized, changed = PS_NormalizeMods(tbl)
            cache[row.item_id] = normalized
            out[row.item_id] = normalized
            if changed then legacy[#legacy + 1] = row.item_id end
        end
    end

    customizationCache[steamid] = cache
    fullyLoaded[steamid] = true

    -- Same one-time upgrade the single-row read does, written back so it happens once.
    for _, itemID in ipairs(legacy) do PS_SetCustomization(ply, itemID, out[itemID]) end

    return out
end

-- ============================================================================
-- ONE-SHOT LEGACY SWEEP
--
-- Customization rows outlive the items they belong to. When an item is deleted from the
-- server its rows stay in ps_customization forever: PS.Items[id] is nil, so the item can
-- never be equipped, never read, and never cleaned up by anything on the read path.
--
-- They're pure dead weight — they can't render, can't be migrated (nothing reads them),
-- and they accumulate every time the roster changes.
-- ============================================================================

local function PurgeOrphanRows()
    -- PS.Items must be populated, otherwise every row looks orphaned and we'd wipe the
    -- table. Bail rather than risk it.
    if not PS or not PS.Items or table.Count(PS.Items) == 0 then
        MsgN("[PS MIGRATE] Skipping orphan purge — PS.Items is empty (items not loaded yet).")
        return
    end

    -- One row per orphaned item with its count, rather than a COUNT query per orphan
    -- followed by a DELETE per orphan. sql.Query is synchronous and this runs on
    -- InitPostEntity, so the old form put 2N blocking round trips on the boot path.
    local rows = sql.Query(
        "SELECT item_id, COUNT(*) AS n FROM ps_customization GROUP BY item_id")
    if not rows then return end   -- nil = empty table or error; nothing to do either way

    local purged, items = 0, {}
    local quoted = {}
    for _, row in ipairs(rows) do
        local id = row.item_id
        if id and not PS.Items[id] then
            purged = purged + (tonumber(row.n) or 0)
            items[#items + 1] = id
            quoted[#quoted + 1] = sql.SQLStr(id)
        end
    end

    -- Single DELETE for the whole set. Chunked because SQLite caps how many terms an
    -- IN list may hold, and a shop that lost a whole category can exceed it.
    for i = 1, #quoted, 500 do
        local chunk = {}
        for j = i, math.min(i + 499, #quoted) do
            chunk[#chunk + 1] = quoted[j]
        end
        sql.Query("DELETE FROM ps_customization WHERE item_id IN (" .. table.concat(chunk, ",") .. ")")
    end

    if purged > 0 then
        -- Rows were deleted underneath the read cache; drop it wholesale rather than
        -- trying to evict selectively.
        -- fullyLoaded goes with it: with the cache empty, a miss no longer means "no row".
        customizationCache = {}
        fullyLoaded = {}
        MsgN(string.format("[PS MIGRATE] Purged %d customization row(s) for %d deleted item(s): %s",
            purged, #items, table.concat(items, ", ")))
    end
end

-- Deferred to InitPostEntity: PS:Initialize runs from the autorun, so PS.Items is
-- populated by the time this fires. Initialize itself is too early.
hook.Add("InitPostEntity", "PS_PurgeOrphanCustomization", PurgeOrphanRows)

concommand.Add("ps_purge_orphans", function(ply)
    if IsValid(ply) then print("[ps_purge_orphans] Server console only.") return end
    PurgeOrphanRows()
end)

-- ============================================================================
-- LATE-JOIN SYNC
-- Send equipped accessories' customizations to a newly joining player so they
-- see existing players' cosmetics immediately.
-- ============================================================================

hook.Add("PlayerInitialSpawn", "PS_SendCustomizationsOnJoin", function(ply)
    if not IsValid(ply) then return end
    timer.Simple(0.5, function()
        if not IsValid(ply) then return end
        for _, otherPly in ipairs(player.GetAll()) do
            if otherPly == ply or not IsValid(otherPly) then continue end
            if not otherPly.PS_Items then continue end
            for itemID, itemData in pairs(otherPly.PS_Items) do
                if not itemData.Equipped then continue end
                local ITEM = PS.Items and PS.Items[itemID]
                if not ITEM then continue end
                if not (ITEM.Attachment or ITEM.Bone or ITEM.TYPE == "accessory") then continue end
                local mods = PS_GetCustomization(otherPly, itemID)
                if mods and next(mods) then
                    net.Start("PS_AccessoryCustomization_Update")
                        net.WriteEntity(otherPly)
                        PS_WriteItemID(itemID)
                        net.WriteTable(mods)
                    net.Send(ply)
                end
            end
        end
    end)
end)

-- ============================================================================
-- CONSOLE COMMANDS
-- ============================================================================

concommand.Add("ps_dump_customization", function(ply, cmd, args)
    if IsValid(ply) then print("[ps_dump_customization] Server console only.") return end
    local steamid = args and args[1]
    local rows
    if steamid and steamid ~= "all" then
        rows = sql.Query("SELECT item_id, mods FROM ps_customization WHERE steamid = " .. sql.SQLStr(steamid))
    else
        rows = sql.Query("SELECT steamid, item_id, mods FROM ps_customization")
    end
    if not rows then print("[PS SQL] No customization rows found.") return end
    for _, row in ipairs(rows) do
        print(string.format("[PS SQL] steamid=%s item_id=%s", tostring(row.steamid or steamid), tostring(row.item_id)))
        local ok, tbl = pcall(util.JSONToTable, row.mods)
        if ok and tbl then PrintTable(tbl) end
    end
end)

concommand.Add("ps_check_customization", function(ply)
    if IsValid(ply) then print("[ps_check_customization] Server console only.") return end
    local rows = sql.Query("SELECT COUNT(*) as n FROM ps_customization")
    print(string.format("[PS SQL] ps_customization rows: %s", rows and rows[1] and rows[1].n or "0"))
end)

net.Receive("PS_Customization_PING", function(len, ply)
    if not IsValid(ply) then return end

    -- Rate limited: every call runs a synchronous COUNT(*) against the table, so
    -- unthrottled this is a one-client server stall. It's a diagnostic command, so a
    -- long cooldown costs nothing.
    ply._PS_LastPing = ply._PS_LastPing or 0
    if CurTime() - ply._PS_LastPing < 2 then return end
    ply._PS_LastPing = CurTime()

    local steamid = ply:SteamID()
    local rows = sql.Query("SELECT COUNT(*) as n FROM ps_customization WHERE steamid = " .. sql.SQLStr(steamid))
    local count = (rows and rows[1] and rows[1].n) or 0

    -- sql.LastError() is deliberately not sent: it exposes server internals (schema,
    -- file paths) to any client that asks. Failures are logged server-side instead.
    local err = sql.LastError()
    if err and err ~= "" then
        MsgN("[PS SQL] PING query error for " .. steamid .. ": " .. tostring(err))
    end

    net.Start("PS_Customization_PONG")
        net.WriteInt(tonumber(count) or 0, 16)
        net.WriteBool(err ~= nil and err ~= "")
    net.Send(ply)
end)
