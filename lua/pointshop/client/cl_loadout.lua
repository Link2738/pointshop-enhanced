--[[
	pointshop/client/cl_loadout.lua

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

-- One file per slot, named after the slot number, in a folder per server.
--
-- The folder is the list, and the names are the slots -- so trying someone else's loadout is
-- dropping their file in and renaming it to the slot you want it in. A single blob could not
-- do that: you would have to open it, find the right entry, and paste theirs over it.
--
-- Per server because a client's data folder is shared by every server it joins. One shared
-- list meant a loadout made here was offered on any other server running this shop, against
-- that server's items, and refused piece by piece there.
--
--   pointshop/loadouts/<server>/1.json .. 8.json    the slots, and nothing else
--   pointshop/loadouts.json                          { servers = { [<server>] = active slot } }
--
-- The active slot is kept out of the slot folders so each one holds exactly 1.json to 8.json
-- and there is never a question about what a file in it is.
local ROOT        = "pointshop/loadouts"
local ACTIVE_PATH = "pointshop/loadouts.json"

-- This server's folder name: its address, made safe for a path ("1.2.3.4:27015" becomes
-- "1_2_3_4_27015"). The address rather than the hostname, which owners rename.
--
-- Asked each time rather than captured at load, so it can never be a value read before the
-- connection was up.
local function ServerKey()
	local addr = game.GetIPAddress and game.GetIPAddress() or ""
	addr = string.gsub(addr or "", "[^%w%-]", "_")
	return addr ~= "" and addr or "default"
end

local function Dir()
	return ROOT .. "/" .. ServerKey()
end

local function SlotFile(i)
	return Dir() .. "/" .. i .. ".json"
end

-- Eight is a decision, not a limit of the format: a fixed set of slots keeps the panel a
-- simple list and bounds what the server validates on each apply.
L.MAX = 8

-- { [1] = { name, items = { { id, mods }, ... } }, ... }
--
-- Slots saved by older builds may also carry model, colour and useColor2. Nothing reads them.
L.Slots  = {}
L.Active = nil

-- Whatever the server refused last time, by item id, so the panel can say why.
L.Refused = {}

-- ============================================================================
-- STORAGE
-- ============================================================================

local function ReadStored()
	if not file.Exists(ACTIVE_PATH, "DATA") then return {} end

	local raw = file.Read(ACTIVE_PATH, "DATA")
	if not raw or raw == "" then return {} end

	local ok, tbl = pcall(util.JSONToTable, raw)
	return (ok and istable(tbl)) and tbl or {}
end

local function EnsureDir()
	if not file.IsDir("pointshop", "DATA") then file.CreateDir("pointshop") end
	if not file.IsDir(ROOT, "DATA") then file.CreateDir(ROOT) end
	if not file.IsDir(Dir(), "DATA") then file.CreateDir(Dir()) end
end

-- Moves loadouts from before they were kept per server into this server's folder, once.
--
-- Before, the slots sat directly in pointshop/loadouts/ and pointshop/loadouts.json held
-- { active = n }. They were almost certainly made on the server the player plays on, so the
-- first server joined after the change takes them. Only if that server has no folder yet:
-- loadouts already kept per server are never overwritten.
local function MigrateShared()
	if file.IsDir(Dir(), "DATA") then return end

	local moved = false
	for i = 1, L.MAX do
		local old = ROOT .. "/" .. i .. ".json"
		local raw = file.Read(old, "DATA")
		if raw and raw ~= "" then
			EnsureDir()
			file.Write(SlotFile(i), raw)
			file.Delete(old)
			moved = true
		end
	end

	local stored = ReadStored()
	if isnumber(stored.active) or stored.active == false then
		local servers = istable(stored.servers) and stored.servers or {}
		if moved and isnumber(stored.active) then servers[ServerKey()] = stored.active end
		file.Write(ACTIVE_PATH, util.TableToJSON({ servers = servers }, true))
	end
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

	-- One entry per server, so this file is read and the other servers' entries kept.
	--
	-- `false` rather than an absent key, so "nothing is worn" is a value the file states
	-- rather than one the reader has to infer from a gap.
	local stored = ReadStored()
	local servers = istable(stored.servers) and stored.servers or {}
	servers[ServerKey()] = active or false

	file.Write(ACTIVE_PATH, util.TableToJSON({ servers = servers }, true))
end

-- A slot per file: written when it holds something, deleted when it does not.
--
-- Deleting is what makes an empty slot actually empty on disk, so the folder always says the
-- truth about what you have -- an 8.json left behind by a slot you cleared would come back
-- the next time anything reloaded.
function L.Save()
	EnsureDir()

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
	MigrateShared()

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
	local active = istable(stored.servers) and stored.servers[ServerKey()]
	L.Active = isnumber(active) and active or nil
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
				-- The player's OWN settings for the item, or nothing.
				--
				-- Not what is currently drawn (PS_GetCustomization), which for an item the
				-- player never customized is the item's defaults -- the owner's override at the
				-- moment of saving. Saving that baked the defaults into the loadout, so an owner
				-- tuning a hat later never reached it. With no settings stored, the defaults are
				-- resolved when the loadout is previewed or worn, from whatever they are then.
				--
				-- PS_Items[id].Modifiers is exactly the player's own settings, or {}: the server
				-- keeps it in step and sends the owner a delta whenever it changes
				-- (sv_customization.lua).
				local own = data.Modifiers
				mods = (istable(own) and next(own) ~= nil) and own or nil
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

-- Longest name kept. The panel row has room for about this much.
L.NAME_MAX = 32

function L.Rename(index, name)
	local slot = L.Slots[index]
	if not slot then return end
	name = string.sub(string.Trim(tostring(name or "")), 1, L.NAME_MAX)
	if name == "" then return end

	slot.name = name
	L.Save()
end

-- A slot sent to the server and not yet answered. Shown as "putting on", not "worn": the
-- server may refuse the whole loadout, and marking it worn before it said so showed a loadout
-- as on that was not.
L.Pending = nil

-- The server drops an apply or clear sent within a second of the last one, without answering
-- (PS.RateLimit, "loadout"). So this side waits the same second rather than sending something
-- that would be silently lost and leave the slot pending.
local COOLDOWN = 1.05
local lastSent = 0

-- And gives up waiting after this long, in case an answer is lost anyway.
local PENDING_TIMEOUT = 5

local function CanSend()
	if RealTime() - lastSent < COOLDOWN then return false end
	lastSent = RealTime()
	return true
end

-- Returns false when nothing was sent: no such slot, or too soon after the last send.
function L.Apply(index)
	local slot = L.Slots[index]
	if not slot then return false end
	if not CanSend() then return false end

	-- Items only. The colour is in the playermodel entry's own modifiers, which are in this
	-- table already, and the channel is ITEM.UseColor2Proxy from the shared item table -- so
	-- the server can work both out and neither is ours to assert.
	net.Start("PS_Loadout_Apply")
		net.WriteTable(slot.items)
	net.SendToServer()

	-- Worn once the server answers (PS_Loadout_Result below), not now.
	L.Pending = index
	timer.Create("PS_LoadoutPending", PENDING_TIMEOUT, 1, function()
		if L.Pending == index then
			L.Pending = nil
			hook.Run("PS_LoadoutResult", L.Refused)
		end
	end)
	return true
end

-- Returns false when it was too soon after the last send and nothing happened.
function L.Clear()
	if not CanSend() then return false end

	net.Start("PS_Loadout_Clear")
	net.SendToServer()

	-- Not waited on: clearing always succeeds on the server, and the throttle above keeps it
	-- from being dropped.
	L.Active = nil
	L.Pending = nil
	L.Refused = {}
	L.Save()
	return true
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
	-- The answer to an apply this client sent: now, and only now, it is worn. The same message
	-- also arrives unasked, when the server re-checks a worn loadout after a sale or a respawn;
	-- with nothing pending, that one only reports.
	local pending = L.Pending
	L.Pending = nil
	timer.Remove("PS_LoadoutPending")

	if blocked then
		notification.AddLegacy("You cannot use that loadout right now.", NOTIFY_ERROR, 4)
		-- Nothing went on, so whatever the server shows is still what it showed before. An
		-- apply of a different slot leaves the old one worn; a re-check that emptied the worn
		-- one means nothing is worn.
		if not pending or pending == L.Active then L.Active = nil end
	else
		if pending then L.Active = pending end
		if istable(refused) and #refused > 0 then
			notification.AddLegacy("Some items could not be equipped right now.", NOTIFY_HINT, 4)
		end
	end
	L.Save()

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
