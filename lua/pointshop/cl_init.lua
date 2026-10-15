--[[
	pointshop/cl_init.lua
	first file included clientside.
]]--

-- REMOVED: a SetColor interceptor that monkey-patched Player.SetColor globally to trace
-- who was recolouring players after a broadcast.
--
-- It never ran. The guard was `if PS and PS.Config and PS.Config.Debug`, but this sits
-- above `include "sh_init.lua"` — which is what creates PS — so PS was always nil here
-- and the block was dead from the day it was written.
--
-- Worth knowing before reinstating it: the patch was unconditional and permanent once
-- applied, replacing the method for every addon on the client for the rest of the
-- session. If that trace is needed again, hook it behind a console command so it can be
-- turned off, and place it after the include.

include "pointshop/shared/sh_init.lua"

-- After sh_init, which is what creates PS. This file hangs its accessors off it.
include "pointshop/shared/sh_gamemodes.lua"

-- The read API gamemodes use instead of the shop's internals (GAMEMODE_MODULES.md).
include "pointshop/shared/sh_api.lua"

-- Canonical form and hashing for the theme. Above cl_theme.lua, which syncs through it.
include "pointshop/shared/sh_theme_sync.lua"
include "pointshop/client/cl_player_extension.lua"

-- UI palette. Above the vgui includes so the panels below can reach PS.Theme, and above
-- the draw helpers for the same reason. The panels in lua/vgui/ are autoloaded by the
-- engine rather than included here, so they cannot rely on this having run at their load
-- time — they read PS.Theme inside their paint functions, which always run later.
include "pointshop/client/cl_theme.lua"          -- colours, sizes, derived variants, widget styles
include "pointshop/client/cl_theme_paint.lua"    -- painters
include "pointshop/client/cl_theme_state.lua"    -- presets, scaling, fonts, looks, save and load
include "pointshop/client/cl_theme_server.lua"   -- the server's theme, cached and hash-checked

-- Presets. Below cl_theme.lua because T.RegisterPreset does not exist until it has run, and
-- because T.Load runs at the bottom of that file — a preset registering after the saved
-- choice was read is exactly the case pendingPreset exists to cover.
include "pointshop/client/cl_theme_classic.lua"
include "pointshop/client/cl_theme_crimson.lua"

-- Widget layer. After cl_theme.lua, which it paints through, and before the vgui files that
-- build with it.
include "pointshop/client/cl_ui_core.lua"   -- UI.State, UI.VBox, UI.HBox
include "pointshop/client/cl_ui.lua"

-- Loadout storage. Below cl_ui.lua because the panel that reads it is built with that, and
-- above the vgui includes for the same reason.
include "pointshop/client/cl_loadout.lua"
include "pointshop/client/cl_movement.lua"

-- Item settings. These loaded from lua/autorun/ (and autorun/client/) until the refactor, after
-- PS:Initialize and in whatever order autorun reached them. Nothing in them runs at load time
-- beyond defining functions and receivers, so loading them here only fixes the order.
include "pointshop/shared/ps_item_defaults.lua"     -- owner-set default settings per item (shared)
include "pointshop/shared/ps_removal_queue.lua"     -- owner marks items for removal (shared)
include "pointshop/client/cl_customization.lua"     -- request and send an item's settings
include "pointshop/client/cl_accessory_sync.lua"    -- other players' accessory settings

-- ============================================================================
-- SHARED DRAW HELPERS
-- ============================================================================
--
-- Defined above the vgui includes below so every panel file can reach them.

-- Engine gradient materials. Orientation is easy to get backwards, so it was confirmed
-- against the engine's own panels rather than guessed: DAlphaBar (lua/vgui/dalphabar.lua)
-- draws gradient-u over an alpha checker with the opaque end at the top, and DColorCube
-- (lua/vgui/dcolorcube.lua) tints gradient-d black to darken toward the bottom.
local MAT_SCRIM_DOWN = Material("gui/gradient_down")  -- clear at top  -> opaque at bottom
local MAT_SCRIM_UP   = Material("gui/gradient_up")    -- opaque at top -> clear at bottom

-- Vertical scrim whose alpha ramps downward, clamped at maxAlpha.
--
-- Replaces a per-scanline loop that had been copy-pasted into four places:
--
--     for i = 8, h - 8 do
--         surface.SetDrawColor(0, 0, 0, math.min(100, i * 0.15))
--         surface.DrawRect(8, i, w - 16, 1)
--     end
--
-- That is one SetDrawColor + DrawRect pair per pixel row, every frame, per panel — about
-- 885 of them on a 900px shop menu, plus 39 more for every item panel in the grid. With
-- the grid open it added up to roughly 2,000 draw calls a frame to shade two backgrounds.
--
-- Same result in at most two calls: the sloped section as one gradient-textured rect, and
-- one solid rect for the tail where the old math.min had already flattened the alpha out.
--
-- Alpha at panel row R is min(maxAlpha, R * slope), matching the old loops exactly except
-- on the very first row — the loop started at y * slope rather than 0, a difference of
-- about one alpha step in 255 along the top edge.
--
--   x, y, w, h  region to shade, in panel coordinates
--   colour      scrim colour; its own alpha is ignored, the ramp supplies it
--   slope       alpha gained per pixel row, measured from panel row 0
--   maxAlpha    ceiling the old loop's math.min applied
function PS_DrawScrim(x, y, w, h, colour, slope, maxAlpha)
	if w <= 0 or h <= 0 or slope <= 0 then return end

	local r, g, b = colour.r, colour.g, colour.b
	local bottom = y + h

	-- Panel row at which the ramp hits the ceiling and goes flat.
	local capRow = math.Clamp(maxAlpha / slope, y, bottom)

	local rampH = capRow - y
	if rampH > 0 then
		surface.SetDrawColor(r, g, b, math.min(maxAlpha, capRow * slope))
		surface.SetMaterial(MAT_SCRIM_DOWN)
		surface.DrawTexturedRect(x, y, w, rampH)
	end

	local flatH = bottom - capRow
	if flatH > 0 then
		surface.SetDrawColor(r, g, b, maxAlpha)
		surface.DrawRect(x, capRow, w, flatH)
	end
end

-- Vertical scrim fading from topAlpha down to bottomAlpha (default 0) across the region.
--
-- Replaces the label-strip loop in DPointShopItem's PaintOver — the copy that actually
-- scaled, since it ran once per item panel visible in the grid — and the status-bar loop
-- in DPointShopItemCustomization, which fades to a non-zero alpha.
function PS_DrawScrimFade(x, y, w, h, colour, topAlpha, bottomAlpha)
	if w <= 0 or h <= 0 or topAlpha <= 0 then return end

	surface.SetDrawColor(colour.r, colour.g, colour.b, topAlpha)
	surface.SetMaterial(MAT_SCRIM_UP)

	bottomAlpha = bottomAlpha or 0
	if bottomAlpha <= 0 then
		surface.DrawTexturedRect(x, y, w, h)
	else
		-- Sample only part of the gradient. The material runs opaque at v=0 to clear at
		-- v=1, so stopping short of v=1 leaves the bottom edge sitting at bottomAlpha
		-- rather than fading out completely.
		surface.DrawTexturedRectUV(x, y, w, h, 0, 0, 1, 1 - (bottomAlpha / topAlpha))
	end
end

include "pointshop/client/vgui/DPointShopMenu.lua"
include "pointshop/client/vgui/DPointShopItem.lua"
include "pointshop/client/vgui/DPointShopLoadouts.lua"
include "pointshop/client/vgui/DPointShopInspector.lua"
include "pointshop/client/vgui/DPointShopPreview.lua"

include "pointshop/client/vgui/DPointShopGivePoints.lua"
include "pointshop/client/vgui/DPointShopAdmin.lua"
include "pointshop/client/vgui/DPointShopTheme.lua"
include "pointshop/client/vgui/DPointShopItemCustomization.lua"
include "pointshop/client/vgui/DPointShopOwnerDefaults.lua"

PS.ShopMenu = nil
PS.ClientsideModels = {}

PS.HoverModel = nil
PS.HoverModelClientsideModel = nil

-- Data from the server, and drawing accessories on players. Split out of this file in
-- refactor stage 4; cl_sync.lua first, as cl_accessory_draw.lua reads its queue at load.
include "pointshop/client/cl_sync.lua"
include "pointshop/client/cl_accessory_draw.lua"

-- menu stuff

-- One resync per session, on the first menu open.
--
-- This started life as a workaround for the join race: the initial PS_Items send could
-- arrive before the player entity was networked, get assigned to NULL and vanish, and
-- re-requesting on menu open quietly papered over it. That race is now handled properly
-- in the PS_Items/PS_Points receivers (queued by EntIndex, drained in PS_Think), so the
-- re-request is no longer load-bearing.
--
-- It's kept for the first open only, as a safety net for a player who joins mid-session
-- with anything still in flight. Firing it on *every* open cost a full 6936-byte
-- inventory sync each time, which is the one thing the delta protocol was meant to stop.
local hasResyncedThisSession = false

local function RequestDataOnce()
	if hasResyncedThisSession then return end
	hasResyncedThisSession = true

	net.Start('PS_RequestData')
	net.SendToServer()

	if PS and PS.Config and PS.Config.Debug then
		print("[PS DELTA] -> requesting one-time session resync (first menu open)")
	end
end

function PS:ToggleMenu(forceOpen)
	if not PS.ShopMenu then
		PS.ShopMenu = vgui.Create('DPointShopMenu')
		PS.ShopMenu:SetVisible(false)
	end

	if forceOpen then
		PS.ShopMenu:Show()
		gui.EnableScreenClicker(true)
		RequestDataOnce()
	elseif PS.ShopMenu:IsVisible() then
		PS.ShopMenu:Hide()
		gui.EnableScreenClicker(false)
		if IsValid(PS._ItemPopupMenu) then PS._ItemPopupMenu:Remove() end
	else
		PS.ShopMenu:Show()
		gui.EnableScreenClicker(true)
		RequestDataOnce()
	end
end

function PS:SetHoverItem(item_id)
	local ITEM = PS.Items[item_id]
	if not ITEM then return end

	-- Always tear down the previous hover model first. This used to overwrite the
	-- reference without removing the entity, so scrolling through the shop leaked one
	-- ClientsideModel per item hovered.
	self:RemoveHoverItem()

	if ITEM.Model then
		self.HoverModel = item_id

		local mdl = ClientsideModel(ITEM.Model, RENDERGROUP_OPAQUE)
		-- ClientsideModel returns NULL when the model isn't on the client (missing
		-- FastDL content), and :SetNoDraw on that throws.
		if not IsValid(mdl) then
			self.HoverModel = nil
			return
		end

		mdl:SetNoDraw(true)
		self.HoverModelClientsideModel = mdl
	end
end

function PS:RemoveHoverItem()
	self.HoverModel = nil
	if IsValid(self.HoverModelClientsideModel) then
		self.HoverModelClientsideModel:Remove()
	end
	self.HoverModelClientsideModel = nil
end

-- REMOVED: PS:ShowColorChooser and PS:SendModifications, along with the two panels they drove
-- (DPointShopColorChooser and DPointShopBodygroupSelector, in vgui/DPointShopCustomPanels.lua).
--
-- PointShop 1's modification UI, superseded by DPointShopItemCustomization. ShowColorChooser
-- still carried its original "-- TODO: Do this" and had no callers; SendModifications had no
-- caller but ShowColorChooser; the bodygroup selector had no creator anywhere in the install.
--
-- The PS_ModifyItem net receiver in sv_init.lua is what SendModifications talked to. It is now
-- unreachable from any client path, but it is left registered and validated -- deleting a
-- server endpoint is a protocol change, not a panel cleanup.

-- net hooks

net.Receive('PS_ToggleMenu', function(length)
	PS:ToggleMenu()
end)
