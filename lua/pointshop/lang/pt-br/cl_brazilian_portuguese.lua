LANG_CODE = "pt-br"
--[[
	brazilian_portuguese notification templates for PointShop net messages.
	Loaded client-side. Each key matches a PS_MSG registry entry.

	Param placeholders: {1}, {2}, {3} etc. replaced at resolve time.
	"i" params resolve to the item's display name before substitution.
	"u" params are formatted as numbers.
	"s" params are inserted as-is.
	"f" params are formatted as floats.

	PS.Config.PointsName is resolved locally — never sent on the wire.
]]

PS_NOTIFY_TEMPLATES = PS_NOTIFY_TEMPLATES or {}

local P = PS_NOTIFY_TEMPLATES
local function pts() return PS and PS.Config and PS.Config.PointsName or "Points" end

-- Shop open hints
P["notify.open_key"]            = function(p) return "Press " .. p[1] .. " to open PointShop!" end
P["notify.open_command"]        = function(p) return "Type " .. p[1] .. " in console to open PointShop!" end
P["notify.open_chat"]           = function(p) return "Type " .. p[1] .. " in chat to open PointShop!" end
P["notify.welcome_points"]      = function(p) return "You have " .. p[1] .. " " .. pts() .. " to spend!" end

-- Points over time
P["notify.points_over_time"]    = function(p) return "You've been given " .. p[1] .. " " .. pts() .. " for playing on the server!" end

-- Permission denials
P["notify.not_allowed_now"]     = function() return "You're not allowed to do that at the moment!" end
P["notify.already_own"]         = function() return "You already own this item!" end
P["notify.not_purchasable"]     = function() return "This item cannot be purchased." end
P["notify.admin_only"]          = function() return "This item is Admin only!" end
P["notify.wrong_group"]         = function() return "You're not in the right group to buy this item!" end
P["notify.not_allowed_buy"]     = function() return "You're not allowed to buy this item!" end
P["notify.buy_error"]           = function() return "Something went wrong buying that item. You have not been charged." end

-- Buy/sell
P["notify.bought_item"]         = function(p) return "Bought " .. p[1] .. " for " .. p[2] .. " " .. pts() end
P["notify.single_use"]          = function() return "Single use item. You'll have to buy this item again next time!" end
P["notify.sell_not_allowed"]    = function() return "Something went wrong selling that item. Nothing has changed." end
P["notify.sell_error"]          = function() return "Something went wrong selling that item. Nothing has changed." end
P["notify.sold_item"]           = function(p) return "Sold " .. p[1] .. " for " .. p[2] .. " " .. pts() end

-- Equip/holster
P["notify.equip_limit"]         = function(p) return "Only " .. p[1] .. " item" .. (tonumber(p[1]) == 1 and "" or "s") .. " can be equipped from " .. p[2] .. "!" end
P["notify.equipped_item"]       = function(p) return "Equipped " .. p[1] .. "." end
P["notify.holster_not_allowed"] = function() return "You're not allowed to holster this item!" end
P["notify.holstered_item"]      = function(p) return "Holstered " .. p[1] .. "." end

-- Points transfer
P["notify.cant_afford_give"]    = function(p) return "You can't afford to give away " .. p[1] .. " of your " .. pts() .. "." end
P["notify.give_rate_limit"]     = function() return "Slow down! You can't give away points that fast." end
P["notify.gave_points_sender"]  = function(p) return "You gave " .. p[1] .. " " .. p[2] .. " of your " .. pts() .. "." end
P["notify.gave_points_receiver"]= function(p) return p[1] .. " gave you " .. p[2] .. " of their " .. pts() .. "." end

-- Admin points
P["notify.admin_gave_points"]   = function(p) return p[1] .. " gave you " .. p[2] .. " " .. pts() .. "." end
P["notify.admin_took_points"]   = function(p) return p[1] .. " took " .. p[2] .. " " .. pts() .. " from you." end
P["notify.admin_set_points"]    = function(p) return p[1] .. " set your " .. pts() .. " to " .. p[2] .. "." end

-- Taunt
P["notify.taunt_reward"]        = function(p) return "You get " .. p[1] .. " " .. pts() .. " for taunting!" .. p[2] end
P["notify.loadout_worn"]        = function() return "You are wearing a loadout. This change shows when you take it off." end

-- Raw fallback (msgID 0)
P["notify.raw"]                 = function(p) return p[1] end
