--[[
    pointshop/sh_trail_base.lua
    Base for PointShop trail items.

    Usage in an item file:
        local BASE = include("pointshop/sh_trail_base.lua") or {}
        ITEM.Name     = "My Trail"
        ITEM.Price    = 150
        ITEM.Material = "trails/laser.vmt"   -- sprite material for the ribbon
        ITEM.TYPE     = "trail"
        for k, v in pairs(BASE) do ITEM[k] = v end
--]]

if SERVER then
    AddCSLuaFile()
end

local BASE = {}

BASE.UseColor2Proxy = false

function BASE:OnEquip(ply, modifications)
    if not SERVER then return end
    if not IsValid(ply) then return end

    SafeRemoveEntity(ply.PS_Trail)

    -- Rebuilt as a Color rather than used as handed: saved settings come back from the
    -- customization table through JSON, which turns a Color into a plain table.
    local color = Color(255, 255, 255, 255)
    local c = modifications and modifications.color
    if istable(c) then
        color = Color(tonumber(c.r or c[1]) or 255, tonumber(c.g or c[2]) or 255,
            tonumber(c.b or c[3]) or 255, tonumber(c.a or c[4]) or 255)
    end

    ply.PS_Trail = util.SpriteTrail(
        ply, 0, color, false,
        15, 1, 4, 0.125,
        self.Material
    )
end

function BASE:OnHolster(ply)
    if not SERVER then return end
    SafeRemoveEntity(ply.PS_Trail)
end

function BASE:OnModify(ply, modifications)
    if not SERVER then return end
    SafeRemoveEntity(ply.PS_Trail)
    self:OnEquip(ply, modifications)
end

function BASE:Modify(ply, modifications)
    if CLIENT then
        local panel = PS.UI.Open("PSItemCustomizationPanel")
        panel:SetItem(self)
        if PS and PS.ToggleMenu then PS:ToggleMenu() end
    end
end

function BASE:OnSpawn(ply, modifications)
    self:OnEquip(ply, modifications)
end

function BASE:ModifyClientsideModel() end
function BASE:OnRemove(ply) end

return BASE
