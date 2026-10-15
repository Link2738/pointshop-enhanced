--[[
	pointshop/server/sv_inventory.lua
	What a player owns: giving and taking items, buying and selling, and running an item's own
	callbacks safely. Split out of sv_player_extension.lua.
]]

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


-- net

util.AddNetworkString('PS_BuyItem')
util.AddNetworkString('PS_SellItem')

-- Payload ceilings, checked BEFORE any net.Read* call.
--
-- net.ReadTable is the expensive part — it walks attacker-controlled data and allocates
-- as it goes. A size check placed after it has already paid the cost it was meant to
-- avoid. `length` is available on entry, so the guard belongs first.
local PS_MAX_BUY_BITS    = 16384   -- buy carries optional try-before-you-buy mods
local PS_MAX_PLAIN_BITS  = 2048    -- handlers that only carry an item id

-- PS.RateLimit is defined in sv_init.lua; resolved when a message arrives, not at load.
net.Receive('PS_BuyItem', function(length, ply)
	if length > PS_MAX_BUY_BITS then return end
	if not PS.RateLimit(ply, 'buy') then return end
	local item_id = PS_ReadItemID()
	if not item_id then return end
	local initial_mods = net.ReadBool() and net.ReadTable() or nil
	ply:PS_BuyItem(item_id, initial_mods)
end)

net.Receive('PS_SellItem', function(length, ply)
	if length > PS_MAX_PLAIN_BITS then return end
	if not PS.RateLimit(ply, 'sell') then return end
	local item_id = PS_ReadItemID()
	if not item_id then return end
	ply:PS_SellItem(item_id)
end)
