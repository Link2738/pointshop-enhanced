PS_ITEM_EQUIP = 1
PS_ITEM_HOLSTER = 2
PS_ITEM_MODIFY = 3

local Player = FindMetaTable('Player')

-- Runs one of an item's own hooks -- OnEquip, OnHolster, OnSpawn -- without letting an error
-- in it take the caller down. Returns whether it succeeded.
--
-- OnBuy and OnSell were already wrapped; equip, holster, spawn, death and team change were
-- not. A throwing OnEquip left the item marked equipped in memory but never saved or synced,
-- and in the spawn and death loops one broken item stopped every item after it.
--
-- The error is logged with the item and the hook, so the broken file is easy to find.
function PS:RunItemHook(ITEM, name, ply, ...)
	local fn = ITEM and ITEM[name]
	if type(fn) ~= "function" then return true end

	local ok, err = pcall(fn, ITEM, ply, ...)
	if not ok then
		ErrorNoHalt(string.format("[PointShop] %s failed for item '%s' on %s: %s\n",
			name, tostring(ITEM.ID), IsValid(ply) and ply:Nick() or "?", tostring(err)))
	end
	return ok
end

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

-- The shop's own rule: spectators and the dead cannot use the shop, unless the item is
-- flagged Except. Silent. PS_CanPerformAction offers it to the gamemode's CanAct seam.
local function ShopAllows(ply, ITEM)
	if ITEM and ITEM.Except then return true end
	if ply.IsSpec and ply:IsSpec() then return false end
	return ply:Alive()
end

function Player:PS_PlayerSpawn()
	-- The shop's own rule, not the CanAct seam: spawning is not something the player does,
	-- and a spawning spectator used to be told "not allowed right now" for it.
	if not ShopAllows(self) then return end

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

	-- A loadout worn as a victim must not stay on as a bear just by outlasting the check that
	-- let it on: after a team change, items legal for the old team may not be for the new one.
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

-- Can this player buy, sell, equip or holster right now?
--
-- The shop's rule, offered to the gamemode's CanAct seam, which only answers when it knows
-- better (Murder: nobody shops during the intro). Tells the player when the answer is no.
function Player:PS_CanPerformAction(itemname)
	local ITEM = itemname and PS.Items[itemname] or nil
	local proposed = ShopAllows(self, ITEM)
	local allowed = PS:Seam("CanAct", proposed, self, ITEM, proposed) and true or false

	if not allowed then
		self:PS_NotifyMsg("notify.not_allowed_now")
	end

	return allowed
end

-- points

-- A bot has no PointShop account.
--
-- Guarded HERE rather than at any of the faucets, because there are a dozen of them: the
-- points-over-time timer, round wins, infection payouts, survival time, taunts, kills, and the
-- admin give. Every one of them ends up in these three, and every one of them was paying bots.
--
-- What that cost was 90 rows in playerpdata -- one per bot slot the server has ever filled,
-- each holding a currency balance nothing can ever spend -- growing by one every time a new
-- slot is used. Cleared from the database once; this is what stops it coming back.
--
-- The in-memory PS_Points still moves so nothing downstream has to special-case a bot; only
-- the write to storage and the pointless net send to a bot are skipped.
local function NoAccount(ply)
	return ply:IsBot()
end

function Player:PS_GivePoints(points)
	self.PS_Points = (self.PS_Points or 0) + points
	if NoAccount(self) then return end

	PS:GivePlayerPoints(self, points)
	self:PS_SendPoints()
end

function Player:PS_TakePoints(points)
	self.PS_Points = self.PS_Points - points >= 0 and self.PS_Points - points or 0
	if NoAccount(self) then return end

	PS:SetPlayerPoints(self, self.PS_Points)
	self:PS_SendPoints()
end

function Player:PS_SetPoints(points)
	self.PS_Points = points
	if NoAccount(self) then return end

	PS:SetPlayerPoints(self, points)
	self:PS_SendPoints()
end

function Player:PS_GetPoints()
	return self.PS_Points and self.PS_Points or 0
end

function Player:PS_HasPoints(points)
	return self.PS_Points >= points
end

-- give/take items

function Player:PS_GiveItem(item_id)
	if not PS.Items[item_id] then return false end

	-- Settings made before buying (a free item can be customised first) are already saved, so
	-- they come with it.
	local saved = PS_GetSavedCustomization and PS_GetSavedCustomization(self, item_id)
	self.PS_Items[item_id] = { Modifiers = saved or {}, Equipped = false }
	PS:InvalidatePlayerIndex(self)

	PS:GivePlayerItem(self, item_id, self.PS_Items[item_id])

	self:PS_SendItemDelta(PS_DELTA_ADD, item_id)

	return true
end

function Player:PS_TakeItem(item_id)
	-- Deliberately does NOT require PS.Items[item_id] to exist.
	--
	-- Ownership is the authority here, and that's what PS_HasItem checks. Gating removal
	-- on a live item definition made an item whose Lua file had been deleted permanently
	-- unremovable: the row stayed in the player's inventory and in storage, and nothing
	-- — admin panel or otherwise — could reach it.
	--
	-- The sell path (PS_SellItem) resolves and validates ITEM before it gets here, so
	-- this doesn't loosen anything for selling.
	if not item_id then return false end
	if not self:PS_HasItem(item_id) then return false end

	self.PS_Items[item_id] = nil
	PS:InvalidatePlayerIndex(self)

	PS:TakePlayerItem(self, item_id)

	self:PS_SendItemDelta(PS_DELTA_REMOVE, item_id)

	return true
end

-- buy/sell items

function Player:PS_BuyItem(item_id, initial_mods)
	if not self.PS_DataLoaded then return false end
	local ITEM = PS.Items[item_id]
	if not ITEM then return false end

	-- Guard against duplicate buy messages arriving before this call completes
	if self._PS_Purchasing then return false end
	self._PS_Purchasing = true

	local function finish(result)
		self._PS_Purchasing = nil
		return result
	end

	-- Prevent buying items the player already owns
	if self:PS_HasItem(item_id) then
		self:PS_NotifyMsg("notify.already_own")
		return finish(false)
	end

	local points = math.max(0, PS.Config.CalculateBuyPrice(self, ITEM))

	if not self:PS_HasPoints(points) then return finish(false) end
	if not self:PS_CanPerformAction(item_id) then return finish(false) end

	if ITEM.Hidden then
		self:PS_NotifyMsg("notify.not_purchasable")
		return finish(false)
	end

	-- The same admin check the admin tab uses (ULX usergroups). This was the engine's IsAdmin,
	-- so a rank that could open the admin tab could be refused an admin-only item.
	if ITEM.AdminOnly and not PS.Config.CanAccessAdminTab(self) then
		self:PS_NotifyMsg("notify.admin_only")
		return finish(false)
	end

	if ITEM.AllowedUserGroups and #ITEM.AllowedUserGroups > 0 then
		if not table.HasValue(ITEM.AllowedUserGroups, self:PS_GetUsergroup()) then
			self:PS_NotifyMsg("notify.wrong_group")
			return finish(false)
		end
	end

	local cat_name = ITEM.Category
	local CATEGORY = PS:FindCategoryByName(cat_name)

	if CATEGORY then
		if CATEGORY.AllowedUserGroups and #CATEGORY.AllowedUserGroups > 0 then
			if not table.HasValue(CATEGORY.AllowedUserGroups, self:PS_GetUsergroup()) then
				self:PS_NotifyMsg("notify.wrong_group")
				return finish(false)
			end
		end

		if CATEGORY.CanPlayerSee then
			if not CATEGORY:CanPlayerSee(self) then
				self:PS_NotifyMsg("notify.not_allowed_buy")
				return finish(false)
			end
		end
	end

	if ITEM.CanPlayerBuy then -- should exist but we'll check anyway
		local allowed, message
		if ( type(ITEM.CanPlayerBuy) == "function" ) then
			allowed, message = ITEM:CanPlayerBuy(self)
		elseif ( type(ITEM.CanPlayerBuy) == "boolean" ) then
			allowed = ITEM.CanPlayerBuy
		end

		if not allowed then
			if message then
				self:PS_NotifyRaw(message)
			else
				self:PS_NotifyMsg("notify.not_allowed_buy")
			end
			return finish(false)
		end
	end

	-- ITEM:OnBuy is item-supplied code. Run it BEFORE taking payment and inside a pcall:
	-- if it errors, the player keeps their points instead of paying for nothing.
	local ok, err = pcall(function() ITEM:OnBuy(self) end)
	if not ok then
		ErrorNoHalt("[PointShop] OnBuy failed for '" .. tostring(item_id) .. "': " .. tostring(err) .. "\n")
		self:PS_NotifyMsg("notify.buy_error")
		return finish(false)
	end

	self:PS_TakePoints(points)
	self:PS_NotifyMsg("notify.bought_item", item_id, points)

	hook.Call( "PS_ItemPurchased", nil, self, item_id )

	if ITEM.SingleUse then
		self:PS_NotifyMsg("notify.single_use")
		return finish(true)
	end

	-- Everything past payment is wrapped too. An error here must not leave
	-- _PS_Purchasing latched, or that player can never buy anything again without
	-- reconnecting — finish() below is what clears it, and it has to be reached.
	local ok2, err2 = pcall(function()
		self:PS_GiveItem(item_id)

		-- Persist try-before-you-buy mods BEFORE equip: OnEquip resolves via
		-- PS_GetCustomization, which must find the SQL row so the item applies
		-- and broadcasts with the pre-purchase customization on first equip.
		if initial_mods and PS_SetCustomization and PS_SanitizeCustomizationData then
			local safe = PS_SanitizeCustomizationData(initial_mods, ITEM.TYPE or "accessory", ITEM)
			if next(safe) ~= nil then
				PS_SetCustomization(self, item_id, safe)
			end
		end

		self:PS_EquipItem(item_id)
	end)

	if not ok2 then
		-- The item was paid for; grant it even if equipping blew up, so the purchase
		-- isn't silently lost.
		ErrorNoHalt("[PointShop] Post-purchase step failed for '" .. tostring(item_id) .. "': " .. tostring(err2) .. "\n")
		if not self:PS_HasItem(item_id) then
			pcall(function() self:PS_GiveItem(item_id) end)
		end
	end

	return finish(true)
end

function Player:PS_SellItem(item_id)
	if not self.PS_DataLoaded then return false end
	if not PS.Items[item_id] then return false end
	if not self:PS_HasItem(item_id) then return false end

	local ITEM = PS.Items[item_id]

	if ITEM.CanPlayerSell then -- should exist but we'll check anyway
		local allowed, message
		if ( type(ITEM.CanPlayerSell) == "function" ) then
			allowed, message = ITEM:CanPlayerSell(self)
		elseif ( type(ITEM.CanPlayerSell) == "boolean" ) then
			allowed = ITEM.CanPlayerSell
		end

		if not allowed then
			if message then
				self:PS_NotifyRaw(message)
			else
				self:PS_NotifyMsg("notify.sell_not_allowed")
			end
			return false
		end
	end

	local points = math.max(0, PS.Config.CalculateSellPrice(self, ITEM))

	-- Item-supplied callbacks run first, in a pcall. Payment used to be credited before
	-- these, so an error left the player paid AND still holding the item.
	local ok, err = pcall(function()
		if self.PS_Items[item_id] and self.PS_Items[item_id].Equipped then
			ITEM:OnHolster(self)
			self.PS_Items[item_id].Equipped = false
			PS:InvalidatePlayerIndex(self)
		end
		ITEM:OnSell(self)
	end)

	if not ok then
		ErrorNoHalt("[PointShop] OnSell/OnHolster failed for '" .. tostring(item_id) .. "': " .. tostring(err) .. "\n")
		self:PS_NotifyMsg("notify.sell_error")
		return false
	end

	-- Remove before paying: if TakeItem fails the player keeps the item and gets nothing,
	-- which is recoverable. Paying first and failing to remove hands out free points.
	if not self:PS_TakeItem(item_id) then
		self:PS_NotifyMsg("notify.sell_error")
		return false
	end

	self:PS_GivePoints(points)

	-- The item is gone, so it cannot be in the set any more -- including a borrowed one.
	--
	-- An equip leaves a worn loadout alone, but SELLING is different: the overlay names items
	-- by id and shows them without asking again, so a loadout holding the model you just sold
	-- would go on showing it. Re-filtering asks PS_CanEquipItem, which is where ownership is
	-- checked. A loadout is not a way to keep wearing something you no longer own.
	if PS.RevalidateOverlay then PS:RevalidateOverlay(self) end
	PS:ApplyAppearance(self)

	hook.Call( "PS_ItemSold", nil, self, item_id )

	self:PS_NotifyMsg("notify.sold_item", item_id, points)

	return true
end

function Player:PS_HasItem(item_id)
	return self.PS_Items[item_id] or false
end

function Player:PS_HasItemEquipped(item_id)
	if not self:PS_HasItem(item_id) then return false end

	return self.PS_Items[item_id].Equipped or false
end

function Player:PS_NumItemsEquippedFromCategory(cat_name)
	local count = 0

	for item_id, item in pairs(self.PS_Items) do
		local ITEM = PS.Items[item_id]
		if ITEM and ITEM.Category == cat_name and item.Equipped then
			count = count + 1
		end
	end

	return count
end

-- equip/hoster items

-- May this player wear this item at all?
--
-- Returns ok, reason. The reason is returned rather than notified, because the caller decides
-- whether one refusal is worth telling someone about: equipping one item says so, applying a
-- loadout of six would otherwise print six lines about the two it skipped.
--
-- Deliberately only the checks that depend on the PLAYER and the ITEM, not on what else is
-- being worn. The AllowedEquipped and shared-category limits are counts over a SET, and the
-- two callers have different sets -- equip counts against what is currently on, a loadout
-- counts against itself -- so a single predicate cannot answer for both and pretending it can
-- is how a loadout of two hats gets past a one-hat limit.
--
-- Extracted so there is one implementation. Three hand-rolled copies of a team check had
-- already drifted apart elsewhere in this addon before anyone noticed.
-- `worn` is for re-checking something the player already has on (a loadout after a team
-- change or a respawn). That is not the player doing anything, so it uses the shop's own
-- silent rule rather than the gamemode's CanAct seam: a gamemode refusing shop use during its
-- intro must not strip the outfit of everyone who spawns into it.
function Player:PS_CanEquipItem(item_id, worn)
	-- Buy and sell already gate on this; equip/holster/modify didn't, and they all reach
	-- the provider's save path. Acting before the load callback returns means writing
	-- against an inventory that isn't populated yet.
	if not self.PS_DataLoaded then return false, 'Your inventory has not finished loading.' end
	if not PS.Items[item_id] then return false, 'That item does not exist.' end
	if not self:PS_HasItem(item_id) then return false, 'You do not own that item.' end

	if worn then
		if not ShopAllows(self, PS.Items[item_id]) then return false, 'You cannot do that right now.' end
	elseif not self:PS_CanPerformAction(item_id) then
		return false, 'You cannot do that right now.'
	end

	local ITEM = PS.Items[item_id]

	local allowed, message
	if type(ITEM.CanPlayerEquip) == 'function' then
		allowed, message = ITEM:CanPlayerEquip(self)
	elseif type(ITEM.CanPlayerEquip) == 'boolean' then
		allowed = ITEM.CanPlayerEquip
	else
		allowed = true
	end

	if not allowed then
		return false, message or 'You\'re not allowed to equip this item!'
	end

	if not PS:CanEquipForTeam(self, ITEM) then
		return false, 'You\'re not on the right team to equip this item!'
	end

	return true
end

function Player:PS_EquipItem(item_id)
	local ok, reason = self:PS_CanEquipItem(item_id)
	if not ok then
		-- Only the refusals that used to speak still speak. The three silent ones above --
		-- data not loaded, no such item, not owned -- returned false without a word, and
		-- saying something now would be a behaviour change smuggled in with a refactor.
		if reason and PS.Items[item_id] and self.PS_DataLoaded and self:PS_HasItem(item_id) then
			self:PS_NotifyRaw(reason)
		end
		return false
	end

	-- Already on: nothing to do. Without this the item counted against its own category
	-- limit and OnEquip ran a second time -- a weapon item handed out a second copy.
	if self.PS_Items[item_id].Equipped then return false end

	local ITEM = PS.Items[item_id]
	local cat_name = ITEM.Category
	local CATEGORY = PS:FindCategoryByName(cat_name)

	if CATEGORY and CATEGORY.AllowedEquipped > -1 then
		if self:PS_NumItemsEquippedFromCategory(cat_name) + 1 > CATEGORY.AllowedEquipped then
			self:PS_NotifyMsg("notify.equip_limit", CATEGORY.AllowedEquipped, "this category")
			return false
		end
	end

	if PS.Items[item_id].Slot then
		for id, item in pairs(self.PS_Items) do
			if item_id ~= id and PS.Items[id] and PS.Items[id].Slot and PS.Items[id].Slot == PS.Items[item_id].Slot and self.PS_Items[id].Equipped then
				self:PS_HolsterItem(id)
			end
		end
	end
	
	-- Unequip other playermodels that would compete with this one.
	--
	-- What "compete" means depends on whether the gamemode gates by team.
	--
	-- GATING ON (Bear Hunt): a player is meant to keep one model per team, so that whichever
	-- side they end up on has something to wear. Equipping a victim model holsters every
	-- other equipped VICTIM model, across all victim tabs (normal, VIP, reserved), and
	-- leaves the bear model alone. Overlap in AllowedTeams is what "same slot" means here.
	--
	-- GATING OFF (Hide and Seek, and any gamemode whose roles churn mid-round): there are no
	-- teams to keep a model in reserve for, so a second equipped playermodel is not a spare,
	-- it is a competitor. Nothing decides between them except id order in FindTeamModel,
	-- which means what you are wearing depends on which item happened to sort first.
	--
	-- So with gating off, one playermodel holsters all the others. You can only wear one
	-- body, and without teams that is the entire rule.
	if ITEM.TYPE == "trail" then
		for id, item in pairs(self.PS_Items) do
			local otherITEM = PS.Items[id]
			if item_id ~= id and otherITEM and otherITEM.TYPE == "trail" and item.Equipped then
				self:PS_HolsterItem(id)
			end
		end
	end

	if ITEM.TYPE == "playermodel" and CATEGORY then
		local gating = PS:UsesTeamGating()

		-- Build a set of the new item's allowed teams for fast lookup
		local newTeams = {}
		if gating and CATEGORY.AllowedTeams then
			for _, tid in ipairs(CATEGORY.AllowedTeams) do newTeams[tid] = true end
		end

		for id, item in pairs(self.PS_Items) do
			-- PS.Items[id] was indexed four times across these two lines, and
			-- self.PS_Items[id] re-fetched when `item` is already the loop value.
			local otherITEM = PS.Items[id]
			if item_id ~= id and otherITEM and otherITEM.TYPE == "playermodel" and item.Equipped then
				if not gating then
					self:PS_HolsterItem(id)
				else
					local otherCategory = PS:FindCategoryByName(otherITEM.Category)
					if otherCategory then
						-- Holster if teams overlap (same team group) OR same category name
						local overlap = false
						if otherCategory.AllowedTeams then
							for _, tid in ipairs(otherCategory.AllowedTeams) do
								if newTeams[tid] then overlap = true break end
							end
						end
						if overlap or otherCategory.Name == CATEGORY.Name then
							self:PS_HolsterItem(id)
						end
					end
				end
			end
		end
	end


	if CATEGORY and CATEGORY.SharedCategories then
		local ConCatCats = CATEGORY.Name
		for p, c in pairs( CATEGORY.SharedCategories ) do
			if p ~= #CATEGORY.SharedCategories then
				ConCatCats = ConCatCats .. ', ' .. c
			else
				if #CATEGORY.SharedCategories ~= 1 then
					ConCatCats = ConCatCats .. ', and ' .. c
				else
					ConCatCats = ConCatCats .. ' and ' .. c
				end
			end
		end
		local NumEquipped = self.PS_NumItemsEquippedFromCategory
		for id, item in pairs(self.PS_Items) do
			if not self:PS_HasItemEquipped(id) then continue end
			if not PS.Items[id] then continue end
			local CatName = PS.Items[id].Category
			local Cat = PS:FindCategoryByName( CatName )
			-- FindCategoryByName returns false, not nil, when there's no match — so this
			-- has to test Cat itself before indexing it.
			if not Cat or not Cat.SharedCategories then continue end
			for _, SharedCategory in pairs( Cat.SharedCategories ) do
				if SharedCategory == CATEGORY.Name then
					if Cat.AllowedEquipped > -1 and CATEGORY.AllowedEquipped > -1 then
						if NumEquipped(self,CatName) + NumEquipped(self,CATEGORY.Name) + 1 > Cat.AllowedEquipped then
							self:PS_NotifyMsg("notify.equip_limit", Cat.AllowedEquipped, ConCatCats)
							return false
						end
					end
				end
			end
		end
	end

	self.PS_Items[item_id].Equipped = true
	PS:InvalidatePlayerIndex(self)

	-- The item's own hook: persistence for an appearance item, the whole mechanism for a
	-- weapon or a powerup. It does not touch how the player looks.
	--
	-- If it errors, the equip is undone: the item never got its effect, so leaving it marked
	-- equipped would only be true in memory -- it was neither saved nor synced before.
	if not PS:RunItemHook(ITEM, "OnEquip", self, self.PS_Items[item_id].Modifiers) then
		self.PS_Items[item_id].Equipped = false
		PS:InvalidatePlayerIndex(self)
		self:PS_NotifyRaw("Something went wrong equipping that item.")
		return false
	end

	-- An equip changes what you OWN. It does not disturb a loadout you are wearing.
	--
	-- The two are different things and stay different: the inventory is yours, the overlay is
	-- a look borrowed on top of it. So this apply is a no-op while a loadout is on -- the set
	-- is the overlay either way -- and the moment the loadout comes off, the appearance is
	-- re-derived from the owned set, which now has the new item in it.
	--
	-- That is the whole behaviour, and it needs no code: it is what deriving the appearance
	-- rather than mutating it already gives. The version that cleared the overlay here was an
	-- extra rule bolted on top.
	if PS.IsLoadoutItem(ITEM) then
		PS:ApplyAppearance(self)
	end

	self:PS_NotifyMsg("notify.equipped_item", item_id)

	-- Said here, on the server, so it covers every way in: equipping from the shop, and buying,
	-- which equips. A player who has forgotten their loadout is on otherwise sees nothing change.
	if PS.IsLoadoutItem(ITEM) and PS:GetAppearanceOverlay(self) then
		self:PS_NotifyMsg("notify.loadout_worn")
	end

	hook.Call( "PS_ItemUpdated", nil, self, item_id, PS_ITEM_EQUIP )

	PS:SavePlayerItem(self, item_id, self.PS_Items[item_id])

	self:PS_SendItemDelta(PS_DELTA_UPDATE, item_id)
end

function Player:PS_HolsterItem(item_id)
	if not self.PS_DataLoaded then return false end
	if not PS.Items[item_id] then return false end
	if not self:PS_HasItem(item_id) then return false end
	if not self:PS_CanPerformAction(item_id) then return false end

	local ITEM = PS.Items[item_id]

	local allowed, message
	if type(ITEM.CanPlayerHolster) == 'function' then
		allowed, message = ITEM:CanPlayerHolster(self)
	elseif type(ITEM.CanPlayerHolster) == 'boolean' then
		allowed = ITEM.CanPlayerHolster
	else
		allowed = true
	end

	if not allowed then
		if message then
			self:PS_NotifyRaw(message)
		else
			self:PS_NotifyMsg("notify.holster_not_allowed")
		end
		return false
	end

	self.PS_Items[item_id].Equipped = false
	PS:InvalidatePlayerIndex(self)

	-- Holstering goes ahead even if the item's hook errors: taking something off is the safe
	-- direction, and the error is logged with the item's name.
	PS:RunItemHook(ITEM, "OnHolster", self)

	-- Same as equipping: it changes what you own, not what you are borrowing. See PS_EquipItem.
	if PS.IsLoadoutItem(ITEM) then
		PS:ApplyAppearance(self)
	end

	self:PS_NotifyMsg("notify.holstered_item", item_id)

	if PS.IsLoadoutItem(ITEM) and PS:GetAppearanceOverlay(self) then
		self:PS_NotifyMsg("notify.loadout_worn")
	end

	hook.Call( "PS_ItemUpdated", nil, self, item_id, PS_ITEM_HOLSTER )

	PS:SavePlayerItem(self, item_id, self.PS_Items[item_id])

	self:PS_SendItemDelta(PS_DELTA_UPDATE, item_id)
end


local function Sanitize( modifications ) -- default when item has no SanitizeTable; clamps both fields against abuse
	local out = {}
	if isstring(modifications.text) then
		out.text = string.sub(modifications.text, 1, 256)
	end
	if modifications.color then
		out.color = Color(
			math.Clamp(math.floor(modifications.color.r or 255), 0, 255),
			math.Clamp(math.floor(modifications.color.g or 255), 0, 255),
			math.Clamp(math.floor(modifications.color.b or 255), 0, 255)
		)
	end
	return out
end

function Player:PS_ModifyItem(item_id, modifications)
	if not self.PS_DataLoaded then return false end
	if not PS.Items[item_id] then return false end
	if not self:PS_HasItem(item_id) then return false end
	if type(modifications) ~= "table" then return false end
	if not self:PS_CanPerformAction(item_id) then return false end
	
	local ITEM = PS.Items[item_id]

	-- This if block helps prevent someone from sending a table full of random junk that will fill up the server's RAM, be networked to every player, and be stored in the database
	if ITEM.SanitizeTable then 
		modifications = ITEM:SanitizeTable(modifications)
	else
		modifications = Sanitize(modifications)
	end

	-- Merged onto what is saved, then saved through the customization table, the one place
	-- modifiers live. PS_SetCustomization also updates PS_Items[id].Modifiers, so there is
	-- nothing for the inventory save to do: equipped did not change.
	local merged = table.Copy(self.PS_Items[item_id].Modifiers or {})
	for key, value in pairs(modifications) do
		merged[key] = value
	end

	if PS_SetCustomization then
		PS_SetCustomization(self, item_id, merged)
	else
		self.PS_Items[item_id].Modifiers = merged
	end

	-- Protected like every other item callback. The settings are already saved; an error here
	-- is logged and the rest of the modify (appearance, event, sync) still happens.
	PS:RunItemHook(ITEM, "OnModify", self, self.PS_Items[item_id].Modifiers)

	if PS.IsLoadoutItem(ITEM) then PS:ApplyAppearance(self) end

	hook.Call( "PS_ItemUpdated", nil, self, item_id, PS_ITEM_MODIFY, modifications )

	self:PS_SendItemDelta(PS_DELTA_UPDATE, item_id)
end

-- clientside Models

function Player:PS_AddClientsideModel(item_id)
	if not PS.Items[item_id] then return false end
	if not self:PS_HasItem(item_id) then return false end

	-- EntIndex is sent alongside the entity because net.ReadEntity() returns NULL on the
	-- client when the player hasn't been networked yet. Without an index the client has
	-- no identity to queue the pending item against.
	net.Start('PS_AddClientsideModel')
		net.WriteEntity(self)
		net.WriteUInt(self:EntIndex(), 13)
		PS_WriteItemID(item_id)
	net.Broadcast()

	if not PS.ClientsideModels[self] then PS.ClientsideModels[self] = {} end

	PS.ClientsideModels[self][item_id] = item_id
end

-- No ownership check, deliberately.
--
-- PS_AddClientsideModel refuses an item the player does not own, which is right -- you cannot
-- be shown wearing something you do not have. Taking one OFF had the same guard, which is
-- exactly backwards: no longer owning it is the strongest possible reason to remove it.
--
-- It did not matter while the accessory base removed the model in its own OnHolster, which ran
-- before PS_TakeItem. Now that removal is PS:ApplyAppearance's, and that runs AFTER the item is
-- gone from PS_Items, so the guard fired every time and a sold hat stayed on your head until
-- you rejoined. Same for an admin taking one.
--
-- The table check below is the real guard: nothing to remove, nothing to do.
function Player:PS_RemoveClientsideModel(item_id)
	if not PS.ClientsideModels[self] or not PS.ClientsideModels[self][item_id] then return false end

	net.Start('PS_RemoveClientsideModel')
		net.WriteEntity(self)
		PS_WriteItemID(item_id)
	net.Broadcast()

	PS.ClientsideModels[self][item_id] = nil
end

-- menu stuff

function Player:PS_ToggleMenu(show)
	net.Start('PS_ToggleMenu')
	net.Send(self)
end

-- send stuff

function Player:PS_SendPoints()
	net.Start('PS_Points')
		net.WriteEntity(self)
		net.WriteUInt(self:EntIndex(), 13)  -- see PS_SendItems for why
		net.WriteInt(self.PS_Points, 32)
	net.Send(self)  -- Send only to this player (privacy + efficiency)
end

-- Full inventory sync. Kept for the three cases that genuinely need everything:
-- initial load, an explicit client re-request, and the admin clear command.
-- Single-item changes go through PS_SendItemDelta instead — see below.
function Player:PS_SendItems()
	-- Every inventory change is sent from here or PS_SendItemDelta, so this is where the read
	-- API's per-player index is dropped (sh_api.lua).
	PS:InvalidatePlayerIndex(self)

	-- EntIndex accompanies the entity because this fires ~0.1s after the player's data
	-- loads, which is right on the boundary of the entity being networked to the client.
	-- Confirmed in a live dump: the join sync arrived the same second as InitPostEntity
	-- with net.ReadEntity() returning NULL, so the whole inventory was silently dropped
	-- and only recovered when opening the shop triggered a second full sync. The index
	-- lets the client queue it and apply once the entity resolves.
	net.Start('PS_Items')
		net.WriteEntity(self)
		net.WriteUInt(self:EntIndex(), 13)
		net.WriteTable(self.PS_Items)
	net.Send(self)  -- Send only to item owner (other clients get PS_AddClientsideModel messages)
end

-- Single-item delta. Replaces the full-table send for equip/holster/modify/give/take.
--
-- net.WriteTable serialises every key and value with a type tag and writes numbers as
-- 8-byte doubles, so an untouched `offset = {0,0,0}` costs ~54 bytes to say "nothing
-- here". A 20-item inventory is several KB, and that whole payload used to go out every
-- time one boolean flipped. PS_WriteModifiers emits a 7-bit flag header and only the
-- fields actually present, as floats — typically ~40 bytes for the whole message.
--
-- op is one of PS_DELTA_ADD / PS_DELTA_REMOVE / PS_DELTA_UPDATE (sh_item_delta.lua).
function Player:PS_SendItemDelta(op, item_id)
	if not item_id then return end

	PS:InvalidatePlayerIndex(self)

	local entry = self.PS_Items and self.PS_Items[item_id]

	-- Nothing to describe: fall back to a full sync rather than sending a delta that
	-- references an item the client can't resolve.
	if op ~= PS_DELTA_REMOVE and not entry then
		self:PS_SendItems()
		return
	end

	net.Start('PS_ItemDelta')
		net.WriteEntity(self)
		net.WriteUInt(op, 2)
		PS_WriteItemID(item_id)

		if op ~= PS_DELTA_REMOVE then
			net.WriteBool(entry.Equipped and true or false)
			PS_WriteModifiers(entry.Modifiers)
		end
	net.Send(self)

	if PS and PS.Config and PS.Config.Debug then
		local opName = (op == PS_DELTA_ADD and "ADD")
			or (op == PS_DELTA_REMOVE and "REMOVE")
			or (op == PS_DELTA_UPDATE and "UPDATE") or ("?" .. tostring(op))
		print(string.format("[PS DELTA] -> %s  op=%s id=%s equipped=%s (inventory has %d items)",
			self:Nick(), opName, tostring(item_id),
			entry and tostring(entry.Equipped) or "n/a",
			table.Count(self.PS_Items or {})))
	end
end

function Player:PS_SendClientsideModels()
	-- Convert entity keys to EntIndex for reliable net serialization
	local data = {}
	for ply, items in pairs(PS.ClientsideModels) do
		if IsValid(ply) then
			data[ply:EntIndex()] = items
		end
	end
	net.Start('PS_SendClientsideModels')
		net.WriteTable(data)
	net.Send(self)
end

-- notifications

function Player:PS_NotifyMsg(msgKey, ...)
	local id = PS_MSG[msgKey]
	if not id then
		self:PS_NotifyRaw(msgKey)
		return
	end

	local def = PS_MSG[id]
	local args = {...}

	net.Start('PS_SendNotification')
		net.WriteUInt(id, 6)
		for i, ptype in ipairs(def.params) do
			if ptype == "s" then
				net.WriteString(tostring(args[i] or ""))
			elseif ptype == "u" then
				net.WriteUInt(tonumber(args[i]) or 0, 24)
			elseif ptype == "i" then
				PS_WriteItemID(tostring(args[i] or ""))
			elseif ptype == "f" then
				net.WriteFloat(tonumber(args[i]) or 0)
			end
		end
	net.Send(self)
end

function Player:PS_NotifyRaw(str)
	net.Start('PS_SendNotification')
		net.WriteUInt(0, 6)
		net.WriteString(tostring(str or ""))
	net.Send(self)
end

function Player:PS_Notify(...)
	self:PS_NotifyRaw(table.concat({...}, ''))
end

-- net receiver for data requests
util.AddNetworkString('PS_RequestData')
-- The client sends this once per session, on the first menu open (cl_init.lua,
-- RequestDataOnce). Each one costs a full inventory serialisation -- about 7 KB -- so a client
-- sending it on a loop was a cheap way to make the server do expensive work. Every other
-- handler was throttled; this one was not.
local REQUEST_DATA_COOLDOWN = 10

net.Receive('PS_RequestData', function(len, ply)
	if not IsValid(ply) then return end

	-- Nothing real to send until the load has finished, and the load sends it anyway.
	if not ply.PS_DataLoaded then return end

	if ply._PS_LastDataRequest and CurTime() - ply._PS_LastDataRequest < REQUEST_DATA_COOLDOWN then
		return
	end
	ply._PS_LastDataRequest = CurTime()

	-- Send fresh points and items data
	ply:PS_SendPoints()
	ply:PS_SendItems()
end)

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
