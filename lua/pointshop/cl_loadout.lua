--[[
	pointshop/cl_loadout.lua

	Loadouts, client side: the definitions and which one is on.

	They live here, in the player's own data folder, and never reach the server's storage. That
	is the whole design: an outfit is a preference, it belongs to the person who made it, and
	keeping eight of them per player in SQL would be paying for something purely cosmetic.

	It is also what makes them survive a rejoin or a map change without the server remembering
	anything -- the client still has the file, so it re-applies on spawn. If a player wipes
	their own files they lose their outfits, which is the trade.
]]--

if not CLIENT then return end

PS = PS or {}
PS.Loadouts = PS.Loadouts or {}

local L = PS.Loadouts

-- One file per slot, named after the slot number.
--
-- The folder is the list, and the names are the slots -- so trying someone else's loadout is
-- dropping their file in and renaming it to the slot you want it in. A single blob could not
-- do that: you would have to open it, find the right entry, and paste theirs over it.
--
-- Which is also why the active slot does NOT live in there. The folder holds exactly 1.json
-- through 8.json and nothing else, so there is never a question about what a file in it is.
local DIR       = "pointshop/loadouts"
local DATA_PATH = "pointshop/loadouts.json"   -- the active slot, and nothing else

local function SlotFile(i)
	return DIR .. "/" .. i .. ".json"
end

-- Eight is a decision, not a limit of the format: a fixed set of slots keeps the panel a
-- simple list and bounds what the server validates on each apply.
L.MAX = 8

-- { [1] = { name, model, colour = {r,g,b}, useColor2, items = { {id, mods}, ... } }, ... }
L.Slots  = {}
L.Active = nil

-- Whatever the server refused last time, by item id, so the panel can say why.
L.Refused = {}

-- ============================================================================
-- STORAGE
-- ============================================================================

local function ReadStored()
	if not file.Exists(DATA_PATH, "DATA") then return {} end

	local raw = file.Read(DATA_PATH, "DATA")
	if not raw or raw == "" then return {} end

	local ok, tbl = pcall(util.JSONToTable, raw)
	return (ok and istable(tbl)) and tbl or {}
end

-- Written outright, NOT merged into what is already there.
--
-- This was a read-modify-write like the theme's file, copied along with its reasoning: a save
-- names only what it changes, so writing the active slot cannot destroy the definitions. That
-- reasoning stopped being true when the definitions moved into a file per slot -- this file
-- holds one key now, and there is nothing here for a merge to protect.
--
-- It was also unable to express the one thing that matters most. `{ active = nil }` IS the
-- empty table, so `for k, v in pairs(changes)` iterated zero times and the merge kept whatever
-- was on disk. Taking a loadout off could therefore never be saved: L.Clear set L.Active to
-- nil, the write silently preserved the old slot number, and reopening the panel read it back
-- and marked a loadout you were not wearing as worn, with "Take this off" on it.
local function WriteActive(active)
	if not file.IsDir("pointshop", "DATA") then file.CreateDir("pointshop") end

	-- `false` rather than an absent key, so "nothing is worn" is a value the file states
	-- rather than one the reader has to infer from a gap.
	file.Write(DATA_PATH, util.TableToJSON({ active = active or false }, true))
end

-- A slot per file: written when it holds something, deleted when it does not.
--
-- Deleting is what makes an empty slot actually empty on disk, so the folder always says the
-- truth about what you have -- an 8.json left behind by a slot you cleared would come back
-- the next time anything reloaded.
function L.Save()
	if not file.IsDir("pointshop", "DATA") then file.CreateDir("pointshop") end
	if not file.IsDir(DIR, "DATA") then file.CreateDir(DIR) end

	for i = 1, L.MAX do
		local path = SlotFile(i)
		local slot = L.Slots[i]

		if istable(slot) then
			file.Write(path, util.TableToJSON(slot, true))
		elseif file.Exists(path, "DATA") then
			file.Delete(path)
		end
	end

	WriteActive(L.Active)
end

-- Re-read from disk. Called on load and whenever the panel opens, so a file dropped into the
-- folder mid-session is picked up rather than needing a restart -- which is the whole point
-- of the folder being the list.
function L.Load()
	L.Slots = {}

	for i = 1, L.MAX do
		local raw = file.Read(SlotFile(i), "DATA")

		if raw and raw ~= "" then
			-- Guarded: these are files a player can hand-edit or be handed by someone else,
			-- so a malformed one is expected eventually and must cost only its own slot.
			local ok, slot = pcall(util.JSONToTable, raw)
			if ok and istable(slot) and istable(slot.items) then L.Slots[i] = slot end
		end
	end

	local stored = ReadStored()
	L.Active = isnumber(stored.active) and stored.active or nil
	if L.Active and not L.Slots[L.Active] then L.Active = nil end
end

-- ============================================================================
-- CAPTURE
-- ============================================================================

-- What the player is wearing right now, as a loadout.
--
-- Reads the client's own copy of the inventory rather than asking the server, because the
-- client already has it -- PS_Items is synced for its owner -- and because a capture is about
-- what this person can see on themselves.
-- A playermodel's current settings, read off the character.
--
-- Not from PS_Items[id].Modifiers, which is where everything else comes from. That cache is
-- filled when the client joins and never again for a playermodel: the customization handler
-- updates the server's copy and the customization store, and the client's copy sits at
-- whatever it was at join. Reading it captured the colour, skin and bodygroups the player had
-- when they connected rather than the ones they are wearing.
--
-- Accessories are not affected and keep using the cache -- their base writes the client's copy
-- in ApplyAccessorySettings, so it stays current.
--
-- The channel is the item's, not a guess. UseColor2Proxy true means the colour is in the
-- proxy, which reads back as a 0-1 vector; false means it is modulation, which reads back as
-- a Color. The other channel is neutral by then and reading it gives white.
local function WornModelMods(ply, ITEM)
	-- Only the ones the ITEM says are choices.
	--
	-- Walking 0 to GetNumBodyGroups() captured every group the model has, including the ones
	-- the item pins to a single value and group 0, which it does not declare at all. Those are
	-- not settings -- a bodygroup with one option cannot be chosen wrong or right, and storing
	-- it writes down a decision nobody made.
	--
	-- ITEM.Bodygroups is the item saying which are which: an entry with more than one value is
	-- offered to the player, and an entry with one is fixed. No declaration means nothing is
	-- adjustable, so nothing is captured.
	local bodygroups = {}

	for _, def in pairs(ITEM.Bodygroups or {}) do
		if istable(def) and def.id and istable(def.values) and #def.values > 1 then
			bodygroups[def.id] = ply:GetBodygroup(def.id)
		end
	end

	local colour

	if ITEM.UseColor2Proxy then
		local v = ply:GetPlayerColor()
		colour = { math.Round(v.x * 255), math.Round(v.y * 255), math.Round(v.z * 255) }
	else
		local c = ply:GetColor()
		colour = { c.r, c.g, c.b }
	end

	return {
		skin        = ply:GetSkin(),
		bodygroups  = bodygroups,
		playercolor = colour,
	}
end

function L.Capture(name)
	local ply = LocalPlayer()
	local items = {}

	for id, data in pairs(ply.PS_Items or {}) do
		local ITEM = PS.Items[id]

		-- Models and accessories only. The server refuses the rest anyway, but capturing them
		-- would put items in the file that every apply reports as refused -- so the player
		-- would be told their loadout was partly refused every single time, for wearing a
		-- powerup they never asked to include.
		if data.Equipped and ITEM and PS.IsLoadoutItem(ITEM) then
			local mods

			if PS.IsPlayermodelItem(ITEM) then
				mods = WornModelMods(ply, ITEM)
			else
				-- The customization store first, PS_Items second.
				--
				-- Customizing an accessory goes panel -> server -> PS_AccessoryCustomization_
				-- Update broadcast, and that broadcast fills PS_AccessoryCustomizations. It
				-- does not touch PS_Items[id].Modifiers, which is only written when OnModify
				-- runs on this client -- which the panel's save path never does.
				--
				-- So PS_Items held whatever arrived at join, and a loadout saved right after
				-- changing an offset recorded the old offset. PS_GetCustomization reads the
				-- store the broadcast actually fills.
				mods = (PS_GetCustomization and PS_GetCustomization(ply, id)) or data.Modifiers
			end

			items[#items + 1] = { id = id, mods = mods }
		end
	end

	-- Items only.
	--
	-- There were `colour` and `useColor2` fields alongside. The colour was a duplicate of the
	-- playermodel entry's own playercolor, and the flag was a copy of ITEM.UseColor2Proxy --
	-- a property of the item, so a saved loadout held a snapshot of it and went on asserting
	-- the old value after the item changed.
	return {
		name  = name or ("Loadout " .. os.date("%H:%M")),
		items = items,
	}
end

-- ============================================================================
-- APPLY
-- ============================================================================

function L.Apply(index)
	local slot = L.Slots[index]
	if not slot then return end

	-- Items only. The colour is in the playermodel entry's own modifiers, which are in this
	-- table already, and the channel is ITEM.UseColor2Proxy from the shared item table -- so
	-- the server can work both out and neither is ours to assert.
	net.Start("PS_Loadout_Apply")
		net.WriteTable(slot.items)
	net.SendToServer()

	L.Active = index
	L.Save()
end

function L.Clear()
	net.Start("PS_Loadout_Clear")
	net.SendToServer()

	L.Active = nil
	L.Refused = {}
	L.Save()
end

net.Receive("PS_Loadout_Result", function()
	local blocked = net.ReadBool()
	local refused = net.ReadTable()

	-- Two different things, said differently.
	--
	-- Blocked is the whole loadout: nothing in it was wearable, so nothing was applied. A
	-- partial refusal is the outfit going on with pieces missing, which is worth saying but is
	-- not a failure -- and the panel greys the entries either way, so this is only here to
	-- stop the missing hat being something you have to notice for yourself.
	-- No sound. This can fire on a round change or a forced team swap -- things the player did
	-- not do -- and a noise for something they did not ask for is the kind of thing that is
	-- charming once and grating by the tenth round.
	if blocked then
		notification.AddLegacy("You cannot use that loadout right now.", NOTIFY_ERROR, 4)
		L.Active = nil
		L.Save()
	elseif istable(refused) and #refused > 0 then
		notification.AddLegacy("Some items could not be equipped right now.", NOTIFY_HINT, 4)
	end

	L.Refused = {}
	if istable(refused) then
		for _, entry in ipairs(refused) do
			if entry.id then L.Refused[entry.id] = entry.reason or "Refused." end
		end
	end

	hook.Run("PS_LoadoutResult", L.Refused)
end)

-- ============================================================================
-- SPAWN
-- ============================================================================

L.Load()

-- Re-applies when the SERVER asks, which is what makes an outfit outlive a rejoin or a map
-- change while the server stores nothing.
--
-- This was an InitPostEntity timer that guessed at readiness -- three seconds, then a poll for
-- alive, team and inventory. All three of those are the server's to know: it decides when the
-- player has spawned, what team they are on, and when their inventory has finished loading.
-- Guessing at them from here is how a join ended up applying against an empty inventory from
-- an unassigned team and being refused item by item.
--
-- The server asks at exactly two moments, spawn and team change, and this answers.
net.Receive("PS_Loadout_Prompt", function()
	if L.Active and L.Slots[L.Active] then L.Apply(L.Active) end
end)

-- Overlay framing self-test. Reads a synthetic set written with the real framing and diffs
-- each entry against the local copy of the same vectors. See ps_loadout_selftest on the server
-- for what it is proving and why the modifier round trip alone was not enough.
net.Receive("PS_LoadoutSelfTest", function()
	local count    = net.ReadUInt(5)
	local expected = PS_DeltaTestVectors and #PS_DeltaTestVectors or 0

	if count ~= expected then
		MsgC(Color(255, 80, 80), "[PS loadout] FAIL  ", color_white,
			string.format("count read back as %d, expected %d\n", count, expected))
		return
	end

	local fails = 0

	for i = 1, count do
		local id   = net.ReadString()
		local mods = PS_ReadModifiers()

		local vec     = PS_DeltaTestVectors[i]
		local wantID  = "selftest_" .. i

		if id ~= wantID then
			-- Reported and then kept reading. A wrong id means the stream is already
			-- misaligned, so every entry after this one is nonsense too -- but stopping here
			-- would hide which entry first went wrong when several do.
			MsgC(Color(255, 80, 80), "  FAIL  ", color_white,
				string.format("entry %d id read back as %q, expected %q\n", i, id, wantID))
			fails = fails + 1

		else
			local ok, err = PS_DeltaCompare(vec.mods, mods)
			if ok then
				MsgC(Color(120, 220, 120), "  PASS  ", color_white, vec.name .. "\n")
			else
				MsgC(Color(255, 80, 80), "  FAIL  ", color_white, vec.name .. "\n")
				MsgC(Color(255, 180, 180), "        " .. tostring(err) .. "\n")
				fails = fails + 1
			end
		end
	end

	if fails == 0 then
		MsgC(Color(120, 220, 120), string.format("[PS loadout] overlay framing OK across %d entries\n", count))
	end
end)
