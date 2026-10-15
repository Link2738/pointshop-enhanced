--[[
	PointShop - UI Palette

	Every colour the shop's panels paint with. Deliberately shop-only: the gamemode HUD
	keeps its own palette, so the shop stays usable as a standalone addon on a gamemode
	that has never heard of Bear Hunt.

	WHAT BELONGS HERE

	Chrome only - colours that describe the panel. Backgrounds, borders, button fills,
	label text.

	Colours that carry a VALUE never belong here. The colour mixers in the customization
	panel, a player's chosen playermodel colour, an item's stored default: those are data
	that happens to be a Color, and theming them would mean repainting the thing the player
	is trying to pick. Roughly half the Color() calls in that panel are this kind, which is
	why the extraction could not just be a sweep of every Color() in the file.

	READING IT

	Read PS.Theme.X inside a paint function, never cached into a local at file scope. Two
	reasons: this file is included from cl_init.lua while the panels in lua/vgui/ are
	autoloaded by the engine, so load order between them is not guaranteed - but painting
	always happens long after both. And reading live is what will let a colour change apply
	without a reconnect once these become player-settable.

	NOT ALLOCATING

	Paint functions run every frame for every visible panel, so a Color() built inside one
	is garbage every frame. The static entries below are built once. Anything derived - a
	fill that brightens on hover - goes through Shade() into a scratch Color the caller owns
	at file scope. Same pattern the gamemode uses for its aura colours.
]]

PS = PS or {}
PS.Theme = PS.Theme or {}

local T = PS.Theme

-- ============================================================================
-- SURFACES
-- ============================================================================

-- ONE entry per surface across the whole shop.
--
-- These were briefly split per panel — MenuBG, PanelBG, CardPanelBG, MenuHeaderBG,
-- MenuScrollBG — so that changing one would show which surface it drew. That was a step, not
-- a destination: the shop menu, the customization panel, Admin, Inspector and the dialogs
-- are windows of one program, so their bodies are one colour, their headers are one colour,
-- and their scrollbars are one colour.
--
-- Collapsed onto (40,40,45), the value four of the five already used. The customization
-- panel was (30,30,35) and gets very slightly lighter, which is the point: it was the one
-- disagreeing.
T.FrameBG  = Color(40, 40, 45, 255)     -- every window body

-- HeaderBG lived here. The shop's bar now uses StatusBar, the same colour and the same fade
-- as the strip every other window uses as its header -- so there was one bar left painting
-- with this, and no reason for it to be a different colour from the others.

-- A panel sitting ON the window body, rather than the body itself: the boxed sections in
-- the appearance editor, the owner panels, anything PaintPanelBody draws.
--
-- Ships identical to FrameBG, which is what it was before it had a name -- PaintPanelBody
-- drew the body colour, so a panel on the ground was the same tone as the ground. On a
-- dark theme that is invisible and fine, because the accent rule along the panel's top
-- edge does the separating. On a light theme there is no glow to do that job and the whole
-- window collapses into one sheet, which is exactly what happened to Classic.
T.PanelBG  = Color(40, 40, 45, 255)

-- The appearance editor's options column: a box, with its own colour and its own edge.
--
-- Its own entry rather than PanelBG, because PanelBG is ALSO what the appearance window
-- itself paints with -- so a box painted in it is invisible against the thing it sits on,
-- by construction. A box needs a colour nothing around it shares.
--
-- Ships as the window body with a fully transparent edge, which is what the column looked
-- like before it was a box at all: unchanged on the shipped theme, a real box for any look
-- that gives it a value.
T.ListBG     = Color(40, 40, 45, 255)
T.ListBorder = Color(0, 0, 0, 0)

-- The window border and the header stripe are not their own colours: they are the accent,
-- and they read as it. FrameBorder and HeaderRule were separate entries holding (60,120,180)
-- and (60,140,200), which meant setting the accent left both behind.
--
-- Both now draw from T.Accent, with their own alphas applied at paint time.
T.StatusBar = Color(20, 40, 60)         -- header bars and status strips, a surface of its own

-- MenuCategoryBG lived here: a recessed block behind the shop's category buttons. Removed
-- because the appearance panel draws the same buttons in the same style straight on the
-- window body, and the block was the only reason the two rows looked like different things.
-- The shop now matches it, so nothing painted this and a colour nothing paints is a knob in
-- the editor that does nothing.

-- List rows.
T.RowBG    = Color(40, 40, 45, 255)
T.RowAlt   = Color(44, 44, 50, 255)        -- every other row
T.RowHover = Color(50, 50, 55, 255)

-- Scrollbars.
T.ScrollTrack     = Color(30, 30, 35, 200)
T.ScrollGrip      = Color(60, 120, 180, 255)
T.ScrollGripHover = Color(80, 160, 220, 255)

-- ============================================================================
-- METRICS
--
-- Sizes, not colours, and here for the same reason the colours are: they were magic numbers
-- repeated per file, which is why header heights and row heights disagree between panels
-- that are meant to look like the same program.
--
-- Not exposed in the Appearance editor. The palette generator only picks up Colors, so this
-- table is invisible to it — which is correct: a player choosing their own row height is a
-- layout engine, not a theme.
-- ============================================================================

-- Every entry's value is the literal it replaced, so the shipped look is unchanged by any of
-- them existing. A look supplies a different combination; nothing here is a new default.
T.Metrics = {
	HeaderH   = 50,   -- header bar height
	RowH      = 44,   -- list row
	ButtonH   = 28,   -- action button
	IconBtn   = 35,   -- square header buttons
	Margin    = 10,   -- panel edge to content
	Gap       = 8,    -- between sibling controls
	Radius    = 8,    -- frames and dialogs
	RadiusMd  = 6,    -- category buttons, cards, context menus
	RadiusSm  = 4,    -- rows, buttons, small boxes
	ScrollW   = 12,

	-- The accent stripe along the top of a header bar. 0 removes it, which is what a look
	-- with a coloured header wants -- a stripe in the accent on a bar already in the accent
	-- is an invisible 3px.
	HeaderRule = 3,

	-- The MOST the category strip may take. It sizes itself to the rows the buttons
	-- actually need and only scrolls past this, so a look sets the ceiling, not the
	-- height -- the row count depends on window width and category count, which no look
	-- can know in advance. Too low and categories hide behind a scrollbar.
	CategoryStripH = 90,

	-- Gap between item cards in the grid. Was Gap - 3, which meant it could not be set
	-- without moving every other gap in the shop with it.
	GridSpace = 5,

	-- Gap between the square buttons in a header bar, and their inset from its right edge.
	IconGap    = 5,
	IconInset  = 15,

	-- The bar under an active tab, when the tab style draws one. See T.Selectable.
	UnderlineH = 3,

	-- Category strip. Buttons flow to fit rather than sitting in a fixed grid: the column
	-- count comes from the width available divided by CategoryW, then the buttons divide that
	-- width evenly so they always reach both edges.
	--
	-- CategoryW is a TARGET, not a size. Lowering it packs more, narrower columns in; raising
	-- it gives fewer, wider ones. The clamp is what keeps an ultrawide from producing a single
	-- row of twelve and a 4:3 from producing one column.
	CategoryBtnH = 35,
	CategoryGap  = 5,
	CategoryW    = 215,
	CategoryMinCols = 2,
	CategoryMaxCols = 6,

	-- Item grid, same idea. CardW is the target width per column; CardMin and CardMax bound
	-- what a card may actually become once the row is divided.
	CardW    = 208,
	CardPad  = 8,
	CardMin  = 150,
	CardMax  = 550,
	CardMinCols = 2,
	CardMaxCols = 8,

	-- ========================================================================
	-- SHOP WINDOW SIZE
	--
	-- Each dimension is  scale * screen + offset,  then clamped to [min, max].
	--
	-- Two numbers rather than one because neither alone covers what the shop has actually
	-- wanted. A pure fraction cannot express "900 wide, whatever the monitor"; a pure
	-- constant cannot express "as tall as the screen, less a margin". The pair does both,
	-- and an owner setting a house size does not have to know which kind theirs is:
	--
	--   fixed         scale 0,    offset 900     -> always 900
	--   screen-share  scale 0.62, offset 0       -> 62% of the width
	--   screen-inset  scale 1,    offset -100    -> the screen less 100px
	--
	-- These defaults are the third and first of those, which is the size the shop had before
	-- it was briefly made a pure screen-share. The clamps are what keep it usable on a small
	-- screen and stop it sprawling on a large one.
	-- ========================================================================
	-- 915 wide, and as tall as the screen less 200.
	--
	-- Two different shapes on purpose. Width is fixed because a shop wider than about this
	-- stops being scannable -- the eye has to travel a row it cannot take in. Height is an
	-- inset because vertical space is the thing a taller screen actually has more of, and a
	-- longer grid is straightforwardly more useful.
	--
	-- These eight are NOT scaled -- they are the size the player asked for, and everything
	-- else is measured against the width they produce. See T.Scale.
	FrameWScale  = 0,
	FrameWOffset = 915,
	FrameWMin    = 640,
	FrameWMax    = 1400,

	FrameHScale  = 1,
	FrameHOffset = -200,
	FrameHMin    = 600,
	FrameHMax    = 900,

	-- ========================================================================
	-- SCALING
	--
	-- Every number above is authored against a shop RefW pixels wide, and multiplied by
	-- actualWidth/RefW at runtime. 915 is the shipped default width, so a player who never
	-- touches the size gets exactly the values written here.
	--
	-- The window is the reference, not the screen. Someone who makes their shop bigger wants
	-- bigger buttons and text in it; someone who keeps it at 915 on a 4K monitor asked for a
	-- 915 window and gets normally proportioned controls in it. Resolution reaches this only
	-- through a size that was chosen as a share of the screen -- which is the case where
	-- following the monitor is the point.
	--
	-- The clamps stop both extremes: below ScaleMin the text stops being readable, above
	-- ScaleMax the chrome eats the content it is wrapped around.
	-- ========================================================================
	RefW     = 915,
	ScaleMin = 0.75,
	ScaleMax = 2,
}

-- ============================================================================
-- ACCENT
--
-- The blue that reads as "this is PointShop": divider lines, the status strip border,
-- loading text, and the selected state of a value button.
-- ============================================================================

T.Accent = Color(60, 120, 180)

T.SelectFill   = Color(80, 130, 220, 255)
T.SelectGloss  = Color(100, 150, 255, 80)   -- top-half sheen
T.SelectGlow   = Color(100, 150, 255)       -- hover halo; alpha set per frame
T.SelectBorder = Color(120, 170, 255, 200)

-- Unselected value button. Two entries per layer because the button lerps between them as
-- the cursor moves over it, rather than being one colour with an alpha change.
T.ControlFill        = Color(50, 50, 55, 255)
T.ControlFillHover   = Color(70, 70, 75, 255)
T.ControlGloss       = Color(70, 70, 75, 50)
T.ControlGlossHover  = Color(90, 90, 95, 50)
T.ControlBorder      = Color(100, 100, 110, 150)
T.ControlBorderHover = Color(100, 100, 110, 250)

-- Category button in the shop's category strip. Structurally the same widget as the value
-- button above - fill, sheen, halo, border, selected or not - but a different blue and a
-- larger radius, so it gets its own entries rather than being forced to share.
T.CategoryFill   = Color(60, 140, 200, 255)
T.CategoryGloss  = Color(80, 160, 220, 100)
T.CategoryGlow   = Color(80, 160, 220)
T.CategoryBorder = Color(100, 180, 240, 200)

T.CategoryIdleFill        = Color(60, 60, 65, 255)
T.CategoryIdleFillHover   = Color(75, 75, 80, 255)
T.CategoryIdleGloss       = Color(80, 80, 85, 60)
T.CategoryIdleGlossHover  = Color(95, 95, 100, 60)
T.CategoryIdleBorder      = Color(90, 90, 95, 150)
T.CategoryIdleBorderHover = Color(90, 90, 95, 250)

-- ============================================================================
-- ACTION BUTTONS
--
-- Grouped by what the button means rather than by its colour, so a theme changes intent
-- consistently: everything destructive moves together, everything confirming moves
-- together.
-- ============================================================================

-- Confirm / save
T.PositiveFill       = Color(40, 80, 50, 255)
T.PositiveFillHover  = Color(40, 110, 50, 255)
T.PositiveGloss      = Color(60, 120, 70, 100)
T.PositiveGlossHover = Color(60, 150, 70, 100)
T.PositiveGlow       = Color(80, 200, 100)     -- alpha set per frame
T.PositiveBorder     = Color(100, 180, 120, 200)

-- Reset / revert
T.WarningFill       = Color(120, 80, 30, 255)
T.WarningFillHover  = Color(140, 80, 30, 255)
T.WarningGloss      = Color(160, 100, 40, 80)
T.WarningGlossHover = Color(180, 100, 40, 80)
T.WarningBorder     = Color(180, 120, 60, 200)

-- Owner-only controls. Gold marks "this affects the server, not just you", so it is a
-- distinct role rather than a shade of Warning.
--
-- The hover value is 93.75 rather than 94 because the original computed it as base * 0.75
-- with base running 100 to 125. Kept exact so this extraction cannot shift a pixel.
T.GoldFill      = Color(100, 75, 20, 255)
T.GoldFillHover = Color(125, 93.75, 20, 255)
T.GoldBorder    = Color(180, 140, 30, 200)
T.GoldText      = Color(255, 230, 150)
T.GoldDivider   = Color(180, 140, 30, 120)
T.GoldLabel     = Color(180, 140, 30)

-- Destructive
T.DangerFill      = Color(100, 35, 35, 255)
T.DangerFillHover = Color(125, 35, 35, 255)
T.DangerBorder    = Color(160, 70, 70, 200)
T.DangerText      = Color(255, 180, 180)

-- Opens another tool rather than confirming or dismissing: the admin button.
T.AccentFill       = Color(60, 120, 180, 200)
T.AccentFillHover  = Color(100, 160, 180, 255)
T.AccentGloss      = Color(100, 160, 200, 80)
T.AccentGlossHover = Color(140, 200, 200, 80)
T.AccentGlow       = Color(100, 160, 220)
T.AccentBorder     = Color(100, 160, 220, 200)

-- Opens the customization panel. Neither confirming, destructive, nor owner-only, so it is
-- its own role. Every other right-click entry reuses a role that already existed — Sell is
-- Warning, Buy is Positive, Equip is the category accent — so the menu moves with the theme
-- instead of carrying nine private literals.
T.ModifyFill      = Color(140, 100, 200, 255)
T.ModifyFillHover = Color(170, 100, 230, 255)
T.ModifyBorder    = Color(180, 140, 240, 200)

-- Dismiss / cancel
T.NeutralFill       = Color(65, 65, 65, 255)
T.NeutralFillHover  = Color(80, 80, 80, 255)
T.NeutralGloss      = Color(80, 80, 80, 80)
T.NeutralGlossHover = Color(95, 95, 95, 80)
T.NeutralBorder     = Color(120, 120, 120, 200)
-- NeutralText lived here. Dismiss buttons take ButtonText like every other action button --
-- Window size is one of them, and it sat a shade off the Save beside it for no reason anyone
-- chose. Gold and Danger keep their own text, because those genuinely disagree with white.

-- ============================================================================
-- DERIVED VARIANTS
--
-- Every button family above spells out six colours - fill, fill-hovered, sheen,
-- sheen-hovered, glow, border - and they are all the same colour. Confirm is green; its
-- border is a lighter green, its sheen a lighter green at low alpha, its glow a brighter
-- green. Six knobs describing one decision.
--
-- Worse, they were six SEPARATE knobs, so setting a fill without its sheen was not just
-- possible but the default outcome. That is exactly how the category button ended up black
-- with a blue top half.
--
-- So: one editable colour per family, and the variants follow it.
--
-- The offsets are MEASURED from the values above rather than written out here. Those values
-- are the design; this just records how far each variant sits from its base and reapplies
-- that when the base moves. Until a base is touched, every variant reproduces its shipped
-- value exactly - the measurement is against itself.
-- ============================================================================

local DERIVED = {}   -- [variantKey] = { base = <key>, dr, dg, db, da }

T.Derived = {}       -- set of variant keys, for the editor to skip

-- Whether the appearance editor reveals the derived variants.
--
-- Declared here rather than springing into existence the first time the editor's checkbox is
-- ticked. It lives on the theme table and is read by BuildShopSections, so the theme file is
-- the wrong place for it to be undeclared -- nil happens to be the right default, which is
-- exactly why nobody noticed it had no home.
T.ShowAdvanced = false

-- Whether the base hue slider is live.
--
-- Off by default, and the slider greys out rather than disappearing, because the point of it
-- is that it overrides individual swatches: moving it pulls every member of its group back to
-- one hue, including ones set by hand a moment earlier. That is the right behaviour and it is
-- also worth having to opt into -- a slider that quietly undoes your last ten edits should not
-- be a thing the cursor can brush past.
--
-- Declared here for the same reason ShowAdvanced is: it is read while the editor builds, so
-- springing into existence when a checkbox is first ticked leaves it homeless until then.
T.HueLinked = false

local function Derive(base, ...)
	local b = T[base]

	for _, key in ipairs({ ... }) do
		local v = T[key]
		if v then
			DERIVED[key] = {
				base = base,
				dr = v.r - b.r, dg = v.g - b.g, db = v.b - b.b, da = v.a - b.a,
			}
			T.Derived[key] = true
		end
	end
end

Derive("PositiveFill", "PositiveFillHover", "PositiveGloss", "PositiveGlossHover",
	"PositiveGlow", "PositiveBorder")
Derive("WarningFill", "WarningFillHover", "WarningGloss", "WarningGlossHover", "WarningBorder")
Derive("NeutralFill", "NeutralFillHover", "NeutralGloss", "NeutralGlossHover", "NeutralBorder")
Derive("AccentFill", "AccentFillHover", "AccentGloss", "AccentGlossHover", "AccentGlow",
	"AccentBorder")
Derive("SelectFill", "SelectGloss", "SelectGlow", "SelectBorder")
Derive("ControlFill", "ControlFillHover", "ControlGloss", "ControlGlossHover",
	"ControlBorder", "ControlBorderHover")
Derive("CategoryFill", "CategoryGloss", "CategoryGlow", "CategoryBorder")
Derive("CategoryIdleFill", "CategoryIdleFillHover", "CategoryIdleGloss",
	"CategoryIdleGlossHover", "CategoryIdleBorder", "CategoryIdleBorderHover")
Derive("GoldFill", "GoldFillHover", "GoldBorder", "GoldDivider")
Derive("DangerFill", "DangerFillHover", "DangerBorder")
Derive("ModifyFill", "ModifyFillHover", "ModifyBorder")

-- The shipped offsets, copied before anything can edit them.
--
-- A preset may set a variant by hand, and SetPreset turns that into the variant's new
-- relationship to its base — otherwise SyncDerived would overwrite it a frame later. That
-- edits DERIVED permanently, so without a copy of the originals, leaving a preset would keep
-- its relationships and reproduce its look in the default's colours.
--
-- Built here rather than beside DERIVED because every Derive() call above has to have run.
local SHIPPED_DERIVED = {}
for k, d in pairs(DERIVED) do
	SHIPPED_DERIVED[k] = { dr = d.dr, dg = d.dg, db = d.db, da = d.da }
end

-- In place, like everything else that touches these tables.
local function RestoreShippedOffsets()
	for k, s in pairs(SHIPPED_DERIVED) do
		local d = DERIVED[k]
		d.dr, d.dg, d.db, d.da = s.dr, s.dg, s.db, s.da
	end
end

-- NOT derived, deliberately: GoldText, GoldLabel, DangerText.
--
-- They are label colours, and a label has to stay readable against its fill. Offsetting text
-- from the fill means darkening a button darkens its text with it, and the two meet in the
-- middle as something illegible. Contrast is the one relationship that must not be preserved
-- when the base moves.

-- Recomputes every variant from its base, in place.
--
-- In place matters for the same reason it does everywhere else here: the widget style tables
-- hold references to these exact Color tables, so replacing one would leave the styles
-- pointing at the old value.
-- ============================================================================
-- HUE, ACROSS A GROUP
--
-- One control that moves a family of colours together, rather than a swatch each.
--
-- Hue only: every colour keeps its own saturation, value and alpha, so the relationships
-- inside the group survive the move. The options box stays darker than the body, the body
-- stays darker than the bar, and a shop that was red at three depths becomes a shop that is
-- green at the same three depths -- rather than three greens picked one at a time and hoped
-- to sit right together.
--
-- Greys come out unchanged and that is correct, not an oversight: hue has no meaning at zero
-- saturation, so the right-click menu's neutral stays neutral while the reds around it move.
-- ============================================================================

-- In place, like everything else that touches these tables -- panels hold references to them.
function T.SetGroupHue(keys, hue)
	for _, k in ipairs(keys) do
		local c = T[k]
		if istable(c) and c.r then
			local _, s, v = ColorToHSV(c)
			local n = HSVToColor(hue % 360, s, v)
			c.r, c.g, c.b = n.r, n.g, n.b
		end
	end

	-- Variants moved with their bases, so the offsets recorded for them are now wrong: they
	-- were measured in the old hue and describe distances along channels that have since
	-- swapped roles. Re-measure, rather than resync -- resyncing recomputes each variant from
	-- its base plus that stale offset, which drags the whole family back toward the hue it
	-- just left. This is the same reason a hand-edited variant re-measures.
	for _, k in ipairs(keys) do
		if T.Derived[k] then T.RemeasureDerived(k) end
	end
end

-- The group's hue, taken from the first member that has one.
--
-- Skips unsaturated members rather than reporting their hue, which is arbitrary: a grey
-- would answer 0 and drag the slider to red every time the panel opened.
function T.GetGroupHue(keys)
	for _, k in ipairs(keys) do
		local c = T[k]
		if istable(c) and c.r then
			local h, s = ColorToHSV(c)
			if s > 0 then return h end
		end
	end

	return 0
end

-- ============================================================================
-- STYLE, AS A CHOICE
--
-- Some of what separates two looks is structure rather than colour: whether the active tab is
-- filled or underlined, what radius its corners take. Those lived only in preset files, so
-- they were reachable by writing Lua and not otherwise -- you could have Classic's underline
-- by picking Classic, and no other way.
--
-- These put them on the same footing as a colour: readable, settable, and carried into Custom
-- and into a saved look like everything else.
-- ============================================================================

function T.GetStyle(name, key)
	local style = T.Selectable[name]
	return istable(style) and style[key] or nil
end

function T.SetStyle(name, key, value)
	local style = T.Selectable[name]
	if not istable(style) then return end

	style[key] = value

	-- Recorded as well as applied. The live table is rebuilt from scratch by ApplyStyles on
	-- every look change, so a setting that only touched it would survive exactly until the
	-- next time anything switched looks.
	--
	-- Seeded from the look currently on, when there is nothing recorded yet. Starting empty
	-- would mean saving a look after one toggle stored that toggle and dropped everything
	-- else the look expressed as style -- Classic's three tab text weights, for one.
	if not customStyles then
		local cur = activePreset and T.Presets[activePreset]
		customStyles = cur and istable(cur.styles) and table.Copy(cur.styles) or {}
	end

	customStyles[name] = customStyles[name] or {}
	customStyles[name][key] = value
end

function T.SyncDerived()
	for key, d in pairs(DERIVED) do
		local b, v = T[d.base], T[key]
		v.r = math.Clamp(b.r + d.dr, 0, 255)
		v.g = math.Clamp(b.g + d.dg, 0, 255)
		v.b = math.Clamp(b.b + d.db, 0, 255)
		v.a = math.Clamp(b.a + d.da, 0, 255)
	end
end

-- Re-measures one variant's offset from its base.
--
-- Called when someone edits a variant directly in the editor's advanced view. Without it,
-- their change would survive exactly until the next time the base moved and SyncDerived
-- overwrote it — a setting that silently undoes itself is worse than one that is not offered.
--
-- Re-measuring instead means a hand-edited variant becomes the new relationship: move the
-- base afterwards and the edit travels with it.
function T.RemeasureDerived(key)
	local d = DERIVED[key]
	if not d then return end

	local b, v = T[d.base], T[key]
	d.dr, d.dg, d.db, d.da = v.r - b.r, v.g - b.g, v.b - b.b, v.a - b.a
end

-- T.IsDerived(key) lived here and nothing ever called it. The editor asks PS.Theme.Derived
-- directly, which is the set it was wrapping.

-- ============================================================================
-- ITEM CARD
--
-- The border is the card's whole state readout - equipped, owned, affordable, not - so
-- these four are the most load-bearing colours in the shop for telling at a glance what you
-- are looking at, and the first place a colour-vision problem would bite.
-- ============================================================================

T.CardBG       = Color(35, 35, 40, 255)
T.CardEquipped = Color(200, 170, 50, 255)
T.CardOwned    = Color(60, 140, 200, 255)
T.CardQueued   = Color(180, 40, 40, 255)    -- pending removal
T.CardBorder   = Color(70, 70, 75, 200)     -- no particular state
T.CardHover    = Color(90, 90, 95, 180)     -- alpha scaled by hover
T.CardLabelBG  = Color(18, 18, 22)

-- Badge pill only. These are NOT border states — affordability shows in the badge while the
-- border is showing ownership, and the two are independent.
T.CardCanBuy   = Color(50, 160, 70, 220)
T.CardCantBuy  = Color(160, 50, 50, 220)

-- The right-click menu is translucent, so it keeps its own entry - it sits over the item
-- grid rather than over the world, and the alpha is the point. The confirm dialog's body
-- folded into FrameBG with every other window.
T.CardMenuBG   = Color(40, 40, 45, 250)
T.MenuRowText  = Color(200, 200, 200, 255)  -- right-click menu entry, not hovered


-- The Inspector's price readout. Green when you can afford it, red when you cannot — the
-- only place in the shop where a colour reports a fact about the player rather than naming a
-- surface, which is why it is not derived from anything.
T.PriceAfford = Color(100, 255, 100, 255)
T.PriceCant   = Color(255, 100, 100, 255)

T.BadgeGloss  = Color(255, 255, 255, 20)    -- sheen across the top of a card badge
T.IconAdmin   = Color(255, 220, 80, 230)    -- admin-only item marker
T.IconGroup   = Color(200, 200, 200, 180)   -- group-restricted item marker

-- ============================================================================
-- TEXT
-- ============================================================================

-- Body text. Whatever sits on FrameBG, a row, a card, or an unfilled control.
--
-- This is the one that follows the body, so a preset with a light body moves it dark. The
-- two below exist because they do NOT follow it -- see each.
T.Text = Color(255, 255, 255, 255)

-- Text drawn on the header bar: the window title and the header glyph buttons.
--
-- Split from Text because the header is a different surface from the body and does not have
-- to share its brightness. The default look happens to make both white, which is exactly why
-- one token served for so long -- but PointShop 1 is a light body under a slate header, and
-- there the two must disagree or the title vanishes into the bar.
T.HeaderText = Color(255, 255, 255, 255)

-- Text drawn on top of a fill, rather than on a body surface.
--
-- Two entries, not one. They were briefly the same token and that was wrong: a button's
-- fill is a saturated action colour picked for its meaning, while an item card's name strip
-- is a quiet surface picked to sit under a model. One value cannot be right on both -- white
-- on a green Confirm button is correct and white on a pale grey name strip is invisible.
--
-- Both ship white, which is what the single token was, so the shipped look is unmoved.
T.ButtonText = Color(255, 255, 255, 255)   -- on Positive / Warning / Accent / Modify fills
T.CardText   = Color(255, 255, 255, 255)   -- item name strip and the price badge

-- Category and tab button labels.
--
-- These fell through to Text, which is also the labels in the appearance panel's own option
-- rows. One knob for both, and they sit on different surfaces: a category button label is on
-- CategoryFill, an option row label is on the window body. Recolour the buttons and the rows
-- went with them.
T.CategoryText = Color(255, 255, 255, 255)

-- Category tab text, one per state.
--
-- All three ship as plain white, which is what UI.Tab drew before it could distinguish the
-- states at all — so their existing changes nothing. They matter for a look whose tab strip
-- is the same surface as the body: with no fill to mark the active tab, the weight of the
-- text is carrying the selection alongside the underline.
T.TabIdle   = Color(255, 255, 255, 255)
T.TabHover  = Color(255, 255, 255, 255)
T.TabActive = Color(255, 255, 255, 255)

T.TextDim      = Color(200, 220, 255)   -- status strip, section labels
T.PointsText   = Color(255, 255, 0, 255) -- the balance in the shop header
T.Shadow       = Color(0, 0, 0, 180)
T.ShadowStrong = Color(0, 0, 0, 200)

-- ============================================================================
-- HELPERS
-- ============================================================================

-- Blends `a` toward `b` by `frac` and writes the result into `target`, which the caller
-- owns and reuses. Returns target so it can be passed straight to a draw call.
--
-- Takes a target rather than returning a fresh Color because every caller is a paint
-- function. A shared scratch pool inside this file would be the obvious alternative and is
-- a trap: two panels painting in the same frame would hand the same table to two draw
-- calls, and the second write would silently repaint the first.
function T.Shade(target, a, b, frac)
	target.r = a.r + (b.r - a.r) * frac
	target.g = a.g + (b.g - a.g) * frac
	target.b = a.b + (b.b - a.b) * frac
	target.a = a.a + (b.a - a.a) * frac
	return target
end

-- Same colour at a different alpha, for the hover halos whose opacity is the only thing
-- that animates.
function T.Alpha(target, col, alpha)
	target.r = col.r
	target.g = col.g
	target.b = col.b
	target.a = alpha
	return target
end

-- ============================================================================
-- WIDGET STYLES
--
-- Each entry holds REFERENCES to the Colors above, not copies. That is what makes live
-- theming work: the editor writes new channel values into a palette Color in place, and
-- every style pointing at it paints the new colour on the next frame. Rebuilding these
-- tables with fresh Colors would break that silently - the styles would keep the old ones.
--
-- Non-colour fields (radius, lerp speed, glow strength) live here too, because they are
-- what actually distinguishes one instance of an archetype from another.
-- ============================================================================

T.Selectable = {
	-- Skin and bodygroup pickers in the customization panel.
	Value = {
		radius = "RadiusSm", lerp = 8,
		activeFill = T.SelectFill, activeGloss = T.SelectGloss,
		activeGlow = T.SelectGlow, glowBase = 50, glowRange = 50,
		activeBorder = T.SelectBorder,
		fill  = T.ControlFill,  fillHover  = T.ControlFillHover,
		gloss = T.ControlGloss, glossHover = T.ControlGlossHover,
		border = T.ControlBorder, borderHover = T.ControlBorderHover,
	},
	-- Category strip in the shop menu, and the tab strips in the appearance panel.
	Category = {
		text = T.CategoryText,
		radius = "RadiusMd", lerp = 8,
		activeFill = T.CategoryFill, activeGloss = T.CategoryGloss,
		activeGlow = T.CategoryGlow, glowBase = 100, glowRange = 50,
		activeBorder = T.CategoryBorder,
		fill  = T.CategoryIdleFill,  fillHover  = T.CategoryIdleFillHover,
		gloss = T.CategoryIdleGloss, glossHover = T.CategoryIdleGlossHover,
		border = T.CategoryIdleBorder, borderHover = T.CategoryIdleBorderHover,
	},
	-- General window frame settings
	Frame = {
		ghostClose = true,
	},
}

-- `gloss` and `glow` are optional - a style without them simply skips those layers, which
-- is how the gold and danger buttons stay flat while the rest have a sheen.
T.Action = {
	Positive = {
		radius = "RadiusMd", lerp = 10, font = "PS_DefaultBold",
		fill = T.PositiveFill, fillHover = T.PositiveFillHover,
		gloss = T.PositiveGloss, glossHover = T.PositiveGlossHover,
		glow = T.PositiveGlow, glowLayers = { 80, 40 },
		border = T.PositiveBorder, text = T.ButtonText, shadow = T.ShadowStrong,
	},
	Warning = {
		radius = "RadiusSm", lerp = 10, font = "PS_Default",
		fill = T.WarningFill, fillHover = T.WarningFillHover,
		gloss = T.WarningGloss, glossHover = T.WarningGlossHover,
		border = T.WarningBorder, text = T.ButtonText, shadow = T.Shadow,
	},
	Gold = {
		radius = "RadiusSm", lerp = 10, font = "PS_Default",
		fill = T.GoldFill, fillHover = T.GoldFillHover,
		border = T.GoldBorder, text = T.GoldText, shadow = T.Shadow,
	},
	Danger = {
		radius = "RadiusSm", lerp = 10, font = "PS_Default",
		fill = T.DangerFill, fillHover = T.DangerFillHover,
		border = T.DangerBorder, text = T.DangerText, shadow = T.Shadow,
	},
	Neutral = {
		radius = "RadiusSm", lerp = 10, font = "PS_Default",
		fill = T.NeutralFill, fillHover = T.NeutralFillHover,
		gloss = T.NeutralGloss, glossHover = T.NeutralGlossHover,
		border = T.NeutralBorder, text = T.ButtonText, shadow = T.Shadow,
	},
	-- Neutral-but-important: the admin button in the shop header. Blue rather than grey
	-- because it opens another tool rather than dismissing something.
	-- Opens the customization panel. Neither confirming, destructive, nor owner-only, so it
	-- is its own role rather than borrowed from one of those.
	Modify = {
		radius = "RadiusSm", lerp = 10, font = "PS_Default",
		fill = T.ModifyFill, fillHover = T.ModifyFillHover,
		border = T.ModifyBorder, text = T.ButtonText, shadow = T.Shadow,
	},
	Accent = {
		radius = "RadiusMd", lerp = 10, font = "PS_Default",
		fill = T.AccentFill, fillHover = T.AccentFillHover,
		gloss = T.AccentGloss, glossHover = T.AccentGlossHover,
		glow = T.AccentGlow, glowLayers = { 100 },
		border = T.AccentBorder, text = T.ButtonText, shadow = T.Shadow,
	},
	Clear = {
		radius = "RadiusSm", lerp = 10, font = "PS_Default",
		fill = Color(0, 0, 0, 0), fillHover = Color(255, 255, 255, 10),
		border = Color(0, 0, 0, 0), text = T.ButtonText, shadow = T.Shadow,
	},
}

-- Shared with cl_theme_state.lua, which restores and re-measures the derived variants when a
-- look changes. DERIVED is only ever edited in place, never replaced.
PS._internal = PS._internal or {}
PS._internal.ThemeDerived = DERIVED
PS._internal.ThemeRestoreShippedOffsets = RestoreShippedOffsets
