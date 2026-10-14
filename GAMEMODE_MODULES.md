# PointShop gamemode modules: design record

**Looking for how to use the shop? Read [API.md](API.md) (reference) and
[GAMEMODE_GUIDE.md](GAMEMODE_GUIDE.md) (connecting a gamemode).** This file is the design
record: why the module system is shaped the way it is, the decisions taken, and the build log.

Status: **built** (2026-10-14), not yet tested in game. Covers audit finding M5.

## Why

Today neither side has a contract with the other, so each guesses.

**The shop guesses about gamemodes:**

- hard-coded spectator checks for TTT and the original Murder;
- "can use the shop" meaning only "alive and not spectating";
- a 1-second timer after spawn, hoping the gamemode has finished setting the player up;
- its own list of team numbers that mean "not playing yet";
- `GAMEMODE:InRound()`, `BearCFG` and `HASCFG` read by name in the trail risk code.

**The gamemodes reach into the shop's internals:**

- Bear Hunt's ModelFix timer reads `_PS_ActivePlayerModel` every 0.5 s and overrides the model
  when it disagrees. Two systems each decide who wears what.
- Three gamemodes each loop the player's raw `PS_Items` to ask "is this an equipped shop weapon".
- Bear Hunt loops `PS_Items` to re-give shop SWEPs after stripping weapons.
- Murder builds its own list of every weapon class the shop sells.

The four places that already go through a proper hook (player colour, appearance panels, owner
tools) are the ones that work cleanly. A module extends that to everything else.

## The four parts

| Part | Direction | What it is |
|---|---|---|
| **Settings** | gamemode → shop | Plain data: team gating, categories, colour ownership, picker visibility. |
| **Seams** | shop proposes, gamemode checks | Named decision points. The shop offers its answer; the gamemode stays silent when it agrees and overrides only the cases it knows better. |
| **Read API** | gamemode asks, shop answers | Functions for what a player owns and wears. Gamemodes never read shop internals. |
| **Events** | shop announces, anyone listens | Ordinary hooks: item bought, equipped, and so on. |

Plus **messages**: the gamemode declares its own shop notifications.

The rule that holds it together: **a decision with one owner is a seam, something anyone may
react to is an event.** Seams are module functions rather than hooks because hooks have no
single owner, run in no defined order, and give no clear answer when two disagree.

## Where the file goes

```
gamemodes/<gamemode>/gamemode/pointshop.lua
```

The shop loads the running gamemode's module (`engine.ActiveGamemode()`) on both server and
client. It calls `AddCSLuaFile` itself, so both realms always read the same file.

Lookup order:

1. `<gamemode>/gamemode/pointshop.lua`;
2. otherwise the fallback inside the shop, `pointshop/gamemodes/<gamemode>.lua`. This is only for
   gamemodes you do not maintain, such as Sandbox;
3. otherwise the **standard module**, `pointshop/gamemodes/_standard.lua`.

### The standard module

The shop ships one module that is always there. It holds every setting at its default, no
seams and no messages, and `readySignal = false`, so the shop keeps its 1-second timer after
spawn.

- **When a gamemode has no module,** the standard one is used, and the shop behaves exactly as
  it does today.
- **When a gamemode has one,** it is laid over the standard module. Anything the gamemode's
  module leaves out comes from the standard one.

So the shop never has a "no module" case and never checks whether a setting exists. Every
default is written down in one file instead of spread across `if` branches. A module author can
read `_standard.lua` to see every field there is and what it does by default.

A derived gamemode is not looked up through its parents. To reuse a parent's module, return it:

```lua
local M = include("hideandseek/gamemode/pointshop.lua")
M.showPlayerColor = false
return M
```

### Load timing

The shop starts from `lua/autorun`, **before the gamemode loads**, and reads the module then,
because categories are filtered as items load.

- At the top level of the file **no gamemode code exists yet**: no `GM`, no `TEAM_*`, no config
  tables. Settings must be plain values. Write team numbers as numbers, with a comment naming
  the team.
- Seam functions only *run* later, on game events, so inside them gamemode globals are fine.

A module that errors while loading is reported and ignored, and the shop runs on the standard
module.

## Settings

All optional. A setting that is left out keeps today's behaviour.

| Setting | Default | Effect |
|---|---|---|
| `teamGating` | `true` | `false`: every category's `AllowedTeams` is ignored. Use it when roles are assigned and change mid-round (Hide and Seek, Murder). |
| `categories` | all load | `[folder] = false` skips the folder entirely; `[folder] = { teams = {...} }` overrides its teams. |
| `playerColor` | shop | `"gamemode"`: the shop paints no players and fires `PS_GamemodePlayerColor(ply, useColor2)` on every model change instead. |
| `showPlayerColor` | `true` | `false` hides the colour picker in the playermodel customization panel. |
| `readySignal` | `false` | `true`: the gamemode calls `PS:PlayerReady(ply)` itself (see the Ready seam). |
| `messages` | none | The gamemode's shop notifications (see Messages). |

## Seams

A seam is a function in the module's `seams` table. At each decision point **the shop works out
its own answer first and offers it to the gamemode**. The gamemode checks it against what it
knows:

- **It agrees:** return nothing (`nil`). The shop's answer stands. This is the normal case.
- **It disagrees:** return its own answer. It only does this in the specific circumstances it
  cares about.

So a gamemode never re-implements the shop's logic. It writes only the exceptions:

```lua
seams = {
	-- The shop's answer is fine, except nobody uses the shop during the intro.
	CanAct = function(ply, ITEM, proposed)
		if MU.InIntro() then return false end
	end,
},
```

**Rules for every seam:**

- **`nil` means agree.** Any other return value overrides the shop's answer. Where "no" has to
  be different from "agree", the seam says which value means no (for example `false`).
- **Events only.** Seams run on spawn, equip, team change and similar, never per tick. Keep
  them cheap anyway: no loops over all players, and no file or database work.
- **Errors mean agree.** The shop calls seams protected. If one errors, the shop logs the seam
  name and the error once, and keeps its own answer for that call.
- **Not listed means agree.** A module only writes the seams it has exceptions for.
- **Overrides are visible.** With the shop's debug setting on, every override is logged with
  the seam, the player, the shop's answer and the gamemode's. When a player's look or a refusal
  is wrong, that log shows which side decided.

### `CanAct(ply, ITEM, proposed)` → nil, true or false

Can this player use the shop right now? Buy, sell, equip and holster all ask. `ITEM` is the item
involved, or nil for a general check.

The shop's answer (`proposed`): today's `PS_CanPerformAction`, which refuses spectators and the
dead unless the item is flagged `Except`. The TTT and original-Murder spectator checks stay part
of it, so they still apply to gamemodes without a module.

Return `false` to refuse when the shop would allow, or `true` to allow when it would refuse. A
refusal shows the player the usual "not allowed right now" notification.

`CanAct` is only asked about things the **player** does: buy, sell, equip, holster, modify, and
putting on a loadout. It is not asked when the shop gives a player what they already have (on
spawn, after a team change, or when re-checking a loadout they are wearing). Those use the
shop's own rule. So a gamemode that refuses shop use during its intro does not strip anybody's
items when they spawn into it.

### `Ready`: when to apply the look

This one is a signal rather than a question. The shop must apply a player's appearance after
the gamemode has finished setting them up (model, team, loadout), or the gamemode overwrites it.

- **Default:** a 1-second timer after `PlayerSpawn`, as today.
- **`readySignal = true`:** the shop waits until the gamemode calls `PS:PlayerReady(ply)` at the
  end of its own spawn setup. No timer and no race.

`PS:PlayerReady(ply)` is safe to call at any time and more than once. It re-applies weapons,
powerups, trails and the appearance from the current state.

### `Wear(ply, proposed, models)` → nil, an item ID, or false

Which playermodel should this player wear now?

- `proposed`: the shop's pick, the first equipped model that passes team gating (as
  `PS:AppearanceSet` does today), or nil if none does.
- `models`: the sorted list of every playermodel item ID the player has equipped, in case the
  gamemode wants a different one.

Return nothing to accept the shop's pick, one of `models` to wear that instead, or `false` for
"no shop model". With no shop model the shop hands the player back to the gamemode through
`PlayerSetModel`, and the gamemode sets its own.

#### Why this seam exists: the team skin and the shop model

A team gamemode has a **team skin**, the model a team wears by default (in Bear Hunt, the victim
model and the bear model). The shop has the **chosen model**. Today both of them set the model,
and Bear Hunt needs a referee:

| Who | When it sets the model |
|---|---|
| Gamemode | On spawn, through `PlayerSetModel` (the team's class model). |
| Gamemode | On every team change, with a direct `SetModel(BearModel)`: choosing bears, the AFK replacement, `SwapTeam`, and both disconnect replacements. |
| Shop | One second after spawn. It does not hear about team changes. |
| ModelFix timer | Every 0.5 s: if the model is neither the team skin nor the shop's `_PS_ActivePlayerModel`, it forces the team skin. |

The timer's rule is already the right rule: **if the shop's model lines up with the team, say
nothing; otherwise the team skin wins.** What's wrong is that it applies it by polling after the
fact, against a flag that can be stale. Meanwhile the direct `SetModel` calls change the model
behind the shop's back.

With modules there is **one place that applies the model** (the shop's `PS:ApplyAppearance`)
and **one moment the gamemode is asked** (this seam):

1. The gamemode's team-change paths stop calling `SetModel` and call `PS:PlayerReady(ply)`
   instead. Spawn already ends in it when `readySignal = true`.
2. The shop picks a model and offers it through `Wear`.
3. The gamemode checks it against the team. It lines up: nothing. It does not: `false`.
4. With no shop model (none equipped, or `false`), the shop calls `PlayerSetModel` and the
   gamemode puts on the team skin, exactly as it does today.

Nothing changes the model afterwards, so there is nothing to correct and the ModelFix timer
goes. The worked example below is the Bear Hunt version.

## Read API

Gamemodes use these and never read `PS_Items`, `PS.Items` internals or any `_PS_` field, so
the shop is free to change how it stores things. Defined in `lua/pointshop/sh_api.lua` unless
noted.

**Cost.** Every answer is a table lookup. The per-player answers come from an index the shop
builds the first time it is asked about a player. The shop drops it at every line that changes
that player's inventory, and the next question rebuilds it. So an answer is never stale, even
inside a `PS_ItemUpdated` listener, and a question asked every tick
(`PlayerCanPickupWeapon`) costs one lookup, not a loop over the inventory.

Always guard calls with `if PS and PS.X then`, so the gamemode still runs without the shop
installed.

### Items

Both realms.

| Call | Returns |
|---|---|
| `PS:ItemInfo(id)` | `{ name, type, model, folder }`, or nil if there is no such item. `folder` is the category folder (`"playermodels_bears"`), the name modules use for categories. A fresh table each call. |
| `PS.ItemType(ITEM)` | `"playermodel"`, `"accessory"`, `"trail"`, `"swep"` or `"other"` for an item table. Takes the item itself; from a gamemode, use `PS:ItemInfo(id).type`. |
| `PS:IsShopWeapon(class)` | True if the shop sells an item that gives this weapon class. Rebuilt when items reload. |

### Players

Server only.

| Call | Returns |
|---|---|
| `PS:HasItem(ply, id)` | True if the player owns the item. |
| `PS:HasEquipped(ply, id)` | True if the player has it equipped. |
| `PS:EquippedItems(ply, type)` | Sorted list of equipped item IDs. With `type` (as `ItemType`), only that type. A copy, safe to keep or change. |
| `PS:IsEquippedWeapon(ply, class)` | True if the player has a shop item equipped that gives this weapon class. |
| `PS:WornModel(ply)` | Item ID of the shop playermodel the player is wearing, or nil when they wear the gamemode's own model. |

### Calls a gamemode makes

Server only.

| Call | Does |
|---|---|
| `PS:PlayerReady(ply)` | Gives the player their shop look and items. Call it at the end of `GM:PlayerSpawn` when the module sets `readySignal = true` (see Ready). Safe to call more than once. Defined in `sv_player_extension.lua`. |
| `PS:ReapplyWeapons(ply)` | Gives the player their equipped shop weapons again, for example after the gamemode strips weapons. Each item's own rules apply, so a weapon is not given twice. |
| `PS:ApplyAppearance(ply)` | Re-applies the player's look without touching items. `PlayerReady` already does this; use it alone only when something changed the look and nothing else. Defined in `sv_appearance.lua`. |

### Points and notifications

Server only, on the player. Defined in `sv_player_extension.lua`. Bots have no shop account, so
these change nothing in storage for them.

| Call | Does |
|---|---|
| `ply:PS_GivePoints(n)` / `ply:PS_TakePoints(n)` / `ply:PS_SetPoints(n)` | Changes the player's points and saves them. |
| `ply:PS_GetPoints()` | The player's points. |
| `ply:PS_NotifyMsg(key, ...)` | Shows the player a notification by key: the shop's own (`notify.*`) or one the module declared (see Messages). An unknown key is shown as raw text. |

### Other shared values

| Call | Realm | Returns |
|---|---|---|
| `PS.Movement.Get(key)` | server | The owner-set movement value for `"JumpPower"`, `"StepSize"`, `"AirAccelerate"` or `"Gravity"`, from the shop's movement panel. Defined in `sv_movement.lua`. |
| `PS_IsItemDefaultOwner(ply)` | both | True if the player is a server owner, by the same rule the shop's owner tools use. For a gamemode's own owner-only tools. Defined in `ps_item_defaults.lua`. |

## Events

Unchanged hooks, now documented as the public list. Anyone may listen; none of them expects an
answer, except the two `Collect` hooks, which take an `add` callback.

| Hook | Realm | Arguments |
|---|---|---|
| `PS_ItemPurchased` | server | `ply, item_id` |
| `PS_ItemSold` | server | `ply, item_id` |
| `PS_ItemUpdated` | server | `ply, item_id, kind` (`PS_ITEM_EQUIP`, `PS_ITEM_HOLSTER`, or `PS_ITEM_MODIFY` plus the modifications) |
| `PS_GamemodePlayerColor` | server | `ply, useColor2`. Fired instead of painting when `playerColor = "gamemode"`. |
| `PS_AppearanceApplied` | server | `ply, modelChanged`. After every appearance apply. `SetModel` resets state a gamemode may own (model scale, for one); restore it here when `modelChanged` is true. |
| `PS_PostClientsideModelInit` | client | `model, item_id, ply` |
| `PS_CollectAppearanceProviders` | client | `add(provider)` |
| `PS_CollectOwnerTools` | client | `add(name, openFunction)` |
| `PS_LoadoutResult` | client | `refused` |
| `PS_PresetChanged` | client | `presetId` |

## Messages

The gamemode's own shop notifications (round rewards and payouts). Declared in the module,
worded in the gamemode's language files.

```lua
messages = {
	["bear.survived"]    = { "u", "s" },  -- points, trail message
	["bear.lms_jackpot"] = { "u" },       -- bear count
},
```

| Type | Sent as | Template receives |
|---|---|---|
| `"u"` | unsigned integer, 24 bits | the number |
| `"s"` | string | the string |
| `"i"` | item ID, 10 bits | the item's display name |
| `"f"` | float | the number |

**Rules:**

- **Prefix keys with the gamemode.** `notify.` belongs to the shop; a module key using it is
  rejected with an error.
- **Only the four types above.** Anything else is rejected with an error naming the key.
- **IDs are assigned at load.** The shop's own messages keep fixed IDs, and module messages are
  numbered after them in sorted key order. Both realms read the same file, so they always agree.
  Adding a message renumbers the ones after it. That is harmless, since IDs are never stored,
  but always send by key, never by number.
- **There is a limit.** IDs are 6 bits, 64 in all. The shop keeps 31 (its own messages, the
  shared taunt reward and the loadout reminder), which leaves a module 33. An entry past the limit is rejected with an
  error.

The taunt reward stays a shop message, `notify.taunt_reward`. A taunt is a taunt in every
gamemode, so it's one generic "points for taunting" line, the same kind of message as the
shop's "points for playing".

**Sending** is unchanged: `ply:PS_NotifyMsg("bear.survived", pts, trailMsg)`.

**Wording** goes in the gamemode's own `lang/<code>/cl_*.lua` files:

```lua
PS_NOTIFY_TEMPLATES = PS_NOTIFY_TEMPLATES or {}
PS_NOTIFY_TEMPLATES["bear.survived"] = function(p) return "You survived! +" .. p[1] .. " points" .. p[2] end
```

A key with no template shows as `key: args`, so a missing translation is visible rather than
blank.

## What leaves the shop

Not shop features, so they move into the gamemodes entirely:

| In the shop today | Goes to |
|---|---|
| `RRTEXT_*` and `PS_ResolveRRText` (round result banner) | each gamemode's HUD |
| `PS_ANNOUNCE`, `PS_BroadcastAnnouncement`, the `GM_Announcement` receiver | each gamemode, as Murder already does with `sh_messages.lua` |
| Round reward notifications (IDs 29 to 38) and their templates in 32 language files | each gamemode's `messages` and language files |
| `autorun/server/sv_trail_risk_reward.lua` | each gamemode's `libs/`, next to `sv_taunt.lua` (see below) |

After this the shop names no gamemode and reads no gamemode global.

### Trail risk/reward, on the API

The bonus for wearing a trail through a round is round reward logic, so it belongs to the
gamemode. In the shop it guessed which gamemode it was in (`BearCFG.BearStuckTime` or
`HASCFG.HideTime`) and read shop internals. In the gamemode it reads its own config directly,
and everything it needs from the shop is the public API:

| It needs | Today | With the API |
|---|---|---|
| Is a trail equipped | loops `PS_Items` and `PS.Items` | `#PS:EquippedItems(ply, "trail") > 0` |
| Was that item a trail | reads `PS.Items[id].TYPE` | `PS:ItemInfo(id).type == "trail"` |
| A trail went on or off | `PS_ItemUpdated` | `PS_ItemUpdated` (unchanged) |
| Round start, end, grace time | `GAMEMODE:InRound()`, `BearCFG` / `HASCFG` by name | the gamemode's own state and config |

**One more simplification on the way:** swapping one trail for another arrives as a holster then
an equip. Today a 1.5-second timer after every holster waits to see whether an equip follows
before cancelling the full-round bonus. Instead, the gamemode notes the holster time, and when
an equip arrives it checks the gap: under 1.5 seconds counts as one continuous trail. Same
behaviour, and no timer.

## Build progress

Updated as each piece lands, so work can resume after an interruption.

- [x] **Stage 1 (shop):** `_standard.lua`; loader with lookup order and merge (`sh_gamemodes.lua`);
  module check sent to clients; seam runner `PS:Seam`; message registration; read API
  (`sh_api.lua`); `PS:PlayerReady` extracted from the spawn timer.
- [x] **Stage 2 (shop):** `CanAct` (`PS_CanPerformAction`), `Ready` (`PS_PlayerSpawn` /
  `PS:PlayerReady`) and `Wear` (`PickModel` in `sv_appearance.lua`) routed through seams. The
  spawn path uses the shop's own silent rule, not `CanAct`.
- [x] **Stages 3 and 4 (gamemodes)**, done per gamemode: `pointshop.lua`; ready signal; read API
  in place of inventory loops; announcements, round text, reward messages and trail risk moved
  in.
  - [x] Bear Hunt. `pointshop.lua` (Wear seam), `sh_messages.lua` (`Bear.Announce`, `Bear.RR`),
    `libs/sv_trail_risk.lua`, `PS:PlayerReady` at the end of `GM:PlayerSpawn`, alpha scale on
    `PS_AppearanceApplied`. ModelFix and the five direct bear-model sets removed. `ann.bear_afk`
    now registered and worded.
  - [x] Hide and Seek. `pointshop.lua` (profile moved in, plus messages), `sh_messages.lua`
    (`HAS.Announce`, `HAS.RR`), `libs/sv_trail_risk.lua`, `PS:PlayerReady` at the end of
    `GM:PlayerSpawn`, weapon check on the read API.
  - [x] Murder. `pointshop.lua` (profile moved in), `PS:PlayerReady` at the end of
    `GM:PlayerSpawn`, weapon and shop-damage checks on the read API. No `CanAct` seam: nothing
    asked for one.
- Shop changes made along the way: `PS_AppearanceApplied` event; `PlayerReady` applies the
  appearance before items (a powerup's scale survived no model change); the team-change timer
  gives way to `readySignal`; `CanAct` skips re-checks of a worn loadout (`worn` flag); the API
  index is dropped at every inventory write.
- [x] **Stage 5 (shop):** deleted `RRTEXT_*`, `PS_ResolveRRText`, `PS_ANNOUNCE`,
  `PS_BroadcastAnnouncement` and the `GM_Announcement` receiver; reward message IDs 29-38 (the
  taunt reward moved down to 29); the moved templates from all 32 language files; the profiles
  `bear_hunt.lua`, `hideandseek.lua` and `murder_enhanced.lua`; and
  `autorun/server/sv_trail_risk_reward.lua`. The shop no longer reads any gamemode global.
- [ ] **Not yet tested in game.** Needs a full server restart.

## Building it, in one pass

Bear Hunt and Hide and Seek share every addon, so each stage keeps both running.

1. **Shop: the module loader, the standard module, the seam runner and the read API.** The
   standard module is today's behaviour, so nothing changes for any gamemode yet.
2. **Shop: route decisions through seams.** `CanAct`, `Ready` and `Wear` in
   `sv_player_extension.lua`, `sv_appearance.lua` and `sv_loadout.lua`. Done as part of
   splitting those files.
3. **Gamemodes: add `pointshop.lua`.** Move the three profiles in, add messages, and add seams
   where a gamemode needs them (Bear Hunt `Wear`, Murder `CanAct`).
4. **Gamemodes: switch to the read API.** Remove the inventory loops, Bear Hunt's ModelFix timer
   and `_PS_ActivePlayerModel`. Move announcements and round text into each gamemode.
5. **Shop: delete what moved.** Old message IDs, `RRTEXT_*`, the announcement registry, the
   gamemode templates and the moved profiles. This is the only stage that removes anything,
   and it runs last.

## Worked example: Bear Hunt

```lua
-- gamemodes/bear_hunt/gamemode/pointshop.lua
-- Read by the PointShop before the gamemode loads: plain values at the top level only.

return {
	-- Teams are chosen and held for the round, so items can be owned per team.
	teamGating = true,

	-- The gamemode calls PS:PlayerReady(ply) at the end of its spawn setup.
	readySignal = true,

	messages = {
		["bear.survived"]     = { "u", "s" },
		["bear.victims_win"]  = { "u", "s" },
		["bear.bear_wins"]    = { "u" },
		["bear.lms_jackpot"]  = { "u" },
		["bear.lms_bonus"]    = { "u", "u" },
	},

	seams = {
		-- ModelFix's rule, asked once instead of polled: a shop model that lines up with the
		-- player's team stands; anything else gives way to the team skin.
		--
		-- Bears may only wear bear models, and victims anything but. Team gating normally
		-- gets this right already, so this says nothing; it is the guard for when gating
		-- is bypassed (admin tools, a mis-tagged item). TEAM_BEAR is safe in here: seams
		-- only run after the gamemode has loaded.
		Wear = function(ply, proposed)
			if not proposed then return end  -- no shop model: the team skin, via PlayerSetModel

			local isBearModel = PS:ItemInfo(proposed).folder == "playermodels_bears"
			if (ply:Team() == TEAM_BEAR) ~= isBearModel then return false end
		end,
	},
}
```

Most of the time this seam returns nothing and the shop's pick stands. It only steps in when
the shop's model does not line up with the team. Bear Hunt's team changes all respawn the
player, and the spawn ends in `PS:PlayerReady(ply)`, so the direct `SetModel` calls they used
to make went too, and with them the ModelFix timer and `_PS_ActivePlayerModel`.

## Found while designing this

- **`ann.bear_afk` was not registered (FIXED 2026-10-14).** Bear Hunt sent it, but it was
  missing from `PS_ANNOUNCE`, so it was silently dropped. It is `bear_afk` in Bear Hunt's own
  `sh_messages.lua` now, with wording in all 32 language files.
- **The Bear Hunt and Hide and Seek language loaders never found their files (FIXED
  2026-10-14).** Confirmed in game: "Normal Round" never appeared in chat. Both loaders now use
  `<folder>/gamemode/lang`, as Murder's does, so translations and round announcements load.
  Two follow-on fixes went with it:
  - `shared.lua` overwrote the language's `GM.SuicideString` after loading. Hide and Seek's
    overwrite was Bear Hunt's "has been mauled.". Both now keep the language's value.
  - A language change mid-game would have errored on `GM`, which only exists while the
    gamemode loads.

## Decisions

All settled 2026-10-14.

1. **Seam style.** The shop proposes. The gamemode returns nothing when it agrees, and
   overrides only in the specific circumstances it knows about.
2. **Ready.** The standard module leaves it off and keeps the timer. Bear Hunt, Hide and Seek
   and Murder turn it on.
3. **Trail risk/reward.** Moves into the gamemodes, built only on the read API and events.
4. **Message width.** Stays 6 bits.
5. **Key prefixes.** Short: `bear.`, `has.`, `mu.`.
6. **Taunt reward.** One shared shop message, `notify.taunt_reward`.
