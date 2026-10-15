--[[
	pointshop/client/cl_theme_state.lua
	The theme's state: persistence, presets, resolution scaling, fonts, the three looks, named
	looks, saving and loading, authoring a look, and the resolution watcher.
	Moved out of cl_theme.lua (refactor stage 6).
]]

local T = PS.Theme

-- From cl_theme.lua.
local DERIVED = PS._internal.ThemeDerived
local RestoreShippedOffsets = PS._internal.ThemeRestoreShippedOffsets

-- ============================================================================
-- PERSISTENCE
--
-- Three layers, applied in order, each overriding the one before:
--
--   1. SHIPPED   - the palette written above. Every client has this, always. It is the
--                  look the shop has out of the box, and the floor everything else sits
--                  on: nothing can remove it, so there is always something valid to draw.
--   2. SERVER    - one main default the server sends on join (pointshop/sv_theme.lua).
--                  This is how a server has a house look without shipping a modified
--                  addon. Absent on a server that has not set one.
--   3. CUSTOM    - the player's own picks, from their config file.
--
-- The config file holds BOTH the defaults it was handed and the custom colours, in
-- separate sections. Keeping the defaults in the file rather than only in memory means the
-- player's copy records what they were customising away from, so "reset" is meaningful
-- even after the server's default changes underneath them.
--
-- Same file shape as pointshop/ps_item_defaults.lua: JSON under data/pointshop/, parse
-- guarded by pcall, and anything unreadable falls back quietly. A theme is cosmetic - it
-- must never be able to stop someone opening the shop.
-- ============================================================================

local DATA_PATH = "pointshop/theme.json"

-- Snapshot of the shipped values, taken before anything can overwrite them. A copy, not
-- references - referencing the live Colors would make this track the very edits it exists
-- to undo.
local DEFAULTS = {}

-- Only entries that are actually Colors are themeable; the style tables and the painters
-- live on the same table and must not be walked into.
local function IsColourKey(k, v)
	return istable(v) and v.r ~= nil and v.g ~= nil and v.b ~= nil and isstring(k)
end

for k, v in pairs(T) do
	if IsColourKey(k, v) then
		DEFAULTS[k] = { v.r, v.g, v.b, v.a }
	end
end

-- ============================================================================
-- PRESETS
-- ============================================================================
--
-- A named set of colours and metrics applied as a LAYER, not as a bulk write.
--
-- The distinction matters. Writing a preset straight into the player's `custom` would mark
-- every value as personally chosen, and `custom` is deliberately only the difference from
-- the base so that a player keeps tracking changes the owner makes. Bulk-writing would
-- freeze their whole palette at the moment they picked a preset.
--
-- So the order is: shipped defaults, then the preset, then the server default, then the
-- player's own edits on top. Changing preset moves the base and leaves their edits intact.
--
-- Metrics ride along because a look is not only colour -- PointShop 1 has square corners and
-- a shorter header, and neither is a Color.
T.Presets = T.Presets or {}

local METRIC_DEFAULTS = {}
for k, v in pairs(T.Metrics) do METRIC_DEFAULTS[k] = v end

-- ============================================================================
-- RESOLUTION SCALING
--
-- Every metric above is a pixel count authored against a reference screen. Left alone,
-- that is the whole per-resolution problem: a 50px header and a 208px card are half the
-- screen on 768p and a postage stamp on 2160p, so the shop shrinks as the monitor grows.
--
-- So the authored numbers are a BASE, and T.Metrics holds them multiplied by a scale taken
-- from the screen height. Height rather than width, because scaling on width stretches the
-- UI on an ultrawide, where the extra pixels are beside the window and not inside it.
--
-- At the reference height the scale is exactly 1 and every number is the value written
-- above -- so the shipped look on a 1080p screen is untouched by any of this.
--
-- Presets and the owner write the BASE. Nothing writes T.Metrics directly any more, and
-- T.Metrics keeps its table identity because panels hold a reference to it.
-- ============================================================================

local METRIC_BASE = {}
for k, v in pairs(METRIC_DEFAULTS) do METRIC_BASE[k] = v end

-- Never scaled.
--
-- The frame metrics because they ARE the scale's input -- scaling them by a number derived
-- from themselves is circular, and the window is the size the player asked for, not a size
-- to then adjust. Column counts because they are counts. The scale controls for the obvious
-- reason.
local UNSCALED = {
	FrameWScale = true, FrameWOffset = true, FrameWMin = true, FrameWMax = true,
	FrameHScale = true, FrameHOffset = true, FrameHMin = true, FrameHMax = true,

	CategoryMinCols = true, CategoryMaxCols = true,
	CardMinCols = true, CardMaxCols = true,

	RefW = true, ScaleMin = true, ScaleMax = true,
}

-- How big everything is, relative to the window it is in.
--
-- Taken from the shop's WIDTH, not the screen's height. A player sets the window size they
-- want and the buttons, text and boxes follow it -- which is what "bigger window" means to
-- the person asking for one, and it removes resolution from the question entirely.
--
-- Screen resolution still reaches this, just indirectly and only when asked for: a window set
-- to a share of the screen gets wider on a bigger monitor and everything in it grows to suit,
-- while a window set to a fixed 915 stays 915 with normal-sized controls on any monitor. Both
-- are what was asked for.
--
-- Width rather than height because the width is what the grids divide, and because the
-- shipped default width is a plain number while the default height is screen-derived -- a
-- reference has to be something that does not move.
--
-- Reads the BASE, so nothing here depends on the scaled output.
function T.Scale()
	-- The original logic scaled the entire UI based on the frame's width (w / RefW),
	-- which meant resizing the layout acted like a magnifying glass rather than a flex container.
	-- We now scale by screen resolution against a standard 1080p baseline (1920px wide).
	
	local s = math.Clamp(ScrW() / 1920,
		METRIC_BASE.ScaleMin or 0.5, METRIC_BASE.ScaleMax or 3)

	-- Quantised to 5% steps.
	return math.Round(s * 20) / 20
end

-- Writes the scaled values into T.Metrics IN PLACE.
--
-- In place for the same reason everything else here is: panels take
-- `local M = PS.Theme.Metrics` and hold that reference, so replacing the table would leave
-- them reading the old one forever.
--
-- Rounded, because these become panel sizes and positions, and a control on a half pixel
-- smears its own border.
-- The scale the fonts were last built at. nil until the first build.
local lastFontScale = nil

function T.Rescale()
	local s = T.Scale()

	for k, v in pairs(METRIC_BASE) do
		if UNSCALED[k] then
			T.Metrics[k] = v
		else
			T.Metrics[k] = math.Round(v * s)
		end
	end

	-- Text is sized in pixels too, so it moves with everything else -- but ONLY when the
	-- scale actually changed.
	--
	-- Rescale runs on every metric write, and a metric write happens on every tick of a
	-- slider drag and eight times over when the layout panel restores on close. Rebuilding
	-- eleven fonts each time is exactly what BuildFonts documents as the thing never to do:
	-- surface.CreateFont is not cheap and re-creating fonts at frame rate leaves the UI
	-- drawing with handles that are being replaced underneath it.
	--
	-- The scale only moves when the window size does, so almost every Rescale skips this.
	if s ~= lastFontScale and T.BuildFonts then
		lastFontScale = s
		T.BuildFonts()
	end
end

local activePreset = nil

-- A preset id read from the save file whose preset has not registered yet.
--
-- T.Load runs at the bottom of this file, and anything registering a preset -- another
-- file here, a gamemode, an addon -- loads after that. Without this the saved choice would
-- be dropped on every join and the player would silently get the shipped look back.
local pendingPreset = nil
local pendingPresetSizing = nil

function T.RegisterPreset(id, def)
	if not isstring(id) or not istable(def) then return end
	T.Presets[id] = def

	if pendingPreset == id then
		pendingPreset = nil
		T.SetPreset(id, pendingPresetSizing)
		pendingPresetSizing = nil
	end
end

function T.GetPreset()
	return activePreset
end

-- Metrics are written IN PLACE for the same reason the Colors are: panels take
-- `local M = PS.Theme.Metrics` and hold that reference, so replacing the table would leave
-- them reading the old one.
-- Metrics the player has changed by hand, as a difference from what the preset gives.
--
-- Same shape and same reasoning as `custom` for colours: storing only the difference means
-- a player who set a window width still tracks every other change a look or an owner makes,
-- instead of freezing a whole snapshot at the moment they touched one slider.
local customMetrics = {}

-- Declared here, assigned further down where the server default lives. ApplyMetrics has to
-- be able to lay the house sizes down BETWEEN the shipped values and the preset's, and it is
-- defined above that code.
local serverMetrics = nil
local ApplyServerLayer

-- Order is shipped defaults, then the server's house size, then the look, then the player.
--
-- The house size was applied AFTER all of this, which meant it did not fill in a size for a
-- look that had no opinion -- it overrode every look that did. An owner who saved a size
-- while sitting on Classic gave Classic's window to Default as well, and switching between
-- the two changed the colours and left the geometry where it was.
--
-- A house size is what you get before choosing; choosing is more specific, so it wins.
local function ApplyMetrics(preset, ignoreSizing)
	for k, v in pairs(METRIC_DEFAULTS) do METRIC_BASE[k] = v end

	if ApplyServerLayer then ApplyServerLayer() end

	if preset and istable(preset.metrics) and not ignoreSizing then
		for k, v in pairs(preset.metrics) do
			if METRIC_DEFAULTS[k] ~= nil and isnumber(v) then METRIC_BASE[k] = v end
		end
	end

	-- The player's own edits sit above the preset, the way custom colours do.
	for k, v in pairs(customMetrics) do
		if METRIC_DEFAULTS[k] ~= nil and isnumber(v) then METRIC_BASE[k] = v end
	end

	T.Rescale()
end

-- ============================================================================
-- FONTS
--
-- Sizes are pixel counts like every metric, so they scale with the screen too. Without
-- this the resolution work is half done: at 2x the panels double and the labels stay 13px,
-- giving a correctly sized shop full of undersized text.
--
-- surface.CreateFont bakes the size at creation, and there is no draw-time size argument,
-- so scaling means re-creating each font. Calling it again with the same name redefines
-- that font, and every draw site refers to fonts by NAME -- so nothing downstream has to
-- know this happened. It is not cheap, which is why it runs on a scale change and never
-- per frame.
--
-- These lived at the top of DPointShopMenu.lua, which is the wrong file for something every
-- panel draws with -- and load-bearing for panels that are autoloaded by the engine rather
-- than included after it.
-- ============================================================================

local SANS = system.IsLinux() and "Arial" or "Tahoma"

T.Fonts = {
	{ "PS_Heading",        "coolvetica", 64 },
	{ "PS_Heading2",       "coolvetica", 24 },
	{ "PS_Heading3",       "coolvetica", 19 },
	{ "PS_Default",        SANS,   13, 500 },
	{ "PS_DefaultBold",    SANS,   13, 800 },
	{ "PS_Heading1",       SANS,   18, 500 },
	{ "PS_Heading1Bold",   SANS,   18, 800 },
	{ "PS_ButtonText1",    "Roboto", 22, 700 },
	{ "PS_ItemText",       SANS,   11, 500 },
	{ "PS_LargeTitle",     "Roboto", 32, 500 },
	{ "PS_CategoryButton", "Roboto", 14, 600 },
}

function T.BuildFonts()
	local s = T.Scale()

	for _, f in ipairs(T.Fonts) do
		local name, face, size, weight = f[1], f[2], f[3], f[4]

		surface.CreateFont(name, {
			font      = face,

			-- Floored at 1: a zero-size font is a silent draw of nothing, and the clamps on
			-- Scale should already prevent it -- should, not will, since a look sets them.
			size      = math.max(1, math.Round(size * s)),
			weight    = weight,
			antialias = true,
		})
	end
end
-- The server's house sizes, once they have arrived. nil until then.

-- Applied after T.Load, since Load runs ApplyMetrics for the preset and would otherwise
-- overwrite these a moment later.
--
-- Clamped to something sane rather than trusted. This arrives over the network from a player
-- who passed an owner check, which makes it trusted enough to store but not trusted enough to
-- be allowed to produce a shop 8 pixels wide that nobody can then open to fix it.
local METRIC_BOUNDS = {
	FrameWScale = { 0, 1 },   FrameHScale  = { 0, 1 },
	FrameWOffset = { -4000, 4000 }, FrameHOffset = { -4000, 4000 },
	FrameWMin = { 550, 4000 }, FrameWMax = { 550, 4000 },
	FrameHMin = { 420, 4000 }, FrameHMax = { 420, 4000 },
}

-- The house size for the look currently selected.
--
-- Stored per look, because a size is only meaningful next to the look it was chosen for. It
-- was stored globally, so an owner tuning Classic's window and saving handed that window to
-- Default as well -- and the only way back was a console command, which is not a fix, it is
-- an apology.
function ApplyServerLayer()
	if not istable(serverMetrics) then return end

	local mine = serverMetrics[activePreset or ""]
	if not istable(mine) then return end

	for k, v in pairs(mine) do
		if METRIC_DEFAULTS[k] ~= nil and isnumber(v) then
			local b = METRIC_BOUNDS[k]
			METRIC_BASE[k] = b and math.Clamp(v, b[1], b[2]) or v
		end
	end

	-- A max below its min would make math.Clamp return the max and silently inverts the
	-- intent, so the pair is straightened rather than obeyed.
	if METRIC_BASE.FrameWMax < METRIC_BASE.FrameWMin then METRIC_BASE.FrameWMax = METRIC_BASE.FrameWMin end
	if METRIC_BASE.FrameHMax < METRIC_BASE.FrameHMin then METRIC_BASE.FrameHMax = METRIC_BASE.FrameHMin end
end

-- The widget styles as shipped, so a preset's changes to them can be undone.
--
-- Shallow per style: the values include references to Color tables (activeFill IS
-- T.CategoryFill, not a copy of it), and those references must be preserved exactly. Copying
-- the colours instead would sever every style from the palette and freeze it at load.
local STYLE_DEFAULTS = {}
for name, style in pairs(T.Selectable) do
	local snap = {}
	for k, v in pairs(style) do snap[k] = v end
	STYLE_DEFAULTS[name] = snap
end

-- Applies a preset's style block, having first restored every style to shipped.
--
-- Restoring writes the snapshot back and then clears any key the snapshot does not have, so
-- a mode a previous preset switched on does not survive into one that never mentions it.
--
-- Colour-valued keys are given as TOKEN NAMES ("TextDim") rather than literals, so they
-- resolve to the live Color table and keep tracking the palette -- including the player's own
-- edits on top of the preset. A literal would be a dead copy.
local function ApplyStyles(preset)
	for name, snap in pairs(STYLE_DEFAULTS) do
		local style = T.Selectable[name]

		for k in pairs(style) do
			if snap[k] == nil then style[k] = nil end
		end
		for k, v in pairs(snap) do style[k] = v end
	end

	if not (preset and istable(preset.styles)) then return end

	for name, keys in pairs(preset.styles) do
		local style = T.Selectable[name]
		if istable(style) and istable(keys) then
			for k, v in pairs(keys) do
				-- A string naming a palette entry resolves to that live Color; any other
				-- string is a plain value. That is what separates text = "TabIdle" from
				-- activeMode = "underline" and radius = "RadiusSm" without either needing
				-- to be tagged.
				if isstring(v) and T[v] ~= nil then
					style[k] = T[v]
				else
					style[k] = v
				end
			end
		end
	end
end

-- Writes values into the existing Color tables in place.
--
-- In place is load-bearing, not a micro-optimisation: every widget style holds a reference
-- to these exact tables, so replacing one would leave the styles pointing at the old table
-- and the change would appear to do nothing.
-- The write half, without the resync.
--
-- Split out for SetPreset, which has to write, then re-measure the variants the preset set by
-- hand, and only then sync — syncing in between would overwrite those variants with the
-- shipped offsets, which is the thing being avoided.
local function WriteColours(tbl)
	if not istable(tbl) then return end

	for k, v in pairs(tbl) do
		local c = T[k]
		if c and DEFAULTS[k] and istable(v) then
			c.r = math.Clamp(tonumber(v[1]) or c.r, 0, 255)
			c.g = math.Clamp(tonumber(v[2]) or c.g, 0, 255)
			c.b = math.Clamp(tonumber(v[3]) or c.b, 0, 255)
			c.a = math.Clamp(tonumber(v[4]) or c.a, 0, 255)
		end
	end
end

function T.Apply(tbl)
	if not istable(tbl) then return end

	WriteColours(tbl)

	-- A base may have moved, so the variants that follow it are now stale.
	T.SyncDerived()
end

-- The owner's colours, per look: { [""] = {...}, classic = {...} }.
--
-- Per look for the same reason the sizes are. An owner editing Classic is editing Classic,
-- not declaring a palette for every look on the server -- which is what a single table did,
-- and it meant a house palette saved while sitting on the default look painted itself over
-- Classic on every client that connected.
local serverDefault = nil

-- What the owner has published for the look currently selected, or nil.
local function ServerColoursForLook()
	if not istable(serverDefault) then return nil end

	local mine = serverDefault[activePreset or ""]
	return istable(mine) and mine or nil
end

-- Layers 1 and 2 together: what this player sees before any of their own choices. This is
-- what "reset" means and what `custom` is measured against.
local function ResolvedDefault()
	local out = {}
	for k, v in pairs(DEFAULTS) do
		out[k] = { v[1], v[2], v[3], v[4] }
	end

	-- The look's own definition, then the owner's edits to THAT look on top.
	--
	-- Both are about the same look now, so the order between them is simply
	-- shipped-then-changed: the file says what Classic is, the owner says how this server's
	-- Classic differs, and a player's own edits go above both in SetPreset.
	--
	-- It used to be one house palette applied to every look, ordered before them. That is why
	-- an owner saving while on the default look published the default look and painted it over
	-- Classic on every client that connected -- a whole palette does not tint a look, it
	-- replaces one.
	local preset = activePreset and T.Presets[activePreset]
	if preset and istable(preset.colours) then
		for k, v in pairs(preset.colours) do
			if out[k] and istable(v) then
				out[k] = { v[1], v[2], v[3], v[4] }
			end
		end
	end

	local house = ServerColoursForLook()
	if house then
		for k, v in pairs(house) do
			if out[k] and istable(v) then
				out[k] = { v[1], v[2], v[3], v[4] }
			end
		end
	end

	return out
end

-- Discards unsaved edits by reloading the look you are on.
--
-- It used to mean the SHIPPED default, whatever look you were standing on. That was the only
-- sensible reading when there was one Custom slot and the shipped palette was the only thing
-- to fall back to -- but with named looks it is wrong and destructive: reset on a saved look
-- threw the look away rather than the edits, and the look was the part worth keeping.
--
-- So it reloads instead. On a saved look that is the last saved state of it. On Classic or
-- Crimson it is that preset as registered. On Custom, where there is no saved state to return
-- to, it is the shipped default -- the old behaviour, for the one case it fitted.
function T.ResetToDefaults()
	local id = activePreset

	if id and id ~= CUSTOM and T.Presets[id] then
		-- Through SetPreset rather than by hand, so the layering, the offset re-measure and
		-- the sync all happen in the order they have to.
		T.SetPreset(id, true)
		return
	end

	ApplyMetrics(id and T.Presets[id])
	T.Apply(ResolvedDefault())
end

-- Only the entries that actually differ from the resolved default.
--
-- Storing the difference rather than a full snapshot is what keeps a player tracking the
-- server's look: if the owner changes a colour the player never touched, they get the new
-- one. A full snapshot would silently freeze every colour at whatever it was the first
-- time they hit Save.
-- ============================================================================
-- THE THREE LOOKS
--
-- Default and Classic are READ ONLY. Nothing a player does alters them, so picking one
-- always produces exactly that look, on any machine, at any time.
--
-- Custom is the single writable slot. Editing anything while on a read-only look does not
-- refuse and does not silently modify it -- it copies what is currently on screen into
-- Custom and switches you there, so the edit lands somewhere it is allowed to live and you
-- carry on from the look you were already looking at.
--
-- Custom holds a WHOLE palette rather than a difference from something. A difference only
-- means anything relative to a base, and this one is seeded from whichever look you happened
-- to be on -- so storing a diff would leave a palette that changes meaning depending on what
-- was selected when you saved it.
-- ============================================================================

local CUSTOM = "custom"

local customPalette = nil   -- colour entries, or nil when nothing has been customised
local customFrame   = nil   -- the frame metrics that went with it

-- The style overrides that went with it: activeMode, per-state text, and anything else a look
-- expresses as structure rather than colour.
--
-- Custom used to carry the palette and nothing else, so editing Classic gave you its colours
-- with the default's shapes -- the tab strip went back to filling its active button instead of
-- underlining it, which is the thing that makes Classic look like PS1 in the first place. A
-- look is not only its colours, so what gets seeded cannot be only its colours.
local customStyles  = nil

-- Which look Custom was seeded from this session, if it was seeded this session. Only used
-- to decide whether saving needs to warn about replacing what is already stored.
local seededFrom = nil

function T.CustomExists() return customPalette ~= nil end
function T.CustomWasSeeded() return seededFrom ~= nil end

-- Which look the current Custom edits came from, if any.
--
-- The Save flow reads this to decide what question to ask: edits that started on one of the
-- player's own named looks offer to overwrite it, edits that started anywhere else have to be
-- given a name. Without it, saving could only ever mean "replace Custom", which is the
-- behaviour these looks exist to end.
function T.SeededFrom() return seededFrom end
-- CustomOnly() lived here: it measured the palette's difference from the resolved base.
-- Custom now stores a whole palette rather than a difference, because a difference only
-- means something relative to a base and Custom is seeded from whichever look you were on.

-- Called before any edit lands.
--
-- If the current look is read-only, this copies what is on screen into Custom and switches
-- there, so the edit has somewhere legal to go and the player continues from the look they
-- were already looking at rather than being dumped onto a blank palette.
--
-- Returns true if it moved, so a caller can tell the player why the selector just changed
-- under them.
function T.BeginEdit()
	if activePreset == CUSTOM then return false end

	-- The owner is editing this look for the server, so the edit belongs to the look and is
	-- not diverted anywhere. Publishing it is a separate, deliberate act.
	if T.EditingLook then return false end

	-- One of the player's OWN looks is editable in place. Diverting here was the bug: touching
	-- a colour on a look you made threw you onto Custom, so the selector stopped naming what
	-- you were working on and saving meant answering questions about a slot you had not asked
	-- for. Custom exists to catch edits that have nowhere to go, and an editable look is
	-- somewhere to go.
	--
	-- Nothing is written until Save, so the look on disk is untouched until you say so, and
	-- Revert reloads it.
	if T.IsLook(activePreset) then return false end

	local from = activePreset and T.Presets[activePreset]

	seededFrom    = activePreset or ""
	customPalette = T.Snapshot()
	customFrame   = T.FrameMetrics()
	customStyles  = from and istable(from.styles) and table.Copy(from.styles) or nil
	activePreset  = CUSTOM

	-- No repaint needed: the palette already holds exactly these values, which is the point
	-- of seeding from them. Only the selector and anything watching the look need telling.
	hook.Run("PS_PresetChanged", CUSTOM)
	return true
end
-- Switch look. nil goes back to the shipped one.
--
-- Each look keeps its own customisations. Leaving one files the current edits under its
-- name; arriving at another unpacks whatever was filed under that one, or nothing if it has
-- never been touched -- which is what makes a freshly chosen look actually look like itself.
-- Going back returns the edits you left there.
function T.SetPreset(id, ignoreSizing)
	-- CUSTOM is a slot rather than a registered preset, so it is not in T.Presets.
	if id and id ~= CUSTOM and not T.Presets[id] then return false end

	activePreset = id

	-- Choosing a look explicitly ends any seeded session: from here on Custom is whatever is
	-- stored, not something derived from where you happened to be.
	seededFrom = nil

	-- Only Custom carries colour edits. The read-only looks take none, which is what makes
	-- them reproducible.
	local custom = {}
	if id == CUSTOM then custom = customPalette or {} end

	-- The WINDOW SIZE is different, and used to be treated the same.
	--
	-- It was dropped on every look change, so choosing a look reset the shop to whatever size
	-- that look specified -- or to the shipped size if it specified none. That is why moving
	-- to Default changed the spacing and lettering of everything: the scale is derived from
	-- the window width, so losing the width re-scaled every metric and rebuilt every font.
	--
	-- A size is the player's, not the look's. It survives a look change unless the look has
	-- an opinion, and a look that does is adopted as the new size rather than applying only
	-- while it happens to be selected.
	local presetMetrics = id ~= CUSTOM and id and T.Presets[id] and T.Presets[id].metrics

	if istable(presetMetrics) and not ignoreSizing then
		customFrame = table.Copy(presetMetrics)
	end

	customMetrics = customFrame and table.Copy(customFrame) or {}

	local preset = id ~= CUSTOM and id and T.Presets[id] or nil

	ApplyMetrics(preset, ignoreSizing)

	-- Custom applies the styles it was seeded with. Everything else applies its own, and a
	-- look with none gets the defaults back -- which is what ApplyStyles does with nil.
	ApplyStyles(id == CUSTOM and customStyles and { styles = customStyles } or preset)

	-- Offsets first, and unconditionally: leaving a preset, or moving between two of them,
	-- must not inherit the relationships the previous one measured.
	RestoreShippedOffsets()

	-- Write, then re-measure, then sync -- in that order.
	--
	-- The shipped offsets were measured against a dark palette. A light preset that sets, say,
	-- CategoryIdleBorder by hand would otherwise have it recomputed as fill + 30 a moment
	-- later, which on a 232 fill clamps to white and disappears. Re-measuring makes the
	-- preset's own value the relationship, so the sync below reproduces it exactly and any
	-- later move of the base still carries it along.
	WriteColours(ResolvedDefault())

	if preset and istable(preset.colours) then
		for k in pairs(preset.colours) do
			if DERIVED[k] then T.RemeasureDerived(k) end
		end
	end

	T.SyncDerived()

	-- The player's own edits go on last, as always. Safe to use the syncing Apply here: the
	-- offsets are correct by this point.
	T.Apply(custom)

	hook.Run("PS_PresetChanged", id)
	return true
end

-- Where each panel was last dragged to, keyed by panel. Lives in this file rather than one
-- of its own because it is the same thing: the client's own record of how they like the UI.
-- One store means one place to look and one thing to reset.
T.Panels = {}

-- The palette exactly as it looks right now, in the shape Apply and the server default
-- both take. Walks DEFAULTS rather than T so the style tables and painters that live on
-- the same table are not walked into.
function T.Snapshot()
	local out = {}
	for k in pairs(DEFAULTS) do
		local c = T[k]
		out[k] = { c.r, c.g, c.b, c.a }
	end
	return out
end

-- The sizing metrics only, for an owner pushing a house size without pushing every other
-- number a look happens to have set.
local FRAME_KEYS = {
	"FrameWScale", "FrameWOffset", "FrameWMin", "FrameWMax",
	"FrameHScale", "FrameHOffset", "FrameHMin", "FrameHMax",
}

-- Reads the BASE, not T.Metrics.
--
-- T.Metrics holds values already multiplied by this client's screen scale. Sending
-- those as a server default would bake one owner's monitor into everyone else's shop,
-- and then scale them a second time on arrival -- an owner on 1440p would hand every
-- player a window a third too large, and a 4K owner two thirds.
function T.FrameMetrics()
	local out = {}
	for _, k in ipairs(FRAME_KEYS) do out[k] = METRIC_BASE[k] end
	return out
end

-- Authored value of one metric, for a UI that edits it. Editors must read and write
-- the base: writing T.Metrics works until the next Rescale silently reverts it.
function T.BaseMetric(k)
	return METRIC_BASE[k]
end

-- Sets one metric on the look that is currently selected.
--
-- A size is NOT a palette edit, and treating it as one is what made adjusting Classic's
-- window turn it into Default. It went through BeginEdit, which switches the active look to
-- Custom -- and Custom has no preset colour layer, so the instant a size slider moved,
-- Classic's colours stopped being applied. Moving a window edge changed the theme.
--
-- The two are edited from different places by different people for different reasons: colours
-- from the appearance panel by any player, sizes from the owner's layout panel. Only the
-- first has any business converting anyone to Custom.
--
-- Recorded in customMetrics so the change survives a rescale, and written to whichever look
-- is selected when the panel saves.
function T.SetBaseMetric(k, v)
	if METRIC_DEFAULTS[k] == nil or not isnumber(v) then return end

	METRIC_BASE[k] = v
	customMetrics[k] = v

	T.Rescale()
end

-- Puts a set of metrics back without recording them as choices, and rescales once.
--
-- Reverting is not editing. Writing a revert through SetBaseMetric marked every restored
-- value as a deliberate customisation -- so cancelling out of the layout panel left the size
-- pinned as if it had been chosen, above whatever the preset said. It also rescaled once per
-- key, eight times for a frame size, each one a full pass over every metric.
function T.RestoreBaseMetrics(tbl)
	if not istable(tbl) then return end

	for k, v in pairs(tbl) do
		if METRIC_DEFAULTS[k] ~= nil and isnumber(v) then
			METRIC_BASE[k] = v
			customMetrics[k] = nil
		end
	end

	T.Rescale()
end

-- Reads what is on disk, so a write can change one part of it.
local function ReadStored()
	if not file.Exists(DATA_PATH, "DATA") then return {} end

	local raw = file.Read(DATA_PATH, "DATA")
	if not raw or raw == "" then return {} end

	local ok, tbl = pcall(util.JSONToTable, raw)
	return (ok and istable(tbl)) and tbl or {}
end

-- Writes the file back with `changes` applied over what was already there.
--
-- Every save goes through here, and every save names only the keys it is about. Sizes and
-- colours live in one file and must not disturb each other: saving a window size rewriting
-- the palette is not a hypothetical, it is what deleted one.
local function WriteStored(changes)
	if not file.IsDir("pointshop", "DATA") then file.CreateDir("pointshop") end

	local stored = ReadStored()
	for k, v in pairs(changes) do stored[k] = v end

	file.Write(DATA_PATH, util.TableToJSON(stored, true))
end

-- ============================================================================
-- NAMED LOOKS
--
-- The player's own looks, saved under names they choose, alongside the shipped ones.
--
-- There was one Custom slot. Every preset you tried overwrote it, so keeping two looks of
-- your own was impossible and trying Classic to see what it looked like cost you whatever you
-- had built. These are the fix: as many as you want, named, and deletable.
--
-- They are registered as PRESETS rather than being a parallel concept. A saved look is the
-- same shape as a shipped one -- a name, a palette, optionally a window size -- so it goes
-- through the same SetPreset path, appears in the same dropdown, and gets the same layering.
-- The only differences are that these are written by the player and can be removed.
--
-- The id carries a prefix so the two can be told apart without a second table: anything under
-- LOOK_PREFIX came from this file and may be overwritten or deleted, anything else was
-- registered by code and may not.
-- ============================================================================

local LOOK_PREFIX = "look:"
local LOOKS_DIR   = "pointshop/themes"

-- A look is a FILE, not a section of theme.json.
--
-- One per look, named after it, so the folder is the list: you can see what you have without
-- opening anything, copy one out to hand to somebody, drop one in that someone gave you, and
-- delete one by deleting it. A blob inside theme.json can do none of that, and it puts every
-- look at risk of one bad write.
--
-- Sanitised because the name becomes a filename. Kept to the characters that are safe
-- everywhere rather than the ones this OS happens to allow, and collapsed rather than
-- rejected so a name with a slash in it saves as something sensible instead of failing.
local function LookFile(name)
	local safe = string.gsub(name, "[^%w %-_]", "")
	safe = string.Trim(safe)

	if safe == "" then return nil end
	return LOOKS_DIR .. "/" .. safe .. ".json", safe
end

function T.LookID(name)   return LOOK_PREFIX .. name end
function T.IsLook(id)     return isstring(id) and id:sub(1, #LOOK_PREFIX) == LOOK_PREFIX end
function T.LookName(id)   return T.IsLook(id) and id:sub(#LOOK_PREFIX + 1) or nil end

-- Registers a look without writing anything. Used by the loader and by SaveLook.
function T.RegisterLook(name, colours, metrics, styles)
	T.RegisterPreset(T.LookID(name), {
		name    = name,
		colours = colours,
		metrics = metrics,

		-- Carried, because a look is not only its colours. One saved off Classic keeps the
		-- underlined tab strip; one saved off Default keeps the filled one.
		styles  = styles,
	})
end

-- Everything currently registered that the player owns, by name.
function T.SavedLooks()
	local out = {}

	for id, def in pairs(T.Presets) do
		if T.IsLook(id) then out[#out + 1] = def.name or T.LookName(id) end
	end

	table.sort(out)
	return out
end

-- Reads every look in the folder and registers it.
--
-- Anything unreadable is skipped rather than fatal: these are files a player can edit or drop
-- in by hand, so a malformed one is expected eventually and must not cost them the rest.
-- Re-reads the folder: registers what is there, and drops what is not.
--
-- Both halves matter, and the second is the one that is easy to forget. A look deleted from
-- the folder while the game is running would otherwise stay in the dropdown for the rest of
-- the session -- selectable, applying from memory, and writing nothing back if saved.
--
-- Called on load and whenever the appearance panel opens, so the folder is the list rather
-- than a snapshot taken at startup.
function T.LoadLooks()
	local seen = {}

	if file.IsDir(LOOKS_DIR, "DATA") then
		for _, fname in ipairs(file.Find(LOOKS_DIR .. "/*.json", "DATA") or {}) do
			local name = string.StripExtension(fname)
			local raw  = file.Read(LOOKS_DIR .. "/" .. fname, "DATA")

			-- Guarded: these are files a player can hand-edit or be handed, so a malformed
			-- one is expected eventually and must cost only itself.
			local ok, def = pcall(util.JSONToTable, raw or "")

			if ok and istable(def) and istable(def.colours) then
				T.RegisterLook(name, def.colours, def.metrics, def.styles)
				seen[T.LookID(name)] = true
			end
		end
	end

	local active = T.GetPreset()
	local lost   = false

	for id in pairs(T.Presets) do
		if T.IsLook(id) and not seen[id] then
			T.Presets[id] = nil
			if id == active then lost = true end
		end
	end

	-- Standing on one that has just been deleted from under us, so go somewhere that exists.
	if lost then
		T.SetPreset(nil)
		T.SavePreset(nil)
	end
end

-- Saves what is on screen under `name`.
--
-- withMetrics decides whether the window size travels with it. Asked rather than assumed,
-- because the two are genuinely separate choices: a look is about colour, and someone who has
-- sized their shop to their monitor does not necessarily want that size following a palette.
function T.SaveLook(name, withMetrics)
	if not isstring(name) or name == "" then return false end

	local path, safe = LookFile(name)
	if not path then return false end

	local colours = T.Snapshot()
	local metrics = withMetrics and T.FrameMetrics() or nil
	local styles  = customStyles and table.Copy(customStyles) or nil

	if not file.IsDir("pointshop", "DATA") then file.CreateDir("pointshop") end
	if not file.IsDir(LOOKS_DIR, "DATA") then file.CreateDir(LOOKS_DIR) end

	file.Write(path, util.TableToJSON({
		colours = colours,
		metrics = metrics,
		styles  = styles,
	}, true))

	T.RegisterLook(safe, colours, metrics, styles)

	-- Switch to it, so the selector names what is now on screen rather than still saying
	-- Custom while the thing it describes has been filed under a name.
	T.SetPreset(T.LookID(safe), true)
	T.SavePreset(T.LookID(safe))

	return true
end

function T.DeleteLook(name)
	if not isstring(name) then return false end

	local path = LookFile(name)
	if path and file.Exists(path, "DATA") then file.Delete(path) end

	local id = T.LookID(name)
	T.Presets[id] = nil

	-- Standing on the one being deleted, so go somewhere that still exists. Default rather
	-- than another saved look: it is the one thing guaranteed to be there.
	if T.GetPreset() == id then
		T.SetPreset(nil)
		T.SavePreset(nil)
	end

	return true
end

-- The chosen look, and nothing else.
--
-- Its own write because choosing a look is its own act. It used to ride along with the palette
-- on Save, so browsing the looks and closing without saving lost the one you settled on -- the
-- shop reopened on whatever you had before you started looking.
function T.SavePreset(id)
	WriteStored({ preset = id })
end

-- Colours only.
function T.SaveColours()
	if activePreset == CUSTOM then
		customPalette = T.Snapshot()
		seededFrom    = nil
	end

	WriteStored({
		custom   = customPalette,

		-- The look the player has chosen travels with the palette, because it is what decides
		-- which palette applies. Sizes have no opinion about it.
		preset   = activePreset,

		-- A record of what the customs were measured against. Never applied on load; kept so
		-- a palette can be read by eye against the base it came from.
		defaults = ResolvedDefault(),
	})
end

-- Sizes only.
function T.SaveMetrics()
	if activePreset == CUSTOM then
		customFrame = T.FrameMetrics()
	end

	WriteStored({ metrics = customFrame })
end

-- Both. Kept because the appearance panel's Save means "commit what I am looking at", which
-- is the whole thing -- but it is still two section writes rather than one whole-file write,
-- so it cannot clear anything it does not name.
function T.Save()
	T.SaveColours()
	T.SaveMetrics()
end

-- Writes ONLY the panel positions, leaving whatever palette is on disk alone.
--
-- Not T.Save(), which would commit the live palette -- and the live palette can be an
-- unsaved experiment, since the appearance menu applies edits immediately and only persists
-- them on Save. Dragging a window should not decide that.
function T.SavePanels()
	WriteStored({ panels = T.Panels })
end

-- Reapplies all three layers from scratch. Called on load and whenever the server's default
-- arrives or changes, so a new server default reaches every colour the player has not
-- personally overridden.
function T.Load()
	T.Apply(DEFAULTS)

	if istable(serverDefault) then T.Apply(serverDefault) end

	if not file.Exists(DATA_PATH, "DATA") then return end

	local raw = file.Read(DATA_PATH, "DATA")
	if not raw or raw == "" then return end

	local ok, tbl = pcall(util.JSONToTable, raw)
	if not (ok and istable(tbl)) then
		ErrorNoHalt("[PointShop] Could not parse " .. DATA_PATH .. ", using defaults.\n")
		return
	end

	-- Preset first: it is a layer under `custom`, so it has to be in place before the
	-- player's own edits are resolved against it.
	--
	-- Silently ignored if the preset no longer exists -- an addon that registered one may
	-- have been removed, and that should give the player the shipped look rather than an
	-- error every time the shop opens.
	-- The Custom slot: a whole palette, filtered to keys that still exist.
	if istable(tbl.custom) then
		customPalette = {}
		for k, v in pairs(tbl.custom) do
			if DEFAULTS[k] and istable(v) then customPalette[k] = v end
		end
		if not next(customPalette) then customPalette = nil end
	end

	if istable(tbl.metrics) then
		customFrame = {}
		for k, v in pairs(tbl.metrics) do
			if METRIC_DEFAULTS[k] ~= nil and isnumber(v) then customFrame[k] = v end
		end
		if not next(customFrame) then customFrame = nil end
	end
	-- The player's own named looks, from pointshop/themes/. Registered before the selection
	-- below is resolved -- otherwise a file whose chosen look is one of these would find it
	-- missing and fall through to pendingPreset.
	T.LoadLooks()

	-- The saved look. SetPreset does the whole job -- picks the layers, applies the Custom
	-- slot if that is what was selected, and leaves the read-only looks untouched by it.
	if isstring(tbl.preset) then
		if tbl.preset == CUSTOM or T.Presets[tbl.preset] then
			T.SetPreset(tbl.preset, true)
		else
			pendingPreset = tbl.preset
			pendingPresetSizing = true
		end
	end

	if istable(tbl.panels) then T.Panels = tbl.panels end
end

-- What the owner has published: per-look colours, per-look sizes, and the icon offsets.
--
--   { colours = { [""] = {...}, classic = {...} },
--     metrics = { [""] = {...}, classic = {...} } }
--
-- An ABSENT section means "leave that alone", never "clear it": a panel sends the sections it
-- is about, so the layout panel saving a size must not delete the palette. An EMPTY section
-- is a clear, which is the difference that lets one be undone.
--
-- Colours and sizes are keyed by look. Unkeyed entries are dropped rather than guessed at:
-- there is no way to know which look they were authored on, and applying them to every look
-- is precisely the bug the keying fixes.
local function KeyedByLook(tbl)
	local out = {}
	for k, v in pairs(tbl) do
		if isstring(k) and istable(v) then out[k] = v end
	end
	return next(out) and out or nil
end

function T.SetServerDefault(tbl)
	if not istable(tbl) then return end

	if istable(tbl.colours) then serverDefault = KeyedByLook(tbl.colours) end
	if istable(tbl.metrics) then serverMetrics = KeyedByLook(tbl.metrics) end

	T.Load()

	-- Unconditionally. T.Load applies metrics inside its saved-look branch, but it early-
	-- returns for a player with no theme.json at all and never reaches it -- which is every
	-- player on their first join, exactly the ones a house size is for.
	ApplyMetrics(activePreset and T.Presets[activePreset] or nil)

	-- Sizes are applied to panels when they are built, so anything already open is still
	-- holding the old ones. Same signal a preset change sends, for the same reason.
	hook.Run("PS_PresetChanged", activePreset)
end

T.Rescale()
T.Load()

-- ============================================================================
-- AUTHORING A LOOK
--
-- An owner edits a look and publishes it. There is no console command and nothing gets
-- pasted back into source: a look's colours are owner data, and this addon already keeps
-- owner data in data/ behind a gated net message. This is that, for looks.
--
-- Two console commands used to do this job -- one to make edits land on the selected look
-- instead of diverting to Custom, one to print the result for hand-copying into a file. The
-- printing was the tell. A value nobody can save is not configuration, and the paste step
-- was the absence of persistence dressed up as a safety property.
-- ============================================================================

-- While true, edits apply to the selected look rather than moving the player to Custom.
--
-- Set by the appearance panel's owner-only toggle, never persisted: it describes what the
-- person at the keyboard is doing right now, not anything about the server.
T.EditingLook = false

-- What this client has changed the current look to, as a difference from the shipped
-- definition. This is what gets published.
--
-- The difference, not the whole palette: a look file restating every default cannot inherit a
-- later change to one, and ninety-odd values would bury the six that were actually moved.
function T.LookOverrides()
	local out = {}

	local shipped = {}
	for k, v in pairs(DEFAULTS) do shipped[k] = v end

	local preset = activePreset and T.Presets[activePreset]
	if preset and istable(preset.colours) then
		for k, v in pairs(preset.colours) do
			if shipped[k] then shipped[k] = v end
		end
	end

	for k, base in pairs(shipped) do
		local c = T[k]
		if c.r ~= base[1] or c.g ~= base[2] or c.b ~= base[3] or c.a ~= base[4] then
			out[k] = { c.r, c.g, c.b, c.a }
		end
	end

	return out
end

-- Publishes this look's overrides to the server, for everyone.
--
-- Keyed by the look being edited, so editing Classic changes this server's Classic and leaves
-- every other look alone.
function T.PublishLook()
	net.Start("PS_Theme_SetDefault")
		net.WriteString(util.TableToJSON({
			colours = { [activePreset or ""] = T.LookOverrides() },
		}))
	net.SendToServer()
end


-- A resolution change still matters, but only for the sizes that ask about the screen.
--
-- A window set to a fixed width does not move when the monitor changes, and neither does
-- anything measured against it. A window set to a share of the screen does, and everything in
-- it has to follow -- so this rescales and reflows rather than trying to work out which case
-- it is.
--
-- Cheap to watch: two comparisons a frame, and the work only happens on an actual change.
local lastW, lastH = ScrW(), ScrH()
hook.Add("Think", "PS_ThemeWatchResolution", function()
	if ScrW() == lastW and ScrH() == lastH then return end
	lastW, lastH = ScrW(), ScrH()

	T.Rescale()
	hook.Run("PS_PresetChanged", T.GetPreset())
end)
