--[[
	pointshop/server/sv_sync.lua
	What the server tells clients about a player's shop state: points, the inventory and its
	deltas, clientside accessory models, the menu toggle, and the client's one-off data request.
	Split out of sv_player_extension.lua.
]]

local Player = FindMetaTable('Player')

util.AddNetworkString('PS_Items')
util.AddNetworkString('PS_ItemDelta')
util.AddNetworkString('PS_Points')
util.AddNetworkString('PS_AddClientsideModel')
util.AddNetworkString('PS_RemoveClientsideModel')
util.AddNetworkString('PS_SendClientsideModels')
util.AddNetworkString('PS_ToggleMenu')
util.AddNetworkString('PS_ItemIndex')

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

