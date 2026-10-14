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
-- RR TEXT IDS — 3 bits, 0 = clear
-- ============================================================================

RRTEXT_NONE              = 0
RRTEXT_VICTIMS_WIN       = 1
RRTEXT_BEAR_WIN          = 2
RRTEXT_DRAW              = 3
RRTEXT_BEAR_WIN_INFECT   = 4
RRTEXT_HIDERS_WIN        = 5
RRTEXT_SEEKERS_WIN       = 6
RRTEXT_HAS_DRAW          = 7

-- ============================================================================
-- MESSAGE REGISTRY — PS_Notify message IDs, 6 bits (0-63)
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

-- Gamemode round rewards (Bear Hunt)
Reg(29, "notify.survived",              {"u", "s"})   -- pts, trail msg
Reg(30, "notify.total_infection",        {})
Reg(31, "notify.victims_win",            {"u", "s"})  -- pts, trail msg
Reg(32, "notify.bear_wins",              {"u"})       -- pts
Reg(33, "notify.death_payout",           {"u", "u", "u", "u", "s"}) -- timePts, killPts, total, seconds, trail msg
Reg(34, "notify.lms_jackpot",            {"u"})       -- bear count
Reg(35, "notify.lms_bonus",             {"u", "u"})  -- bear count, perBear pts

-- Gamemode round rewards (HaS)
Reg(36, "notify.stayed_hidden",          {"u", "s"})  -- pts, trail msg
Reg(37, "notify.everyone_found",         {})
Reg(38, "notify.caught_payout",          {"u", "u", "s"}) -- seconds, timePts, trail msg

-- Taunt
Reg(39, "notify.taunt_reward",           {"u", "s"})  -- pts, trail msg

-- ============================================================================
-- ANNOUNCEMENT REGISTRY — GM_Announcement IDs, 6 bits (0-63)
-- ============================================================================

PS_ANNOUNCE = PS_ANNOUNCE or {}

local function RegAnn(id, key, params)
	PS_ANNOUNCE[id] = { key = key, params = params or {} }
	PS_ANNOUNCE[key] = id
end

-- Bear Hunt announcements
RegAnn(1,  "ann.normal_round",          {})
RegAnn(2,  "ann.infection_round",       {"s"})         -- player name
RegAnn(3,  "ann.last_man_standing",     {"s"})         -- player name
RegAnn(4,  "ann.second_wind",           {})
RegAnn(5,  "ann.player_left",           {"s"})         -- player name
RegAnn(6,  "ann.new_bear",              {"s"})         -- player name

-- HaS announcements
RegAnn(7,  "ann.seeker_chosen",         {"s", "u"})    -- player name, blind seconds
RegAnn(8,  "ann.seeker_can_see",        {})
RegAnn(9,  "ann.seeker_afk",            {"s"})         -- player name
RegAnn(10, "ann.player_left_has",       {"s"})         -- player name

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

-- ============================================================================
-- RRTEXT RESOLVER — client-side lookup from lang tables
-- ============================================================================

if CLIENT then
	function PS_ResolveRRText(id)
		local lookup = {
			[RRTEXT_NONE]            = "",
			[RRTEXT_VICTIMS_WIN]     = BearLang and BearLang.VictimsWin or "Victims Win!",
			[RRTEXT_BEAR_WIN]        = BearLang and BearLang.BearWin or "Bear Wins!",
			[RRTEXT_DRAW]            = BearLang and BearLang.DrawRnd or "Draw!",
			[RRTEXT_BEAR_WIN_INFECT] = (BearLang and BearLang.BearWin or "Bear Wins!") .. " (Total Infection!)",
			[RRTEXT_HIDERS_WIN]      = HASLang and HASLang.HidersWin or "Hiders Win!",
			[RRTEXT_SEEKERS_WIN]     = HASLang and HASLang.SeekersWin or "Seekers Win!",
			[RRTEXT_HAS_DRAW]        = HASLang and HASLang.DrawRnd or "Draw!",
		}
		return lookup[id] or ""
	end
end

-- ============================================================================
-- GM_ANNOUNCEMENT — server broadcast + client receiver
-- ============================================================================

if SERVER then
	function PS_BroadcastAnnouncement(annKey, ...)
		local id = PS_ANNOUNCE[annKey]
		if not id then return end
		local def = PS_ANNOUNCE[id]
		local args = {...}

		net.Start("GM_Announcement")
			net.WriteUInt(id, 6)
			for i, ptype in ipairs(def.params) do
				if ptype == "s" then
					net.WriteString(tostring(args[i] or ""))
				elseif ptype == "u" then
					net.WriteUInt(tonumber(args[i]) or 0, 24)
				end
			end
		net.Broadcast()
	end
end

if CLIENT then
	net.Receive("GM_Announcement", function()
		local annID = net.ReadUInt(6)
		local def = PS_ANNOUNCE[annID]
		if not def then return end

		local params = {}
		for i, ptype in ipairs(def.params) do
			if ptype == "s" then
				params[i] = net.ReadString()
			elseif ptype == "u" then
				params[i] = net.ReadUInt(24)
			end
		end

		local tpl = PS_ANNOUNCE_TEMPLATES and PS_ANNOUNCE_TEMPLATES[def.key]
		if tpl then
			chat.AddText(Color(255, 200, 50), tpl(params))
		end
	end)
end
