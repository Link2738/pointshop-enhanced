--[[
	pointshop/server/sv_notify.lua
	Notifications to one player: by message key (worded on their client), or raw text. Split out
	of sv_player_extension.lua.
]]

local Player = FindMetaTable('Player')

util.AddNetworkString('PS_SendNotification')

-- notifications

function Player:PS_NotifyMsg(msgKey, ...)
	local id = PS_MSG[msgKey]
	if not id then
		self:PS_NotifyRaw(msgKey)
		return
	end

	local def = PS_MSG[id]
	local args = {...}

	net.Start('PS_SendNotification')
		net.WriteUInt(id, 6)
		for i, ptype in ipairs(def.params) do
			if ptype == "s" then
				net.WriteString(tostring(args[i] or ""))
			elseif ptype == "u" then
				net.WriteUInt(tonumber(args[i]) or 0, 24)
			elseif ptype == "i" then
				PS_WriteItemID(tostring(args[i] or ""))
			elseif ptype == "f" then
				net.WriteFloat(tonumber(args[i]) or 0)
			end
		end
	net.Send(self)
end

function Player:PS_NotifyRaw(str)
	net.Start('PS_SendNotification')
		net.WriteUInt(0, 6)
		net.WriteString(tostring(str or ""))
	net.Send(self)
end

function Player:PS_Notify(...)
	self:PS_NotifyRaw(table.concat({...}, ''))
end

