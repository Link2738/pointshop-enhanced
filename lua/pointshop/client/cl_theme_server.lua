--[[
	pointshop/client/cl_theme_server.lua
	The server's theme, cached on disk and hash-checked.
	Moved out of cl_theme.lua (refactor stage 6).
]]

local T = PS.Theme

-- ============================================================================
-- SERVER THEME, CACHED AND HASH-CHECKED
--
-- The server's canonical sizes and colours change rarely and are identical for everyone, so
-- sending them to every player on every join is a transfer whose usual result is "you already
-- had this". Instead the server offers a hash; a client whose cache matches says nothing.
--
-- The cache is a plain file. Corruption, truncation, or an owner changing something all show
-- up the same way -- the hash does not match -- and are answered the same way, by asking for
-- the real thing.
-- ============================================================================

local CACHE_PATH = "pointshop/theme_server.json"

local function ReadCache()
	if not file.Exists(CACHE_PATH, "DATA") then return nil end

	local raw = file.Read(CACHE_PATH, "DATA")
	if not raw or raw == "" then return nil end

	local ok, tbl = pcall(util.JSONToTable, raw)
	return (ok and istable(tbl)) and tbl or nil
end

local function WriteCache(tbl)
	if not file.IsDir("pointshop", "DATA") then file.CreateDir("pointshop") end
	file.Write(CACHE_PATH, util.TableToJSON(tbl))
end

-- The server has told us what it holds. Use what we have, or ask.
net.Receive("PS_Theme_Hash", function()
	local wanted = net.ReadString()

	-- Empty means the server publishes nothing. The cache has to be cleared for that, or a
	-- theme an owner has since removed would outlive the removal on every client that still
	-- had it on disk.
	if wanted == "" then
		if file.Exists(CACHE_PATH, "DATA") then file.Delete(CACHE_PATH) end
		return
	end

	local cached = ReadCache()
	if cached and PS.ThemeSync.Hash(cached) == wanted then
		T.SetServerDefault(cached)
		return
	end

	net.Start("PS_Theme_Request")
	net.SendToServer()
end)

-- The payload itself: either the answer to the request above, or pushed because an owner
-- just changed something.
net.Receive("PS_Theme_Default", function()
	local ok, tbl = pcall(util.JSONToTable, net.ReadString())
	if not (ok and istable(tbl)) then return end

	WriteCache(tbl)
	T.SetServerDefault(tbl)
end)
