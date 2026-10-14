-- The PointShop's only autorun file. Everything else is included from pointshop/sv_init.lua or
-- pointshop/cl_init.lua, in an order written down there, rather than from autorun in whatever
-- order GMod reaches the files. Client files are sent by pointshop/sv_manifest.lua.

if SERVER then
	AddCSLuaFile()

	include("pointshop/sv_init.lua")
	print("[PointShop] Server initializing...")
	PS:Initialize()
	print("[PointShop] Server initialized. Loaded " .. table.Count(PS.Items) .. " items in " .. table.Count(PS.Categories) .. " categories.")
end

if CLIENT then
	include("pointshop/cl_init.lua")
	print("[PointShop] Client initializing...")
	PS:Initialize()
	print("[PointShop] Client initialized. " .. table.Count(PS.Items) .. " items available.")
end
