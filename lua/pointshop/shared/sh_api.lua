--[[
	pointshop/shared/sh_api.lua
	The read API: what gamemodes ask the shop instead of reading its internals.

	Documented in GAMEMODE_MODULES.md. A gamemode uses these and never touches PS_Items,
	PS.Items or any _PS_ field, so the shop is free to change how it stores things.

	COST

	Every answer is a table lookup. The per-player answers come from an index built the first
	time it is asked for and thrown away (PS:InvalidatePlayerIndex) at every line that changes a
	player's inventory -- right there, not when the change is later sent, because the shop fires
	PS_ItemUpdated before it sends and a listener asking then must get the new answer. The sends
	drop it as well, as a backstop. PlayerCanPickupWeapon can fire every tick a player stands on
	a weapon, which is why that question in particular must not loop.
]]--

-- ============================================================================
-- ITEMS (shared)
-- ============================================================================

-- What kind of item this is: "playermodel", "accessory", "trail", "swep" or "other".
--
-- ITEM.TYPE when the item declares it. Otherwise worked out from the base it was built on,
-- the same way PS.IsPlayermodelItem and PS.IsLoadoutItem already tell items apart.
function PS.ItemType(ITEM)
	if not istable(ITEM) then return nil end
	if isstring(ITEM.TYPE) then return ITEM.TYPE end
	if ITEM.ClassName or ITEM.WeaponClass then return "swep" end
	if ITEM.ApplyAccessorySettings then return "accessory" end
	if PS.IsPlayermodelItem(ITEM) then return "playermodel" end
	return "other"
end

-- The weapon class an item gives, or nil.
local function WeaponClassOf(ITEM)
	return ITEM and (ITEM.ClassName or ITEM.WeaponClass) or nil
end

-- { name, type, model, folder } for an item, or nil if there is no such item.
--
-- A fresh table each call, so a caller cannot change the shop's item by editing it. Meant for
-- seams and events, which run on events; nothing per tick should need it.
function PS:ItemInfo(id)
	local ITEM = self.Items and self.Items[id]
	if not ITEM then return nil end
	return {
		name   = ITEM.Name,
		type   = PS.ItemType(ITEM),
		model  = ITEM.Model,
		folder = ITEM.Folder,
	}
end

-- Every weapon class the shop sells. Built on first use, and again after the items reload:
-- PS:BuildItemIndex makes a new ItemIndex table on every load, so a different table means a
-- different set of items.
local shopWeapons, builtFor = nil, nil

function PS:IsShopWeapon(class)
	if not shopWeapons or builtFor ~= self.ItemIndex then
		if not self.Items or next(self.Items) == nil then return false end
		shopWeapons, builtFor = {}, self.ItemIndex
		for _, ITEM in pairs(self.Items) do
			local c = WeaponClassOf(ITEM)
			if c then shopWeapons[c] = true end
		end
	end
	return shopWeapons[class] == true
end

-- ============================================================================
-- PLAYERS (server)
-- ============================================================================

if not SERVER then return end

-- Builds a player's equipped-item index: the set of equipped IDs, the same split by type,
-- and the weapon classes those items give.
local function Index(ply)
	local idx = ply._PS_APIIndex
	if idx then return idx end

	idx = { equipped = {}, byType = {}, weapons = {} }
	for id, entry in pairs(ply.PS_Items or {}) do
		local ITEM = PS.Items[id]
		if ITEM and istable(entry) and entry.Equipped then
			idx.equipped[id] = true

			local t = PS.ItemType(ITEM)
			idx.byType[t] = idx.byType[t] or {}
			table.insert(idx.byType[t], id)

			local c = WeaponClassOf(ITEM)
			if c then idx.weapons[c] = true end
		end
	end

	for _, list in pairs(idx.byType) do table.sort(list) end

	ply._PS_APIIndex = idx
	return idx
end

-- Called wherever a player's inventory is sent to them, which is wherever it changes.
function PS:InvalidatePlayerIndex(ply)
	if IsValid(ply) then ply._PS_APIIndex = nil end
end

function PS:HasItem(ply, id)
	return IsValid(ply) and ply.PS_Items ~= nil and ply.PS_Items[id] ~= nil
end

function PS:HasEquipped(ply, id)
	return IsValid(ply) and Index(ply).equipped[id] == true
end

-- Sorted list of equipped item IDs, optionally only one type. A copy: safe to keep or change.
function PS:EquippedItems(ply, itemType)
	if not IsValid(ply) then return {} end
	local idx = Index(ply)

	if itemType then return table.Copy(idx.byType[itemType] or {}) end

	local out = {}
	for id in pairs(idx.equipped) do out[#out + 1] = id end
	table.sort(out)
	return out
end

-- Does the player have a shop item equipped that gives this weapon class?
function PS:IsEquippedWeapon(ply, class)
	return IsValid(ply) and Index(ply).weapons[class] == true
end

-- The item ID of the shop playermodel the player is wearing, or nil.
function PS:WornModel(ply)
	return IsValid(ply) and ply._PS_ShownModel or nil
end

-- Gives the player their equipped shop weapons again, for example after the gamemode strips
-- weapons. Goes through each item's own OnEquip, so an item's rules (duplicates, a missing
-- weapon class) apply exactly as they do on spawn.
function PS:ReapplyWeapons(ply)
	if not IsValid(ply) or not ply:Alive() then return end

	for _, id in ipairs(self:EquippedItems(ply, "swep")) do
		local ITEM = self.Items[id]
		local entry = ply.PS_Items[id]
		if ITEM and entry then
			self:RunItemHook(ITEM, "OnEquip", ply, entry.Modifiers)
		end
	end
end
