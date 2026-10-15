--[[
	pointshop/sv_init.lua
	first file included serverside.
]]--

include "pointshop/shared/sh_init.lua"

-- After sh_init, which is what creates PS. This file hangs its accessors off it.
include "pointshop/shared/sh_gamemodes.lua"

-- The read API gamemodes use instead of the shop's internals (GAMEMODE_MODULES.md).
include "pointshop/shared/sh_api.lua"

-- Canonical form and hashing for the theme, shared with the client so both sides agree on
-- what a given theme hashes to.
include "pointshop/shared/sh_theme_sync.lua"

-- The player side of the shop, one file per job. These used to be sv_player_extension.lua.
-- Order matters only for sv_equip before sv_lifecycle (PS._internal.ShopAllows); everything
-- else they share is a Player method or a PS function, resolved when it is called.
include "pointshop/server/sv_notify.lua"      -- notifications
include "pointshop/server/sv_points.lua"      -- points
include "pointshop/server/sv_sync.lua"        -- what clients are told: points, inventory, deltas, accessory models
include "pointshop/server/sv_inventory.lua"   -- give, take, buy, sell, item callbacks
include "pointshop/server/sv_equip.lua"       -- may act, may wear, equip, holster, modify
include "pointshop/server/sv_lifecycle.lua"   -- join, load, spawn, PlayerReady, death, team change, leave

-- Item settings. These loaded from lua/autorun/ (and autorun/server/) until the refactor, after
-- PS:Initialize and in whatever order autorun reached them. Nothing in them runs at load time
-- beyond registering handlers and hooks, so loading them here, earlier and in a fixed order,
-- changes nothing but the order.
include "pointshop/server/ps_backend_storage.lua"   -- ps_customization table and its cache
include "pointshop/shared/ps_item_defaults.lua"     -- owner-set default settings per item (shared)
include "pointshop/shared/ps_removal_queue.lua"     -- owner marks items for removal (shared)
include "pointshop/server/sv_customization.lua"     -- sanitizer, ownership, request and apply handlers

-- What a player looks like. Below the player files, which define the clientside-model helpers
-- it drives, and above sv_loadout, which is now just one input to it.
include "pointshop/server/sv_appearance.lua"

include "pointshop/server/sv_manifest.lua"

-- Owner-settable default UI palette.
--
-- Uses PS_IsItemDefaultOwner, from ps_item_defaults.lua, included above. The gate there still
-- tests that it exists, so a failed include refuses requests rather than erroring.
include "pointshop/server/sv_theme.lua"

-- Loadouts. Below sv_equip.lua, which is where PS_CanEquipItem lives, and below
-- the PS.RateLimit assignment above that it guards itself with.
include "pointshop/server/sv_loadout.lua"

-- Owner-tunable jump / step / air / gravity. Lived in the Hide and Seek gamemode, which meant
-- Bear Hunt had no way to touch any of it -- and movement that feels the same across both is
-- worth more than either gamemode owning its own copy.
include "pointshop/server/sv_movement.lua"

-- net hooks

-- Per-player action rate limiter. Prevents spam that could cause race conditions or server load.
-- Cooldowns are intentionally short — just enough to prevent machine-speed abuse.
-- `loadout` is one message that stands in for a whole outfit's worth of equips, so it is
-- limited harder than a single equip: there is no reason to change your entire appearance
-- twice a second, and the handler it guards does more work than any of the others.
local PS_COOLDOWNS = { buy = 0.5, sell = 0.5, equip = 0.3, holster = 0.3, loadout = 1.0 }

local function PS_RateLimit(ply, action)
	if not IsValid(ply) then return false end
	ply._PS_LastAction = ply._PS_LastAction or {}
	local cd = PS_COOLDOWNS[action] or 0.5
	if CurTime() - (ply._PS_LastAction[action] or 0) < cd then return false end
	ply._PS_LastAction[action] = CurTime()
	return true
end

-- Exposed for handlers in other files. sv_loadout.lua guards itself with this, and a second
-- copy of the same six lines is how two limiters end up disagreeing about what a cooldown is.
PS.RateLimit = PS_RateLimit

-- The buy, sell, equip and holster handlers moved to sv_inventory.lua and sv_equip.lua, and the
-- player-to-player points transfer to sv_points.lua, each next to the code it calls.

-- Shared gate for every admin-tab net handler. The client-side check that decides whether
-- the tab is drawn is cosmetic; this one is the actual authority.
--
-- Defined up here rather than beside the first handler that called it, because five handlers
-- below had their own inline copy and only two used the function. They had already drifted:
-- a rank could be allowed to take an item and refused the list it appears in.
--
-- It defers to PS.Config.CanAccessAdminTab, which is in sh_config.lua and therefore already
-- in both realms. This file had its own version asking IsAdmin/IsSuperAdmin only, and that
-- is a different question: those are engine admin status, and a rank defined in the admin
-- mod the server actually runs on does not necessarily set it. The shared one reads the
-- usergroup, so it says yes to an owner.
--
-- That mismatch is the bug behind the admin tab showing nothing. The client drew the tab
-- because the shared check passed, every request the tab made hit this file's stricter
-- version, and a refusal here is a bare return -- no response, no denial. The panel sat on
-- "?" forever and looked broken rather than refused.
local function PS_AdminTabAllowed(ply)
	if not IsValid(ply) then return false end
	return PS.Config.CanAccessAdminTab(ply) == true
end

-- admin points

net.Receive('PS_GivePoints', function(length, ply)
	local other = net.ReadEntity()
	local points = math.Clamp(net.ReadInt(32), 0, 1000000)
	
	if PS_AdminTabAllowed(ply) and other and points and IsValid(other) and other:IsPlayer() then
		other:PS_GivePoints(points)
		other:PS_NotifyMsg("notify.admin_gave_points", ply:Nick(), points)
	end
end)

net.Receive('PS_TakePoints', function(length, ply)
	local other = net.ReadEntity()
	local points = math.Clamp(net.ReadInt(32), 0, 1000000)

	if PS_AdminTabAllowed(ply) and other and points and IsValid(other) and other:IsPlayer() then
		other:PS_TakePoints(points)
		other:PS_NotifyMsg("notify.admin_took_points", ply:Nick(), points)
	end
end)

net.Receive('PS_SetPoints', function(length, ply)
	local other = net.ReadEntity()
	local points = math.Clamp(net.ReadInt(32), 0, 1000000)

	if PS_AdminTabAllowed(ply) and other and points and IsValid(other) and other:IsPlayer() then
		other:PS_SetPoints(points)
		other:PS_NotifyMsg("notify.admin_set_points", ply:Nick(), points)
	end
end)

-- admin items

net.Receive('PS_GiveItem', function(length, ply)
	local other = net.ReadEntity()
	local item_id = PS_ReadItemID()

	if PS_AdminTabAllowed(ply) and other and item_id and PS.Items[item_id] and IsValid(other) and other:IsPlayer() and not other:PS_HasItem(item_id) then
		other:PS_GiveItem(item_id)
	end
end)

net.Receive('PS_TakeItem', function(length, ply)
	local other = net.ReadEntity()
	local item_id = PS_ReadItemID()

	if not PS_AdminTabAllowed(ply) then return end
	if not item_id or item_id == '' then return end
	if not IsValid(other) or not other:IsPlayer() then return end
	if not other:PS_HasItem(item_id) then return end

	-- PS.Items[item_id] used to be part of this condition, which meant an item whose Lua
	-- file had been deleted could not be taken back at all: the player still owned the
	-- row, but every admin path to remove it was gated on a definition that no longer
	-- existed. The ownership check above is the one that matters for authority; the
	-- lookup below is only needed for the holster callback.
	local ITEM = PS.Items[item_id]

	-- holster it first without notificaiton
	if other.PS_Items[item_id] then
		other.PS_Items[item_id].Equipped = false
		PS:InvalidatePlayerIndex(other)
	end

	-- Guarded, so a broken item can still be taken back by an admin.
	if ITEM then
		PS:RunItemHook(ITEM, "OnHolster", other)
	end

	other:PS_TakeItem(item_id)

	-- The item is gone, so it cannot be in the appearance set any more. Equipped was cleared
	-- above, but nothing re-derived what the player should look like -- so an admin taking a
	-- hat off somebody left the hat on them until their next spawn.
	--
	-- Re-filtered first for the same reason PS_SellItem is: a worn loadout names items by id
	-- and would go on showing one the player no longer owns.
	if PS.RevalidateOverlay then PS:RevalidateOverlay(other) end
	PS:ApplyAppearance(other)
end)

-- hooks

-- Ability to use any button to open pointshop.
hook.Add("PlayerButtonDown", "PS_ToggleKey", function(ply, btn)
	if PS.Config.ShopKey and PS.Config.ShopKey ~= "" then
		local psButton = _G["KEY_" .. string.upper(PS.Config.ShopKey)]
		if psButton and psButton == btn then
			ply:PS_ToggleMenu()
		end
	end
end)

-- The spawn, death, join and disconnect hooks are in sv_lifecycle.lua.

hook.Add('PlayerSay', 'PS_PlayerSay', function(ply, text)
	if string.len(PS.Config.ShopChatCommand) > 0 then
		if string.sub(text, 0, string.len(PS.Config.ShopChatCommand)) == PS.Config.ShopChatCommand then
			ply:PS_ToggleMenu()
			return ''
		end
	end
end)

-- networked strings
--
-- Only the ones this file's own handlers use. Every other message is registered in the file
-- that sends or receives it: sync messages in sv_sync.lua, buy and sell in sv_inventory.lua,
-- equip and holster in sv_equip.lua, points transfer in sv_points.lua, notifications in
-- sv_notify.lua.

util.AddNetworkString('PS_DeltaSelfTest')
util.AddNetworkString('PS_GivePoints')
util.AddNetworkString('PS_TakePoints')
util.AddNetworkString('PS_SetPoints')
util.AddNetworkString('PS_GiveItem')
util.AddNetworkString('PS_TakeItem')
util.AddNetworkString('PS_AdminRequestItems')
util.AddNetworkString('PS_AdminItemsResponse')
util.AddNetworkString('PS_AdminRequestSummary')
util.AddNetworkString('PS_AdminSummaryResponse')

-- PS_AdminTabAllowed was defined here, below five handlers that could not see it and so
-- carried their own copy. It now lives above all of them.

-- Admin request: fetch another player's items (not synced to other clients by default)
net.Receive('PS_AdminRequestItems', function(len, ply)
	if not PS_AdminTabAllowed(ply) then return end

	-- Rate limited: the response serialises a player's entire inventory.
	ply._PS_LastAdminReq = ply._PS_LastAdminReq or 0
	if CurTime() - ply._PS_LastAdminReq < 0.5 then return end
	ply._PS_LastAdminReq = CurTime()

	local target = net.ReadEntity()
	if not IsValid(target) then return end
	net.Start('PS_AdminItemsResponse')
		net.WriteEntity(target)
		net.WriteTable(target.PS_Items or {})
	net.Send(ply)
end)

-- Admin request: points and item counts for every player, for the admin list columns.
--
-- Those columns called ply:PS_GetPoints() / ply:PS_GetItems() directly, but PS_SendPoints
-- and PS_SendItems both net.Send(self) — a player's points and inventory are only ever
-- networked to that player. So the columns read PS_Points on a remote player entity,
-- which is never set, and rendered 0 for everyone but the admin themselves.
--
-- Sent as a flat list rather than per-player messages: one round trip for the whole
-- list, and counts instead of inventories keeps it small (2 bytes + 4 bytes per player).
net.Receive('PS_AdminRequestSummary', function(len, ply)
	if not PS_AdminTabAllowed(ply) then return end

	ply._PS_LastAdminSummary = ply._PS_LastAdminSummary or 0
	if CurTime() - ply._PS_LastAdminSummary < 0.5 then return end
	ply._PS_LastAdminSummary = CurTime()

	local plys = player.GetAll()
	net.Start('PS_AdminSummaryResponse')
		net.WriteUInt(#plys, 8)
		for _, p in ipairs(plys) do
			net.WriteUInt(p:EntIndex(), 13)
			net.WriteUInt(math.Clamp(p.PS_Points or 0, 0, 16777215), 24)
			net.WriteUInt(math.Clamp(table.Count(p.PS_Items or {}), 0, 4095), 12)
		end
	net.Send(ply)
end)

-- Delta protocol self-test. Writes every vector in PS_DeltaTestVectors over the real
-- net layer; the client reads them back and diffs against its own copy of the same
-- table (see the receiver in cl_init.lua). Catches read/write asymmetry — a field
-- written in one order and read in another, or at a mismatched bit width — which
-- otherwise corrupts the rest of the stream silently.
--
--   ps_delta_selftest          run against every player
--   ps_delta_selftest <name>   run against one player
--
-- Results print in the *client* console of whoever is tested.
concommand.Add('ps_delta_selftest', function(ply, cmd, args)
	if IsValid(ply) and not ply:IsSuperAdmin() then return end

	local targets = {}
	if args and args[1] then
		local found = string.lower(args[1])
		for _, p in ipairs(player.GetAll()) do
			if string.find(string.lower(p:Nick()), found, 1, true) then table.insert(targets, p) end
		end
	else
		targets = player.GetAll()
	end

	if #targets == 0 then
		MsgN("[PS delta] No matching players.")
		return
	end

	for _, p in ipairs(targets) do
		for i, vec in ipairs(PS_DeltaTestVectors) do
			net.Start('PS_DeltaSelfTest')
				net.WriteUInt(i, 8)
				PS_WriteModifiers(vec.mods)
			net.Send(p)
		end
		MsgN(string.format("[PS delta] Sent %d test vectors to %s — results are in their client console.",
			#PS_DeltaTestVectors, p:Nick()))
	end
end)

-- console commands

concommand.Add(PS.Config.ShopCommand, function(ply, cmd, args)
	-- Run from the server console, ply is NULL — there's no menu to toggle.
	if not IsValid(ply) then return end
	ply:PS_ToggleMenu()
end)

concommand.Add('ps_clear_points', function(ply, cmd, args)
	if IsValid(ply) then return end -- only allowed from server console

	for _, target in pairs(player.GetAll()) do
		target:PS_SetPoints(0)
	end

	-- Persisted data is cleared through the active data provider (pdata/mysql/json/...).
	if PS.DataProvider.ClearAllPoints then
		PS.DataProvider:ClearAllPoints()
	else
		MsgN("[PointShop] Data provider '" .. tostring(PS.DataProvider.ID) .. "' has no ClearAllPoints(); only online players were reset.")
	end
end)

concommand.Add('ps_clear_items', function(ply, cmd, args)
	if IsValid(ply) then return end -- only allowed from server console

	for _, target in pairs(player.GetAll()) do
		target.PS_Items = {}
		PS:InvalidatePlayerIndex(target)
		target:PS_SendItems()
	end

	-- Persisted data is cleared through the active data provider (pdata/mysql/json/...).
	if PS.DataProvider.ClearAllItems then
		PS.DataProvider:ClearAllItems()
	else
		MsgN("[PointShop] Data provider '" .. tostring(PS.DataProvider.ID) .. "' has no ClearAllItems(); only online players were reset.")
	end
end)

-- data providers

-- The only providers allowed to run. mysql, tmysql, json and flatfile are PointShop 1
-- leftovers with real data-safety flaws (ARCHITECTURE.md, Known issues); running one could
-- merge players' data or corrupt it. Refusing to start is deliberate: a shop with no data is
-- fixed by a config change, a corrupted economy is not.
local SUPPORTED_PROVIDERS = { pdata = true }

function PS:LoadDataProvider()
	if not SUPPORTED_PROVIDERS[self.Config.DataProvider] then
		local red = Color(255, 40, 40)
		local line = string.rep("!", 78) .. "\n"
		MsgC(red, line, line)
		MsgC(red, "!!  POINTSHOP REFUSED TO START\n")
		MsgC(red, "!!  PS.Config.DataProvider = '" .. tostring(self.Config.DataProvider) .. "' is not supported.\n")
		MsgC(red, "!!  Only 'pdata' is safe. The other provider files are PointShop 1 leftovers that can\n")
		MsgC(red, "!!  merge or corrupt player data. Set DataProvider = 'pdata' in shared/sh_config.lua.\n")
		MsgC(red, "!!  No points or items will load or save until then.\n")
		MsgC(red, line, line)
		error("[PointShop] Unsupported data provider '" .. tostring(self.Config.DataProvider) .. "'. Refusing to start.")
	end

	local path = "pointshop/providers/" .. self.Config.DataProvider .. ".lua"
	if not file.Exists(path, "LUA") then
		error("Pointshop data provider not found. " .. path)
	end

	PROVIDER = {}
	PROVIDER.__index = {}
	PROVIDER.ID = self.Config.DataProvider
		
	include(path)
		
	self.DataProvider = PROVIDER
	PROVIDER = nil
end

function PS:GetPlayerData(ply, callback)
	self.DataProvider:GetData(ply, function(points, items)
		callback(PS:ValidatePoints(tonumber(points)), PS:ValidateItems(items))
	end)
end

-- What the provider stores for one owned item: whether it is equipped, and nothing else.
--
-- An item's modifiers are saved in one place, the ps_customization table (ps_backend_storage.lua).
-- PS_Items[id].Modifiers is an in-memory copy of that row, filled on load and kept in step by
-- PS_SetCustomization, so nothing written here may carry it. Storing it here as well was M9 in
-- AUDIT.md: two saved copies, every write path had to update both, and they drifted.
local function InventoryEntry(data)
	return { Equipped = istable(data) and data.Equipped and true or false }
end

function PS.InventoryForStorage(items)
	local out = {}
	for item_id, data in pairs(items or {}) do out[item_id] = InventoryEntry(data) end
	return out
end

function PS:SetPlayerData(ply, points, items)
	self.DataProvider:SetData(ply, points, PS.InventoryForStorage(items))
end

function PS:SetPlayerPoints(ply, points)
	self.DataProvider:SetPoints(ply, points)
end

function PS:GivePlayerPoints(ply, points)
	self.DataProvider:GivePoints(ply, points)
end

function PS:TakePlayerPoints(ply, points)
	self.DataProvider:TakePoints(ply, points)
end

function PS:SavePlayerItem(ply, item_id, data)
	self.DataProvider:SaveItem(ply, item_id, InventoryEntry(data))
end

function PS:GivePlayerItem(ply, item_id, data)
	self.DataProvider:GiveItem(ply, item_id, InventoryEntry(data))
end

function PS:TakePlayerItem(ply, item_id)
	self.DataProvider:TakeItem(ply, item_id)
end