# 🎯 Quest: GUNGAME, First Playable 2v2

**Started:** 2026-12-12 11:47 PST

*A gritty, slow, scarce-ammo 2v2 third-person team shooter, built from scratch in Godot 4.7. It's inspired by the survival-shooter genre but has its own name, maps, characters and look. Me and my friend play on the same home network: me on a Windows PC, her on a Mac with a PS5 controller. Bots fill the empty slots.*

## Main Quest (Definition of Done)
Me (Windows, keyboard/mouse) and my friend (Mac, PS5 controller) download the game from GitHub, find each other on our home Wi‑Fi, and play a full 2v2 elimination match with bots filling the other slots. The gunplay feels heavy, scarce and tense.

## The Feel (the spec)
- **Movement:** heavy and grounded. Speed builds up and bleeds off, the body turns with weight, sprinting is fast but committed (forward only, no aiming), aiming slows you to a careful walk, crouching keeps you low.
- **Camera:** over the shoulder, with a shoulder swap. Aiming pulls in close and narrows the view. There's no hip-fire crosshair, so you have to commit to aiming.
- **Guns:** sway that settles while you hold still, big recoil, tiny ammo pools, slow reloads, fights that last more than one second.
- **Health:** no regen. Healing takes several seconds and leaves you exposed.
- **Downed:** a teammate can revive you, or an enemy can finish you.
- **Team play:** staying together wins, and lone wolves get punished.

## Micro-Quests (Checkpoints)
*🤖 = Claude Code does it · 🧑 = needs you*

- [x] 1. **Install Godot** (🧑). 4.7.2 is on the Desktop. Her Mac doesn't need it, since she downloads the built game.
- [x] 2. **Project skeleton** (🤖). Keyboard/mouse + PS5 controls, folders, quest files.
- [x] 3. **GitHub repo** (🤖). Public repo, pushed after every step.
- [x] 4. **Third-person controller** ✅ Built, 12/12 checks pass, and the feel check passed ("feels good").
- [x] 5. **Gritty gunplay core** ✅ Built, 28/28 checks pass, and the feel check passed ("feels good").
- [x] 6. **LAN multiplayer with auto-discovery** ✅ Built. A 2-copy network test passes 20/20 (discovery, join, synced movement, host-checked hits both ways, death + respawn). 🧑 Optional: try two windows on this PC.
- [x] 7. **2v2 match rules** ✅ Built. Teams, lobby, rounds (first to 4), downed/revive/finish, bleed-out, no friendly fire, spectating, kill feed. Match test 27/27, network test 26/26, and 2 real bugs fixed along the way.
- [x] 8. **Bots** ✅ Built. They fill empty seats (you two vs 2 bots), have easy/normal/hard skill, a "Play vs bots" solo mode, can see and hear, aim like a human, use cover, flank, revive and finish, and manage scarce ammo. 17 behaviour checks, full bot-vs-bot matches at all 3 skills, and a LAN test with bots.
- [x] 9. **Greybox map: Cinder Yard** ✅ Built. A mirror-symmetric freight yard at dusk with a warehouse, office, boxcars and loading dock. Spawn pockets can't be seen from across the map, there are three routes, and cover is always within 6 m. Map checks 11/11, and bots play balanced matches on it.
- [ ] 10. **Builds + LAN test.** Builds ✅: [v0.5.0 on Releases](https://github.com/Alexjustvibes/Gungame/releases/tag/v0.5.0) (Windows exe + universal Mac app), built automatically by GitHub Actions on a version tag, with 95 test checks run first. **LAN test with her PS5 controller: 🧑 to do** using [docs/LAN_TEST.md](docs/LAN_TEST.md).
- [ ] 11. **Our own touches** (🧑 decides, 🤖 builds). In progress: Sluiceway map, loadouts (6 guns), smoke/frag, melee, pings, scoreboard, settings screen, sound (Gemini's update, finished in DEVLOG #10). 🧑 Play check, then push.

## Boss Fight (Biggest Risk)
**Networking + bots + Mac + controller all at once.** Each piece works alone, but the first real test pulls in all of them together: a Mac build that isn't signed, macOS's firewall prompt, a DualSense over Bluetooth, LAN discovery, and bots that only run on the host. Guard against that by making every player (local, remote, bot) run on the same `PlayerInput` struct from day one, and by testing two windows on one PC before the Mac ever gets involved.

## Loot Drop (Deliverable)
- **Working game:** a public GitHub repo with downloadable Windows + Mac builds, playable 2v2 on LAN.
- **Content:** a "building a gritty team shooter from scratch with Claude Code" post.
