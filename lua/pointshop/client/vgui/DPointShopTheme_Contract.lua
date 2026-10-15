--[[
	pointshop/client/vgui/DPointShopTheme_Contract.lua
	The provider contract: what a theme provider hands the editor, and its validation.
	Part of DPointShopTheme; moved out of DPointShopTheme.lua (refactor stage 6).
]]

-- ============================================================================
-- PROVIDER CONTRACT
--
-- This panel is not the shop's private settings screen. It is a host: anything installed
-- alongside the shop can register appearance sections and get a live-previewed colour
-- editor without writing one. The shop registers itself through the same door as everyone
-- else, so there is no privileged path that could quietly diverge from the public one.
--
--     hook.Add("PS_CollectAppearanceProviders", "MyAddon", function(add)
--         add({
--             name     = "My Addon",
--             sections = { { name = "Colours", rows = { ... } } },
--             previews = { { label = "Preview", build = function(parent, w, h) end } },
--             save     = function() end,
--             reset    = function() end,
--         })
--     end)
--
-- Rows are one of:
--
--     { label = "…", type = "color",  get = function() return <Color> end }
--     { label = "…", type = "slider", get = function() return <number> end,
--       set = function(n) end, min = <n>, max = <n>, decimals = <n> }
--
-- A colour row's get() must return the LIVE Color table, not a copy. The editor writes
-- channels into it in place, and that is what makes a change show up on the next frame
-- without anything having to be told about it.
--
-- Everything below is validated rather than trusted. This contract is public, so a provider
-- may be third-party code with a typo in it, and one bad provider must not cost the player
-- their whole appearance menu — it gets skipped, with a console line saying which and why.
-- ============================================================================

local function Warn(msg)
	ErrorNoHalt("[PointShop] Appearance provider ignored: " .. msg .. "\n")
end

local function ValidRow(row, where)
	if not istable(row) then return false end
	if not isstring(row.label) then Warn(where .. " has a row with no label") return false end
	if not isfunction(row.get) then Warn(where .. " row '" .. row.label .. "' has no get()") return false end

	if row.type == "color" then
		local c = row.get()
		if not (istable(c) and c.r and c.g and c.b) then
			Warn(where .. " row '" .. row.label .. "' get() did not return a Color")
			return false
		end
		return true
	end

	if row.type == "slider" then
		if not isfunction(row.set) then Warn(where .. " slider '" .. row.label .. "' has no set()") return false end
		if not (isnumber(row.min) and isnumber(row.max)) then
			Warn(where .. " slider '" .. row.label .. "' needs numeric min and max")
			return false
		end
		return true
	end

	if row.type == "toggle" then
		if not isfunction(row.set) then Warn(where .. " toggle '" .. row.label .. "' has no set()") return false end
		return true
	end

	if row.type == "choice" then
		if not isfunction(row.set) then Warn(where .. " choice '" .. row.label .. "' has no set()") return false end
		if not istable(row.options) then
			Warn(where .. " choice '" .. row.label .. "' needs an options list")
			return false
		end
		return true
	end

	Warn(where .. " row '" .. row.label .. "' has unknown type " .. tostring(row.type))
	return false
end

-- Returns a cleaned copy, or nil if the provider is unusable. Rows that fail are dropped
-- individually so one bad entry does not discard a provider's whole section.
local function Validate(p)
	if not istable(p) then Warn("not a table") return end
	if not isstring(p.name) then Warn("no name") return end
	if not istable(p.sections) then Warn(p.name .. " has no sections") return end

	-- isShop travels with the copy because the owner controls need it: publishing a look sends
	-- the SHOP's palette, so those controls belong to the shop's tab and nowhere else. Without
	-- it, an owner editing the gamemode's colours and pressing the button would publish the
	-- shop colours they had not touched and silently drop the ones they had.
	local out = { name = p.name, isShop = p.isShop, sections = {}, previews = {},
		save = p.save, reset = p.reset }

	for _, section in ipairs(p.sections) do
		if istable(section) and istable(section.rows) then
			local rows = {}
			for _, row in ipairs(section.rows) do
				if ValidRow(row, p.name) then rows[#rows + 1] = row end
			end
			if #rows > 0 then
				out.sections[#out.sections + 1] = { name = section.name or p.name, rows = rows }
			end
		end
	end

	if #out.sections == 0 then Warn(p.name .. " contributed no usable rows") return end

	for _, pv in ipairs(p.previews or {}) do
		if istable(pv) and isfunction(pv.build) then
			out.previews[#out.previews + 1] = { label = pv.label or p.name, build = pv.build }
		end
	end

	return out
end

PS._internal = PS._internal or {}
PS._internal.ThemeWarn = Warn
PS._internal.ThemeValidate = Validate
