# PointShop Audit

Date: 2026-10-14. Scope: `lua/` of this addon as it stands on the server today.

Replaces `AUDIT_FINDINGS.md`, `REVIEW_BRIEF.md` and `UI_AUDIT.md`, which were out of date and
were deleted in refactor stage 7 (they remain in git history).

## Coverage

| Area | Depth |
|---|---|
| Every server-side net handler (25) | Read in full |
| Purchase, sell, equip, holster, points | Read in full |
| Storage: pdata provider, `ps_customization` SQLite table | Read in full |
| Customization sanitizer, item loading, ID encoding | Read in full |
| Client sync handlers (`cl_init.lua`) | Read in full |
| UI: `cl_theme.lua`, `cl_ui.lua`, `vgui/*` | Network use only, not line by line |
| MySQL, tmysql, flatfile, json providers | Out of scope (unused) |

## Summary

The core is in good shape: purchase and sell are ordered so a failure never costs a player
points or items, every client-sent table goes through a sanitizer, every SQL value is escaped,
and admin and owner checks happen before any data is read. The real problems are a
performance trap in how item functions become hooks, a gap in the sanitizer, a few handlers
with no server-side throttle, and item hooks that run without error protection.

| Severity | Count |
|---|---|
| High | 4 |
| Medium | 9 |
| Low | 11 |

## High

### H1. Every accessory adds a `Move` hook that loops over all players (FIXED)

Fixed 2026-10-14: the per-item hook registration is removed from `PS:LoadItems` and
`BASE:Move` is deleted. Items are data and their behaviour lives once in the bases, so no item
on the server used the feature; a base that needs an engine hook registers it once.

`sh_init.lua`, `PS:LoadItems`, and `sh_accessory_base.lua:186`.

Item loading turns every function on an item into a global hook of the same name, except for a
hard-coded exclusion list. The accessory base defines an empty `BASE:Move`, which is not on
that list, so every accessory item registers its own `Move` hook. `Move` runs for every player
every tick, and each of these hooks loops over every player to check who has the item
equipped.

Cost is accessory items × players² per tick, all to call an empty function. Around 18,000
checks per tick at 20 accessories and 30 players.

Fix: remove `BASE:Move`, and invert the rule: an item opts in to hooks with an explicit
`ITEM.Hooks = { ... }` table instead of every function being a hook unless excluded.

### H2. NaN gets through the customization sanitizer (FIXED)

Fixed 2026-10-14, in two layers. The sanitizer runs every numeric field through a finite check
(`Num`). Where the values reach the engine on clients, they are checked again: accessory scale,
offset and angle in `BASE:ModifyClientsideModel`, the direct scale in `ps_client_accessory.lua`,
player colours in `ReadRGB` and accessory colours in `CopyColor`. That also covers any NaN rows
saved before the fix.

`autorun/ps_backend_unified.lua`, `PS_SanitizeCustomizationData`.

Playermodel skin and bodygroups go through a `Finite` check that rejects NaN and infinity.
Accessory `scale`, `offset`, `ang` and `color`, trail `color` and playermodel `playercolor` only
get `tonumber` and `math.Clamp`, and `math.Clamp(NaN, a, b)` returns NaN. A modified client
can save NaN positions and colours, which are stored and broadcast to every player's accessory
rendering.

Fix: run every numeric field through `Finite`.

### H3. Customization previews are unthrottled and apply any owned item's look (FIXED)

Fixed 2026-10-14 by removing server previews altogether. Customizing is meant to be private:
the player previews on their own character on their own client, and the server only hears
about it on Apply. The panel already applied every preview locally before sending it, and
already restores the original look when closed without applying, so the server handler, the
client send function, its 11 call sites and the `PS_UPDATETYPE` table were all removed.

`autorun/ps_backend_unified.lua`, `PS_ItemCustomization_PreviewUpdate`.

The 100 ms throttle on previews exists only on the client. The server handler has none, and
each message really changes the player's skin, bodygroups or colour for everyone to see. It
checks that the player owns the item named in the message, not that the item is the model
they are wearing, so any owned item's bodygroups can be put on the current model until the
next appearance refresh.

Fix: a server-side rate limit, and only accept previews for the currently shown playermodel.

### H4. `PS_RequestData` resends the whole inventory with no limit (FIXED)

Fixed 2026-10-14: ignored until the player's data has loaded, then limited to one every 10
seconds. The real client sends it once per session, so nothing legitimate notices.

`sv_player_extension.lua:984`.

No rate limit and no check that data has loaded. Each request makes the server serialise and
send the full inventory with `net.WriteTable`. Every other handler is throttled.

Fix: rate limit it like the others, and ignore it until `PS_DataLoaded`.

## Medium

### M1. Item `OnEquip` / `OnHolster` run without error protection (FIXED)

Fixed 2026-10-14: every item hook call (equip, holster, spawn, death, team change, admin
take-item) goes through `PS:RunItemHook`, which catches the error and logs the item and hook. A
failed `OnEquip` undoes the equip; a failed `OnHolster` still holsters.

`sv_player_extension.lua`, `PS_EquipItem`, `PS_HolsterItem`, `PS_PlayerSpawn`, `PS_PlayerDeath`.

`OnBuy` and `OnSell` are wrapped in `pcall`; equip and holster are not. If an item's hook
throws, the item is marked equipped in memory but never saved or synced, and on spawn or death
one broken item stops every item after it in the loop.

### M2. Re-equipping an equipped item is not refused (FIXED)

Fixed 2026-10-14: `PS_EquipItem` returns early when the item is already equipped.

`PS_EquipItem` does not check whether the item is already equipped. It counts it again against
the category limit and runs `OnEquip` again, so a weapon item hands out a second copy.

### M3. Duplicate item IDs replace each other silently (WON'T FIX, log removed)

2026-10-14: duplicates were logged at load with both file paths. 2026-10-15: the log was
removed. Clients reported duplicates that did not exist (a client's file list can hold stale
Workshop files), and the owner keeps item names unique in the Workshop packs. Behaviour is
unchanged: the later file wins, and both share saved data.

An item's ID is its filename. Two files with the same name in different category folders, or
different addons, get the same ID; the last one loaded wins and both share saved data. Log an
error on a duplicate.

### M4. Item hooks run without error protection (NO LONGER APPLIES)

Item hooks no longer exist (see H1), so there is nothing to wrap.

### M5. The shop carries Bear Hunt and Hide and Seek content (FIXED, untested in game)

2026-10-14: built as designed in `GAMEMODE_MODULES.md` (its build progress section lists every
change). Each gamemode ships `gamemode/pointshop.lua`, laid over the shop's standard module.
Gamemodes reach the shop through settings, seams, a read API and events, and own their
announcements, round result text, reward messages and trail risk. The shop no longer names a
gamemode or reads a gamemode global. Bear Hunt's ModelFix timer is gone. Writing it up turned up two more bugs,
listed in that file: `ann.bear_afk` is never registered, and the Bear Hunt and Hide and Seek
language loaders probably never find their files.

`sh_net_strings.lua` and every file in `lang/`.

Round-result text (`RRTEXT_*`), reward notifications (`notify.victims_win`, `notify.bear_wins`,
`notify.lms_*`, `notify.stayed_hidden` and more) and announcements (`ann.*`) for two specific
gamemodes live in the shop, in its registry and in all 32 language files. A new gamemode has
to edit the shop to add a chat line, and the shop has to know gamemode globals (`BearLang`,
`HASLang`). Move them into the gamemodes, which own their own messages the way Murder does
(`sh_messages.lua`), and keep the shop's registry for shop messages.

### M6. `PS_Theme_Request` is unthrottled (FIXED)

Fixed 2026-10-14: one request per player every 5 seconds.

`sv_theme.lua:93`. Each request sends the server theme (about 3 KB). Rate limit it.

### M7. Two different definitions of "admin" (FIXED)

Fixed 2026-10-14: admin-only items now use `PS.Config.CanAccessAdminTab`, the same ULX-group
check as the admin tab, in both the purchase path and the customization ownership check.

`AdminOnly` items (purchase, and customization ownership in `PlayerOwnsItem`) use the engine's
`IsAdmin`. The admin tab uses `PS.Config.CanAccessAdminTab`, which reads ULX usergroups. A
ULX admin rank that does not set engine admin can open the admin tab but not buy admin items.
Use one check.

### M8. Free items can be customised without owning them (INTENTIONAL)

By design: a player sets up a free item before buying it, so it is ready to use the moment they
buy and equip it. Documented at `PlayerOwnsItem`. Not a bug.

`PlayerOwnsItem` passes any item with `Price == 0`. A client can write `ps_customization` rows
for free items it does not have.

### M9. Modifiers are stored in two places (FIXED)

Fixed 2026-10-14: the `ps_customization` table is the only saved copy. The provider's inventory
now stores `{ Equipped }` per item and nothing else (`PS.InventoryForStorage` in `sv_init.lua`).
`PS_Items[id].Modifiers` is an in-memory mirror, filled from the table on join by one query
(`PS_LoadCustomizations`) and written only by `PS_SetCustomization`. Old inventories are moved
over on the player's next join: settings with no row in the table are written into it, then the
inventory is saved once without them. Trails, which were only ever saved in the inventory, now
go through the table like everything else.

Two bugs found on the way, both fixed:

- The customization cache's "no row" marker still ran the SQL query on every read.
- Items with no saved row and no defaults got `{ skin = 0, bodygroups = {} }` whatever they
  were. That now applies to playermodels only.

An item's modifiers live in the provider's `PS_Items` blob (PData) and in the
`ps_customization` SQLite table. Every write path has to update both; the code comments record
drift between them causing bugs before. Pick one source of truth.

## Low

| | Finding | Where |
|---|---|---|
| L1 | Item IDs travel as 10 bits (max 1,023 items); notification and announcement IDs as 6 bits (max 63, 39 used) | `sh_net_strings.lua` |
| L2 | Points given to a player before their data loads are lost. Only affects the async MySQL providers | `sv_player_extension.lua` |
| L3 | Oversized-packet limit is 65,536 bits (8 KB) but the log message says bytes | `ps_backend_unified.lua:304` |
| L4 | `PS:Notify` is called but does not exist, so the "customization saved" message never shows | `ps_backend_unified.lua:365,376` |
| L5 | Unconditional console print on every skipped accessory model | `cl_init.lua:440` |
| L6 | ~~Dead net strings and a no-op receiver: `PS_PlayerModelColor_Broadcast`, `PS_ItemCustomization_Closed`~~ Fixed 2026-10-14: both removed, with the dead client senders of `PS_AccessoryCustomization_Update`. | `ps_backend_unified.lua` |
| L7 | Non-English language files contain English for the gamemode strings | `lang/*` |
| L8 | Admin give / take / set points are not logged | `sv_init.lua:169-197` |
| L9 | Plumbob still uses the removed `offsetX` / `axis` placement fields, so its default position is ignored | `items/headshatsmasks/plumbob.lua` |
| L10 | The chat command is a prefix match, so `!shopping` also opens the shop | `sv_init.lua:264` |
| L11 | The "item missing price" check can never fire, because price defaults to 0 before the item file runs | `sh_init.lua:567` |

## Fixed during this audit

- **H1: per-item hooks.** Removed; see H1 above.
- **H2: NaN through the sanitizer.** Fixed in the sanitizer and guarded where values are drawn.
- **H3: server-side previews.** Removed; previews are local until Apply.
- **H4: unthrottled inventory requests.** Rate limited, and ignored before data loads.
- **M1: item hooks without error protection.** All guarded by `PS:RunItemHook`.
- **M2: re-equip.** Refused.
- **M3: duplicate IDs.** Not fixed and no longer logged; item names are kept unique by hand.
- **M7: two admin checks.** Unified on the admin tab's check.
- **M8:** closed as intentional.
- **M6: unthrottled theme request.** Rate limited.
- **M9: modifiers stored twice.** The customization table is the only store; old data migrates on join.
- **M5: gamemode content in the shop.** Gamemode modules; see `GAMEMODE_MODULES.md`.
- **Boot crash: `COREFW` is nil** (`sh_net_strings.lua:168`). The shop initialises from autorun
  before the gamemode loads and called the gamemode's logger. Now uses its own `PS.Dbg`.

## Refactor targets

Biggest files, all over 1,000 lines:

| File | Lines |
|---|---|
| `cl_theme.lua` | 2,357 |
| `vgui/DPointShopItemCustomization.lua` | 2,076 |
| `vgui/DPointShopTheme.lua` | 1,233 |
| `cl_ui.lua` | 1,053 |
| `sv_player_extension.lua` | 1,034 |

`autorun/ps_backend_unified.lua` and `autorun/ps_client_accessory.lua` hold core logic but load
from autorun outside the `pointshop/` include chain, which is the same load-order fragility
behind the `COREFW` crash. Move them under `pointshop/` and include them in order.

### Performance, held for the refactor

Found after M9. Neither one is urgent; both are cost that grows with players or items, which
matters for a server meant to run on weak hardware.

Both fixed 2026-10-14 in refactor stage 3 (`REFACTOR.md`). P1: after load the pdata provider
writes the in-memory inventory and points, with item writes in one tick merged into one, flushed
on disconnect and shutdown. P2: the joiner gets one packed `PS_Appearance_Sync` per player;
`PS_AccessoryCustomization_Update` is gone.

**P1. Every equip rewrites the whole inventory.** `providers/pdata.lua:29` (`GiveItem`,
`TakeItem`, and `SaveItem` through it). Each equip, holster, buy or sell decodes the player's
whole inventory from JSON, changes one item and encodes it all back. It reads the stored copy
on purpose, so an equip landing before the player's data has loaded cannot wipe the inventory.
Since M9 the inventory only holds an equipped flag per item, so it is lighter, but the cost
still grows with items owned.

Fix: once `PS_DataLoaded` is true, save from the in-memory inventory instead of the stored
copy (the reason for reading the stored copy no longer applies after load), or debounce saves
so several changes in one moment become one write.

**P2. Joining sends a bulky table per equipped hat.** `ps_backend_storage.lua:268`
(`PS_SendCustomizationsOnJoin`). The joiner gets one `net.WriteTable` message for every hat on
every other player, all in the same tick: 30 players with 8 hats each is 240 messages of a few
hundred bytes.

Fix: one message per player, packed with `PS_WriteModifiers`, the format the item updates
already use (a few bytes per hat).

## Suggested order

1. H1-H4 (each is small).
2. M1, M2, M4: error protection and the re-equip guard.
3. M3, M7, M8: one-line checks.
4. M5 and M9: structural, best done together with the refactor.
5. Low items as files are touched.
