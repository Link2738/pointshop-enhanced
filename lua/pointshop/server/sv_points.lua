--[[
	pointshop/server/sv_points.lua
	Points: give, take, set and read, with bots kept out of storage. Split out of
	sv_player_extension.lua.
]]

local Player = FindMetaTable('Player')

-- points

-- A bot has no PointShop account.
--
-- Guarded HERE rather than at any of the faucets, because there are a dozen of them: the
-- points-over-time timer, round wins, infection payouts, survival time, taunts, kills, and the
-- admin give. Every one of them ends up in these three, and every one of them was paying bots.
--
-- What that cost was 90 rows in playerpdata -- one per bot slot the server has ever filled,
-- each holding a currency balance nothing can ever spend -- growing by one every time a new
-- slot is used. Cleared from the database once; this is what stops it coming back.
--
-- The in-memory PS_Points still moves so nothing downstream has to special-case a bot; only
-- the write to storage and the pointless net send to a bot are skipped.
local function NoAccount(ply)
	return ply:IsBot()
end

function Player:PS_GivePoints(points)
	self.PS_Points = (self.PS_Points or 0) + points
	if NoAccount(self) then return end

	PS:GivePlayerPoints(self, points)
	self:PS_SendPoints()
end

function Player:PS_TakePoints(points)
	self.PS_Points = self.PS_Points - points >= 0 and self.PS_Points - points or 0
	if NoAccount(self) then return end

	PS:SetPlayerPoints(self, self.PS_Points)
	self:PS_SendPoints()
end

function Player:PS_SetPoints(points)
	self.PS_Points = points
	if NoAccount(self) then return end

	PS:SetPlayerPoints(self, points)
	self:PS_SendPoints()
end

function Player:PS_GetPoints()
	return self.PS_Points and self.PS_Points or 0
end

function Player:PS_HasPoints(points)
	return self.PS_Points >= points
end


-- player to player

util.AddNetworkString('PS_SendPoints')

net.Receive('PS_SendPoints', function(length, ply)
	local other = net.ReadEntity()
	local points = math.Clamp(net.ReadInt(32), 0, 1000000)
	
	if not PS.Config.CanPlayersGivePoints then return end
	if not points or points == 0 then return end
	if not other or not IsValid(other) or not other:IsPlayer() then return end
	if not ply or not IsValid(ply) or not ply:IsPlayer() then return end
	if not ply:PS_HasPoints(points) then
		ply:PS_NotifyMsg("notify.cant_afford_give", points)
		return
	end

	ply.PS_LastGavePoints = ply.PS_LastGavePoints or 0
	if ply.PS_LastGavePoints + 5 > CurTime() then
		ply:PS_NotifyMsg("notify.give_rate_limit")
		return
	end

	ply:PS_TakePoints(points)
	ply:PS_NotifyMsg("notify.gave_points_sender", other:Nick(), points)

	other:PS_GivePoints(points)
	other:PS_NotifyMsg("notify.gave_points_receiver", ply:Nick(), points)

	ply.PS_LastGavePoints = CurTime()
end)
