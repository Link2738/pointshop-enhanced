--[[
	pointshop/server/sv_manifest.lua
	basic assets required on the client.
]]--

AddCSLuaFile "pointshop/cl_init.lua"
AddCSLuaFile "pointshop/client/cl_player_extension.lua"
AddCSLuaFile "pointshop/client/cl_theme.lua"
AddCSLuaFile "pointshop/client/cl_theme_classic.lua"
AddCSLuaFile "pointshop/client/cl_theme_crimson.lua"
AddCSLuaFile "pointshop/client/cl_ui.lua"
AddCSLuaFile "pointshop/client/cl_loadout.lua"
AddCSLuaFile "pointshop/client/cl_movement.lua"
AddCSLuaFile "pointshop/client/cl_customization.lua"
AddCSLuaFile "pointshop/client/cl_accessory_sync.lua"
AddCSLuaFile "pointshop/client/cl_sync.lua"
AddCSLuaFile "pointshop/client/cl_accessory_draw.lua"
AddCSLuaFile "pointshop/shared/ps_item_defaults.lua"
AddCSLuaFile "pointshop/shared/ps_removal_queue.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopItemCustomization.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopOwnerDefaults.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopLoadouts.lua"
AddCSLuaFile "pointshop/shared/sh_config.lua"
AddCSLuaFile "pointshop/shared/sh_init.lua"
AddCSLuaFile "pointshop/shared/sh_gamemodes.lua"
AddCSLuaFile "pointshop/shared/sh_api.lua"
AddCSLuaFile "pointshop/shared/sh_theme_sync.lua"
AddCSLuaFile "pointshop/shared/sh_player_extension.lua"
AddCSLuaFile "pointshop/shared/sh_item_delta.lua"
AddCSLuaFile "pointshop/shared/sh_net_strings.lua"
AddCSLuaFile "pointshop/sh_accessory_base.lua"
AddCSLuaFile "pointshop/sh_playermodel_base.lua"
AddCSLuaFile "pointshop/sh_swep_base.lua"
AddCSLuaFile "pointshop/sh_trail_base.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopGivePoints.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopInspector.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopItem.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopMenu.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopPreview.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopAdmin.lua"
AddCSLuaFile "pointshop/client/vgui/DPointShopTheme.lua"
AddCSLuaFile "pointshop/cl_framework.lua"
AddCSLuaFile "pointshop/vgui/DPointShopAuthModule.lua"

local gmFiles = file.Find("pointshop/gamemodes/*.lua", "LUA")
for _, name in ipairs(gmFiles) do
	AddCSLuaFile("pointshop/gamemodes/" .. name)
end
