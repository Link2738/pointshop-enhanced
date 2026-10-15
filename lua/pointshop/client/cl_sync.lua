--[[
	pointshop/client/cl_sync.lua
	Shop data from the server: points, items and deltas, other players' clientside models,
	notifications, and the queues for data that arrives before its player entity.
	Moved out of cl_init.lua (refactor stage 4).
]]--

local invalidplayeritems = {}

-- Points/items that arrived before their player entity was networked. Keyed by
-- EntIndex; drained in PS_Think once the entity resolves. See the PS_Items receiver.
local pendingPlayerData = {}

-- Shared with cl_accessory_draw.lua, whose disconnect cleanup and ps_leakcheck read the
-- clientside model queue. The table is only ever written by key, never replaced.
PS._internal = PS._internal or {}
PS._internal.PendingModels = invalidplayeritems

-- net hooks

net.Receive('PS_Items', function(length)
	local ply      = net.ReadEntity()
	local plyIndex = net.ReadUInt(13)
	local items    = net.ReadTable()

	if not IsValid(ply) then
		-- Entity not networked yet. Queue rather than assigning to NULL, which silently
		-- discards the whole inventory — the join sync lands right on the InitPostEntity
		-- boundary and loses this race in practice.
		pendingPlayerData[plyIndex] = pendingPlayerData[plyIndex] or {}
		pendingPlayerData[plyIndex].items = items
		pendingPlayerData[plyIndex].expires = CurTime() + 30
		return
	end

	ply.PS_Items = PS:ValidateItems(items)

	-- Mark that we've received initial data (for loading state detection)
	if ply == LocalPlayer() then
		ply.PS_InitialDataReceived = true
	end

	if PS and PS.Config and PS.Config.Debug then
		-- Logged in the same format as the delta receiver so the two can be compared
		-- directly. This one should only appear on join, an explicit re-request, or
		-- ps_clear_items — if it shows up on equip/holster/modify, something is still
		-- calling PS_SendItems where it should be calling PS_SendItemDelta.
		print(string.format("[PS DELTA] <- %s  FULL SYNC  %d items  %d bits (%.0f bytes)",
			IsValid(ply) and ply:Nick() or "?", table.Count(ply.PS_Items or {}),
			length, math.ceil(length / 8)))
	end
end)

-- Delta protocol self-test receiver. Reads a vector the server wrote and diffs it
-- against this client's own copy of the same table. Triggered by ps_delta_selftest on
-- the server; see the sender there for what it's proving.
net.Receive('PS_DeltaSelfTest', function(length)
	local idx  = net.ReadUInt(8)
	local mods = PS_ReadModifiers()

	local vec = PS_DeltaTestVectors and PS_DeltaTestVectors[idx]
	if not vec then
		MsgC(Color(255, 80, 80), string.format("[PS delta] vector %d has no local counterpart — ", idx),
			color_white, "server and client are running different sh_item_delta.lua\n")
		return
	end

	local ok, err = PS_DeltaCompare(vec.mods, mods)
	if ok then
		MsgC(Color(120, 220, 120), "  PASS  ", color_white, vec.name .. "\n")
	else
		MsgC(Color(255, 80, 80), "  FAIL  ", color_white, vec.name .. "\n")
		MsgC(Color(255, 180, 180), "        " .. tostring(err) .. "\n")
	end
end)

-- Single-item delta. Applies one change to the local inventory instead of receiving a
-- full re-serialised copy of it. See Player:PS_SendItemDelta for why.
net.Receive('PS_ItemDelta', function(length)
	local ply     = net.ReadEntity()
	local op      = net.ReadUInt(2)
	local item_id = PS_ReadItemID()

	if op == PS_DELTA_REMOVE then
		-- Nothing further on the wire for a removal.
		if IsValid(ply) and ply.PS_Items then
			ply.PS_Items[item_id] = nil
		end
		return
	end

	-- These reads must happen whether or not the entity resolved, otherwise the next
	-- message in the same batch starts reading from the wrong offset.
	local equipped = net.ReadBool()
	local mods     = PS_ReadModifiers()

	if not IsValid(ply) then return end

	-- Match PS:ValidateItems, which the full sync runs through: don't store items this
	-- client has no registration for, or they'd linger in the local table as entries
	-- that can never resolve to an ITEM.
	if not (PS.Items and PS.Items[item_id]) then return end

	ply.PS_Items = ply.PS_Items or {}
	ply.PS_Items[item_id] = { Equipped = equipped, Modifiers = mods }

	if ply == LocalPlayer() then
		ply.PS_InitialDataReceived = true
	end

	if PS and PS.Config and PS.Config.Debug then
		-- `length` is the message size in bits, so this reports the real cost rather
		-- than an estimate. Compare against a PS_Items full sync in the same session:
		-- the whole point of this protocol is that number staying flat as an inventory
		-- grows, instead of scaling with it.
		print(string.format("[PS DELTA] <- %s  id=%s equipped=%s  %d bits (%.0f bytes)",
			ply:Nick(), tostring(item_id), tostring(equipped), length, math.ceil(length / 8)))
	end
end)

net.Receive('PS_Points', function(length)
	local ply      = net.ReadEntity()
	local plyIndex = net.ReadUInt(13)
	local points   = net.ReadInt(32)

	if not IsValid(ply) then
		-- Same join race as PS_Items above.
		pendingPlayerData[plyIndex] = pendingPlayerData[plyIndex] or {}
		pendingPlayerData[plyIndex].points = points
		pendingPlayerData[plyIndex].expires = CurTime() + 30
		return
	end

	ply.PS_Points = PS:ValidatePoints(points)
	
	-- Mark that we've received initial data (for loading state detection)
	if ply == LocalPlayer() then
		ply.PS_InitialDataReceived = true
		
		-- Refresh menu if open (points display updates)
		if PS.ShopMenu and PS.ShopMenu:IsVisible() and PS.ShopMenu.Header then
			PS.ShopMenu.Header:InvalidateLayout(true)
		end
	end
end)

net.Receive('PS_AddClientsideModel', function(length)
	local ply = net.ReadEntity()
	local plyIndex = net.ReadUInt(13)
	local item_id = PS_ReadItemID()

	-- Debug: log receipt of add-clientside-model net message and stacktrace
	if PS and PS.Config and PS.Config.Debug then
		pcall(function()
			local name = (IsValid(ply) and ply:Nick()) or tostring(ply)
			print(string.format("[PS DEBUG CLIENT] net.Receive 'PS_AddClientsideModel' for ply=%s item_id=%s", tostring(name), tostring(item_id)))
			print(debug.traceback())
		end)
	end
	
	if not IsValid(ply) then
		-- Queue by EntIndex, not by the entity. An un-networked player reads back as
		-- NULL, which is a single shared userdata — keying by it collapsed every pending
		-- player onto one entry that IsValid() could never clear, so the table grew
		-- forever and the queued items were never applied.
		local q = invalidplayeritems[plyIndex]
		if not q then
			q = { items = {}, expires = CurTime() + 30 }
			invalidplayeritems[plyIndex] = q
		end
		q.items[#q.items + 1] = item_id
		return
	end
	-- guard: skip if playerside table already has a valid model for this id (handle string/number)
	local skip = false
	if PS and PS.ClientsideModels and PS.ClientsideModels[ply] then
		if PS.ClientsideModels[ply][item_id] and IsValid(PS.ClientsideModels[ply][item_id]) then skip = true end
		local nid = tonumber(item_id)
		if not skip and nid and PS.ClientsideModels[ply][nid] and IsValid(PS.ClientsideModels[ply][nid]) then skip = true end
		if not skip then
			-- try matching by model path
			local ITEM = PS and PS.Items and PS.Items[item_id]
			if ITEM then
				for k, v in pairs(PS.ClientsideModels[ply]) do
					if IsValid(v) and v.GetModel and v:GetModel() == ITEM.Model then
						skip = true
						break
					end
				end
			end
		end
	end
	if not skip then
		ply:PS_AddClientsideModel(item_id)
	else
		-- debug
		print("[PS] net: skipping PS_AddClientsideModel for", tostring(ply), item_id)
	end
end)

net.Receive('PS_RemoveClientsideModel', function(length)
	local ply = net.ReadEntity()
	local item_id = PS_ReadItemID()
	
	if not ply or not IsValid(ply) or not ply:IsPlayer() then return end
	
	ply:PS_RemoveClientsideModel(item_id)
end)

net.Receive('PS_SendClientsideModels', function(length)
	local itms = net.ReadTable()
	
	for key, items in pairs(itms) do
		-- Server sends EntIndex keys (numbers) for reliable serialization
		local ply = isnumber(key) and Entity(key) or key
		if not IsValid(ply) then -- skip if the player isn't valid yet and add them to the table to sort out later
			-- `key` is already the EntIndex here (the server writes it that way in
			-- PS_SendClientsideModels). The old `ply or key` resolved to NULL for an
			-- invalid index, so every pending player overwrote the previous one.
			local q = invalidplayeritems[key]
			if not q then
				q = { items = {}, expires = CurTime() + 30 }
				invalidplayeritems[key] = q
			end
			for _, id in pairs(items) do q.items[#q.items + 1] = id end
			continue
		end
		
		-- Skip LocalPlayer - they manage their own models through direct OnEquip/OnHolster calls
		if ply == LocalPlayer() then continue end
		
		for _, item_id in pairs(items) do
			if not PS.Items[item_id] then continue end
			local skip = false
			if PS and PS.ClientsideModels and PS.ClientsideModels[ply] then
				if PS.ClientsideModels[ply][item_id] and IsValid(PS.ClientsideModels[ply][item_id]) then skip = true end
				local nid = tonumber(item_id)
				if not skip and nid and PS.ClientsideModels[ply][nid] and IsValid(PS.ClientsideModels[ply][nid]) then skip = true end
				if not skip then
					local ITEM = PS.Items[item_id]
					for k, v in pairs(PS.ClientsideModels[ply]) do
						if IsValid(v) and v.GetModel and v:GetModel() == ITEM.Model then
							skip = true
							break
						end
					end
				end
			end
			if not skip then
				ply:PS_AddClientsideModel(item_id)
			end
		end
	end
end)

net.Receive('PS_SendNotification', function(length)
	local msgID = net.ReadUInt(6)
	local def = PS_MSG[msgID]

	if not def then return end

	local params = {}
	for i, ptype in ipairs(def.params) do
		if ptype == "s" then
			params[i] = net.ReadString()
		elseif ptype == "u" then
			params[i] = net.ReadUInt(24)
		elseif ptype == "i" then
			local item_id = PS_ReadItemID()
			local ITEM = item_id and PS.Items and PS.Items[item_id]
			params[i] = ITEM and ITEM.Name or item_id or "?"
		elseif ptype == "f" then
			params[i] = net.ReadFloat()
		end
	end

	local tmpl = PS_NOTIFY_TEMPLATES and PS_NOTIFY_TEMPLATES[def.key]
	local str
	if tmpl then
		str = tmpl(params)
	else
		str = def.key .. ": " .. table.concat(params, ", ")
	end

	notification.AddLegacy(str, NOTIFY_GENERIC, 5)
end)

hook.Add('Think', 'PS_Think', function()
	local now = CurTime()

	-- Apply points/items that beat their player entity onto the client.
	for idx, data in pairs(pendingPlayerData) do
		local ply = Entity(idx)
		if IsValid(ply) and ply:IsPlayer() then
			if data.items then
				ply.PS_Items = PS:ValidateItems(data.items)
			end
			if data.points then
				ply.PS_Points = PS:ValidatePoints(data.points)
			end
			if ply == LocalPlayer() then
				ply.PS_InitialDataReceived = true
			end

			if PS and PS.Config and PS.Config.Debug then
				print(string.format("[PS DELTA] <- %s  deferred join data applied (%d items, points=%s)",
					ply:Nick(), table.Count(ply.PS_Items or {}), tostring(data.points)))
			end

			pendingPlayerData[idx] = nil
		elseif data.expires and now > data.expires then
			pendingPlayerData[idx] = nil
		end
	end

	for idx, q in pairs(invalidplayeritems) do
		local ply = Entity(idx)
		if IsValid(ply) and ply:IsPlayer() then
			-- Skip LocalPlayer - they manage their own models
			if ply ~= LocalPlayer() then
				for _, item_id in pairs(q.items) do
					if PS.Items[item_id] then
						ply:PS_AddClientsideModel(item_id)
					end
				end
			end
			invalidplayeritems[idx] = nil
		elseif now > q.expires then
			-- The player never became valid (disconnected before networking finished, or
			-- the index was reused). Drop it rather than holding it forever.
			invalidplayeritems[idx] = nil
		end
	end
end)
