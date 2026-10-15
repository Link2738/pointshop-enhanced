--[[
	pointshop/client/cl_accessory_draw.lua
	Drawing equipped accessories on players (PostPlayerDraw), the bone and attachment lookup
	cache, cleanup when a player leaves, and the ps_leakcheck command.
	Moved out of cl_init.lua (refactor stage 4).
]]--

-- cl_sync.lua's queue of clientside models for players not yet networked.
local invalidplayeritems = PS._internal.PendingModels

-- Resolved attachment / bone indices, keyed by player then item id. Consumed by
-- CachedLookup in PostPlayerDraw; cleared for a player in the EntityRemoved hook below.
--
-- LookupAttachment and LookupBone take a name string and walk the model's tables to return
-- an integer index. That answer only changes when the player's model changes or the item's
-- bone override does — but PostPlayerDraw was recomputing it for every accessory, on every
-- player, on every frame, which made it the most expensive thing in the hook.
--
-- Each entry records what it was resolved against, so a stale one is detected rather than
-- trusted: the model path at resolve time and the exact name that was looked up. A model
-- swap or a changed override therefore re-resolves on its own, with no invalidation call
-- needed at the sites that cause it.
local lookupCache = {}

-- hooks

-- Client-side teardown when a player leaves.
--
-- Nothing used to clean any of this up. PS.ClientsideModels, PS_AccessoryCustomizations
-- and invalidplayeritems are all keyed by player, and every disconnect orphaned one
-- ClientsideModel entity per equipped accessory — permanently, since the entities were
-- never :Remove()d. GMod has a hard clientside entity cap; once it's reached new models
-- silently stop rendering for everyone, with no error and no obvious cause.
--
-- EntityRemoved fires clientside for players on disconnect, which is what we want:
-- the server's PS_PlayerDisconnected clears its own copy but never tells clients.
hook.Add('EntityRemoved', 'PS_CleanupClientsideModels', function(ent)
	if not ent:IsPlayer() then return end

	if PS.ClientsideModels and PS.ClientsideModels[ent] then
		for _, mdl in pairs(PS.ClientsideModels[ent]) do
			if IsValid(mdl) then mdl:Remove() end
		end
		PS.ClientsideModels[ent] = nil
	end

	if PS_AccessoryCustomizations then
		PS_AccessoryCustomizations[ent] = nil
	end

	-- Resolved bone/attachment indices for this player. Keyed by the entity itself, so
	-- leaving it behind would pin the entity table for the rest of the map.
	lookupCache[ent] = nil

	-- invalidplayeritems is keyed by EntIndex, so clear that player's pending queue too.
	local idx = ent:EntIndex()
	if idx then invalidplayeritems[idx] = nil end
end)

-- Leak check. Run this in the client console any time — ideally late in a busy map,
-- since the failure mode it detects only accumulates with join/leave churn.
--
-- ORPHANED should always be 0. Anything above zero means ClientsideModels are being
-- kept for players who have left, which is the bug PS_CleanupClientsideModels fixes.
-- Left unchecked those exhaust the clientside entity limit and models silently stop
-- rendering for everyone until the map changes.
concommand.Add("ps_leakcheck", function()
	local owners, models, orphaned, orphanOwners = 0, 0, 0, 0
	for ply, tbl in pairs(PS.ClientsideModels or {}) do
		owners = owners + 1
		local dead = not IsValid(ply)
		if dead then orphanOwners = orphanOwners + 1 end
		for _, mdl in pairs(tbl) do
			if IsValid(mdl) then
				models = models + 1
				if dead then orphaned = orphaned + 1 end
			end
		end
	end

	local custEntries, custDead = 0, 0
	for ply in pairs(PS_AccessoryCustomizations or {}) do
		custEntries = custEntries + 1
		if not IsValid(ply) then custDead = custDead + 1 end
	end

	local pending = 0
	for _ in pairs(invalidplayeritems) do pending = pending + 1 end

	MsgC(Color(100, 180, 255), "[PS leakcheck]\n")
	MsgC(color_white, string.format("  players tracked : %d  (%d invalid)\n", owners, orphanOwners))
	MsgC(color_white, string.format("  live models     : %d\n", models))
	MsgC(orphaned > 0 and Color(255, 80, 80) or Color(120, 220, 120),
		string.format("  ORPHANED        : %d  %s\n", orphaned,
			orphaned > 0 and "<-- LEAKING, cleanup hook is not firing" or "(ok)"))
	MsgC(custDead > 0 and Color(255, 200, 80) or color_white,
		string.format("  customizations  : %d  (%d for invalid players)\n", custEntries, custDead))
	MsgC(color_white, string.format("  pending queue   : %d entries\n", pending))
	MsgC(color_white, string.format("  players on server: %d\n", #player.GetAll()))
end)

local function CachedLookup(ply, item_id, name, isAttachment)
	local byPly = lookupCache[ply]
	if not byPly then
		byPly = {}
		lookupCache[ply] = byPly
	end

	local model = ply:GetModel()
	local entry = byPly[item_id]
	if entry and entry.name == name and entry.model == model and entry.attach == isAttachment then
		return entry.id
	end

	local id
	if isAttachment then
		id = ply:LookupAttachment(name)
	else
		id = ply:LookupBone(name)
	end

	byPly[item_id] = { name = name, model = model, attach = isAttachment, id = id }
	return id
end

-- Entity:GetColor builds and returns a fresh table on every call. GetColor4Part returns the
-- same four channels as plain numbers. Resolved once here rather than branched per draw,
-- with a fallback so an older build still works.
local ReadColor4
do
	local entMeta = FindMetaTable('Entity')
	if entMeta and entMeta.GetColor4Part then
		ReadColor4 = entMeta.GetColor4Part
	else
		ReadColor4 = function(ent)
			local c = ent:GetColor()
			return c.r, c.g, c.b, c.a
		end
	end
end

hook.Add('PostPlayerDraw', 'PS_PostPlayerDraw', function(ply)
	if not ply:Alive() then return end
	if not PS.ClientsideModels[ply] then return end

	-- Timing is gated up front rather than measured unconditionally and discarded at the
	-- bottom. The old form called SysTime() twice on every invocation — including before
	-- the Alive() check, on a path that then returned without ever using it — to feed a
	-- print behind PS.Config.Debug, testing that flag only after the work it guards.
	local debugging = PS and PS.Config and PS.Config.Debug
	local t1 = debugging and SysTime() or 0

	-- Player model color is already set server-side and networked automatically
	-- We only need to draw clientside accessory models here

	for item_id, model in pairs(PS.ClientsideModels[ply]) do
		local ITEM = PS.Items[item_id]

		-- Remove the entity before dropping the reference. Nilling the table entry on
		-- its own orphans the ClientsideModel — it stays alive, holding a slot against
		-- the clientside entity cap, with nothing left pointing at it.
		if not ITEM or (not ITEM.Attachment and not ITEM.Bone) then
			if IsValid(model) then model:Remove() end
			PS.ClientsideModels[ply][item_id] = nil
			continue
		end

		local pos, ang
		if ITEM.Attachment then
			local attach_id = CachedLookup(ply, item_id, ITEM.Attachment, true)
			if not attach_id then continue end
			local attach = ply:GetAttachment(attach_id)
			if not attach then continue end
			pos = attach.Pos
			ang = attach.Ang
		else
			local override = PS_ItemDefaultOverrides and PS_ItemDefaultOverrides[item_id]
			local bone_id = CachedLookup(ply, item_id, (override and override.bone) or ITEM.Bone, false)
			if not bone_id then continue end
			pos, ang = ply:GetBonePosition(bone_id)
			-- GetBonePosition returns nil,nil when the bone matrix isn't set up yet,
			-- which happens routinely on the spawn frame. Passing that on ends in
			-- model:SetPos(nil), and because this is PostPlayerDraw the error repeats
			-- every frame rather than once.
			if not pos or not ang then continue end
		end

		model, pos, ang = ITEM:ModifyClientsideModel(ply, model, pos, ang)
		model:SetPos(pos)
		model:SetAngles(ang)
		model:SetRenderOrigin(pos)
		model:SetRenderAngles(ang)
		model:SetupBones()

		-- Render state is set and reset UNCONDITIONALLY around every accessory draw.
		--
		-- render.SetColorModulation and render.SetBlend are global, and PostPlayerDraw runs
		-- after the player model has already been drawn — so whatever modulation the player
		-- was drawn with is still active when we get here. Setting it per accessory is not
		-- just how the accessory's own colour is applied, it is what isolates the accessory
		-- from the player's render state.
		--
		-- Skipping the call when there is nothing to apply does NOT leave the identity
		-- transform in place, it leaves the player's. That is how a modulation-coloured
		-- playermodel ends up tinting every accessory on it, and why the reset below is
		-- also unconditional rather than paired to a branch.
		--
		-- Read from the entity. GetColor4Part returns the four channels as plain numbers,
		-- so this costs an accessor call and no allocation — Entity:GetColor would build a
		-- fresh table per accessory per frame.
		if ITEM.UseColor2Proxy then
			-- Colour already lives in the $color2 proxy; modulation must be neutral so it
			-- neither double-tints nor inherits the player's.
			render.SetColorModulation(1, 1, 1)
			render.SetBlend(1)
		else
			local r, g, b, a = ReadColor4(model)
			render.SetColorModulation(r / 255, g / 255, b / 255)
			render.SetBlend(a / 255)
		end

		model:DrawModel()

		render.SetColorModulation(1, 1, 1)
		render.SetBlend(1)

		model:SetRenderOrigin()
		model:SetRenderAngles()
	end

	if debugging then
		local dt = (SysTime() - t1) * 1000 -- ms
		if dt > 2 then
			print(string.format('[Pointshop] PostPlayerDraw for %s took %.2f ms', tostring(ply), dt))
		end
	end
end)
