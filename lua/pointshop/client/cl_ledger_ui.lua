--[[
	pointshop/client/cl_ledger_ui.lua
	The shop's old UI names, pointed at Ledger's shared UI.

	The theme, painters, widgets and theme editor moved into Ledger (addons/ledger/UI_MOVE.md).
	The shop's panels still use the names they always did; this file makes each one the same
	thing as its Ledger name, so nothing in the panels had to change. Same tables, not copies:
	a change through either name is seen through both.

	Included from cl_init.lua right after sh_init.lua, which resets PS.
]]

-- Ledger's autorun (ledger.lua) loads before this addon's (pointshop.lua), so the UI is
-- already there. If it is not, Ledger is missing or failed to load: say so plainly instead
-- of letting every panel error on a nil PS.Theme.
if not (Ledger and Ledger.UI and Ledger.Theme) then
	ErrorNoHalt("[PointShop] Ledger's UI is not loaded. The shop needs the Ledger addon installed.\n")
	return
end

PS.UI        = Ledger.UI
PS.Theme     = Ledger.Theme
PS.ThemeSync = Ledger.ThemeSync

PS_DrawScrim     = Ledger.UI.DrawScrim
PS_DrawScrimFade = Ledger.UI.DrawScrimFade

-- Fonts. Each PS_ name is built alongside its Ledger font, at every scale.
for _, name in ipairs({
	"Heading", "Heading1", "Heading1Bold", "Heading2", "Heading3",
	"Default", "DefaultBold", "ButtonText1", "ItemText", "LargeTitle", "CategoryButton",
}) do
	Ledger.Theme.FontAlias("PS_" .. name, "LedgerUI_" .. name)
end

-- Hooks. The shop's menu listens for PS_PresetChanged; addons that added a page to the theme
-- editor did it through PS_CollectAppearanceProviders. Both still work.
hook.Add("LedgerThemeChanged", "PS.LedgerUI", function(...)
	hook.Run("PS_PresetChanged", ...)
end)

hook.Add("LedgerCollectThemeProviders", "PS.LedgerUI", function(add)
	hook.Run("PS_CollectAppearanceProviders", add)
end)

concommand.Add("ps_reset_panels", function()
	RunConsoleCommand("ledger_reset_panels")
end)
