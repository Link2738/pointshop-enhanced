# PointShop (Enhanced Edition)

A Garry's Mod shop: players earn points and spend them on accessories, playermodels, trails,
weapons and powerups. Players customize what they own (position, angle, scale and colour for
accessories; skin, bodygroups and colour for playermodels), save loadouts, and theme the shop's
UI. Server owners set default settings for items, publish a default theme and tune movement.

Based on [PointShop](https://github.com/adamdburton/pointshop) by Adam Burton, rebuilt heavily.
Original PointShop item files and configs are not expected to work unchanged.

Built to run on weak hardware, client and server: items are data with behaviour in shared bases
(no per-item hooks), nothing polls per tick that can be event-driven, and the network sends item
IDs, deltas and message IDs rather than tables and text.

## Version 3.0 (2026-10-15)

- **Gamemode modules.** A gamemode ships `gamemode/pointshop.lua`: settings, seams (the shop
  proposes, the gamemode overrides only when it disagrees), its own messages, and a ready
  signal. A standard module covers every other gamemode.
- **Read API and events** for gamemodes, instead of reaching into the shop's tables.
- **One appearance path.** Equipping, loadouts and joining players all go through
  `PS:ApplyAppearance`; joiners get one packed message per player.
- **Delta networking.** Inventory changes send one item, not the whole inventory; points,
  items and messages travel as IDs, with wording in 32 languages on the client.
- **Owner defaults** for item settings that reach every player who has not customized the item.
- **Loadouts** per server, with rename, a reminder while one is worn, and correct previews.
- **Storage.** Item settings live in one SQLite table; the inventory saves from memory.
- **Layout.** Code split by job into `shared/`, `server/` and `client/`; the old prototype and
  stale docs removed; full documentation below.
- **Safety.** Only the `pdata` provider runs; the PointShop 1 database providers are blocked
  until rewritten.

## Documents

| File | For | Contents |
|---|---|---|
| [`API.md`](API.md) | item and gamemode authors | Item fields and bases, categories, the read API, events, gamemode modules, seams, messages. |
| [`GAMEMODE_GUIDE.md`](GAMEMODE_GUIDE.md) | gamemode authors | Step by step: connecting a gamemode to the shop. |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | anyone changing the shop | Internals: load order, data model, storage, wire formats, every net message, flows, security, console commands, known issues. |
| [`PLAYTEST.md`](PLAYTEST.md) | testers | Checks that need several players. |
| [`AUDIT.md`](AUDIT.md) | maintainers | The 2026-10 audit and what was fixed. |
| [`GAMEMODE_MODULES.md`](GAMEMODE_MODULES.md) | maintainers | Design record of the gamemode module system. |
| [`REFACTOR.md`](REFACTOR.md) | maintainers | Plan and log of the 2026-10 file split and reorganisation. |

## Install

1. Put this folder in `garrysmod/addons/`.
2. Add item files (see below). The shop ships only examples.
3. Edit `lua/pointshop/shared/sh_config.lua`.
4. Restart the server. A full restart, not a map change: client Lua is only resent on restart.

## Configuration

`lua/pointshop/shared/sh_config.lua`. The common settings:

| Setting | Default | Meaning |
|---|---|---|
| `DataProvider` | `"pdata"` | Where points and inventories are stored. Only `pdata` is supported; anything else stops the shop starting (the other providers are unsafe PS1 leftovers). |
| `ShopKey` / `ShopCommand` / `ShopChatCommand` | `F3` / `ps_shop` / `!shop` | Ways to open the shop. Blank disables one. |
| `PointsOverTime`, `PointsOverTimeDelay`, `PointsOverTimeAmount` | `true`, `1`, `10` | Points every N minutes. |
| `PointsName` | `"Points"` | What points are called. |
| `SortItemsBy` | `"Name"` | Or `"Price"`. |
| `CanPlayersGivePoints` | `true` | Player-to-player transfers. |
| `CalculateBuyPrice`, `CalculateSellPrice` | | Functions of `(ply, item)`. |
| `IsVIP`, `IsStaff`, `CanAccessAdminTab`, `GetVIPTier` | | Group checks used by items and the admin tab. |
| `Debug` | `false` | Debug prints, also written to `data/pointshop_debug/`. |

## Layout

```
lua/
  autorun/pointshop.lua        the only autorun file; loads sv_init or cl_init
  pointshop/
    sv_init.lua, cl_init.lua   realm entry points; the include order lives here
    sh_*_base.lua              item bases (item files include these by path)
    shared/                    both realms: core, config, item loading, net registry, API
    server/                    server only: inventory, equip, appearance, storage, owner tools
    client/                    client only: sync, drawing, theme, UI widgets, loadouts
      vgui/                    panels
    providers/                 points and inventory storage (pdata is the one in use)
    gamemodes/                 the standard gamemode module and the fallback
    items/<category>/          category and item files
    lang/<code>/               notification wording, 32 languages
```

Files keep their `sv_` / `cl_` / `sh_` prefix inside the realm folders. The full file list is in
`ARCHITECTURE.md`, section 1.

## Adding items

An item is a file in `lua/pointshop/items/<category>/`; its ID is the file name without `.lua`.
Each category folder has a `__category.lua`. Every category in this addon has an `_example.lua`
to copy (files starting with `_` are never loaded):

| Category example | Base |
|---|---|
| `headshatsmasks/_example.lua` | `sh_accessory_base.lua` |
| `playermodels_bears/_example.lua`, `playermodels_victims_vip/_example.lua` | `sh_playermodel_base.lua` |
| `trails/_example.lua` | `sh_trail_base.lua` |
| `weapons/_example.lua` | `sh_swep_base.lua` |
| `powerups/_example.lua` | none |

Item files can live in any addon (a Workshop pack, for instance) under the same
`lua/pointshop/items/<category>/` path. Two item files with the same name share one ID: the one
loaded later replaces the other, and nothing warns about it. Keep names unique. Every field is
in `API.md`, under Items.

## Gamemodes

The shop works on any gamemode through the standard module. A gamemode that needs to change
what the shop does (team-only items, its own player models, when spawn is finished, its own
chat messages) ships `gamemode/pointshop.lua`; see `GAMEMODE_GUIDE.md`.

## Credits

**PointShop** by Adam Burton ([github](https://github.com/adamdburton/pointshop)), maintained
by Matt Stevens ([github](https://github.com/HandsomeMatt)). This edition is not affiliated with
or maintained by them.

## License

MIT, as the original. See [`LICENSE`](LICENSE).
