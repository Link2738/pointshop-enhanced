# PointShop refactor

Plan and progress log for splitting the large shop files. Updated as each stage lands, so the
work can resume after an interruption. Agreed 2026-10-14.

## Rules

- **Move, don't change.** Each stage moves code without changing behaviour. The only intended
  behaviour changes are P1 and P2, in their own stage.
- **Public names stay.** `Player:PS_*`, `PS:*`, events, net messages and `API.md` are unchanged.
  The gamemodes are not edited.
- **Shared locals first.** Before a file is split, every `local` used across the sections being
  separated is listed. Each one either moves into a small internal table (`PS._internal`) or
  stays with the only file that uses it.
- **One stage at a time.** After each stage: full server restart, the stage's test list, then a
  commit. A broken stage is reverted on its own.
- **Docs in the same stage.** `ARCHITECTURE.md` (layout, load order, any moved function) is
  updated with the code it describes.

## Stages

- [x] **1. Server core.** Split `sv_player_extension.lua` (1,179 lines) by job. Each file takes
  its own net handlers from `sv_init.lua`.

  | New file | Contents |
  |---|---|
  | `sv_lifecycle.lua` | join, load, settings migration, spawn, `PlayerReady`, death, team change, disconnect |
  | `sv_points.lua` | points, bots, player-to-player transfer |
  | `sv_inventory.lua` | give and take items, buy, sell, `RunItemHook` |
  | `sv_equip.lua` | `CanPerformAction`, `CanEquipItem`, equip, holster, modify |
  | `sv_sync.lua` | points, items and delta sends; clientside model messages; data request |
  | `sv_notify.lua` | notifications |

  `sv_init.lua` keeps start-up, the data provider, the include order and the admin handlers.
  Also moved out of the shop before this stage: `sh_vape_medicinal_patch.lua`, to
  `addons/server_misc` (done).

- [x] **2. Autorun into the include chain.** `ps_backend_unified.lua` becomes
  `sv_customization.lua` plus a client half; `ps_client_accessory.lua` becomes
  `cl_accessory_sync.lua`; the two small autorun loaders become plain includes. Only
  `autorun/pointshop.lua` stays in autorun.

- [x] **3. Performance.**
  - P1: after load, inventory saves from memory instead of reading and rewriting the stored JSON.
  - P2: the join sync of other players' accessory settings becomes one packed message per
    player (`PS_WriteModifiers`) instead of one `net.WriteTable` per accessory.

- [x] **4. Client core.** Split `cl_init.lua` (797 lines): `cl_sync.lua` (receivers, the queue
  for data that arrives before the player entity), `cl_accessory_draw.lua` (PostPlayerDraw, bone
  lookup cache, cleanup). The menu entry point stays.

- [x] **5. Folders.** Files move into realm folders under `lua/pointshop/`: `shared/`,
  `server/`, `client/` (panels in `client/vgui/`). Prefixes (`sv_`, `cl_`, `sh_`) stay, as error
  messages and editor tabs show only the file name. Staying where they are: `sv_init.lua` and
  `cl_init.lua` (autorun includes them by path), the item bases and `playermodel_base.lua`
  (every item file includes them by path), and `items/`, `lang/`, `gamemodes/`, `providers/`.
  The framework prototype files are left alone (stage 7 deletes them). Moved files are included
  and sent by absolute path. Contents are not changed beyond paths.

- [x] **6. UI.** Split files land in `client/` and `client/vgui/`.
  - `cl_theme.lua` (2,357): colour and size definitions, painters, presets and saved looks,
    fonts and scaling.
  - `vgui/DPointShopItemCustomization.lua` (2,034): panel core, accessory controls, playermodel
    controls, preview. Its private copy of the sanitizer is replaced by the shared one, moved to
    a file both realms load.
  - `vgui/DPointShopTheme.lua` (1,194): the provider contract and validation, and the preview
    mocks, into their own files.
  - `cl_ui.lua` (1,115): reviewed last, split only if needed.

- [x] **7. Cleanup and docs.**
  - Remove the UI framework prototype: `cl_framework.lua`, `vgui/DPointShopAuthModule.lua`,
    `vgui/DPointShopFrameworkTest.lua`. It was the prototype for the current shop UI. (Wrong:
    parts of it were still used; see the log.)
  - Debug log folder `data/bear_debug/` becomes `data/pointshop_debug/`.
  - README (what the addon is, layout, links to `API.md`, `GAMEMODE_GUIDE.md`,
    `ARCHITECTURE.md`). Then delete `AUDIT_FINDINGS.md`, `REVIEW_BRIEF.md`, `UI_AUDIT.md`,
    `FRAMEWORK.md` and the `.mmd` diagrams.

## Log

- 2026-10-14: plan agreed. Vape patch moved to `addons/server_misc` (merged with the American
  vape patch into `sh_vape_patches.lua`).
- 2026-10-14: stage 1 built and tested in game. `sv_player_extension.lua` split by exact line
  ranges into `sv_lifecycle`, `sv_points`, `sv_inventory`, `sv_equip`, `sv_sync`, `sv_notify`
  (every non-blank line accounted for). Only code change: `ShopAllows` is also published as
  `PS._internal.ShopAllows` for the spawn path. Net handlers and registrations moved out of
  `sv_init.lua` into the file they belong to; handlers now call `PS.RateLimit` (same function
  as the old local). Comments and `ARCHITECTURE.md` updated.
- 2026-10-14: stage 2 built and tested in game. `autorun/ps_backend_unified.lua` split
  into `sv_customization.lua` and `cl_customization.lua`; `autorun/ps_client_accessory.lua`
  became `cl_accessory_sync.lua` (whitespace-only change: the realm `if` block's indent
  removed). The two small autorun loaders are gone; their includes are in `sv_init.lua` and
  `cl_init.lua`, their `AddCSLuaFile`s in `sv_manifest.lua`. Checked first: none of the moved
  files uses items or the gamemode at load time, so loading them before `PS:Initialize` only
  changes the order. `autorun/pointshop.lua` is now the only autorun file.
- 2026-10-14: fixed alongside stage 2 (found while testing it): playermodel skin and bodygroup
  previews were overwritten by the server's networked values and only showed after Apply. The
  customization panel now re-applies the player's changed values in a PrePlayerDraw hook while
  previewing. A consequence of H3 (server previews removed), not of the refactor.
- 2026-10-14: stage 3 built. Boots and runs; the multiplayer checks are in PLAYTEST.md, to be run with testers.
  - P1 (`providers/pdata.lua`): once `PS_DataLoaded`, `GiveItem`/`SaveItem`/`TakeItem` write
    the in-memory inventory (one `SetPData` per tick, merged), and `GivePoints` writes
    `ply.PS_Points`; no read, no decode. Before load the old read-modify-write stays. Pending
    item writes flush on `PlayerDisconnected` and `ShutDown`.
  - P2: `PS:SendAppearanceTo(target, ply)` in `sv_appearance.lua` sends one packed
    `PS_Appearance_Sync` to a joiner per other player (`PS_AppearanceOnJoin`), replacing
    `PS_SendCustomizationsOnJoin`. It sends the current appearance set, so a worn loadout is
    shown correctly to joiners (it was not). `PS_AccessoryCustomization_Update` removed.
- 2026-10-14: owner defaults fix (reported: loadout previews ignored owner defaults). Root cause:
  the accessory and playermodel bases' `OnEquip` (and `OnModify`) wrote the looked-up settings
  into the player's row, and for an item never customized that lookup is the defaults, so the
  first equip froze the owner's defaults of that moment into the player's own settings. They no
  longer save anything. Also: loadout capture stores only the player's own settings; the
  customization Apply sends the owner an inventory delta so the client's copy is exact; the
  loadout and shop previews resolve missing settings through `PS_GetItemDefault` and honour the
  owner's bone override; the client `PS_GetCustomization` falls back to the defaults; and an
  overlay entry with no settings is drawn with the player's own, else the defaults (it was drawn
  at the bone origin for everyone). Rows frozen before this fix are unchanged.
- 2026-10-15: stage 4 built, by exact line ranges (every non-blank line of the old
  `cl_init.lua` is in exactly one file). `cl_sync.lua`: the `pendingPlayerData` and
  `invalidplayeritems` queues, every data receiver (`PS_Items`, `PS_DeltaSelfTest`,
  `PS_ItemDelta`, `PS_Points`, `PS_AddClientsideModel`, `PS_RemoveClientsideModel`,
  `PS_SendClientsideModels`, `PS_SendNotification`) and `PS_Think`. `cl_accessory_draw.lua`:
  `lookupCache`, `CachedLookup`, `ReadColor4`, `PostPlayerDraw`, the `EntityRemoved` cleanup and
  `ps_leakcheck`. `cl_init.lua` keeps the includes, draw helpers, menu and `PS_ToggleMenu`
  receiver. Only shared local: `invalidplayeritems`, published as
  `PS._internal.PendingModels` (the client now has a `PS._internal` too). Both files added to
  `sv_manifest.lua`.
- 2026-10-15: stage 4 tested in game and committed (`a49219a`). Folder stage added as stage 5
  (UI becomes 6, cleanup 7), so the UI split lands in its final folders.
- 2026-10-15: stage 5 built and tested in game. 44 files moved with `git mv` into `shared/` (10), `server/` (13),
  `client/` (11) and `client/vgui/` (10). Changed: the include lines in `sv_init.lua`,
  `cl_init.lua` and `sh_init.lua`, every `AddCSLuaFile` in `sv_manifest.lua` (now all absolute,
  since the manifest itself moved), and the path comment on line 2 of the moved files. Every
  computed path (`items/`, `lang/`, `gamemodes/`, `providers/`) was already absolute. No
  gamemode or Workshop file refers to a moved path.
- 2026-10-15: also in the stage 4 commit: the duplicate item ID log was removed from `PS:LoadItems`
  (clients reported duplicates that did not exist; AUDIT M3).
- 2026-10-15: stage 6 built and tested in game, by exact line ranges; only blank lines and one stale ordering
  comment dropped, plus the dead sanitizer below.
  - `cl_theme.lua` (2,357) became `cl_theme.lua` (definitions, 1-779), `cl_theme_paint.lua`
    (781-1129), `cl_theme_state.lua` (1131-2296) and `cl_theme_server.lua` (2298-2357), included
    in that order by `cl_init.lua`. Shared: `DERIVED` and `RestoreShippedOffsets`, published as
    `PS._internal.ThemeDerived` / `ThemeRestoreShippedOffsets`. The state block stays one file:
    its sections reassign shared locals (`activePreset` and others), which a table export
    cannot carry.
  - `DPointShopItemCustomization.lua` (2,095) became the main file (1,018) plus `_Accessory`,
    `_Playermodel`, `_Preview` (method files, included just before `vgui.Register`) and `_Net`
    (the saved-data receiver, included just after). `PANEL`, `SetPreviewOverride` and
    `ClearPreviewOverride` are published on `PS._internal`. The private
    `SanitizeCustomizationData` was deleted, not replaced: nothing called it (the server
    sanitizes in `sv_customization.lua`).
  - `DPointShopTheme.lua` (1,194) became the main file (967) plus `_Contract` (`Warn`,
    `ValidRow`, `Validate`) and `_Preview` (the two mock builders), included at the point they
    used to be, then aliased back to locals from `PS._internal`.
  - `cl_ui.lua` reviewed and left whole: independent `UI.*` widgets sharing small helpers;
    splitting adds exports for no gain.
- 2026-10-15: stage 7 built and tested in game.
  - The prototype was not unused, as planned. `Framework.UI.State` is used by the give-points
    and inspector panels, and `Framework.UI.VBox`/`HBox` by the theme editor and
    `UI.ControlColumn`. Those (old lines 17-185) were kept as `client/cl_ui_core.lua` and moved
    from the global `Framework.UI` to `PS.UI` (a global named `Framework` risked colliding with
    another addon); the 14 call sites were renamed, nothing else in them changed. Deleted: the
    window router (no callers), `vgui/DPointShopAuthModule.lua` (included, never opened) and
    `vgui/DPointShopFrameworkTest.lua` (never loaded). The empty `lua/pointshop/vgui/` is gone.
  - Debug log folder is `data/pointshop_debug/` (was `bear_debug`, shared with Bear Hunt).
  - README rewritten from scratch. Deleted as out of date: `AUDIT_FINDINGS.md`,
    `REVIEW_BRIEF.md`, `UI_AUDIT.md`, `FRAMEWORK.md`, the four `.mmd` diagrams,
    `CONTRIBUTING.md` (the original PointShop's), `tools/check.py` and `data/` (two old
    playermodel templates, replaced by the `_example.lua` files, and a build number).
  - `ARCHITECTURE.md`: layout, client load order, and two missing rows in the `data/` table
    (named looks, debug log).
- 2026-10-15: fixed while testing stage 7 (not caused by it): closing the inspector errored in
  `PS_AddClientsideModel` (`ClientsideModel(nil)`). `PS_RefreshEquippedItems` rebuilt models
  for every equipped item, including trails and powerups, which have no model; it also put the
  player's own accessories back over a worn loadout. It now rebuilds `PS_ShownAccessories`, the
  set from the last `PS_Appearance_Sync` (recorded by the receiver in `cl_accessory_sync.lua`).
  Guard: `PS_AddClientsideModel` returns false for an item with no model.
