# Playtest checklist

Checks that need other players on the server. Run them in a session with testers; tick them off
or note what went wrong. New checks are added as changes land.

Before starting: full server restart, and open the server console to watch for Lua errors.

## Shop: joining and other players' looks

Needs: 2+ players, at least one wearing hats or accessories.

- [ ] A player with hats is already on the server; another player joins. The joiner sees the
  hats in the right place, size and colour straight away.
- [ ] A player is wearing a loadout; another player joins. The joiner sees the loadout, not the
  wearer's own hats.
- [ ] A player changes a hat's position or colour (Modify, Apply). Everyone else sees the change.
- [ ] A player gives another player points (Give Points). Both see the right totals and
  notifications.

## Shop: saving

Needs: 1 player, but quickest with testers doing it at once.

- [ ] Buy, equip, holster and sell some items, earn points, rejoin: everything is as left.
- [ ] Equip a playermodel while another is equipped, rejoin: only the new one is equipped.
- [ ] Equip something and disconnect straight away, rejoin: the change was saved.

## Bear Hunt

Needs: enough players for a round with bears.

- [ ] A player wearing a victim shop model is chosen as bear. As bear they wear the bear model,
  not the victim model.
- [ ] A bear with a bear-category shop model equipped wears it as bear.
- [ ] Infection round: the alpha bear is bigger than the others, including when wearing a bear
  shop model, and shrinks after its first kill.
- [ ] An admin force-swaps a player between teams mid-round: the right model each way.
- [ ] Round announcements appear in chat: Normal Round, infection, last man standing, second
  wind, new bear when a bear leaves, and the AFK bear message.
- [ ] Round rewards show as notifications: survived, victims win, bear wins, death payout (the
  death payout shows time points and kill points, not the trail text).
- [ ] Trail bonus: wear a trail from round start through to the end and get the full-round
  bonus; swap to a different trail mid-round and keep it; take it off for a while and lose it.

## Hide and Seek

Needs: enough players for a round.

- [ ] As the blind seeker, hold Tab: the scoreboard shows over black, never the map. When the
  blind ends, the normal scoreboard look comes back.
- [ ] Seeker announcements appear in chat: seeker chosen (with seconds), seeker can see, seeker
  AFK, player left.
- [ ] Rewards show: stayed hidden, everyone found, caught payout.
- [ ] A hider who is caught keeps their shop model and hats as a seeker.

## Murder

Needs: enough players for a round.

- [ ] Players keep their own shop models and hats; their colour is the gamemode's (their
  bystander colour), not one picked in the shop.
- [ ] Shop weapons can be picked up and do no damage to other players.
