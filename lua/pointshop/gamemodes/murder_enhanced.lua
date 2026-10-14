--[[
	PointShop gamemode profile - Murder

	Selected automatically by engine.ActiveGamemode(). See sh_gamemodes.lua for the
	contract; this file is data.
]]--

return {
	-- Roles are ASSIGNED and SECRET. There is one playing team and nobody's role is a team at
	-- all, so there is nothing to gate on.
	teamGating = false,

	-- Colour is half of a player's identity in Murder: every round hands each player a colour
	-- along with a name, and the murderer's disguise is borrowing a dead player's. A colour
	-- picked in the shop would sit on top of that and let people be told apart by it.
	--
	-- So the shop does not colour players here. PS:ApplyColorToPlayer fires
	-- PS_GamemodePlayerColor instead, saying which channel the equipped model renders, and the
	-- gamemode paints its own colour in that channel. Models, hats and trails are still the
	-- player's.
	playerColor = "gamemode",

	-- And so the customization panel does not offer a colour picker that would do nothing.
	showPlayerColor = false,

	categories = {
		-- Bear Hunt content, as in Hide and Seek. Weapons and powerups load as normal; the
		-- gamemode lets owned shop weapons through its pickup rules (sv_rules.lua).
		playermodels_bears = false,
	},
}
