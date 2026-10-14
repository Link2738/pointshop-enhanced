function PROVIDER:GetData(ply, callback)
	return callback(tonumber(ply:GetPData('PS_Points', 0)) or 0, util.JSONToTable(ply:GetPData('PS_Items', '{}')))
end

function PROVIDER:SetPoints(ply, set_points)
	ply:SetPData('PS_Points', math.max(0, tonumber(set_points) or 0))
end

-- WRITING FROM MEMORY ONCE LOADED
--
-- Every write below has two paths, decided by ply.PS_DataLoaded.
--
-- Before the player's data has loaded, a write reads what is stored, changes the one value and
-- writes it back. The in-memory copy is not trustworthy yet: an equip or a reward landing before
-- PS_LoadData's callback would otherwise write an inventory holding only that one item (or a
-- balance of only that one reward) over everything the player had.
--
-- Once loaded, the in-memory copy IS the truth -- the shop changes ply.PS_Items and ply.PS_Points
-- before it calls the provider -- so it is written as it stands. That drops a SQL read and a JSON
-- decode from every change. Item writes made in the same tick are also merged into one: an equip
-- can holster two competing items as well, which was three full read-decode-encode-write cycles.
-- They are flushed on the next tick, on disconnect, and on shutdown.

local function Loaded(ply)
	return ply.PS_DataLoaded == true and istable(ply.PS_Items)
end

local pendingItems = {}

local function FlushItems(ply)
	pendingItems[ply] = nil
	if not IsValid(ply) or not Loaded(ply) then return end
	ply:SetPData('PS_Items', util.TableToJSON(PS.InventoryForStorage(ply.PS_Items)))
end

local function ScheduleItems(ply)
	if pendingItems[ply] then return end
	pendingItems[ply] = true
	timer.Simple(0, function() if pendingItems[ply] then FlushItems(ply) end end)
end

hook.Add("PlayerDisconnected", "PS_PDataFlushItems", function(ply)
	if pendingItems[ply] then FlushItems(ply) end
	pendingItems[ply] = nil
end)

hook.Add("ShutDown", "PS_PDataFlushItems", function()
	for ply in pairs(pendingItems) do FlushItems(ply) end
end)

function PROVIDER:GivePoints(ply, add_points)
	if Loaded(ply) then
		ply:SetPData('PS_Points', math.max(0, tonumber(ply.PS_Points) or 0))
		return
	end

	local current = tonumber(ply:GetPData('PS_Points', 0)) or 0
	ply:SetPData('PS_Points', math.max(0, current + add_points))
end

function PROVIDER:TakePoints(ply, points)
	self:GivePoints(ply, -points)
end

function PROVIDER:SaveItem(ply, item_id, data)
	self:GiveItem(ply, item_id, data)
end

function PROVIDER:GiveItem(ply, item_id, data)
	if Loaded(ply) then ScheduleItems(ply) return end

	local tmp = util.JSONToTable(ply:GetPData('PS_Items', '{}')) or {}
	tmp[item_id] = data
	ply:SetPData('PS_Items', util.TableToJSON(tmp))
end

function PROVIDER:TakeItem(ply, item_id)
	if Loaded(ply) then ScheduleItems(ply) return end

	local tmp = util.JSONToTable(ply:GetPData('PS_Items', '{}')) or {}
	tmp[item_id] = nil
	ply:SetPData('PS_Items', util.TableToJSON(tmp))
end

function PROVIDER:SetData(ply, points, items)
	-- Clamped the same way SetPoints does; this path used to write the raw value, so a
	-- negative could reach storage through one entry point but not the other.
	ply:SetPData('PS_Points', math.max(0, tonumber(points) or 0))
	ply:SetPData('PS_Items', util.TableToJSON(items or {}))
end

-- Bulk wipes used by the ps_clear_points / ps_clear_items server console commands.
-- pdata keys are stored as '<steamid64>[KeyName]', so these have to match the bracketed
-- suffix rather than a bare substring. The old '%PS_Points%' form would also match any
-- other addon's key that merely contained the text — 'MyAddon_PS_PointsBackup' and the
-- like — so a bulk wipe could delete data PointShop doesn't own. Anchoring to the
-- trailing '[PS_Points]' keeps it to keys this provider actually wrote.
function PROVIDER:ClearAllPoints()
	sql.Query("DELETE FROM playerpdata WHERE infoid LIKE '%[PS_Points]'")
end

function PROVIDER:ClearAllItems()
	sql.Query("DELETE FROM playerpdata WHERE infoid LIKE '%[PS_Items]'")
end