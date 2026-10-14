TrailRisk = TrailRisk or {}

function TrailRisk.HasTrailEquipped(ply)
	if not ply.PS_Items or not PS or not PS.Items then return false end
	for item_id, item in pairs(ply.PS_Items) do
		local ITEM = PS.Items[item_id]
		if ITEM and ITEM.TYPE == "trail" and item.Equipped then
			return true
		end
	end
	return false
end

function TrailRisk.InitPlayer(ply)
	local hasTrail = TrailRisk.HasTrailEquipped(ply)
	local grace = 0
	if BearCFG then
		grace = BearCFG.BearStuckTime or 20
	elseif HASCFG then
		grace = HASCFG.HideTime or 30
	end
	ply._TrailRisk = {
		wearing    = hasTrail,
		equipTime  = hasTrail and CurTime() or 0,
		totalTime  = 0,
		roundStart = CurTime(),
		graceUntil = CurTime() + grace,
		fullRound  = hasTrail,
	}
end

function TrailRisk.Finalize(ply)
	if not ply._TrailRisk then return end
	local tr = ply._TrailRisk
	if tr.wearing then
		tr.totalTime = tr.totalTime + (CurTime() - tr.equipTime)
		tr.wearing = false
	end
end

function TrailRisk.GetMultiplier(ply, cfg)
	if not ply._TrailRisk then return 1.0 end
	local tr = ply._TrailRisk

	if tr.wearing then
		tr.totalTime = tr.totalTime + (CurTime() - tr.equipTime)
		tr.equipTime = CurTime()
	end

	local totalMinutes = tr.totalTime / 60
	if tr.totalTime < (cfg.TrailMinTimeForBonus or 30) then
		return 1.0
	end

	if tr.fullRound and tr.wearing then
		return cfg.TrailFullRoundMultiplier or 2.0
	end

	local tiers = cfg.TrailMultiplierTiers or {
		{1, 1.15},
		{2, 1.30},
		{3, 1.50},
		{4, 1.75},
	}

	local mult = 1.0
	for _, tier in ipairs(tiers) do
		if totalMinutes >= tier[1] then
			mult = tier[2]
		end
	end

	return mult
end

function TrailRisk.GetTrailTime(ply)
	if not ply._TrailRisk then return 0 end
	local tr = ply._TrailRisk
	local total = tr.totalTime
	if tr.wearing then
		total = total + (CurTime() - tr.equipTime)
	end
	return total
end

hook.Add("OnRoundStart", "TrailRisk_RoundStart", function()
	for _, ply in ipairs(player.GetAll()) do
		TrailRisk.InitPlayer(ply)
	end
end)

hook.Add("OnRoundEnd", "TrailRisk_RoundEnd", function()
	for _, ply in ipairs(player.GetAll()) do
		TrailRisk.Finalize(ply)
	end
end)

hook.Add("PS_ItemUpdated", "TrailRisk_ItemChanged", function(ply, item_id, action)
	if not PS or not PS.Items or not PS.Items[item_id] then return end
	if PS.Items[item_id].TYPE ~= "trail" then return end
	if not ply._TrailRisk then return end
	if not GAMEMODE or not GAMEMODE.InRound or not GAMEMODE:InRound() then return end

	local tr = ply._TrailRisk

	if action == PS_ITEM_EQUIP then
		tr.wearing = true
		tr.equipTime = CurTime()
		if tr.graceUntil and CurTime() <= tr.graceUntil then
			tr.fullRound = true
		end

	elseif action == PS_ITEM_HOLSTER then
		if tr.wearing then
			tr.totalTime = tr.totalTime + (CurTime() - tr.equipTime)
			tr.wearing = false
			tr.equipTime = 0

			timer.Simple(1.5, function()
				if not IsValid(ply) or not ply._TrailRisk then return end
				if not ply._TrailRisk.wearing then
					ply._TrailRisk.fullRound = false
				end
			end)
		end
	end
end)

hook.Add("PlayerDisconnected", "TrailRisk_Disconnect", function(ply)
	ply._TrailRisk = nil
end)
