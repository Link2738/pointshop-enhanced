--[[
	pointshop/shared/sh_gamemodes.lua
	Gamemode modules: the one place the shop learns what game it is in.

	The full contract, and the guide to writing a module, is GAMEMODE_MODULES.md at the root
	of the addon. This file is the loader and the seam runner.

	WHERE A MODULE COMES FROM

	  1. <gamemode>/gamemode/pointshop.lua   the gamemode's own
	  2. pointshop/gamemodes/<gamemode>.lua  a fallback in the shop, for gamemodes you do not
	                                         maintain (Sandbox)
	  3. pointshop/gamemodes/_standard.lua   always loaded underneath

	The chosen module is laid over the standard one, so every field always has a value and
	the shop never has a "no module" case.

	WHEN

	From PS:Initialize, at autorun, before the gamemode loads -- categories are filtered as
	items load. So a module's top level is plain data. Seam functions run later, on events.

	BOTH REALMS READ THE SAME FILE

	Message IDs are numbered from the module, so a client that loaded a different module than
	the server would decode every gamemode notification wrongly. The server tells each player
	which module it loaded (PS_ModuleCheck), and a client that disagrees says so loudly.
]]--

PS.Gamemode = PS.Gamemode or {}

-- The merged module. Never nil once PS:Initialize has run.
PS.Module = PS.Module or nil

-- Where it came from, for the realm check and for logs: a Lua path, or "_standard".
PS.ModuleSource = PS.ModuleSource or "_standard"

local STANDARD_PATH = "pointshop/gamemodes/_standard.lua"

-- Used only if _standard.lua itself is missing or broken, so the shop still starts.
local BUILTIN_STANDARD = {
	teamGating = true, categories = {}, playerColor = "shop", showPlayerColor = true,
	readySignal = false, messages = {}, seams = {},
}

-- The fields a module may set and the type each must be. Anything else is reported at load:
-- a misspelt field otherwise does nothing, silently, which is the worst way to find out.
local FIELD_TYPES = {
	teamGating = "boolean", categories = "table", playerColor = "string",
	showPlayerColor = "boolean", readySignal = "boolean", messages = "table", seams = "table",
}

local KNOWN_SEAMS = { CanAct = true, Wear = true }

local function Err(msg) ErrorNoHalt("[PointShop] " .. msg .. "\n") end

-- Includes a module file and returns its table, or nil. Errors are reported, never thrown:
-- a broken module must not stop the shop starting.
local function LoadFile(path)
	local ok, result = pcall(include, path)
	if not ok then
		Err("Module '" .. path .. "' failed to load: " .. tostring(result))
		return nil
	end
	if not istable(result) then
		Err("Module '" .. path .. "' must return a table.")
		return nil
	end
	return result
end

-- Does a Lua file exist? Tried under the spellings a client can see a gamemode file by, since
-- a connected client cannot always find files inside a gamemode folder by one of them alone.
local function LuaFileExists(path)
	return file.Exists(path, "LUA") or file.Exists("gamemodes/" .. path, "LUA")
end

local function FindModulePath(gm)
	local own = gm .. "/gamemode/pointshop.lua"
	if LuaFileExists(own) then return own end

	local fallback = "pointshop/gamemodes/" .. gm .. ".lua"
	if file.Exists(fallback, "LUA") then return fallback end

	return nil
end

-- Lays a module over the standard one. Top-level fields replace; nothing is deep-merged, so
-- a module's categories table is the whole categories table.
local function Merge(standard, module, source)
	local out = table.Copy(standard)

	for k, v in pairs(module) do
		local want = FIELD_TYPES[k]
		if not want then
			Err(string.format("Module '%s' sets unknown field '%s'. It is ignored.", source, tostring(k)))
		elseif type(v) ~= want then
			Err(string.format("Module '%s': '%s' must be a %s, got a %s. Using the standard value.",
				source, k, want, type(v)))
		else
			out[k] = v
		end
	end

	for name, fn in pairs(out.seams) do
		if not KNOWN_SEAMS[name] then
			Err(string.format("Module '%s' has unknown seam '%s'. It is never called.", source, tostring(name)))
		elseif not isfunction(fn) then
			Err(string.format("Module '%s': seam '%s' must be a function.", source, name))
			out.seams[name] = nil
		end
	end

	return out
end

function PS:LoadGamemodeModule()
	if SERVER then AddCSLuaFile(STANDARD_PATH) end
	local standard = LoadFile(STANDARD_PATH) or BUILTIN_STANDARD

	local gm = engine.ActiveGamemode() or ""
	local path = gm ~= "" and FindModulePath(gm) or nil

	local module, source = nil, "_standard"
	if path then
		-- Sent before it is included, so the client gets the same file. A module only the
		-- server had would leave the two realms disagreeing about categories and messages.
		if SERVER then AddCSLuaFile(path) end
		module = LoadFile(path)
		if module then source = path end
	end

	self.Module = Merge(standard, module or {}, source)
	self.ModuleSource = source

	-- The old name, kept for anything outside the shop that still reads it.
	self.GamemodeProfile = self.Module

	self:RegisterModuleMessages()

	PS.Dbg("PS", "Gamemode module: " .. source ..
		" (teamGating=" .. tostring(self.Module.teamGating) ..
		", readySignal=" .. tostring(self.Module.readySignal) .. ")")
end

-- The old name. PS:Initialize used to call this.
PS.LoadGamemodeProfile = PS.LoadGamemodeModule

-- ============================================================================
-- SETTINGS
-- ============================================================================

-- The module in force. The built-in defaults until PS:Initialize has loaded one, so nothing
-- that asks early gets an error.
local function M() return PS.Module or BUILTIN_STANDARD end

function PS:UsesTeamGating()
	return M().teamGating ~= false
end

-- Only an explicit `false` skips a folder, so adding a category never means editing modules.
function PS:IsCategoryEnabled(folder)
	return M().categories[folder] ~= false
end

function PS:GamemodeOwnsPlayerColor()
	return M().playerColor == "gamemode"
end

function PS:ShowsPlayerColorPicker()
	return M().showPlayerColor ~= false
end

function PS:UsesReadySignal()
	return M().readySignal == true
end

-- The team list a category should gate on, or nil for "whatever the category says".
function PS:CategoryTeamOverride(folder)
	local entry = M().categories[folder]
	if istable(entry) and entry.teams then return entry.teams end
	return nil
end

-- ============================================================================
-- MESSAGES
-- ============================================================================

-- Notification IDs travel as 6 bits (sh_net_strings.lua), so 0-63.
local MAX_MSG_ID = 63
local PARAM_TYPES = { u = true, s = true, i = true, f = true }

-- IDs handed to the current module, so a Lua refresh can take them back before re-adding.
local moduleMsgIds = {}

-- Adds the module's messages to PS_MSG, numbered after the shop's own in sorted key order.
-- Both realms read the same module and sort the same way, so both get the same IDs.
function PS:RegisterModuleMessages()
	if not PS_MSG then return end

	for _, id in ipairs(moduleMsgIds) do
		local def = PS_MSG[id]
		if def then PS_MSG[def.key] = nil end
		PS_MSG[id] = nil
	end
	moduleMsgIds = {}

	local nextId = 0
	for k in pairs(PS_MSG) do
		if isnumber(k) and k >= nextId then nextId = k + 1 end
	end

	local keys = {}
	for key in pairs(self.Module.messages) do keys[#keys + 1] = key end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)

	for _, key in ipairs(keys) do
		local params = self.Module.messages[key]
		local problem

		if not isstring(key) then
			problem = "keys must be strings"
		elseif string.StartWith(key, "notify.") then
			problem = "the notify. prefix belongs to the shop"
		elseif PS_MSG[key] then
			problem = "the key is already registered"
		elseif not istable(params) then
			problem = "its value must be a list of argument types"
		elseif nextId > MAX_MSG_ID then
			problem = "there are no message IDs left (64 in all)"
		else
			for _, p in ipairs(params) do
				if not PARAM_TYPES[p] then
					problem = "argument type '" .. tostring(p) .. "' is not one of u, s, i, f"
					break
				end
			end
		end

		if problem then
			Err(string.format("Module message '%s' rejected: %s.", tostring(key), problem))
		else
			PS_MSG[nextId] = { key = key, params = params }
			PS_MSG[key] = nextId
			moduleMsgIds[#moduleMsgIds + 1] = nextId
			nextId = nextId + 1
		end
	end
end

-- ============================================================================
-- SEAMS
-- ============================================================================

-- Seams that have errored, so each is reported once rather than on every call.
local seamFailed = {}

-- Offers the shop's answer to the gamemode and returns the one that stands.
--
--   PS:Seam(name, proposed, ...)  -- ... is the seam's argument list, as documented
--
-- The gamemode returns nil to agree, which is the normal case, or its own answer to override.
-- No seam, or a seam that errors, means the shop's answer stands. Called on events only.
function PS:Seam(name, proposed, ...)
	local fn = self.Module and self.Module.seams[name]
	if not fn then return proposed end

	local ok, answer = pcall(fn, ...)
	if not ok then
		if not seamFailed[name] then
			seamFailed[name] = true
			Err(string.format("Seam '%s' in %s errored, so the shop's answer stands: %s",
				name, tostring(self.ModuleSource), tostring(answer)))
		end
		return proposed
	end

	if answer == nil then return proposed end

	if answer ~= proposed and PS.Config and PS.Config.Debug then
		local ply = ...
		print(string.format("[PS SEAM] %s for %s: shop said %s, gamemode said %s",
			name, IsValid(ply) and ply:Nick() or "?", tostring(proposed), tostring(answer)))
	end

	return answer
end

-- ============================================================================
-- REALM CHECK
-- ============================================================================

if SERVER then
	util.AddNetworkString("PS_ModuleCheck")

	hook.Add("PlayerInitialSpawn", "PS_ModuleCheck", function(ply)
		if ply:IsBot() then return end
		net.Start("PS_ModuleCheck")
			net.WriteString(PS.ModuleSource or "_standard")
		net.Send(ply)
	end)
end

if CLIENT then
	net.Receive("PS_ModuleCheck", function()
		local server = net.ReadString()
		if server ~= PS.ModuleSource then
			Err(string.format("The server loaded gamemode module '%s' but this client loaded '%s'. " ..
				"Gamemode notifications and category filtering will not match the server.",
				server, tostring(PS.ModuleSource)))
		end
	end)
end
