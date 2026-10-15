--[[
	sh_net_strings.lua — integer-ID registries for net messages.

	Included from sh_init.lua after sh_item_delta.lua.
	Shared: both server and client load this.
]]

-- The shop's debug line. Goes through the gamemode's COREFW logger when one is loaded, so it
-- lands in the same dump as everything else, and falls back to a plain print behind the
-- shop's own debug switch when it is not.
--
-- The shop used to call COREFW:Dbg directly. COREFW belongs to the gamemode, and the shop
-- initialises from autorun -- which on the server runs at boot, before the gamemode exists --
-- so the first debug line in PS:Initialize errored and stopped the item index being built.
-- An addon must not need a particular gamemode loaded to start.
function PS.Dbg(category, msg)
	if COREFW and COREFW.Dbg then
		COREFW:Dbg(category, msg)
	elseif PS.Config and PS.Config.Debug then
		print("[PS:" .. tostring(category) .. "] " .. tostring(msg))
	end
end

-- ============================================================================
-- ENUM TABLES — hardcoded both sides, 2 bits each
-- ============================================================================

PS_ITEMTYPE = {
	accessory   = 0,
	playermodel = 1,
	trail       = 2,
}
PS_ITEMTYPE_REV = {}
for k, v in pairs(PS_ITEMTYPE) do PS_ITEMTYPE_REV[v] = k end

PS_MOVEKEY = {
	JumpPower     = 0,
	StepSize      = 1,
	AirAccelerate = 2,
	Gravity       = 3,
}
PS_MOVEKEY_REV = {}
for k, v in pairs(PS_MOVEKEY) do PS_MOVEKEY_REV[v] = k end

-- ============================================================================
-- MESSAGE REGISTRY — PS_Notify message IDs, 6 bits (0-63)
--
-- The shop's own messages, at fixed IDs. A gamemode's module adds its own after these
-- (PS:RegisterModuleMessages in sh_gamemodes.lua), in sorted key order.
--
-- Round rewards, round announcements and the round result banner used to be registered here
-- too, for Bear Hunt and Hide and Seek by name. They belong to the gamemodes and moved there
-- (GAMEMODE_MODULES.md, audit finding M5).
-- ============================================================================

PS_MSG = PS_MSG or {}

local function Reg(id, key, params)
	PS_MSG[id] = { key = key, params = params or {} }
	PS_MSG[key] = id
end

-- ID 0 = raw string fallback (callback return strings, custom reasons)
Reg(0,  "notify.raw",                    {"s"})

-- Shop open hints
Reg(1,  "notify.open_key",               {"s"})       -- ShopKey
Reg(2,  "notify.open_command",           {"s"})       -- ShopCommand
Reg(3,  "notify.open_chat",              {"s"})       -- ShopChatCommand
Reg(4,  "notify.welcome_points",         {"u"})       -- point count

-- Points over time
Reg(5,  "notify.points_over_time",       {"u"})       -- amount

-- Permission denials
Reg(6,  "notify.not_allowed_now",        {})
Reg(7,  "notify.already_own",            {})
Reg(8,  "notify.not_purchasable",        {})
Reg(9,  "notify.admin_only",             {})
Reg(10, "notify.wrong_group",            {})
Reg(11, "notify.not_allowed_buy",        {})
Reg(12, "notify.buy_error",             {})

-- Buy/sell
Reg(13, "notify.bought_item",            {"i", "u"})  -- item index, price
Reg(14, "notify.single_use",             {})
Reg(15, "notify.sell_not_allowed",       {})
Reg(16, "notify.sell_error",             {})
Reg(17, "notify.sold_item",              {"i", "u"})  -- item index, price

-- Equip/holster
Reg(18, "notify.equip_limit",            {"u", "s"})  -- limit count, category name(s)
Reg(19, "notify.equipped_item",          {"i"})       -- item index
Reg(20, "notify.holster_not_allowed",    {})
Reg(21, "notify.holstered_item",         {"i"})       -- item index

-- Points transfer
Reg(22, "notify.cant_afford_give",       {"u"})       -- amount
Reg(23, "notify.give_rate_limit",        {})
Reg(24, "notify.gave_points_sender",     {"s", "u"})  -- recipient name, amount
Reg(25, "notify.gave_points_receiver",   {"s", "u"})  -- sender name, amount

-- Admin points
Reg(26, "notify.admin_gave_points",      {"s", "u"})  -- admin name, amount
Reg(27, "notify.admin_took_points",      {"s", "u"})  -- admin name, amount
Reg(28, "notify.admin_set_points",       {"s", "u"})  -- admin name, amount

-- Taunt. Generic: points for taunting, in any gamemode that pays for it.
Reg(29, "notify.taunt_reward",           {"u", "s"})  -- pts, trail msg

-- An appearance item equipped or holstered while a loadout is worn: it changes what the player
-- owns, and the loadout stays on top, so nothing visible happens.
Reg(30, "notify.loadout_worn",           {})

-- ============================================================================
-- ITEM INDEX — built at runtime after LoadItems()
-- ============================================================================

function PS:BuildItemIndex()
	local sorted = {}
	for item_id, _ in pairs(self.Items) do
		sorted[#sorted + 1] = item_id
	end
	table.sort(sorted)

	self.ItemIndex = {}
	self.ItemIndexReverse = {}

	for i, item_id in ipairs(sorted) do
		self.ItemIndex[i] = item_id
		self.ItemIndexReverse[item_id] = i
	end

	if SERVER then
		PS.Dbg("PS", "Built item index: " .. #sorted .. " items")
	end
end

-- ============================================================================
-- WIRE HELPERS — item ID read/write (10 bits = 1024 slots)
-- ============================================================================

function PS_WriteItemID(item_id)
	local idx = PS.ItemIndexReverse and PS.ItemIndexReverse[item_id] or 0
	net.WriteUInt(idx, 10)
end

function PS_ReadItemID()
	local idx = net.ReadUInt(10)
	if not PS.ItemIndex then return nil end
	return PS.ItemIndex[idx]
end

-- ============================================================================
-- ITEM INDEX NET SYNC — server sends index to client on spawn
-- ============================================================================

if SERVER then
	function PS:SendItemIndex(ply)
		if not self.ItemIndex then return end

		net.Start("PS_ItemIndex")
			net.WriteUInt(#self.ItemIndex, 10)
			for i, item_id in ipairs(self.ItemIndex) do
				net.WriteString(item_id)
			end
		net.Send(ply)
	end
end

if CLIENT then
	net.Receive("PS_ItemIndex", function()
		local count = net.ReadUInt(10)
		PS.ItemIndex = {}
		PS.ItemIndexReverse = {}

		for i = 1, count do
			local item_id = net.ReadString()
			PS.ItemIndex[i] = item_id
			PS.ItemIndexReverse[item_id] = i
		end
	end)
end

-- ============================================================================
-- POINTSHOP LANG LOADER — notification templates
-- ============================================================================

local function LoadLangFolder(base, code)
	local lc = code:lower()
	local folder = base .. "/" .. lc
	local files = file.Find(folder .. "/cl_*.lua", "LUA")
	if files and #files > 0 then
		for _, f in ipairs(files) do include(folder .. "/" .. f) end
		return true
	end
	return false
end

if SERVER then
	local langDir = "pointshop/lang"
	local _, dirs = file.Find(langDir .. "/*", "LUA")
	for _, d in ipairs(dirs or {}) do
		local files = file.Find(langDir .. "/" .. d .. "/*.lua", "LUA")
		for _, f in ipairs(files) do
			AddCSLuaFile(langDir .. "/" .. d .. "/" .. f)
		end
	end
	LoadLangFolder("pointshop/lang", "en")
end

if CLIENT then
	local function LoadPSLang(code)
		if not LoadLangFolder("pointshop/lang", code) then
			LoadLangFolder("pointshop/lang", "en")
		end
	end

	local gmod_lang = GetConVar("gmod_language")
	LoadPSLang(gmod_lang and gmod_lang:GetString() or "en")

	cvars.AddChangeCallback("gmod_language", function(_, _, newval)
		LoadPSLang(newval)
	end, "PS_ReloadNotifyLang")
end

