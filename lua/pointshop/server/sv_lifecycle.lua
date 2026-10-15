--[[
	pointshop/server/sv_lifecycle.lua
	A player's time on the server: join, loading their data, spawn, PlayerReady, death, team
	change and leaving. Split out of sv_player_extension.lua.
]]

local Player = FindMetaTable('Player')

-- ============================================================================
-- PLAYERMODEL RESOLUTION
--
-- One function decides which playermodel a player wears. Spawn, team change and holster all
-- call it rather than each running their own search.
--
-- They used to run three near-identical loops over the equipped items, each with its own
-- hand-rolled copy of the AllowedTeams check, and each doing something different when no
-- model matched: spawn skipped, team change did nothing at all, holster restored a snapshot.
-- The system only held together because two of those three happened to cover the third's
-- gap — a death holstered everything, and a respawn refused wrong-team models — so a stale
-- _PS_ActivePlayerModel was never reachable in practice. It worked, but nothing in the
-- team-change path said why, and closing either cover would have opened it.
-- ============================================================================

-- The modifiers to hand an item hook: the player's own, or the item's defaults when they have
-- none.
--
-- Only for the item hooks that still take a modifiers argument -- weapons, powerups, trails.
-- Appearance items get theirs from PS:GetItemModifiers. Nothing is written: the player's own
-- are already on the inventory entry, and defaults are not theirs to save.
local function LoadModifiers(ply, item_id, item)
	if item.Modifiers and next(item.Modifiers) ~= nil then return item.Modifiers end
	if not PS_GetCustomization then return item.Modifiers end

	local saved = PS_GetCustomization(ply, item_id)
	if not (saved and type(saved) == "table" and next(saved) ~= nil) then return item.Modifiers end

	return saved
end

-- Kept as a name, because gamemodes and hooks call it. It is now one line.
--
-- FindTeamModel used to live here and pick the model; that choice is part of deciding the
-- whole appearance, so it moved into PS:AppearanceSet where the rest of the decision is.
-- Having it here meant the model was chosen by one function and the accessories by another,
-- and neither knew whether a loadout was on.
function Player:PS_ResolvePlayerModel()
	PS:ApplyAppearance(self)
	return self._PS_ShownModel ~= nil
end

function Player:PS_PlayerSpawn()
	-- The shop's own rule, not the CanAct seam: spawning is not something the player does,
	-- and a spawning spectator used to be told "not allowed right now" for it.
	if not PS._internal.ShopAllows(self) then return end  -- defined in sv_equip.lua

	-- TTT ( and others ) Fix
	if TEAM_SPECTATOR ~= nil and self:Team() == TEAM_SPECTATOR then return end
	if TEAM_SPEC ~= nil and self:Team() == TEAM_SPEC then return end

	-- Murder Spectator Fix (they don't specify the above enums when making teams)
	-- https://github.com/mechanicalmind/murder/blob/master/gamemode/sv_spectate.lua#L15
	if self.Spectating then return end

	-- A gamemode with readySignal set calls PS:PlayerReady itself, at the end of its own spawn
	-- setup, so there is no race to win. Everyone else gets the old one-second wait.
	if PS:UsesReadySignal() then return end

	timer.Simple(1, function() PS:PlayerReady(self) end)
end

-- Gives a player everything they have equipped: each item that works through its own equip
-- hook (a weapon gives itself, a powerup shrinks the player, a trail attaches itself), then
-- the appearance in one pass.
--
-- Called one second after spawn, or by the gamemode when its module sets readySignal. Safe to
-- call at any time and more than once: weapons are not given twice, trails replace
-- themselves, and the appearance is re-derived rather than layered.
function PS:PlayerReady(ply)
	if not IsValid(ply) or not ply.PS_Items then return end

	-- Re-checks a worn loadout for what may have changed under it (an item sold, a slot or
	-- category limit). Not the team: which of its models is worn is picked at show time for the
	-- new team, and nothing is removed from the loadout for being the other side's.
	if PS.RevalidateOverlay then PS:RevalidateOverlay(ply) end

	-- The appearance FIRST, then the items. Putting a shop model on calls SetModel, which
	-- resets model scale; a powerup that shrinks the player and ran first was undone by it
	-- whenever the model changed.
	--
	-- Not cleared first, deliberately. The respawn reset the CHARACTER, not the clientside
	-- accessory models, which are separate entities that survive it -- so throwing the
	-- shown-set away would lose the only record of what still needs removing, and buy
	-- nothing: everything wanted is re-applied unconditionally anyway, which is what puts
	-- the model, skin, bodygroups and colour back after the gamemode's reset.
	PS:ApplyAppearance(ply)

	for item_id, item in pairs(ply.PS_Items) do
		local ITEM = PS.Items[item_id]

		-- An item deleted from the server while a player still owns it leaves ITEM
		-- nil. Without this the next line errors and aborts the WHOLE loop, so one
		-- stale entry means the player spawns with nothing equipped at all.
		--
		-- Appearance items are skipped: their OnEquip persists and nothing else, and
		-- what they look like was decided in one pass above.
		if ITEM and item.Equipped and not PS.IsLoadoutItem(ITEM) then
			local mods = LoadModifiers(ply, item_id, item)
			-- Guarded: one broken item must not stop the rest of the loop.
			PS:RunItemHook(ITEM, ITEM.OnSpawn and "OnSpawn" or "OnEquip", ply, mods)
		end
	end
end

function Player:PS_PlayerDeath()
	for item_id, item in pairs(self.PS_Items) do
		if item.Equipped then
			local ITEM = PS.Items[item_id]

			-- Same split as the spawn path: a weapon has to be stripped and a powerup has
			-- to be undone, but an appearance item has nothing to do on death -- the corpse
			-- is not wearing anything the shop put there, and the respawn re-applies.
			if ITEM and not PS.IsLoadoutItem(ITEM) then
				PS:RunItemHook(ITEM, "OnHolster", self, item.Modifiers)
			end
		end
	end
end

function Player:PS_PlayerInitialSpawn()
	self.PS_Points = 0
	self.PS_Items = {}
	PS:InvalidatePlayerIndex(self)
	self.PS_DataLoaded = false

	-- Load data immediately (database queries are async)
	-- Don't send initial state - let client show "Loading..." until real data arrives
	self:PS_LoadData()
	-- SendClientsideModels will be called after data loads in PS_LoadData callback

	if PS.Config.NotifyOnJoin then
		if PS.Config.ShopKey ~= '' then
			timer.Simple(5, function() -- Give them time to load up
				if !IsValid(self) then return end
				self:PS_NotifyMsg("notify.open_key", PS.Config.ShopKey)
			end)
		end

		if PS.Config.ShopCommand ~= '' then
			timer.Simple(5, function() -- Give them time to load up
				if !IsValid(self) then return end
				self:PS_NotifyMsg("notify.open_command", PS.Config.ShopCommand)
			end)
		end

		if PS.Config.ShopChatCommand ~= '' then
			timer.Simple(5, function() -- Give them time to load up
				if !IsValid(self) then return end
				self:PS_NotifyMsg("notify.open_chat", PS.Config.ShopChatCommand)
			end)
		end

		timer.Simple(10, function() -- Give them time to load up
			if !IsValid(self) then return end
			self:PS_NotifyMsg("notify.welcome_points", self:PS_GetPoints())
		end)
	end

	if PS.Config.PointsOverTime then
		timer.Create('PS_PointsOverTime_' .. self:SteamID64(), PS.Config.PointsOverTimeDelay * 60, 0, function()
			if !IsValid(self) then return end
			self:PS_GivePoints(PS.Config.PointsOverTimeAmount)
			self:PS_NotifyMsg("notify.points_over_time", PS.Config.PointsOverTimeAmount)
		end)
	end
end

function Player:PS_PlayerDisconnected()
	PS.ClientsideModels[self] = nil

	if timer.Exists('PS_PointsOverTime_' .. self:SteamID64()) then
		timer.Destroy('PS_PointsOverTime_' .. self:SteamID64())
	end
end

function Player:PS_Save()
	PS:SetPlayerData(self, self.PS_Points, self.PS_Items)
end

-- Fills PS_Items[id].Modifiers from the ps_customization table, the one place they are saved.
--
-- Inventories saved before that rule still carry modifiers of their own. Where the table has no
-- row for the item, those are moved into it, so nothing a player set up is lost; where it has
-- one, the row wins, as it already did for equip and appearance. Either way the inventory is
-- then saved once without them, and the old copy is gone for good.
function Player:PS_LoadModifiers()
	if not PS_LoadCustomizations then return end

	local saved = PS_LoadCustomizations(self)
	local moved, hadOld = 0, false

	for item_id, entry in pairs(self.PS_Items) do
		local old = istable(entry) and entry.Modifiers

		if istable(old) and next(old) ~= nil then
			hadOld = true
			if not saved[item_id] then
				PS_SetCustomization(self, item_id, old)
				saved[item_id] = PS_GetSavedCustomization(self, item_id)
				moved = moved + 1
			end
		end

		if istable(entry) then entry.Modifiers = saved[item_id] or {} end
	end

	if hadOld and not self:IsBot() then
		PS:SetPlayerData(self, self.PS_Points, self.PS_Items)
		if moved > 0 then
			print(string.format("[PointShop] Moved %d item setting(s) for %s into ps_customization.",
				moved, self:Nick()))
		end
	end
end

function Player:PS_LoadData()
	self.PS_Points = 0
	self.PS_Items = {}
	PS:InvalidatePlayerIndex(self)

	PS:GetPlayerData(self, function(points, items)
		self.PS_Points = points
		self.PS_Items = items
		PS:InvalidatePlayerIndex(self)
		self:PS_LoadModifiers()
		self.PS_DataLoaded = true

		-- Small delay to ensure player entity is networked to client before sending data
		timer.Simple(0.1, function()
			if not IsValid(self) then return end
			self:PS_SendPoints()
			self:PS_SendItems()
			PS:SendItemIndex(self)
			-- Ensure clients receive clientsidemodel info after items are loaded
			self:PS_SendClientsideModels()
		end)
	end)
end

-- Team change: re-decide the whole appearance.
--
-- This is the ONE handler for the event now. There used to be two -- this one re-resolving
-- the playermodel at 0.1s, and another in sv_loadout re-filtering the overlay at 0s -- both
-- changing how the same player looked, on the same event, on different timers. Which one won
-- was a matter of scheduling.
--
-- The loadout half is still here, as a re-filter before the apply rather than as a second
-- system: an item that was legal for the old team may not be legal for the new one, and a
-- loadout applied as a victim must not go on being worn as a bear just by outlasting the
-- check that let it on.
--
-- Still delayed a tick: SetTeam fires this before the rest of the team change has settled,
-- and CanEquipForTeam reads ply:Team().
--
-- A gamemode with readySignal set respawns or otherwise readies the player itself on a team
-- change and calls PS:PlayerReady when it is done, so there is nothing to time here.
hook.Add("OnPlayerChangedTeam", "PS_AppearanceTeamChange", function(ply, oldTeam, newTeam)
	if PS:UsesReadySignal() then return end
	if not IsValid(ply) or not ply.PS_Items or not ply:Alive() then return end

	timer.Simple(0.1, function()
		if not IsValid(ply) or not ply:Alive() then return end

		PS:PlayerReady(ply)

		if PS.Config.Debug then
			print(string.format("[PS] Team change %d -> %d for %s: %s",
				oldTeam, newTeam, ply:Nick(),
				ply._PS_ShownModel and "applied a shop model" or "handed back to the gamemode"))
		end
	end)
end)


-- hooks

hook.Add('PlayerSpawn', 'PS_PlayerSpawn', function(ply) ply:PS_PlayerSpawn() end)
hook.Add('PlayerDeath', 'PS_PlayerDeath', function(ply) ply:PS_PlayerDeath() end)
hook.Add('PlayerInitialSpawn', 'PS_PlayerInitialSpawn', function(ply) ply:PS_PlayerInitialSpawn() end)
hook.Add('PlayerDisconnected', 'PS_PlayerDisconnected', function(ply) ply:PS_PlayerDisconnected() end)
