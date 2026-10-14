# Connecting a gamemode to the PointShop

How to make a gamemode work properly with the shop: players keep the models, hats, trails and
weapons they bought, and the gamemode keeps control of its own rules. Every call used here is
described in [API.md](API.md).

Three gamemodes on this server already do all of this, and are the best examples:

| Gamemode | Shows |
|---|---|
| `bear_hunt` | Teams chosen and held, team-gated models, a `Wear` seam, restoring model scale. |
| `hideandseek` | Roles that change mid-round, no gating. |
| `murder_enhanced` | The gamemode owning player colour, shop weapons made harmless. |

## 1. Decide what kind of gamemode it is

One question decides most settings: **do players choose a team and keep it, or is their role
handed to them and liable to change?**

- **Chosen and kept** (Bear Hunt: you pick victims and stay one). Items can belong to a team,
  so leave team gating on. A category's `AllowedTeams` decides who can wear what.
- **Assigned and changing** (Hide and Seek: caught hiders become seekers; Murder: secret roles).
  Turn team gating off. If items were gated by role, a player's model would change in front of
  everyone the moment their role did, and in Murder that would give the role away.

## 2. Add the module file

Create `gamemodes/<your gamemode>/gamemode/pointshop.lua`. The shop finds it by itself and sends
it to clients. Your gamemode does not need to include it.

```lua
return {
	teamGating  = true,   -- or false, from step 1
	readySignal = true,   -- see step 3

	categories = {
		-- Category folders that make no sense here. They do not load at all.
		playermodels_bears = false,
	},
}
```

The shop reads this file **before your gamemode loads**. At the top level, use plain values
only. `TEAM_*`, `GM` and your config tables do not exist yet, so write team numbers as numbers
with a comment. Functions inside `seams` run later, so they can use anything.

List only what differs from the defaults. The full list is in
[API.md, Gamemode modules](API.md#gamemode-modules).

## 3. Tell the shop when a player is ready

The shop has to put its items on **after** your gamemode has finished setting the player up.
Otherwise your `PlayerSetModel`, loadout or class code overwrites them.

With `readySignal = true`, call `PS:PlayerReady` as the last line of your `PlayerSpawn`:

```lua
function GM:PlayerSpawn(pl)
	-- ... team, class, loadout, PlayerSetModel ...
	pl:OnSpawn()

	if PS and PS.PlayerReady then PS:PlayerReady(pl) end
end
```

Without it, the shop waits one second after spawn and hopes you are done.

**Team changes.** If a team change respawns the player, the spawn above covers it. If you change
teams in place without a respawn, call `PS:PlayerReady(ply)` yourself afterwards, unless
nothing about what they may wear changes (Hide and Seek's catch, with gating off).

## 4. Models: let the shop own them

The rule: **your gamemode sets its own default model in `PlayerSetModel`, and nothing else in
the gamemode calls `SetModel`.** The shop puts a player's own model on top in `PlayerReady`.
When the player has none, or it isn't allowed, the shop calls your `PlayerSetModel` again so
your default goes back on.

Do not:

- call `SetModel` before a respawn "to be safe", because the spawn does it anyway;
- run a timer that checks models and corrects them;
- read `_PS_` fields to find out what the shop did. Use `PS:WornModel(ply)`.

**When a model is right for the shop but wrong for you**, answer the `Wear` seam. The shop
offers its pick; return nothing when it fits, `false` when it does not. Bear Hunt keeps victim
models off bears:

```lua
seams = {
	Wear = function(ply, proposed)
		if not proposed then return end
		local isBearModel = PS:ItemInfo(proposed).folder == "playermodels_bears"
		if (ply:Team() == TEAM_BEAR) ~= isBearModel then return false end
	end,
},
```

**When a model change resets something of yours**, restore it on `PS_AppearanceApplied`.
`SetModel` resets model scale, so Bear Hunt puts the alpha bear's size back:

```lua
hook.Add("PS_AppearanceApplied", "MyGM_Scale", function(ply, modelChanged)
	if modelChanged and ply.MyGM_Big then ply:SetModelScale(1.25, 0) end
end)
```

## 5. Player colour (optional)

By default the shop paints players with the colour they chose. If colour means something in
your gamemode (Murder: it is part of who you are pretending to be), take it over:

```lua
playerColor     = "gamemode",  -- the shop stops painting players
showPlayerColor = false,       -- and stops offering a colour picker
```

Then paint the colour yourself on every model change. The shop tells you which channel the new
model uses:

```lua
hook.Add("PS_GamemodePlayerColor", "MyGM_Colour", function(ply, useColor2)
	local c = MyGM.ColourOf(ply)                       -- Vector, 0 to 1
	-- Paint one channel and clear the other, or the last model's colour lingers.
	if useColor2 then
		ply:SetPlayerColor(c)                          -- the model's PlayerColor proxy
		ply:SetColor(color_white)
	else
		ply:SetColor(Color(c.x * 255, c.y * 255, c.z * 255))  -- whole-model tint
		ply:SetPlayerColor(Vector(1, 1, 1))
	end
end)
```

## 6. Weapons

**Let players pick up their shop weapons.** In `PlayerCanPickupWeapon`:

```lua
if PS and PS.IsEquippedWeapon and PS:IsEquippedWeapon(ply, class) then return true end
```

This can run every tick a player stands on a weapon. It is a single lookup, so do not replace
it with a loop.

**After stripping weapons** mid-round, give shop weapons back with `PS:ReapplyWeapons(ply)`.

**To make shop weapons harmless** (so a gag weapon cannot decide a round), check the inflictor in
`EntityTakeDamage` with `PS:IsShopWeapon(class)`. Murder does this in `sv_rules.lua`.

## 7. Paying players

Give points and say why:

```lua
ply:PS_GivePoints(200)
ply:PS_NotifyMsg("mygm.round_won", 200, "")
```

Declare each message in the module, with the type of each argument:

```lua
messages = {
	["mygm.round_won"] = { "u", "s" },  -- points, bonus text
},
```

Then word it in every one of your language files, `lang/<code>/cl_*.lua`:

```lua
PS_NOTIFY_TEMPLATES = PS_NOTIFY_TEMPLATES or {}
PS_NOTIFY_TEMPLATES["mygm.round_won"] = function(p)
	return "You won! +" .. p[1] .. " points" .. p[2]
end
```

The server sends a small ID and the client words it in the player's language, so the message
costs a few bytes. Prefix keys with your gamemode's short name. Only `notify.taunt_reward`
belongs to the shop and can be sent by any gamemode. See [API.md, Messages](API.md#messages).

## 8. Your own chat lines

Round announcements, the round result banner and other chat lines that are not about the shop
belong in your gamemode, sent the same way: a key and arguments from the server, worded from
the client's language file. Bear Hunt and Hide and Seek each have a `sh_messages.lua` with an
`Announce` function and a result banner to copy.

**Language files.** Load them from `<gamemode folder>/gamemode/lang/<code>/`, as all three
gamemodes' `sh_lang.lua` do. A search of `lang/*` alone does not reach a gamemode's folder and
silently finds nothing.

## 9. Optional extras

- **Appearance settings.** Give your gamemode's own visual settings a tab in the shop's
  appearance menu, with live preview: `PS_CollectAppearanceProviders`
  ([API.md](API.md#appearance-providers)). Bear Hunt's `cl_appearance.lua` is an example.
- **Owner tools.** Add a button for server owners beside the shop's own tools:
  `PS_CollectOwnerTools` ([API.md](API.md#owner-tools)). Murder's loot point tool is an example.
  Check `PS_IsItemDefaultOwner(ply)` on the server again before the tool acts.
- **Shop rules for your gamemode.** To stop players using the shop at certain moments, answer
  the `CanAct` seam ([API.md](API.md#canactply-item-proposed)).
- **Movement.** Read jump power and the other movement values the owner sets in the shop with
  `PS.Movement.Get("JumpPower")`, instead of keeping your own.

## Checklist

- [ ] `gamemode/pointshop.lua` exists with plain values at the top level.
- [ ] `teamGating` matches the kind of gamemode it is.
- [ ] `PS:PlayerReady(pl)` is the last thing in `GM:PlayerSpawn`, and `readySignal = true`.
- [ ] Nothing in the gamemode calls `SetModel` outside `PlayerSetModel`.
- [ ] No timers that check or correct models.
- [ ] No code reads `PS_Items`, `PS.Items` or `_PS_` fields.
- [ ] Every shop call is guarded with `if PS and PS.X then`.
- [ ] Reward messages are declared in the module and worded in every language file.
- [ ] Chat announcements are the gamemode's own, sent by key.
- [ ] After a full server restart, the console shows no `[PointShop]` module errors.
