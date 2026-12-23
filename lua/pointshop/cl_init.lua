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

-- The UI layer (theme, painters, widgets, theme editor) lives in Ledger now (ledger/UI_MOVE.md)
-- and is loaded by Ledger's autorun before this file runs. This points the shop's old names at
-- it: PS.UI, PS.Theme, PS.ThemeSync, the PS_ fonts, the scrim helpers and PS_PresetChanged.
-- After sh_init, which resets PS, and above everything that uses those names.
include "pointshop/client/cl_ledger_ui.lua"
include "pointshop/client/cl_player_extension.lua"

-- Loadout storage. Above the vgui includes, where the panel that reads it is.
include "pointshop/client/cl_loadout.lua"
include "pointshop/client/cl_movement.lua"

-- Item settings. These loaded from lua/autorun/ (and autorun/client/) until the refactor, after
-- PS:Initialize and in whatever order autorun reached them. Nothing in them runs at load time
-- beyond defining functions and receivers, so loading them here only fixes the order.
include "pointshop/shared/ps_item_defaults.lua"     -- owner-set default settings per item (shared)
include "pointshop/shared/ps_removal_queue.lua"     -- owner marks items for removal (shared)
include "pointshop/client/cl_customization.lua"     -- request and send an item's settings
include "pointshop/client/cl_accessory_sync.lua"    -- other players' accessory settings

include "pointshop/client/vgui/DPointShopMenu.lua"
include "pointshop/client/vgui/DPointShopItem.lua"
include "pointshop/client/vgui/DPointShopLoadouts.lua"
include "pointshop/client/vgui/DPointShopInspector.lua"
include "pointshop/client/vgui/DPointShopPreview.lua"

include "pointshop/client/vgui/DPointShopGivePoints.lua"
include "pointshop/client/vgui/DPointShopAdmin.lua"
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
