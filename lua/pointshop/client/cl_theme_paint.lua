--[[
	pointshop/client/cl_theme_paint.lua
	The theme's painters, shared by the real panels and the theme editor's mockup.
	Moved out of cl_theme.lua (refactor stage 6).
]]

local T = PS.Theme

-- ============================================================================
-- PAINTERS
--
-- The real panels and the theme editor's mockup both call these. That is the point: a
-- mockup that redrew the widgets itself would drift from the shop the first time either
-- side was touched, and the drift would be invisible until someone noticed the preview was
-- lying. Sharing the paint code makes that impossible rather than merely unlikely.
--
-- Scratch colours are file-scope and shared across painters, which is safe only because
-- every write below is consumed by its draw call before the next write happens. Do not
-- hold one of these past a draw call.
-- ============================================================================

local sFill   = Color(0, 0, 0)
local sGloss  = Color(0, 0, 0)
local sBorder = Color(0, 0, 0)
local sGlow   = Color(0, 0, 0)

-- Advances and returns the panel's own hover animation. Stored on the panel rather than
-- passed in, so a caller only has to hand over the style.
local function HoverAlpha(panel, speed)
	panel._hoverAlpha = Lerp(FrameTime() * speed, panel._hoverAlpha or 0, panel:IsHovered() and 1 or 0)
	return panel._hoverAlpha
end

-- Resolves a style's corner radius.
--
-- Styles name a metric ("RadiusSm") rather than holding a number, because a style table is
-- built once at load: a baked copy could never follow a metric change, so squaring the
-- corners for one look would leave every button still rounded. A raw number is still accepted
-- for anything that genuinely wants a fixed corner.
local function StyleRadius(style)
	local r = style.radius
	if isstring(r) then return T.Metrics[r] or 0 end
	return r or 0
end

-- A button that is either selected or not: value buttons, category buttons.
-- How a style marks its active state.
--
-- "fill" repaints the whole button in the active colour, which is what every style shipped
-- with and stays the default for anything that does not say otherwise.
--
-- "underline" leaves the button looking idle and draws a bar along its bottom edge instead.
-- That is a genuinely different structure, not a different colour, which is why it could not
-- be a palette entry -- and it is how a tab strip marks its selection when the strip is the
-- same surface as the body behind it, with no fill available to distinguish anything.
function T.PaintSelectable(panel, w, h, isActive, style)
	-- Text colour from the style, resolved here rather than by each caller.
	--
	-- Four call sites set it once at build time from the global Text, which was wrong twice
	-- over: Text is also the appearance panel's own option row labels, so recolouring the
	-- category buttons dragged the rows with them; and set-once cannot follow a live edit,
	-- which is the whole point of a panel that previews instantly.
	--
	-- Falls back to Text for a style naming none, which is every style but Category, so
	-- nothing else moves.
	if panel.SetTextColor then
		panel:SetTextColor(
			(isActive and style.textActive)
			or (panel.Hovered and style.textHover)
			or style.text
			or T.Text
		)
	end

	local hover = HoverAlpha(panel, style.lerp)
	local r = StyleRadius(style)

	if isActive and style.activeMode == "underline" then
		-- Idle body: an underlined tab is not filled, so it paints exactly as an inactive one
		-- and the bar carries the whole signal.
		draw.RoundedBox(r, 0, 0, w, h, T.Shade(sFill, style.fill, style.fillHover, hover))
		draw.RoundedBox(r, 0, 0, w, h / 2, T.Shade(sGloss, style.gloss, style.glossHover, hover))

		surface.SetDrawColor(T.Shade(sBorder, style.border, style.borderHover, hover))
		surface.DrawOutlinedRect(0, 0, w, h)

		local uh = T.Metrics.UnderlineH
		if uh > 0 then
			surface.SetDrawColor(style.activeFill)
			surface.DrawRect(0, h - uh, w, uh)
		end

		return
	end

	if isActive then
		draw.RoundedBox(r, 0, 0, w, h, style.activeFill)
		draw.RoundedBox(r, 0, 0, w, h / 2, style.activeGloss)

		-- Only the halo's opacity animates, so this is an alpha change rather than a blend.
		surface.SetDrawColor(T.Alpha(sGlow, style.activeGlow, style.glowBase + hover * style.glowRange))
		surface.DrawOutlinedRect(-1, -1, w + 2, h + 2)

		surface.SetDrawColor(style.activeBorder)
	else
		draw.RoundedBox(r, 0, 0, w, h, T.Shade(sFill, style.fill, style.fillHover, hover))
		draw.RoundedBox(r, 0, 0, w, h / 2, T.Shade(sGloss, style.gloss, style.glossHover, hover))

		surface.SetDrawColor(T.Shade(sBorder, style.border, style.borderHover, hover))
	end

	surface.DrawOutlinedRect(0, 0, w, h)
end

-- Multiplies a scratch colour's alpha in place. Used for the disabled state, which is the
-- same colours at reduced opacity rather than a second palette.
local function Fade(col, mul)
	col.a = col.a * mul
	return col
end

-- A labelled action button. Caller passes the label so the style stays reusable.
--
-- Honours the panel's enabled state. Admin's Take Item and Give Item both stay on screen
-- after they have been used — disabling the button rather than closing the window, so an
-- admin clearing an inventory does not pay a server round trip per item — and they need to
-- read as spent. Same colours at 30% alpha, and no hover animation, since a disabled control
-- that still lights up under the cursor is claiming it will do something.
function T.PaintAction(panel, w, h, style, label)
	local enabled = panel:IsEnabled()
	local hover = enabled and HoverAlpha(panel, style.lerp) or 0
	local dim = enabled and 1 or 0.3
	local r = StyleRadius(style)

	draw.RoundedBox(r, 0, 0, w, h, Fade(T.Shade(sFill, style.fill, style.fillHover, hover), dim))

	if style.gloss then
		draw.RoundedBox(r, 0, 0, w, h / 2, Fade(T.Shade(sGloss, style.gloss, style.glossHover, hover), dim))
	end

	-- Concentric halos, each one step further out and fainter than the last.
	if style.glow and hover > 0 then
		for i = 1, #style.glowLayers do
			surface.SetDrawColor(T.Alpha(sGlow, style.glow, hover * style.glowLayers[i]))
			surface.DrawOutlinedRect(-i, -i, w + i * 2, h + i * 2)
		end
	end

	surface.SetDrawColor(Fade(T.Alpha(sBorder, style.border, style.border.a or 255), dim))
	surface.DrawOutlinedRect(0, 0, w, h)

	if label then
		draw.SimpleText(label, style.font, w / 2 + 1, h / 2 + 1,
			Fade(T.Alpha(sGloss, style.shadow, style.shadow.a or 255), dim), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		draw.SimpleText(label, style.font, w / 2, h / 2,
			Fade(T.Alpha(sFill, style.text, style.text.a or 255), dim), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
end

-- Window body plus its border.
--
-- Every panel in the shop drew this by hand: rounded body, then two outlined rects one pixel
-- apart at alpha 100 and 50. The doubled outline is not decoration — a single hard line
-- aliases badly against whatever is behind a floating window, and the fainter second pass
-- softens it.
--
-- There used to be a black gradient between the two. It was removed: it drew a hard bar
-- across the bottom of anything taller than ~675px, and it meant the body colour was never
-- the colour anyone set.
-- `body` overrides FrameBG for a caller that genuinely needs a different surface. Nothing in
-- the shop does today — every window shares FrameBG — but a translucent popup or an embedded
-- panel would, and the border recipe stays shared either way.
function T.PaintFrame(w, h, body)
	draw.RoundedBox(T.Metrics.Radius, 0, 0, w, h, body or T.FrameBG)

	surface.SetDrawColor(T.Alpha(sBorder, T.Accent, 100))
	surface.DrawOutlinedRect(0, 0, w, h)
	surface.SetDrawColor(T.Alpha(sBorder, T.Accent, 50))
	surface.DrawOutlinedRect(1, 1, w - 2, h - 2)
end

-- The fill behind a window's top bar. One definition for both bars.
--
-- The shop's header and the status strip had separately written versions of this and did not
-- match, because the alphas here are not what they look like: PS_DrawScrimFade samples the
-- gradient material PROPORTIONALLY, over 0 -> 1 - bottom/top. Lowering the top alpha to
-- account for starting the draw further down does not shift the ramp, it dims the whole bar.
-- Two call sites doing that arithmetic separately is two chances to get it wrong, so neither
-- does it any more.
--
-- One draw, whole bar. There was a flat rounded box over the top Radius pixels to round the
-- header's corners, and it did not match the gradient starting underneath it -- a solid band
-- across the top of the window. A flat patch cannot be made to agree with a sampled gradient
-- at its seam, so it is gone and the corners are square for now.
-- The bar is its own surface, not a tint of the window body.
--
-- It used to be a scrim: StatusBar drawn at partial alpha with the body showing through. That
-- made the header and the body one decision -- change the body and the header moved with it,
-- and the darkest a header could get was bounded by whatever was underneath. Classic's slate
-- was simply unreachable over a light body, and no value of StatusBar could fix it, because
-- the body was in the answer.
--
-- Painted solid, the body underneath stops mattering and the two are independent. StatusBar
-- is the colour of the bar, exactly as written.
--
-- The gradient is kept, but it now comes from the bar rather than from what is behind it: a
-- darkened base with the full colour faded over the top. Same look, and it survives the body
-- being any colour at all -- which the old one did not, because the old one WAS the body.
local function PaintBarFill(w, h)
	local c = T.StatusBar

	sFill.r, sFill.g, sFill.b, sFill.a = c.r * 0.5, c.g * 0.5, c.b * 0.5, 255
	surface.SetDrawColor(sFill)
	surface.DrawRect(0, 0, w, h)

	PS_DrawScrimFade(0, 0, w, h, c, 255, 40)
end

-- Header bar: gradient background and a title.
--
-- Centred unless told otherwise. The shop is the exception and asks for left, because its
-- header also carries the points readout and a row of icon buttons on the right -- a centred
-- title there would sit off-centre against the only free space it has.
function T.PaintHeader(w, h, title, left)
	PaintBarFill(w, h)

	if not title then return end

	if left then
		draw.SimpleText(title, "PS_LargeTitle", T.Metrics.Margin, h / 2, T.HeaderText,
			TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	else
		draw.SimpleText(title, "PS_LargeTitle", w / 2, h / 2, T.HeaderText,
			TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
end

function T.PaintScrollTrack(w, h)
	draw.RoundedBox(T.Metrics.RadiusSm, 0, 0, w, h, T.ScrollTrack)
end

function T.PaintScrollGrip(panel, w, h)
	local col = panel:IsHovered() and T.ScrollGripHover or T.ScrollGrip
	draw.RoundedBox(T.Metrics.RadiusSm, 2, 0, w - 4, h, col)
	
	surface.SetDrawColor(0, 0, 0, 100)
	local cy = math.floor(h / 2)
	surface.DrawRect(6, cy - 4, w - 12, 1)
	surface.DrawRect(6, cy, w - 12, 1)
	surface.DrawRect(6, cy + 4, w - 12, 1)
end

-- List row. `index` drives the alternating stripe; nil for a list that does not alternate.
function T.PaintRow(panel, w, h, index, selected)
	local col

	if selected then
		col = T.RowHover
	elseif panel:IsHovered() then
		col = T.RowHover
	elseif index and index % 2 == 0 then
		col = T.RowAlt
	else
		col = T.RowBG
	end

	draw.RoundedBox(T.Metrics.RadiusSm, 0, 0, w, h, col)
end

-- Panel body: rounded background with a single-pixel accent along the top edge.
-- The options column in the appearance editor. Box, then edge.
function T.PaintListBox(w, h)
	draw.RoundedBox(T.Metrics.RadiusSm, 0, 0, w, h, T.ListBG)

	if T.ListBorder.a > 0 then
		surface.SetDrawColor(T.ListBorder)
		surface.DrawOutlinedRect(0, 0, w, h)
	end
end

function T.PaintPanelBody(w, h)
	draw.RoundedBox(T.Metrics.RadiusSm, 0, 0, w, h, T.PanelBG)
	surface.SetDrawColor(T.Alpha(sBorder, T.Accent, 80))
	surface.DrawRect(0, 0, w, 1)
end

-- Status strip across the top of a panel: a gradient that fades downward, an accent rule
-- under it, and centred text with a shadow.
--
-- The fade's end alpha is passed explicitly rather than running to zero. The ramp is
-- 150 down to 150 - barH * 1.5, which for a 35px bar stops at 97.5 - so it never reaches
-- transparent inside the bar, and letting it fade out fully would be a different look.
function T.PaintStatusStrip(w, barH, text)
	PaintBarFill(w, barH)

	surface.SetDrawColor(T.Alpha(sBorder, T.Accent, 150))
	surface.DrawRect(10, barH, w - 20, 2)

	-- Centred in the bar it is given, not pinned at y=15. The bar has two heights now -- the
	-- shop's and the strip every other window uses -- and both move with the window size, so
	-- a fixed y was only ever right for one bar at one scale.
	if text then
		local cy = barH / 2
		draw.SimpleText(text, "PS_Default", w / 2 + 1, cy + 1, T.Shadow,
			TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		draw.SimpleText(text, "PS_Default", w / 2, cy, T.TextDim,
			TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
end

-- Item card. `state` is one of "Equipped", "Owned", "CanBuy", "CantBuy", or nil for a card
-- with no state, which falls back to the plain border.
--
-- The doubled outline is not decoration: the outer pass at 40% alpha softens the edge so a
-- saturated border does not alias into a hard jagged line against the card behind it.
function T.PaintItemCard(panel, w, h, state, label)
	local labelH = 38

	draw.RoundedBox(T.Metrics.RadiusMd, 0, 0, w, h, T.CardBG)

	local border = state and T["Card" .. state]
	local alpha

	if border then
		alpha = border.a or 255
	else
		-- No state: a plain border that brightens under the cursor, so an unowned card the
		-- player is pointing at still reads as the one they have picked out.
		local hover = HoverAlpha(panel, 8)
		if hover > 0 then
			border, alpha = T.CardHover, (T.CardHover.a or 255) * hover
		else
			border, alpha = T.CardBorder, T.CardBorder.a or 255
		end
	end

	surface.SetDrawColor(T.Alpha(sBorder, border, alpha * 0.4))
	surface.DrawOutlinedRect(-1, -1, w + 2, h + 2)
	surface.SetDrawColor(T.Alpha(sBorder, border, alpha))
	surface.DrawOutlinedRect(0, 0, w, h)

	-- A queued item gets a second border inside the first. Removal is destructive and
	-- irreversible from the player's side, so it is worth more than a colour change.
	if state == "Queued" then
		surface.SetDrawColor(T.Alpha(sBorder, T.CardQueued, 120))
		surface.DrawOutlinedRect(2, 2, w - 4, h - 4)
	end

	if label then
		PS_DrawScrimFade(1, h - labelH, w - 2, labelH, T.CardLabelBG, 230)
		draw.SimpleText(label, "PS_ItemText", w / 2 + 1, h - labelH / 2 + 1, T.Shadow, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
		-- CardText, which is what it was for. This drew with the global Text, so the token
		-- existed, was labelled in the editor, and painted nothing -- while the item names it
		-- was meant to control followed body text instead.
		draw.SimpleText(label, "PS_ItemText", w / 2, h - labelH / 2, T.CardText, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
end
