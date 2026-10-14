--[[
	PointShop gamemode module - the standard module

	Always loaded. A gamemode's own module is laid over this one, so anything it leaves out
	comes from here, and a gamemode with no module runs on this alone -- which is the shop's
	original behaviour.

	This is also the list of every field a module can set. See GAMEMODE_MODULES.md at the
	root of the addon for what each one does.

	Plain values only: this is read from autorun, before any gamemode has loaded.
]]--

return {
	-- Gate items by the category's AllowedTeams. Off for gamemodes whose roles are assigned
	-- and change mid-round.
	teamGating = true,

	-- [folder] = false skips a category; [folder] = { teams = {...} } overrides its teams.
	categories = {},

	-- "shop" paints players; "gamemode" fires PS_GamemodePlayerColor(ply, useColor2) instead.
	playerColor = "shop",

	-- Show the colour picker in the playermodel customization panel.
	showPlayerColor = true,

	-- false: the shop applies a player's items one second after spawn.
	-- true:  the gamemode calls PS:PlayerReady(ply) when its own spawn setup is done.
	readySignal = false,

	-- The gamemode's shop notifications: ["prefix.key"] = { argument types }.
	messages = {},

	-- Functions the shop offers its decisions to: CanAct, Wear. None by default, so the
	-- shop's own answer always stands.
	seams = {},
}
