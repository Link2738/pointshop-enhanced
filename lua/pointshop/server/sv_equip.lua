--[[
	pointshop/server/sv_equip.lua
	Equipping: whether a player may act on the shop, may wear an item, and equip, holster and
	modify. Split out of sv_player_extension.lua.
]]

PS_ITEM_EQUIP = 1
PS_ITEM_HOLSTER = 2
PS_ITEM_MODIFY = 3

local Player = FindMetaTable('Player')

-- Shared between the shop's own server files and nothing else. Not part of the API.
PS._internal = PS._internal or {}

-- The shop's own rule: spectators and the dead cannot use the shop, unless the item is
-- flagged Except. Silent. PS_CanPerformAction offers it to the gamemode's CanAct seam.
--
-- Internal rather than local because the spawn path in sv_lifecycle.lua uses it too.
local function ShopAllows(ply, ITEM)
	if ITEM and ITEM.Except then return true end
	if ply.IsSpec and ply:IsSpec() then return false end
	return ply:Alive()
end
PS._internal.ShopAllows = ShopAllows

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
--
-- `ignoreTeam` skips the team rule, for loadouts. A loadout keeps everything in it; which of
-- its playermodels is worn is decided at show time (PickModel in sv_appearance.lua, then the
-- gamemode's Wear seam), the same way it is for owned items. Checking the team here dropped the
-- other team's model from a worn loadout for good: a bear who became a victim got the default
-- model instead of the loadout's victim model.
function Player:PS_CanEquipItem(item_id, worn, ignoreTeam)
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

	if not ignoreTeam and not PS:CanEquipForTeam(self, ITEM) then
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


-- net

util.AddNetworkString('PS_EquipItem')
util.AddNetworkString('PS_HolsterItem')

-- Checked before any net.Read*; these carry only an item id.
local PS_MAX_PLAIN_BITS = 2048

-- PS.RateLimit is defined in sv_init.lua; resolved when a message arrives, not at load.
net.Receive('PS_EquipItem', function(length, ply)
	if length > PS_MAX_PLAIN_BITS then return end
	if not PS.RateLimit(ply, 'equip') then return end
	local item_id = PS_ReadItemID()
	if not item_id then return end
	ply:PS_EquipItem(item_id)
end)

net.Receive('PS_HolsterItem', function(length, ply)
	if length > PS_MAX_PLAIN_BITS then return end
	if not PS.RateLimit(ply, 'holster') then return end
	local item_id = PS_ReadItemID()
	if not item_id then return end
	ply:PS_HolsterItem(item_id)
end)

-- REMOVED: the PS_ModifyItem net receiver.
--
-- PointShop 1's modify endpoint. Its only sender was PS:SendModifications, which existed only
-- to serve the colour chooser -- all three are gone, and customization goes through
-- PS_ItemCustomization_Update in sv_customization.lua instead.
--
-- The METHOD Player:PS_ModifyItem stays: sv_customization.lua calls it for trails. Only the way
-- in from the network is gone, so a client can no longer reach it directly at all.
