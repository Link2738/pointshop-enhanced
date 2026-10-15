# PointShop architecture

How the PointShop works inside: what loads when, where data lives, every network message,
and the flows that tie them together. Written so the addon could be rebuilt from this
document.

For the public interface (item files, the read API, events, gamemode modules) see
[API.md](API.md). For connecting a gamemode, see [GAMEMODE_GUIDE.md](GAMEMODE_GUIDE.md). This
document refers to those instead of repeating them.

Paths are relative to `lua/` unless they say otherwise.

## Contents

1. [Layout](#1-layout)
2. [Load order](#2-load-order)
3. [Data model](#3-data-model)
4. [Storage](#4-storage)
5. [Item loading](#5-item-loading)
6. [Wire formats](#6-wire-formats)
7. [Message catalogue](#7-message-catalogue)
8. [Flows](#8-flows)
9. [Appearance](#9-appearance)
10. [Gamemode modules](#10-gamemode-modules)
11. [Read API internals](#11-read-api-internals)
12. [Smaller systems](#12-smaller-systems)
13. [Security model](#13-security-model)
14. [Diagnostics](#14-diagnostics)
15. [Known issues](#15-known-issues)

## 1. Layout

```
lua/
  autorun/
    pointshop.lua                    entry point, both realms; the shop's only autorun file
  pointshop/
    sv_init.lua / cl_init.lua        realm entry points and include chains (fixed path: autorun)
    sh_*_base.lua, playermodel_base.lua   item bases (fixed path: item files include them)
    shared/
      sh_init.lua                    PS table, item loading, colour rule, team gating
      sh_config.lua                  PS.Config
      sh_net_strings.lua             message registry, item index, PS.Dbg, language loader
      sh_item_delta.lua              modifier encoder/decoder, delta ops, self-test vectors
      sh_gamemodes.lua               gamemode module loader, seams, message registration
      sh_api.lua                     read API
      sh_player_extension.lua        PS_GetUsergroup
      sh_theme_sync.lua              theme canonical form and hash
      ps_item_defaults.lua           owner-set default item settings
      ps_removal_queue.lua           owner marks items for deletion
    server/
      sv_lifecycle.lua               join, load, settings migration, spawn, PlayerReady, death, team change, leave
      sv_points.lua                  points; player-to-player transfer
      sv_inventory.lua               give, take, buy, sell; PS:RunItemHook
      sv_equip.lua                   CanPerformAction, CanEquipItem, equip, holster, modify
      sv_sync.lua                    points/items/delta sends, clientside model messages, data request
      sv_notify.lua                  notifications
      sv_appearance.lua              what a player looks like, and applying it
      sv_customization.lua           customization sanitizer, ownership check, request and apply handlers
      ps_backend_storage.lua         ps_customization table and its cache
      sv_loadout.lua                 loadouts
      sv_theme.lua                   the server default theme
      sv_movement.lua                owner-set jump, step, air acceleration, gravity
      sv_manifest.lua                AddCSLuaFile list
    client/
      cl_player_extension.lua        client requests, clientside accessory models, colour on models
      cl_sync.lua                    points, items, deltas, clientside model and notification receivers; join queues
      cl_accessory_draw.lua          PostPlayerDraw, bone lookup cache, disconnect cleanup, ps_leakcheck
      cl_accessory_sync.lua          other players' accessory settings
      cl_customization.lua           request an item's settings, send them on Apply
      cl_loadout.lua                 loadouts
      cl_movement.lua                movement values from the server
      cl_theme.lua                   colours, sizes, derived variants, widget styles
      cl_theme_paint.lua             painters (shared by the panels and the theme editor's mock)
      cl_theme_state.lua             persistence, presets, scaling, fonts, looks, save and load
      cl_theme_server.lua            the server's theme, cached on disk and hash-checked
      cl_theme_classic.lua, cl_theme_crimson.lua   presets
      cl_ui_core.lua                 UI.State (observable table), UI.VBox / UI.HBox (flex layout)
      cl_ui.lua                      widget layer
      vgui/*.lua                     panels. Two are split into parts that the main file
                                     includes itself: DPointShopItemCustomization (_Accessory,
                                     _Playermodel, _Preview, _Net) and DPointShopTheme
                                     (_Contract, _Preview)
    providers/*.lua                  data providers (pdata is the one in use)
    gamemodes/_standard.lua, sandbox.lua   standard module, fallback module
    items/<category>/                item and category files
    lang/<code>/cl_*.lua             32 languages of notification wording
```

Files are grouped by the realm they run on; the `sv_`/`cl_`/`sh_` prefixes stay because error
messages and editor tabs show only the file name. Every file under `shared/`, `server/` and
`client/` is included and sent by its full path (`pointshop/server/sv_equip.lua`), never a
relative one.

## 2. Load order

GMod runs `lua/autorun` before it loads the gamemode, on both realms. Everything in the
shop's start-up happens there, which is why the shop must never depend on a gamemode global
at load time.

### Server

`autorun/pointshop.lua` is the shop's only autorun file. Every other file is included from
`sv_init.lua` or `cl_init.lua` in the order written there, and client files are sent by
`sv_manifest.lua`.

1. `autorun/pointshop.lua` sends itself to clients and `include`s `pointshop/sv_init.lua`.
2. `sv_init.lua` includes, in this order: `sh_init` (which itself includes `sh_config`,
   `sh_player_extension`, `sh_item_delta`, `sh_net_strings`), `sh_gamemodes`, `sh_api`,
   `sh_theme_sync`, `sv_notify`, `sv_points`, `sv_sync`, `sv_inventory`, `sv_equip`,
   `sv_lifecycle`, `ps_backend_storage`, `ps_item_defaults`, `ps_removal_queue`,
   `sv_customization`, `sv_appearance`, `sv_manifest`, `sv_theme`, `sv_loadout`,
   `sv_movement`. It then registers its own net messages and hooks.
3. `autorun/pointshop.lua` calls `PS:Initialize()`:
   1. `PS:LoadDataProvider()` loads `providers/<PS.Config.DataProvider>.lua` into
      `PS.DataProvider`.
   2. `PS:LoadGamemodeModule()` (section 10).
   3. `PS:LoadItems()` (section 5).
   4. `PS:BuildItemIndex()` (section 6.1).
4. The gamemode loads.
5. `Initialize` hook: owner defaults, removal queue and server theme load from disk.
6. `InitPostEntity` hook: orphaned customization rows are purged (section 4.2); movement
   values load and apply.

Nothing included in step 2 uses items or the gamemode at load time; they only define
functions and register handlers and hooks.

### Client

The same shape: `autorun/pointshop.lua` includes `pointshop/cl_init.lua`, which includes
`sh_init`, `sh_gamemodes`, `sh_api`, `sh_theme_sync`, `cl_player_extension`, the theme files,
`cl_ui_core`, `cl_ui`, `cl_loadout`, `cl_movement`, `ps_item_defaults`, `ps_removal_queue`,
`cl_customization`, `cl_accessory_sync`, the panels (including the customization and owner
defaults panels), then `cl_sync` and `cl_accessory_draw` (in that order: the draw file reads
`cl_sync`'s model queue, `PS._internal.PendingModels`, at load). `cl_init.lua` itself keeps the
shared draw helpers (`PS_DrawScrim`, `PS_DrawScrimFade`), the menu (`PS:ToggleMenu`, hover
model) and the `PS_ToggleMenu` receiver. Then `PS:Initialize()` runs the module loader, item
loading and item index build.

The client builds its own item index at start-up and replaces it with the server's when
`PS_ItemIndex` arrives (section 6.1).

## 3. Data model

### Per player, server

| Field | Meaning |
|---|---|
| `ply.PS_Points` | Points, in memory. Saved through the provider on every change. |
| `ply.PS_Items` | `{ [item_id] = { Equipped = bool, Modifiers = table } }`. `Modifiers` is a copy of the player's row in `ps_customization` (section 4.2), or `{}`. |
| `ply.PS_DataLoaded` | `true` once the provider has returned. Almost every action is refused before this. |
| `ply._PS_ShownModel` | Item ID of the shop playermodel currently applied, or `nil`. |
| `ply._PS_Shown` | Set of accessory IDs currently shown, so the next apply knows what to take off. |
| `ply._OldModel` | The model before a shop playermodel was first equipped (set by the playermodel base's `OnEquip`), used if the gamemode does not answer `PlayerSetModel`. |
| `ply._PS_APIIndex` | Read API index (section 11). |
| `ply._PS_Purchasing` | Re-entrancy latch for `PS_BuyItem`. |
| `ply._PS_LastAction[action]`, `_PS_Last*` | Rate-limit timestamps (section 13). |
| `PS.ClientsideModels[ply]` | `{ [item_id] = item_id }`: the accessories the server has told clients to draw. |

### Global, both realms

| Field | Meaning |
|---|---|
| `PS.Items` | `{ [item_id] = ITEM }`, every loaded item. |
| `PS.Categories` | `{ [folder] = CATEGORY }`. |
| `PS.ItemIndex`, `PS.ItemIndexReverse` | Item ID to wire number and back (section 6.1). |
| `PS.Module`, `PS.ModuleSource` | The merged gamemode module and where it came from. |
| `PS_MSG` | Notification registry: `PS_MSG[id] = { key, params }` and `PS_MSG[key] = id`. |
| `PS_NOTIFY_TEMPLATES` | Client: `[key] = function(params) return string end`. |
| `PS_ItemDefaultOverrides` | Owner default settings per item (section 12.3). |

### Per player, client

The local player has `PS_Points` and `PS_Items` (from `PS_Items`, `PS_ItemDelta`,
`PS_Points`). Other players' inventories are never sent; for them the client only knows which
accessories to draw (`PS.ClientsideModels[ply]`, entity per item) and their settings
(`PS_AccessoryCustomizations[ply][item_id]`).

For every player, local included, `ply.PS_ShownAccessories` is the list of item IDs in the last
`PS_Appearance_Sync`: the accessories the server says are shown. `PS_AccessoryCustomizations`
only ever gains entries, so it cannot answer that. `Player:PS_RefreshEquippedItems` (used when
the inspector closes) rebuilds the models from this list.

## 4. Storage

All server storage is in GMod's `garrysmod/sv.db` (SQLite) and `garrysmod/data/`.

### 4.1 Data provider: points and inventory

Selected by `PS.Config.DataProvider`; only `"pdata"` is allowed (section 15). A provider is a file in
`pointshop/providers/` that fills a global `PROVIDER` table with:

| Function | Contract |
|---|---|
| `GetData(ply, callback)` | Calls `callback(points, items)`. May be asynchronous. |
| `SetPoints(ply, n)` / `GivePoints(ply, n)` / `TakePoints(ply, n)` | Persist points. |
| `GiveItem(ply, id, data)` / `SaveItem(ply, id, data)` / `TakeItem(ply, id)` | Persist one inventory entry. |
| `SetData(ply, points, items)` | Persist everything. |
| `ClearAllPoints()` / `ClearAllItems()` | Optional; used by `ps_clear_points` / `ps_clear_items`. |

The shop wraps these in `PS:GetPlayerData`, `PS:SetPlayerData`, `PS:SavePlayerItem`,
`PS:GivePlayerItem` and `PS:TakePlayerItem` (`sv_init.lua`). Every write goes through
`InventoryEntry`, which stores `{ Equipped = bool }` and nothing else per item.

**pdata** stores two GMod PData keys per player (table `playerpdata`, `infoid`
`<SteamID64>[PS_Points]` and `<SteamID64>[PS_Items]`):

- `PS_Points`: the number.
- `PS_Items`: JSON of `{ "<item_id>": { "Equipped": true|false } }`.

Every pdata write has two paths, chosen by `ply.PS_DataLoaded`:

- **Before load:** read what is stored, change the one value, write it back. The in-memory copy
  is not trustworthy yet, and writing it would replace the whole inventory (or balance) with a
  partial one.
- **After load:** write the in-memory value as it stands. The shop always updates
  `ply.PS_Items` / `ply.PS_Points` before calling the provider, so this is the same result
  without the SQL read and JSON decode. Item writes (`GiveItem`, `SaveItem`, `TakeItem`) in the
  same tick are merged into one `SetPData` on the next tick, and any pending write is flushed
  on `PlayerDisconnected` and `ShutDown`. Points (`GivePoints`) write `ply.PS_Points` at once.

On load, `PS:ValidateItems` drops entries whose item no longer exists and upgrades old
modifier shapes (section 4.3).

### 4.2 `ps_customization`: item settings

The only saved copy of a player's settings for an item.

```sql
CREATE TABLE ps_customization (
    steamid TEXT NOT NULL,     -- ply:SteamID(), the STEAM_0:x:y form
    item_id TEXT NOT NULL,
    mods    TEXT NOT NULL,     -- JSON
    PRIMARY KEY (steamid, item_id)
)
```

Accessed only through `ps_backend_storage.lua`:

| Function | Does |
|---|---|
| `PS_LoadCustomizations(ply)` | One `SELECT` of all the player's rows. Fills the cache, marks the player fully loaded, returns `{ [item_id] = mods }`. Rows in an old shape are upgraded and written back. |
| `PS_GetCustomization(ply, id)` | The settings to use: the player's row, else `PS_GetItemDefault(id)` (owner default, else `ITEM.DefaultModifications`), else a type fallback (accessory: scale 1, offset 0, ang `{-90,0,0}`, white; playermodel: skin 0, no bodygroups; other: `nil`). |
| `PS_GetSavedCustomization(ply, id)` | The player's own row, or `nil`. No fallback. |
| `PS_SetCustomization(ply, id, mods)` | Normalises (section 4.3), writes with `INSERT OR REPLACE`, updates the cache, and sets `ply.PS_Items[id].Modifiers`. Ignores `nil` and `{}`. The only function that writes a row. |

**Cache.** `customizationCache[steamid][item_id]` holds a row's table, or `false` for
"no row". `fullyLoaded[steamid]` is set by `PS_LoadCustomizations`; for those players a cache
miss also means "no row", so no query runs. Both are cleared on disconnect and reset entirely
when the orphan purge deletes rows.

**Orphan purge.** On `InitPostEntity`, and with `ps_purge_orphans`, rows whose `item_id` is not
in `PS.Items` are deleted in one `GROUP BY` query and chunked `DELETE ... IN` statements of
500. Skipped if `PS.Items` is empty, so a failed item load cannot wipe the table.

**Migration from the old layout.** Inventories saved before this table was the only store carry
`Modifiers` in the provider's JSON. `Player:PS_LoadModifiers`, run on every load, writes any
such settings with no row into the table, sets every `Modifiers` from the table, and saves the
inventory once without them.

**Join sync of other players' settings.** 0.5 s after `PlayerInitialSpawn`,
`PS_AppearanceOnJoin` (`sv_appearance.lua`) calls `PS:SendAppearanceTo(joiner, other)` for every
other player: one `PS_Appearance_Sync` to the joiner, carrying that player's current accessory
set (their loadout, if one is on) packed with `PS_WriteModifiers`.

### 4.3 Modifier shapes

| Key | Shape | Used by |
|---|---|---|
| `scale` | number | accessory |
| `offset` | `{ x, y, z }` | accessory |
| `ang` | `{ pitch, yaw, roll }` | accessory |
| `color` | `{ r, g, b, a }` or `Color` | accessory, trail |
| `bone` | string, from a whitelist | accessory |
| `skin` | number | playermodel |
| `bodygroups` | `{ [id] = value }` | playermodel |
| `playercolor` | `{ r, g, b }`, 0 to 255 | playermodel |
| `text` | string | items using the default modify sanitizer |

`PS_NormalizeMods` (`sh_init.lua`) upgrades old shapes in place and returns `mods, changed`:
`offsetX/Y/Z` becomes `offset`; `axis` + `axisDeg` becomes one component of `ang` (`Right` is
pitch, `Up` yaw, `Forward` roll); a scalar `rotation` is added to `ang`'s yaw; a `playercolor`
given as a `Vector` or as the string a Vector becomes in JSON (`"[1 1 1]"`, 0 to 1) becomes
`{ r, g, b }` 0 to 255.

### 4.4 Files in `data/`

| Path | Realm | Contents |
|---|---|---|
| `pointshop/item_defaults.json` | server | Owner default settings, `{ [item_id] = mods }`. |
| `pointshop/removal_queue.json` | server | Items the owner marked for deletion. |
| `pointshop/theme_default.json` | server | The server's published palette and sizes. |
| `pointshop/movement.json` | server | `{ JumpPower, StepSize, AirAccelerate, Gravity }`. |
| `pointshop/theme.json` | client | The player's own palette. |
| `pointshop/theme_server.json` | client | Cache of the server palette. |
| `pointshop/themes/<name>.json` | client | The player's named looks. |
| `pointshop_debug/<realm>_pointshop_<date>.txt` | both | Debug log, only while `PS.Config.Debug` is on. |
| `pointshop/loadouts.json` | client | `{ servers = { [<server>] = slot or false } }`: which slot is worn, per server. |
| `pointshop/loadouts/<server>/<1-8>.json` | client | One loadout per file, per server. `<server>` is the server's address with every character other than letters, digits and `-` replaced by `_` (`1.2.3.4:27015` → `1_2_3_4_27015`). |

## 5. Item loading

`PS:LoadItems` (`sh_init.lua`), both realms:

1. For each folder in `pointshop/items/` (from every mounted addon): skip it if the module
   says `categories[folder] = false`.
2. If it has `__category.lua`: create `CATEGORY` with defaults (`Name ""`, `Icon ""`,
   `Order 0`, `AllowedEquipped -1`, `AllowedUserGroups {}`, a `CanPlayerSee` that applies team
   gating, `ModifyTab` no-op), `include` the file, apply the module's team override, store in
   `PS.Categories[folder]` (first one wins).
3. For each `.lua` in the folder not named `__category.lua` and not starting with `_`:
   1. `ITEM = {}` with `ID` (file name, lower case, `.lua` stripped with the pattern `%.lua$`),
      `Category = CATEGORY.Name`, `Folder = folder`, `Price 0`, the flag defaults listed in
      API.md, no-op callbacks, `ModifyClientsideModel` returning its inputs unchanged, and
      `__luaFile`.
   2. `include` the file.
   3. Skip with an error if it has no `Name`, no `Price`, or neither `Model` nor `Material`.
   4. If `UseColor2Proxy` was not set: set it `false` and, for non-playermodels, give
      `DefaultModifications.color` a white default.
   5. Precache the model.
   6. If another file already registered this ID in this load, log both paths.
   7. `PS.Items[ITEM.ID] = ITEM`.

No item function becomes a hook. Behaviour lives in the bases and is called on events.

## 6. Wire formats

### 6.1 Item IDs

`PS:BuildItemIndex` sorts every item ID alphabetically and numbers them from 1. On the wire an
item is `net.WriteUInt(index, 10)` (`PS_WriteItemID` / `PS_ReadItemID`). 0 means "not
known" and reads as `nil`. 10 bits caps the shop at 1,023 items.

The server sends its index with `PS_ItemIndex` once per join, after `PS_Items`. Both realms
build the same index from the same files, so they agree even before it arrives, unless a client
is missing an item file.

### 6.2 Player references

Messages about a player send `net.WriteEntity(ply)`. Messages sent around join also send
`net.WriteUInt(ply:EntIndex(), 13)`, because the entity can read as NULL on a client that has
not received it yet. The client then queues the data by EntIndex and applies it once the entity
exists (`pendingPlayerData`, `invalidplayeritems` in `cl_sync.lua`, drained in its `Think` hook
`PS_Think`, expiring after 30 s).

### 6.3 Modifiers (`PS_WriteModifiers` / `PS_ReadModifiers`)

The compact encoding of a modifier table, used by the inventory delta, the appearance sync,
loadout framing and the self-tests.

```
UInt(7)  flags
  1   MOD_SCALE   -> Float scale
  2   MOD_OFFSET  -> Float x, Float y, Float z
  4, 8, 16        retired, never set
  32  MOD_COLOR   -> UInt(8) r, UInt(8) g, UInt(8) b, UInt(8) a
  64  MOD_EXTRA   -> UInt(5) ext flags, then:
        1   EXT_SKIN         -> UInt(8) skin
        2   EXT_BODYGROUPS   -> UInt(6) count, then count x [ UInt(5) id, UInt(4) value ]
        4   EXT_PLAYERCOLOR  -> Float, Float, Float
        8   EXT_ANG          -> Float pitch, Float yaw, Float roll
        16  EXT_TEXT         -> String
```

Fields are written in that order, only when present. A table with nothing in it is 7 bits.
`EXT_BODYGROUPS` is set only when the table has at least one entry. The reader returns
`offset`, `ang` and `playercolor` as 3-element arrays and `color` as a `Color`.

Fields are positional: a reader that skips one desyncs everything after it. `ps_delta_selftest`
sends every vector in `PS_DeltaTestVectors` and the client checks each one.

### 6.4 Inventory delta

`PS_ItemDelta`, server to the owning player only:

```
Entity   player
UInt(2)  op: 1 ADD, 2 REMOVE, 3 UPDATE
UInt(10) item
-- unless REMOVE:
Bool     equipped
Modifiers (6.3)
```

Sent by `Player:PS_SendItemDelta` on give, take, equip, holster and modify. If the entry is
missing it falls back to a full `PS_Items`. The client sets
`ply.PS_Items[id] = { Equipped, Modifiers }` (or removes it), and ignores items it has not
registered.

### 6.5 Notifications

`PS_SendNotification`, server to one player:

```
UInt(6)  message id (PS_MSG)
then, for each parameter type in PS_MSG[id].params:
  "s" String     "u" UInt(24)     "i" item (UInt(10))     "f" Float
```

ID 0 is `notify.raw` with one string: shown as is. `ply:PS_NotifyMsg(key, ...)` sends
`notify.raw` with the key itself when the key is unknown. The client looks up
`PS_NOTIFY_TEMPLATES[key]`, turns `"i"` into the item's name, calls the template, and shows the
result with `notification.AddLegacy(text, NOTIFY_GENERIC, 5)`; with no template it shows
`key: args`.

The shop registers IDs 0 to 30 (`sh_net_strings.lua`). Module messages are numbered from 31 in
sorted key order (section 10).

## 7. Message catalogue

Direction: C→S client to server, S→C server to client, S→all broadcast. "Owner" means
`PS_IsItemDefaultOwner`; "admin tab" means `PS.Config.CanAccessAdminTab`.

### Shop actions

| Message | Dir | Payload | Checks |
|---|---|---|---|
| `PS_BuyItem` | C→S | item; Bool has-mods; [Table mods] | ≤16384 bits; 0.5 s |
| `PS_SellItem` | C→S | item | ≤2048 bits; 0.5 s |
| `PS_EquipItem` | C→S | item | ≤2048 bits; 0.3 s |
| `PS_HolsterItem` | C→S | item | ≤2048 bits; 0.3 s |
| `PS_SendPoints` | C→S | Entity target; Int(32) amount, clamped 0 to 1,000,000 | `CanPlayersGivePoints`; affordable; 5 s |
| `PS_RequestData` | C→S | none | data loaded; 10 s. Answered with `PS_Points` and `PS_Items`. |
| `PS_ToggleMenu` | S→C | none | |

### Sync

| Message | Dir | Payload |
|---|---|---|
| `PS_Items` | S→C (owner) | Entity; UInt(13) EntIndex; Table `PS_Items` |
| `PS_ItemDelta` | S→C (owner) | section 6.4 |
| `PS_Points` | S→C (owner) | Entity; UInt(13) EntIndex; Int(32) points |
| `PS_ItemIndex` | S→C | UInt(10) count; count × String item ID, in index order |
| `PS_SendNotification` | S→C | section 6.5 |
| `PS_ModuleCheck` | S→C | String: the module source the server loaded. The client logs an error if its own differs. |

### Appearance

| Message | Dir | Payload |
|---|---|---|
| `PS_AddClientsideModel` | S→all | Entity; UInt(13) EntIndex; item |
| `PS_RemoveClientsideModel` | S→all | Entity; item |
| `PS_SendClientsideModels` | S→C | Table `{ [EntIndex] = { [item_id] = item_id } }`, all players |
| `PS_Appearance_Sync` | S→all, or S→C to a joiner | Entity; UInt(8) n; n × [item, Modifiers] |

### Customization

| Message | Dir | Payload | Checks |
|---|---|---|---|
| `PS_ItemCustomization_Request` | C→S | item; UInt(2) type | 0.1 s |
| `PS_ItemCustomization_Update` | S→C | item; UInt(2) type; Table mods (`PS_GetCustomization`) | answer to Request |
| `PS_ItemCustomization_Update` | C→S | item; UInt(2) type; Table mods | ≤65536 bits; 0.5 s, kick after 10 violations; ownership; sanitizer |

Item type on the wire: `PS_ITEMTYPE` = `accessory 0`, `playermodel 1`, `trail 2`.

### Loadouts

| Message | Dir | Payload | Checks |
|---|---|---|---|
| `PS_Loadout_Apply` | C→S | Table `{ { id, mods }, ... }` | ≤32768 bits; 1 s; data loaded; ≤24 entries; each item filtered |
| `PS_Loadout_Clear` | C→S | none | 1 s |
| `PS_Loadout_Result` | S→C | Bool blocked; Table `{ { id, reason }, ... }` refused | |
| `PS_Loadout_Prompt` | S→C | none: asks the client to send its active loadout | |

### Owner and admin

| Message | Dir | Payload | Checks |
|---|---|---|---|
| `PS_GivePoints` / `PS_TakePoints` / `PS_SetPoints` | C→S | Entity; Int(32), clamped 0 to 1,000,000 | admin tab |
| `PS_GiveItem` / `PS_TakeItem` | C→S | Entity; item | admin tab |
| `PS_AdminRequestItems` | C→S | Entity | admin tab; 0.5 s |
| `PS_AdminItemsResponse` | S→C | Entity; Table `PS_Items` | |
| `PS_AdminRequestSummary` | C→S | none | admin tab; 0.5 s |
| `PS_AdminSummaryResponse` | S→C | UInt(8) n; n × [UInt(13) EntIndex, UInt(24) points, UInt(12) item count] | |
| `PS_ItemDefault_Set` | C→S | item; Table mods; Bool clear | ≤16384 bits; owner; 0.25 s; sanitizer |
| `PS_ItemDefaults_Sync` | S→C/all | Table overrides | sent 1 s after join and after every change |
| `PS_RemovalQueue_Mark` | C→S | item; Bool unmark | owner (`PS_IsRemovalQueueAdmin`) |
| `PS_RemovalQueue_Sync` | S→owners | Table queue | sent only to owners |
| `PS_Movement_Get` | C→S | none | none |
| `PS_Movement_Set` | C→S | UInt(2) key; Float value | owner; clamped |
| `PS_Movement_Sync` | S→C | UInt(8) count; count × [UInt(2) key, Float] | |
| `PS_Theme_Hash` | S→C | String SHA-256 hex, or `""` | |
| `PS_Theme_Request` | C→S | none | 5 s |
| `PS_Theme_Default` | S→C/all | String JSON | |
| `PS_Theme_SetDefault` | C→S | String JSON | owner; ≤8192 bytes |

Movement keys on the wire: `PS_MOVEKEY` = `JumpPower 0`, `StepSize 1`, `AirAccelerate 2`,
`Gravity 3`.

### Diagnostics

| Message | Dir | Payload |
|---|---|---|
| `PS_DeltaSelfTest` | S→C | UInt(8) vector index; Modifiers |
| `PS_LoadoutSelfTest` | S→C | UInt(5) n; n × [String id, Modifiers] |
| `PS_Customization_PING` | C→S | none; 2 s |
| `PS_Customization_PONG` | S→C | Int(16) row count; Bool had-error |


## 8. Flows

### 8.1 Join

1. `PlayerInitialSpawn` → `Player:PS_PlayerInitialSpawn`: points 0, empty inventory,
   `PS_DataLoaded = false`, then `PS_LoadData`. Notification timers (5 s, 10 s) and the
   points-over-time timer (`PS_PointsOverTime_<SteamID64>`, every
   `PointsOverTimeDelay` minutes) start.
2. `PS_LoadData` → `PS:GetPlayerData` → provider → `ValidatePoints` / `ValidateItems`. In the
   callback: set points and items, `PS_LoadModifiers` (4.2), `PS_DataLoaded = true`.
3. 0.1 s later: `PS_Points`, `PS_Items`, `PS_ItemIndex`, `PS_SendClientsideModels`.
4. Other hooks on `PlayerInitialSpawn`: `PS_ModuleCheck` (immediately), item defaults sync
   (1 s), removal queue to owners (1 s), theme hash (1 s), other players' accessory settings
   (0.5 s).
5. Client: the first time the menu opens it sends `PS_RequestData` once per session.

### 8.2 Spawn

`PlayerSpawn` hook → `Player:PS_PlayerSpawn`:

1. Returns if the player is dead or spectating (`ply:IsSpec()`), if their team is
   `TEAM_SPECTATOR` or `TEAM_SPEC`, or if `ply.Spectating` is set. This is the shop's own rule,
   not the `CanAct` seam, and it says nothing to the player.
2. Returns if the module sets `readySignal`: the gamemode will call `PS:PlayerReady`.
3. Otherwise `PS:PlayerReady` after 1 s.

`PS:PlayerReady(ply)`: `RevalidateOverlay` (8.8) → `ApplyAppearance` (section 9) → for every
equipped item that is not an appearance item, `OnSpawn` (or `OnEquip`) through
`PS:RunItemHook`, with modifiers from `LoadModifiers` (the inventory's, else
`PS_GetCustomization`). Appearance goes first because `SetModel` resets model scale, which a
powerup may have set.

Separately, `PS_LoadoutPromptOnSpawn` asks for a loadout 1 s after spawn if none is on, and
`PS_MovementApply` re-applies jump power and step size on the next tick.

### 8.3 Death

`PlayerDeath` → `Player:PS_PlayerDeath`: `OnHolster` for every equipped item that is not an
appearance item. Appearance items are left alone; the respawn re-applies them.

### 8.4 Team change

- **Without `readySignal`:** `PS_AppearanceTeamChange` runs `PS:PlayerReady` 0.1 s after
  `OnPlayerChangedTeam`, for living players.
- **With `readySignal`:** nothing; the gamemode is responsible (it normally respawns).
- Either way `PS_LoadoutPromptOnTeam` asks for a loadout if none is on.

### 8.5 Buy

`PS_BuyItem` handler → `Player:PS_BuyItem(id, mods)`:

1. Refuse if data not loaded, unknown item, or `_PS_Purchasing` is set; set it.
2. Refuse if already owned; if not affordable at `PS.Config.CalculateBuyPrice`; if
   `PS_CanPerformAction` says no (the `CanAct` seam); if `Hidden`; if `AdminOnly` and not
   admin tab; if `AllowedUserGroups` excludes the player's group (item or category); if
   `CATEGORY:CanPlayerSee` says no; if `CanPlayerBuy` says no.
3. `ITEM:OnBuy` in `pcall`. If it errors: `notify.buy_error`, nothing charged.
4. `PS_TakePoints`, `notify.bought_item`, `PS_ItemPurchased`.
5. `SingleUse`: stop here (`notify.single_use`).
6. In `pcall`: `PS_GiveItem` (with any saved settings, 4.2) → sanitize and save the
   try-before-you-buy `mods` → `PS_EquipItem`. If this fails and the item was not given, give
   it again.
7. Clear the latch.

### 8.6 Equip and holster

`Player:PS_EquipItem(id)`:

1. `PS_CanEquipItem(id, worn, ignoreTeam)`: data loaded, item exists, owned,
   `PS_CanPerformAction` (or, with `worn`, the shop's own rule), `CanPlayerEquip`, team gating
   (skipped with `ignoreTeam`, which only loadouts pass). A refusal with a reason is shown as
   raw text.
2. Already equipped: stop.
3. Category `AllowedEquipped` reached: `notify.equip_limit`.
4. Holster other equipped items with the same `Slot`; other trails; other playermodels (with
   gating: those whose category's `AllowedTeams` overlap or same category; without gating: all).
5. Shared category limits (`SharedCategories`).
6. `Equipped = true`; `OnEquip` through `RunItemHook`. If it errors: undo, tell the player.
7. Appearance items: `PS:ApplyAppearance`.
8. `notify.equipped_item`; for an appearance item while a loadout overlay is on, also
   `notify.loadout_worn` (the overlay stays on top, so nothing visible changes).
   `PS_ItemUpdated (EQUIP)`, save the entry, send the delta.

`Player:PS_HolsterItem(id)`: data loaded, exists, owned, `PS_CanPerformAction`,
`CanPlayerHolster` → `Equipped = false` → `OnHolster` (errors logged, holster stands) →
appearance items: `ApplyAppearance` → `notify.holstered_item` (and `notify.loadout_worn`, as for
equip) → `PS_ItemUpdated (HOLSTER)`, save,
delta.

Equipping saves no settings. A player's row in `ps_customization` only ever holds settings they
chose: Apply in the customization panel (8.8), or settings staged before buying (8.5). An item
they never customized has no row and is drawn with the current defaults (owner override, else the
item file), so an owner's later tuning reaches everyone who has not customized it. A loadout
saved by the client likewise records only the player's own settings for each accessory (8.9).

### 8.7 Sell

`Player:PS_SellItem(id)`: data loaded, exists, owned, `CanPlayerSell` → price
`CalculateSellPrice` (default 75 %, rounded) → in `pcall`: if equipped, `OnHolster` and unequip;
`OnSell` → on error stop with `notify.sell_error` → `PS_TakeItem` (removing before paying) →
`PS_GivePoints` → `RevalidateOverlay`, `ApplyAppearance` → `PS_ItemSold` → `notify.sold_item`.

### 8.8 Customize

1. The panel sends `PS_ItemCustomization_Request` and loads the reply into its controls.
2. While the player adjusts, previews are applied to the local player only. Nothing is sent.
   Skin and bodygroups are networked entity state, so the server's values would overwrite a
   client-side change on the next update. The skin and bodygroups the player has changed are
   therefore set again in a `PrePlayerDraw` hook each frame while previewing
   (`DPointShopItemCustomization.lua`, "preview override"). The hook exists only while there
   are changes, and is held 2 s after Apply so the old look does not flash back before the
   server's values arrive.
3. Apply sends `PS_ItemCustomization_Update` (C→S). The server checks size, rate and ownership
   (`PlayerOwnsItem`: owned, or free, or admin-only for an admin-tab player), sanitizes (13.2),
   and refuses if the client sent data and none survived. Then:
   - accessory or playermodel: `PS_SetCustomization` → `PS:ApplyAppearance`;
   - trail: `Player:PS_ModifyItem` → sanitized by `ITEM:SanitizeTable` or the default (color,
     text) → merged onto the saved settings → `PS_SetCustomization` → `ITEM:OnModify` →
     `PS_ItemUpdated (MODIFY)` → delta.
4. Closing without applying restores the player's look locally.

### 8.9 Loadouts

Loadouts are saved only on the client (4.4), as `{ name, items = { { id, mods } } }`, up to 8
per server. Names are trimmed to 32 characters. The client (`cl_loadout.lua`, `PS.Loadouts`)
reads the folder again every time the shop panel opens, so a file dropped in is picked up
without reconnecting.

Loadouts saved before they were kept per server sit directly in `pointshop/loadouts/`, with
`{ active = n }` in `loadouts.json`. The first time the client loads on a server that has no
folder yet, those files are moved into that server's folder and the active slot carried over.

**Client state.** `L.Active` is the slot the server has confirmed is worn. `L.Pending` is a slot
sent and not yet answered; the panel shows it as "putting on...". The client sends at most one
apply or clear per 1.05 s, because the server silently drops a second one within 1 s, and gives
up waiting for an answer after 5 s.

- **Apply:** the client sends the active slot's `items`. The server filters each entry
  (`PS_CanEquipItem` with `ignoreTeam`, appearance items only, category and slot limits counted
  within the loadout, settings sanitized). **The team is not checked here:** a loadout keeps
  both teams' playermodels, and which one is worn is picked at show time (`PickModel`, then the
  `Wear` seam), the same as for owned items. Checking the team here once dropped the other
  side's model for good, so a bear who became a victim got the default model. If nothing survives, it does not apply and answers
  `blocked = true`. Otherwise `PS:SetAppearanceOverlay(ply, accepted)` → `ApplyAppearance`.
  The answer lists refused items. On the client, the answer moves `L.Pending` to `L.Active`; a
  blocked answer leaves whatever was worn before.
- **Clear:** `PS:ClearAppearanceOverlay` → `ApplyAppearance`. No answer is sent; the client
  clears `L.Active` as it sends. Deleting the worn slot sends a clear first, and only deletes if
  the clear was sent.
- **Revalidate** (`PS:RevalidateOverlay`, on sell, admin take, and every `PlayerReady`): for a
  living, non-spectating player, re-filter the overlay with `worn = true` (the shop's own rule,
  not `CanAct`) and, as on apply, without the team rule. If nothing survives, clear it. Sends `PS_Loadout_Result` when anything changed.
- **Prompt:** after spawn (1 s) and after a team change, when no overlay is on, and only once
  the player has a playing team, is alive and has loaded (retried each second up to 10 times),
  the server sends `PS_Loadout_Prompt`. The client answers with its active loadout.

An overlay is never saved by the server and is forgotten on disconnect.

### 8.10 Admin

Give item: admin tab, item exists, not owned → `PS_GiveItem`. Take item: admin tab, owned (the
item file need not exist) → unequip, `OnHolster` if the item exists, `PS_TakeItem`,
`RevalidateOverlay`, `ApplyAppearance`. Points: admin tab → give, take or set, with a
notification to the target.

### 8.11 Disconnect

Server: `PS.ClientsideModels[ply]` cleared, points timer destroyed, customization cache and
overlay dropped, rate-limit entries removed. Clients: `EntityRemoved` removes the player's
clientside models, their accessory settings, their bone lookup cache and any pending queue.

## 9. Appearance

`sv_appearance.lua`. One function decides what a player should look like; one makes it so.
Everything that changes a look calls the second and does nothing else.

### 9.1 `PS:AppearanceSet(ply)` → `accessories, model`

- If an overlay is set: its entries, split into accessories and playermodel candidates.
- Otherwise: every equipped item that `PS.IsLoadoutItem` (has `ApplyModelSettings` or
  `ApplyAccessorySettings`), sorted by ID, each as `{ id, mods = PS:GetItemModifiers(ply, id) }`
  (the customization store, else the inventory copy).
- The model is chosen by `PickModel`: the first candidate `PS:CanEquipForTeam` allows, offered
  to the `Wear` seam (section 10). `false` means none; another candidate's ID means that one;
  an ID that is not a candidate is logged and ignored.

### 9.2 `PS:ApplyAppearance(ply)`

1. Remember the current model.
2. Remove clientside models for accessories no longer wanted (`PS_RemoveClientsideModel`).
3. If there is a model with `ApplyModelSettings`: set `_PS_ShownModel` and call
   `ITEM:ApplyModelSettings(ply, mods)`, which `SetModel`s only if the model differs, sets
   skin and bodygroups, and applies colour (9.4).
4. Else, if a shop model was shown, `ClearModel`: `hook.Run("PlayerSetModel", ply)`; if nothing
   changed the model, restore `_OldModel` (then clear it); reset colour to neutral, every bodygroup to 0
   and the skin to 0.
5. `PS_AddClientsideModel` for every wanted accessory.
6. `_PS_Shown` = the wanted set.
7. `PS_Appearance_Sync` to everyone: up to 255 accessories with their settings.
8. `PS_AppearanceApplied(ply, modelChanged)`.

Idempotent: it is safe to call any number of times, because it always re-applies everything
wanted and only uses its memory to decide what to remove.

### 9.3 Client drawing

`PS.ClientsideModels[ply][item_id]` holds a `ClientsideModel` with `SetNoDraw(true)`, created
by `Player:PS_AddClientsideModel` (which first removes any existing model for that item or that
model path). Settings come from `PS_AccessoryCustomizations[ply][item_id]`, filled by
`PS_Appearance_Sync` (on every appearance change, and to a joiner for each other player).

Each `PostPlayerDraw` (`cl_accessory_draw.lua`) for a living player, for each accessory:

1. Find the attachment (`ITEM.Attachment`) or bone (owner override's `bone`, else
   `ITEM.Bone`). Indices are cached per player and item, and re-resolved when the model or name
   changes. Skip if not found or the bone matrix is not ready.
2. `ITEM:ModifyClientsideModel(ply, model, pos, ang)`: the accessory base reads the player's
   settings, sets the scale, rotates `ang` by pitch about Right, yaw about Up, roll about
   Forward, then moves `pos` by the offset along the rotated Forward, Right and Up, and applies
   the colour. Every number is checked finite first.
3. Set position and angles, `SetupBones`.
4. Set render colour modulation: neutral for `UseColor2Proxy` items, else the model's own
   colour and alpha. Draw. Reset modulation and blend to neutral.

Items without `Attachment` or `Bone` are removed from the table and their model deleted.

### 9.4 Colour

Two channels exist on a model: the PlayerColor proxy (`$color2`, set by `SetPlayerColor` on
players and `SetColor2` on clientside models) and render modulation (`SetColor`).
`ITEM.UseColor2Proxy` picks one. Whichever is used, the other is reset to neutral, so a colour
never bleeds through from a previous model.

- **Players:** `PS:ApplyColorToPlayer(ply, color, useColor2)` (`sh_init.lua`). If the module sets
  `playerColor = "gamemode"`, it fires `PS_GamemodePlayerColor(ply, useColor2)` instead and
  paints nothing.
- **Accessories:** `PS:ApplyColorToModel(model, color, useColor2)` (`cl_player_extension.lua`).
  Alpha below 255 switches to `RENDERMODE_TRANSCOLOR`; alpha 0 is treated as 255.

## 10. Gamemode modules

`sh_gamemodes.lua`. The contract is in API.md; this is how it is implemented.

**Lookup:** `<gamemode>/gamemode/pointshop.lua` (checked under that path and under
`gamemodes/` + that path, because a client cannot always find files in a gamemode folder by one
spelling), then `pointshop/gamemodes/<gamemode>.lua`. The server `AddCSLuaFile`s the standard
module and the chosen file before including them. Each include is protected; a failure is
logged and that module is skipped.

**Merge:** a copy of the standard module, with each top-level field of the gamemode's module
laid over it. A field that is unknown, or of the wrong Lua type, is logged and the standard value
kept. A seam with an unknown name is logged; a seam that is not a function is logged and
dropped. If `_standard.lua` itself fails, a built-in copy is used.

**Messages:** `PS:RegisterModuleMessages` removes the IDs it gave last time (a Lua refresh), then
numbers the module's keys from one above the highest ID in `PS_MSG`, in sorted order. Keys must
be strings, must not start with `notify.`, must not already exist, must list only `u s i f`, and
the ID must be at most 63; anything else is logged and skipped.

**Seams:** `PS:Seam(name, proposed, ...)` calls the module's function with `...` in `pcall`.
Missing function, error, or `nil` answer: `proposed` stands. Errors are logged once per seam
name. With `PS.Config.Debug`, an answer different from `proposed` is printed.

| Seam | Called from | Arguments |
|---|---|---|
| `CanAct` | `Player:PS_CanPerformAction` | `ply, ITEM, proposed` |
| `Wear` | `PickModel` in `sv_appearance.lua` | `ply, proposed, models` |

**Realm check:** `PS_ModuleCheck` on `PlayerInitialSpawn` (not for bots).

## 11. Read API internals

`sh_api.lua`. The per-player index is
`{ equipped = { [id] = true }, byType = { [type] = sorted list }, weapons = { [class] = true } }`,
built from `ply.PS_Items` the first time anything asks, and stored on `ply._PS_APIIndex`.

`PS:InvalidatePlayerIndex(ply)` is called immediately after every line that changes a player's
inventory: give, take, load, reset, sell, equip and its undo, holster, admin take, admin clear.
It is also called at the start of `PS_SendItems` and `PS_SendItemDelta`. It is called before
`PS_ItemUpdated` fires, so listeners see the new state.

`PS:IsShopWeapon` keeps a set of every `ClassName` and `WeaponClass` in `PS.Items`, rebuilt when
`PS.ItemIndex` is a different table (that is, after items reload).

`PS.ItemType(ITEM)`: `ITEM.TYPE` if set, else `"swep"` for `ClassName`/`WeaponClass`, else
`"accessory"` for `ApplyAccessorySettings`, else `"playermodel"` if `PS.IsPlayermodelItem`, else
`"other"`.

## 12. Smaller systems

### 12.1 Theme sync

The server's published palette and sizes (`theme_default.json`) are canonicalised by
`PS.ThemeSync.Canonical`. For each section in `{ "colours", "metrics" }`, it writes
`section:` followed by the section's table and a newline. A table is written as
`{key=value;...}` with keys sorted as strings. Integers are written as `%d` and other numbers
as `%.14g`. The result is hashed with `util.SHA256`.

1 s after join the server sends `PS_Theme_Hash`. The client hashes its cache
(`theme_server.json`): if it matches, it uses the cache. If not, it sends `PS_Theme_Request`
and caches the `PS_Theme_Default` answer. An empty hash means nothing is published and deletes
the cache.

An owner's `PS_Theme_SetDefault` replaces only the sections present in the message, writes the
file, re-hashes and pushes `PS_Theme_Default` to everyone.

### 12.2 Movement

`PS.Movement` (`sv_movement.lua`). Four values with fixed bounds and defaults:

| Key | Min | Max | Default |
|---|---|---|---|
| `JumpPower` | 100 | 400 | 250 |
| `StepSize` | 18 | 64 | 48 |
| `AirAccelerate` | 10 | 1000 | 500 |
| `Gravity` | 200 | 800 | 600 |

Loaded from `movement.json` (re-clamped) on `InitPostEntity`. `Apply` sets `sv_airaccelerate`
and `sv_gravity` and each living player's step size and jump power; each spawn re-applies the
per-player values on the next tick, after the player class has set its own. Owner changes are
clamped, saved, applied and sent to every player.

### 12.3 Owner item defaults

`ps_item_defaults.lua`. An owner can set an item's default settings in game. They sit between a
player's own row and the item file's `DefaultModifications` (see `PS_GetCustomization`, 4.2).
Saved to `item_defaults.json`, sent to every client on join and after every change. Owner means
the player's usergroup is in `PS_ItemDefaultGroups` (default `{ owner = true }`); deliberately
not `IsSuperAdmin`, which other ranks often inherit.

### 12.4 Removal queue

`ps_removal_queue.lua`. An owner marks items in the shop. Each entry records the item's ID,
name, model, material, type, Lua file, category, time and the marker's SteamID, and is saved to
`removal_queue.json` for an external tool to delete the files and rows. Sent only to owners,
because it contains file paths and SteamIDs.

### 12.5 Language

Notification wording loads from `pointshop/lang/<code>/cl_*.lua`, with `<code>` from the
`gmod_language` convar, falling back to `en`, and reloads when the convar changes. The server
`AddCSLuaFile`s every language folder and loads English. Gamemodes add their own templates to the
same `PS_NOTIFY_TEMPLATES` table from their own language files.

## 13. Security model

Every client message is treated as hostile.

### 13.1 Gates

| Gate | Rule | Used for |
|---|---|---|
| Ownership | `ply.PS_Items[id]` on the server | sell, equip, holster, customize, loadouts |
| Data loaded | `ply.PS_DataLoaded` | every inventory action |
| `CanAct` | shop rule + gamemode seam | buy, sell, equip, holster, modify, loadout apply |
| Admin tab | usergroup `owner` or `admin`; or `IsAdmin` / `IsSuperAdmin` when the matching config flag is on | admin points/items, admin-only items |
| Owner | usergroup in `PS_ItemDefaultGroups` / `PS_RemovalQueueGroups` | defaults, removal queue, theme publish, movement |

The client hides controls it cannot use, but the server checks again every time.

### 13.2 Sanitizer

`PS_SanitizeCustomizationData(mods, type, ITEM)` (`sv_customization.lua`) normalises legacy
shapes, then copies only known fields. Every number must be finite (not NaN or infinity), or the
default is used.

| Type | Field | Accepted |
|---|---|---|
| accessory | `scale` | 0.1 to 2 (default 1) |
| | `offset` | each −30 to 30 |
| | `ang` | each −180 to 180 |
| | `color` | each channel 0 to 255 |
| | `bone` | owner defaults only (`allowBone`); one of 13 ValveBiped bones (head, spine ×3, pelvis, hands, forearms, upper arms, feet). Dropped on every player path. |
| playermodel | `skin` | rounded, 0 to 255, then 0 to `SkinCount − 1` if the item declares it |
| | `bodygroups` | id 0 to 31, value 0 to 15, and allowed by the item's `Bodygroups` if declared; at most 32 accepted and 128 looked at |
| | `playercolor` | each 0 to 255 |
| trail | `color` | each channel 0 to 255 |

A second layer of finite checks sits where values reach the engine on clients: accessory scale,
offset, angle and colour in the accessory base and `cl_accessory_sync.lua`, player colour in
`ReadRGB`, accessory colour in `CopyColor`.

### 13.3 Limits

| What | Limit |
|---|---|
| Buy | 0.5 s; 16384 bits |
| Sell | 0.5 s; 2048 bits |
| Equip, holster | 0.3 s; 2048 bits |
| Loadout apply, clear | 1 s; 32768 bits; 24 entries |
| Customization update | 0.5 s, kick after 10 violations; 65536 bits |
| Customization request | 0.1 s |
| Data request | 10 s, and only after load |
| Theme request | 5 s |
| Give points to a player | 5 s; 0 to 1,000,000 |
| Admin item list, admin summary | 0.5 s |
| Owner default set | 0.25 s; 16384 bits |
| Theme publish | 8192 bytes |
| Customization ping | 2 s |

Size limits are checked from the message length before anything is read, because
`net.ReadTable` allocates as it reads.

### 13.4 Ordering guarantees

- Buy: `OnBuy` runs before payment; a failed give after payment is retried.
- Sell: the item is removed before points are paid.
- Equip: a failed `OnEquip` undoes the equip.
- A failing item callback is logged with the item and the callback, and never stops other items
  (`PS:RunItemHook`).

## 14. Diagnostics

| Command | Realm | Does |
|---|---|---|
| `ps_delta_selftest [name]` | server, superadmin | Round-trips every modifier test vector to a client; results in their console. |
| `ps_loadout_selftest [name]` | server, superadmin | Same, for the loadout framing. |
| `ps_appearance_dump [name]` | server, superadmin | What the server thinks a player owns, would wear, and has applied. |
| `ps_loadout_dump [name]` | server, superadmin | The overlay on each player. |
| `ps_dump_customization [steamid\|all]` | server console | `ps_customization` rows. |
| `ps_check_customization` | server console | Row count. |
| `ps_purge_orphans` | server console | Section 4.2. |
| `ps_default_get / ps_default_dump / ps_default_save` | server console | Owner defaults. |
| `ps_clear_points` / `ps_clear_items` | server console | Wipe online players and storage. |
| `has_movement_print` | either | Current movement values. |
| `ps_customization_ping` | client | Asks the server how many rows you have. |
| `ps_dump_local_accessories` | client | `PS_AccessoryCustomizations`. |
| `ps_leakcheck` | client | Counts clientside models, flags any kept for players who left. |

`PS.Config.Debug = true` turns on detailed logging, including the size of every delta and full
sync and every seam override.

## 15. Known issues

- **Item IDs before the index.** A message carrying an item ID that arrives before
  `PS_ItemIndex` decodes with the client's own index. That is the same as the server's unless
  the client is missing an item file.
- **Only the `pdata` provider is supported.** `mysql.lua`, `tmysql.lua`, `json.lua` and
  `flatfile.lua` are PointShop 1 leftovers, untested here and unsafe: they key players by
  `UniqueID()` (a 32-bit hash; players can collide and share data), `tmysql.lua` puts unescaped
  values into queries, nothing is prepared, and the MySQL table is MyISAM with whole-inventory
  JSON rewrites and no transactions. They are blocked: each file errors on its first line, and
  `PS:LoadDataProvider` refuses any provider but `pdata` with a console banner and an error, so
  the shop does not start. Database support is to be written
  fresh, with a full security review.
- **Duplicate item IDs.** An ID is the file name, so two item files with the same name in
  different folders or addons share one ID: the one loaded later replaces the other, and both
  share saved data. Nothing logs this; item file names must be kept unique by hand.
