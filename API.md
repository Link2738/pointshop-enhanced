# PointShop API

Reference for code that works with the PointShop: item and category files, gamemodes, and
other addons. To connect a gamemode to the shop step by step, see [GAMEMODE_GUIDE.md](GAMEMODE_GUIDE.md).

**Realms.** *Shared* means the call exists on server and client. *Server* and *client* mean that
realm only.

**Guard every call.** The shop is an addon and may not be installed. Call it as
`if PS and PS.HasEquipped then ... end`, so your code still runs without it.

**Do not read internals.** `ply.PS_Items`, `PS.Items` and any field starting `_PS_` are the
shop's own storage and can change without notice. Everything you need is below.

## Contents

- [Items](#items)
- [Categories](#categories)
- [Read API](#read-api)
- [Calls](#calls)
- [Points and notifications](#points-and-notifications)
- [Events](#events)
- [Gamemode modules](#gamemode-modules)
- [Seams](#seams)
- [Messages](#messages)
- [Appearance providers](#appearance-providers)
- [Owner tools](#owner-tools)
- [Other values](#other-values)

## Items

One file per item: `lua/pointshop/items/<category folder>/<item id>.lua`. The file name, in
lower case without `.lua`, is the item's ID. IDs are how purchases and settings are saved, so
renaming a file orphans everyone's copy of that item.

Files whose names start with `_` are templates and are never loaded. Each category folder has an
`_example.lua` to copy.

Items are **data**. Behaviour lives once in a base, which the item copies in at the end:

```lua
local BASE = include("pointshop/sh_accessory_base.lua") or {}

ITEM.Name  = "Bucket"
ITEM.Price = 1000
ITEM.Model = "models/props_junk/MetalBucket01a.mdl"
ITEM.Bone  = "ValveBiped.Bip01_Head1"
ITEM.TYPE  = "accessory"

ITEM.DefaultModifications = {
	scale  = 0.7,
	offset = { 0, 0, 4 },
	ang    = { 0, 0, -90 },
	color  = Color(255, 255, 255, 255),
}

for k, v in pairs(BASE) do ITEM[k] = v end
```

Do not write per-item functions where a base already does the job, and never per-tick code
(`Think`, `Tick`, timers that poll).

### Bases

| Base | `ITEM.TYPE` | For |
|---|---|---|
| `pointshop/sh_accessory_base.lua` | `"accessory"` | Models attached to the player: hats, masks, backpacks. |
| `pointshop/sh_playermodel_base.lua` | `"playermodel"` | Player models. |
| `pointshop/sh_trail_base.lua` | `"trail"` | Sprite trails. |
| `pointshop/sh_swep_base.lua` | `"swep"` | Weapons: given on equip and spawn, stripped on holster. |
| none | none | Powerups and other effects: write `OnEquip` and `OnHolster` yourself (see `items/powerups/_example.lua`). |

### Item fields

Required: `Name`, `Price`, and `Model` or `Material`. An item missing one is skipped with an
error at load.

| Field | Type | Default | Meaning |
|---|---|---|---|
| `Name` | string | | Shown in the shop. |
| `Price` | number | `0` | Cost in points. `0` is free. |
| `Model` | string | | Model path. For weapons and powerups, only the shop icon. |
| `Material` | string | | Trail material. |
| `TYPE` | string | worked out from the base | `"accessory"`, `"playermodel"`, `"trail"` or `"swep"`. Set it; the guess is a fallback. |
| `Description` | string | | Tooltip and inspector text. |
| `DefaultModifications` | table | | Starting settings for the item (see below). |
| `UseColor2Proxy` | boolean | `false` | Colour channel. `true`: the model's PlayerColor proxy. `false`: whole-model tint. Set `true` only for models made for player colours. |
| `Hidden` | boolean | `false` | Not listed in the shop. |
| `AdminOnly` | boolean | `false` | Only players who can open the shop's admin tab can buy it. |
| `AllowedUserGroups` | table | `{}` | Usergroups allowed to buy it. Empty means everyone. |
| `SingleUse` | boolean | `false` | Never added to the inventory: buying it runs `OnBuy` and that is all. Buy it again to use it again. |
| `NoPreview` | boolean | `false` | No 3D preview in the shop. |
| `Except` | boolean | `false` | Can be used while dead or spectating. |
| `Slot` | any | | Equipping this holsters any other equipped item with the same `Slot`. |
| `CanPlayerBuy` | boolean or `function(self, ply)` | `true` | A function returns `allowed, message`; `message` is shown to the player on a refusal. |
| `CanPlayerSell` | boolean or function | `true` | As above. |
| `CanPlayerEquip` | boolean or function | `true` | As above. |
| `CanPlayerHolster` | boolean or function | `true` | As above. |

**Accessory** (`sh_accessory_base.lua`):

| Field | Meaning |
|---|---|
| `Bone` | Bone to attach to, such as `"ValveBiped.Bip01_Head1"`. |
| `Attachment` | Model attachment to use instead of a bone, such as `"eyes"`. |

**Playermodel** (`sh_playermodel_base.lua`):

| Field | Meaning |
|---|---|
| `SkinCount` | Number of skins the player can choose from. |
| `Bodygroups` | `{ ["Name"] = { id = <bodygroup id>, values = { <allowed values> } } }`, the bodygroups the player can change. |

**Weapon** (`sh_swep_base.lua`):

| Field | Default | Meaning |
|---|---|---|
| `ClassName` | | The SWEP class to give. Must exist on the server. |
| `GiveOnSpawn` | `true` | Give it again on every spawn. |
| `DropOnDeath` | `false` | Leave the weapon on death instead of stripping it. |
| `AllowDuplicate` | `false` | Give it even if the player already has the class. |

### `DefaultModifications`

The item's settings before a player changes them. Players' own settings are saved per item and
replace these.

| Item type | Keys |
|---|---|
| Accessory | `scale` (number), `offset` (`{ x, y, z }`), `ang` (`{ pitch, yaw, roll }`), `color` (`Color`) |
| Playermodel | `skin` (number), `bodygroups` (`{ [id] = value }`), `playercolor` (`Vector`, 0 to 1 per channel) |
| Trail | `color` (`Color`) |

### Item callbacks

Bases provide these. Write your own only for items without a base, such as powerups. Every call
except `OnModify` is protected: an error is logged with the item and the callback, and does not
affect other items. `modifications` may be `nil`; treat it as "use the item's defaults".

| Callback | Realm | Called when |
|---|---|---|
| `ITEM:OnEquip(ply, modifications)` | server | Equipped, and again on spawn when there is no `OnSpawn`. If it errors, the equip is undone. |
| `ITEM:OnHolster(ply, modifications)` | server | Holstered, sold or taken away. Also when the player dies, for weapons, trails and powerups. |
| `ITEM:OnSpawn(ply, modifications)` | server | The player spawns with it equipped (weapons, trails and powerups). |
| `ITEM:OnBuy(ply)` | server | Bought. Runs before payment; if it errors, the player is not charged. |
| `ITEM:OnSell(ply)` | server | Sold. |
| `ITEM:OnModify(ply, modifications)` | server | The player changes its settings. |

## Categories

Each folder in `lua/pointshop/items/` is a category, described by its `__category.lua`:

```lua
CATEGORY.Name = "Hats, Heads and Masks"
CATEGORY.Icon = "emoticon_smile"
CATEGORY.AllowedEquipped = 2
```

| Field | Default | Meaning |
|---|---|---|
| `Name` | | Shown in the shop. |
| `Icon` | | Silkicon name, without the path. |
| `Order` | `0` | Sort position. |
| `AllowedEquipped` | `-1` | How many items from this category can be equipped at once. `-1` is no limit. |
| `SharedCategories` | | Names of other categories that count toward the same limit. |
| `AllowedUserGroups` | `{}` | Usergroups allowed to buy from it. Empty means everyone. |
| `AllowedTeams` | | Team numbers allowed to equip from it, when the gamemode gates by team (see [Gamemode modules](#gamemode-modules)). |
| `CanPlayerSee` | team check | `function(self, ply)`: whether the category is shown to this player. The default follows `AllowedTeams` and the gamemode's gating. |

The folder name, not `Name`, is how gamemode modules refer to a category.

## Read API

Defined in `lua/pointshop/sh_api.lua`. Every answer is a table lookup. Per-player answers come
from an index the shop builds when first asked and drops whenever that player's inventory
changes, so an answer is never stale, even inside an event listener. They are cheap enough to
call every tick.

### Items

Shared.

| Call | Returns |
|---|---|
| `PS:ItemInfo(id)` | `{ name, type, model, folder }`, or `nil` if there is no such item. `folder` is the category folder. A new table each call. |
| `PS.ItemType(ITEM)` | `"playermodel"`, `"accessory"`, `"trail"`, `"swep"` or `"other"`, for an item table. From outside the shop, use `PS:ItemInfo(id).type`. |
| `PS:IsShopWeapon(class)` | `true` if the shop sells an item that gives this weapon class. |

### Players

Server.

| Call | Returns |
|---|---|
| `PS:HasItem(ply, id)` | `true` if the player owns the item. |
| `PS:HasEquipped(ply, id)` | `true` if the player has it equipped. |
| `PS:EquippedItems(ply, type)` | Sorted list of equipped item IDs. With `type`, only items of that type. A copy, safe to keep or change. |
| `PS:IsEquippedWeapon(ply, class)` | `true` if the player has an item equipped that gives this weapon class. |
| `PS:WornModel(ply)` | Item ID of the shop playermodel the player is wearing, or `nil` if they are wearing the gamemode's own model. |

## Calls

Server.

| Call | Does |
|---|---|
| `PS:PlayerReady(ply)` | Gives the player their shop look and items: the model and accessories first, then each weapon, trail and powerup. Safe to call more than once. A gamemode that sets `readySignal` calls this at the end of its spawn. |
| `PS:ReapplyWeapons(ply)` | Gives the player their equipped shop weapons again, for example after the gamemode strips weapons. Each item's own rules apply, so a weapon is not given twice. |
| `PS:ApplyAppearance(ply)` | Re-applies the player's look only: model, skin, bodygroups, colour and accessories. |

## Points and notifications

Server, on the player. Bots have no shop account: their points change in memory but are never
saved.

| Call | Does |
|---|---|
| `ply:PS_GivePoints(n)` | Adds points and saves them. |
| `ply:PS_TakePoints(n)` | Removes points, never below 0, and saves them. |
| `ply:PS_SetPoints(n)` | Sets points and saves them. |
| `ply:PS_GetPoints()` | The player's points. |
| `ply:PS_NotifyMsg(key, ...)` | Shows the player a notification by key, worded on their client in their language. See [Messages](#messages). An unknown key is shown as plain text. |

## Events

Standard hooks: `hook.Add(name, identifier, function)`. None of them expects a return value.

| Hook | Realm | Arguments | Fired when |
|---|---|---|---|
| `PS_ItemPurchased` | server | `ply, item_id` | An item is bought. |
| `PS_ItemSold` | server | `ply, item_id` | An item is sold. |
| `PS_ItemUpdated` | server | `ply, item_id, kind, modifications` | An item is equipped (`kind == PS_ITEM_EQUIP`), holstered (`PS_ITEM_HOLSTER`) or its settings changed (`PS_ITEM_MODIFY`, with `modifications`). |
| `PS_AppearanceApplied` | server | `ply, modelChanged` | After the shop applies a player's look. `SetModel` resets things like model scale; restore yours here when `modelChanged` is true. |
| `PS_GamemodePlayerColor` | server | `ply, useColor2` | Only when the gamemode owns player colour. Fired on every model change instead of the shop painting the player; `useColor2` says which channel the model uses. |
| `PS_PostClientsideModelInit` | client | `model, item_id, ply` | An accessory's clientside model has been created. |
| `PS_LoadoutResult` | client | `refused` | A loadout was applied; `refused` lists items that could not be worn. |
| `PS_PresetChanged` | client | `presetId` | The player picked a different shop colour preset. |
| `PS_CollectAppearanceProviders` | client | `add` | The appearance menu is opening. See [Appearance providers](#appearance-providers). |
| `PS_CollectOwnerTools` | client | `add` | The shop is building the owner's tool buttons. See [Owner tools](#owner-tools). |

## Gamemode modules

A gamemode tells the shop how it works with one file:

```
gamemodes/<gamemode>/gamemode/pointshop.lua
```

The shop loads the running gamemode's file on server and client. It sends the file to clients
itself. A gamemode you cannot edit can have its module inside the shop instead, at
`lua/pointshop/gamemodes/<gamemode>.lua`. The gamemode's own file wins.

Every module is laid over the standard module, `lua/pointshop/gamemodes/_standard.lua`, so a
module only lists what it changes. A gamemode with no module runs on the standard one.

**Load timing.** The shop reads modules before the gamemode has loaded. At the top level of the
file nothing from the gamemode exists yet, so settings must be plain values, with team numbers
written as numbers. Seam functions run later, on game events, so gamemode globals are fine
inside them.

A module that fails to load, or sets an unknown field or a value of the wrong type, is reported
in the console and the standard value is used.

| Field | Type | Default | Meaning |
|---|---|---|---|
| `teamGating` | boolean | `true` | `false` ignores every category's `AllowedTeams`. For gamemodes whose roles are assigned and change mid-round. |
| `categories` | table | `{}` | Keyed by category folder. `false` stops the folder loading at all. `{ teams = { ... } }` replaces its `AllowedTeams`. |
| `playerColor` | string | `"shop"` | `"gamemode"`: the shop never paints players and fires `PS_GamemodePlayerColor` instead. |
| `showPlayerColor` | boolean | `true` | `false` hides the colour picker in the playermodel settings panel. |
| `readySignal` | boolean | `false` | `false`: the shop gives players their items one second after they spawn. `true`: the gamemode calls `PS:PlayerReady(ply)` when its spawn is finished. |
| `messages` | table | `{}` | The gamemode's notifications. See [Messages](#messages). |
| `seams` | table | `{}` | Functions the shop asks before deciding. See [Seams](#seams). |

## Seams

At certain decisions, the shop works out its own answer and offers it to the gamemode through
a function in the module's `seams` table.

- Return nothing (`nil`) to **agree**. The shop's answer stands. This is the normal case.
- Return an answer to **override** it, only in the situations the gamemode knows better.
- A seam that is missing, or errors, also leaves the shop's answer standing. An error is
  logged once per seam.

Seams run on events (spawn, equip, team change), never per tick. Keep them cheap. With the
shop's `PS.Config.Debug` on, every override is logged with both answers.

### `CanAct(ply, ITEM, proposed)`

Asked when the player buys, sells, equips, holsters, changes an item's settings, or puts on a
loadout. `ITEM` is the item concerned, or `nil`. `proposed` is the shop's answer: `false` for
dead players and spectators unless the item is `Except`, otherwise `true`.

Return `false` to refuse or `true` to allow. A refusal shows the player "You're not allowed to
do that at the moment!".

It is not asked when the shop gives a player what they already have (on spawn, or when
re-checking a worn loadout), so a refusal never strips anyone's items.

```lua
CanAct = function(ply, ITEM, proposed)
	if MyGamemode.InIntro() then return false end
end,
```

### `Wear(ply, proposed, models)`

Asked whenever the shop applies a player's look. `models` is the sorted list of playermodel
item IDs the player has equipped. `proposed` is the shop's pick: the first one their team may
wear, or `nil`.

Return one of `models` to wear that instead, or `false` for no shop model. With no shop model,
the shop calls the gamemode's `PlayerSetModel` so the gamemode puts its own model on.

```lua
Wear = function(ply, proposed)
	if not proposed then return end
	local isTeamModel = PS:ItemInfo(proposed).folder == "playermodels_myteam"
	if (ply:Team() == TEAM_MINE) ~= isTeamModel then return false end
end,
```

## Messages

Notifications are sent as a small ID plus arguments, and worded on each client in its own
language. The text never crosses the network.

A gamemode declares its own in its module, with the type of each argument:

```lua
messages = {
	["mygm.round_won"] = { "u", "s" },  -- points, bonus text
},
```

| Type | Sent as | The template receives |
|---|---|---|
| `"u"` | whole number, 0 to 16,777,215 | the number |
| `"s"` | string | the string |
| `"i"` | item ID | the item's name |
| `"f"` | decimal number | the number |

Rules:

- Prefix keys with the gamemode's short name. Keys starting `notify.` belong to the shop.
- IDs are assigned when the shop loads, so always send by key. There are 64 IDs in all; the
  shop uses 31, leaving 33 for a module. Anything over is rejected with a console error.

Word each message in the gamemode's language files, `lang/<gmod_language code>/cl_*.lua`:

```lua
PS_NOTIFY_TEMPLATES = PS_NOTIFY_TEMPLATES or {}
PS_NOTIFY_TEMPLATES["mygm.round_won"] = function(p)
	return "You won! +" .. p[1] .. " points" .. p[2]
end
```

Send it from the server: `ply:PS_NotifyMsg("mygm.round_won", 200, "")`. A key with no template
shows as the key and its arguments, so a missing translation is visible.

Shop keys a gamemode may send: `notify.taunt_reward` (`"u", "s"`: points, bonus text).

## Appearance providers

Client. The shop's appearance menu hosts settings from anything installed alongside it. Add a
tab with live preview through `PS_CollectAppearanceProviders`:

```lua
hook.Add("PS_CollectAppearanceProviders", "MyAddon", function(add)
	add({
		name     = "My Addon",
		sections = { { name = "Colours", rows = { ... } } },
		previews = { { label = "Preview", build = function(parent, w, h) return panel end } },
		save     = function() end,
		reset    = function() end,
	})
end)
```

| Row `type` | Fields |
|---|---|
| `"color"` | `label`, `get`. `get()` returns the **live** `Color` table; the editor writes into it directly. No `set`. |
| `"slider"` | `label`, `get`, `set(n)`, `min`, `max`, `decimals` (default 2). |
| `"toggle"` | `label`, `get`, `set(bool)`. |
| `"choice"` | `label`, `get`, `set(id)`, `options` = `{ { id = ..., name = "..." }, ... }`. |

A provider or row with a mistake is skipped, with a console line saying which and why. It does
not affect the rest of the menu.

## Owner tools

Client. Adds a button beside the shop's own owner tools. Only server owners see it:

```lua
hook.Add("PS_CollectOwnerTools", "MyTool", function(add)
	add("My Tool", function() RunConsoleCommand("my_tool") end)
end)
```

The button is only a shortcut. Check ownership again on the server before the tool does
anything (see `PS_IsItemDefaultOwner` below).

## Other values

| Call | Realm | Returns |
|---|---|---|
| `PS.Movement.Get(key)` | server | The owner-set movement value for `"JumpPower"`, `"StepSize"`, `"AirAccelerate"` or `"Gravity"`, from the shop's movement panel. |
| `PS_IsItemDefaultOwner(ply)` | shared | `true` if the player is a server owner, by the same rule as the shop's owner tools. |
